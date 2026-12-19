#!/bin/sh
# tunnel-forge: Snell v6 一键安装（TCP，UDP 走 TCP 隧道转发）
# 客户端：Surge snell 策略 version=6（优先）；另打印 sing-box 1.14+
#   outbound JSON（未真机实测）。v2rayN/Clash 不支持 Snell。
# Snell v6 目前是 beta（官方手册）：协议可能有不兼容变更，Surge 客户端
# 与服务端要保持兼容版本。v6 不用 obfs，改 PSK 派生流量整形；
# mode=default（加密+整形）/ unshaped（只加密）/ unsafe-raw（明文，
# 只在已加密隧道内用，生成器不提供）。服务端与客户端 mode 必须一致。
# 官方二进制 glibc 动态链接（另需 libstdc++），不是静态包：
# Debian/Ubuntu 直接跑；Alpine 是 musl，脚本会自动 apk add
# gcompat + libstdc++ 兼容层（已在 Alpine 3.21 chroot 验证可监听）。
# 固定版本 + SHA256 校验（官方无校验和文件，哈希为下载官方资产实算），
# PSK 服务器自动生成 32 位、不进命令（v6 要求 12-255 字节）。
# 独立目录 /opt/snell-forge 与服务名 snell-forge，不碰其他 Snell 实例。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   ... | env NODE_NAME='SNELL-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# 端口被占或已有实例停下报错，绝不擅自换端口。
set -eu
SNELL_VER=6.0.0
# 官方资产 SHA256（2026-12-19 从 dl.nssurge.com 下载实算；官方未提供校验和文件）
SNELL_SHA256_AMD64=8a9c4463ca87cfa5eaa37c6af0d37ab93ea275aa12391985bb2a375ca3abd7f2
SNELL_SHA256_ARM64=a0b2915cbc77dc3baf8fa069e741c20808d8a10c3a8a93e709a0a580645c3bd7
INSTALL_DIR=/opt/snell-forge
SERVICE=snell-forge
LOG=/var/log/snell-forge.log

NODE_NAME="${NODE_NAME:-SNELL-01}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
SERVER_HOST="${SERVER_HOST:-}"
MODE="${MODE:-default}"
DNS_IP_PREFERENCE="${DNS_IP_PREFERENCE:-default}"

die() { echo "ERROR $1" >&2; exit "${2:-1}"; }

# 节点信息存档：客户端配置全文按协议存到 /etc/tunnel-forge/nodes/<协议>.txt（0600，
# 含密码，只存本机）。短码是机器级统一的：首次安装任一协议时生成并存
# /etc/tunnel-forge/code（0600），之后装其他协议复用同一个短码；
# 用 info.sh 输这个短码即可查看本机全部协议的节点信息。存档失败不中断安装。
tf_save_node() { # tf_save_node <协议> <存有节点信息全文的临时文件>
  TF_BASE="${TF_BASE_DIR:-/etc/tunnel-forge}"
  TF_DIR="$TF_BASE/nodes"
  if ! mkdir -p "$TF_DIR" 2>/dev/null; then
    echo "NOTE 节点信息存档失败（建不了 $TF_DIR），不影响节点使用，请自己保存上面配置。"
    return 0
  fi
  chmod 700 "$TF_BASE" "$TF_DIR" 2>/dev/null || true
  TF_CODE=""
  if [ -f "$TF_BASE/code" ]; then
    TF_CODE=$(head -n 1 "$TF_BASE/code" 2>/dev/null | tr -d ' \t\r')
    case "$TF_CODE" in
      tf-[a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9]) ;;
      *) TF_CODE="" ;;
    esac
  fi
  if [ -z "$TF_CODE" ]; then
    TF_SUFFIX=$(tr -dc 'a-z0-9' < /dev/urandom 2>/dev/null | head -c 6)
    [ "${#TF_SUFFIX}" -eq 6 ] || TF_SUFFIX=$(printf '%06x' "$(od -An -tu4 -N4 /dev/urandom 2>/dev/null | tr -d ' ')" | cut -c1-6)
    if [ -n "$TF_SUFFIX" ]; then
      TF_CODE="tf-$TF_SUFFIX"
      TF_CODE_TMP="$TF_BASE/.code.tmp"
      if ( umask 077; printf '%s\n' "$TF_CODE" > "$TF_CODE_TMP" ) 2>/dev/null \
         && chmod 600 "$TF_CODE_TMP" && mv "$TF_CODE_TMP" "$TF_BASE/code"; then
        :
      else
        rm -f "$TF_CODE_TMP" 2>/dev/null || true
        echo "NOTE 节点信息存档失败（短码文件写不了），不影响节点使用，请自己保存上面配置。"
        return 0
      fi
    else
      echo "NOTE 节点信息存档失败（短码生成失败），不影响节点使用，请自己保存上面配置。"
      return 0
    fi
  fi
  TF_TMP="$TF_DIR/.$1.tmp"
  if ( umask 077; { echo "# tunnel-forge protocol=$1 code=$TF_CODE"; cat "$2"; } > "$TF_TMP" ) 2>/dev/null \
     && chmod 600 "$TF_TMP" && mv "$TF_TMP" "$TF_DIR/$1.txt"; then
    echo ""
    echo "节点信息已保存，本机统一短码: $TF_CODE（全部协议共用这一个短码）"
    echo "以后忘了配置，在本机 SSH 里运行下面命令查看本机全部协议节点信息（或生成器「查看节点信息」区复制）："
    echo "  (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh) | env CODE=$TF_CODE sh"
    echo "NOTE 节点信息含密码，只存在本机 $TF_DIR/$1.txt（0600），别外发。"
  else
    rm -f "$TF_TMP" 2>/dev/null || true
    echo "NOTE 节点信息存档失败，不影响节点使用，请自己保存上面配置。"
  fi
}

[ "$(id -u)" -eq 0 ] || die "需要 root 运行（sudo sh 或先 sudo -i）" 2
check_port() {
  case "$1" in ''|*[!0-9]*) die "端口必须是数字: $1" 2;; esac
  [ "$1" -ge 1 ] && [ "$1" -le 65535 ] || die "端口超出 1-65535: $1" 2
}
check_port "$PUBLIC_PORT"; check_port "$INTERNAL_PORT"
case "$MODE" in default|unshaped) ;;
  unsafe-raw) die "MODE=unsafe-raw 是明文转发，本脚本不提供（只应在已加密隧道内手动用）" 2 ;;
  *) die "MODE 只能是 default / unshaped" 2 ;;
esac
case "$DNS_IP_PREFERENCE" in default|prefer-ipv4|prefer-ipv6|ipv4-only|ipv6-only) ;;
  *) die "DNS_IP_PREFERENCE 只能是 default/prefer-ipv4/prefer-ipv6/ipv4-only/ipv6-only" 2 ;;
esac

case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64; SNELL_SHA256=$SNELL_SHA256_AMD64 ;;
  aarch64|arm64) ARCH=aarch64; SNELL_SHA256=$SNELL_SHA256_ARM64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac

if [ -e "$INSTALL_DIR/snell-server.conf" ]; then
  die "ALREADY_EXISTS $INSTALL_DIR/snell-server.conf（已有实例，清理或改名备份后重跑）" 3
fi
# TCP 占用检查
if command -v ss >/dev/null 2>&1; then
  USED=$(ss -tln 2>/dev/null | awk 'NR>1 {n=split($4,a,":"); print a[n]}' | grep -E '^[0-9]+$' || true)
elif command -v netstat >/dev/null 2>&1; then
  USED=$(netstat -tln 2>/dev/null | awk 'NR>2 {n=split($4,a,":"); print a[n]}' | grep -E '^[0-9]+$' || true)
else
  USED=""
fi
for p in $USED; do
  if [ "$p" -eq "$INTERNAL_PORT" ]; then
    die "PORT_OCCUPIED TCP $INTERNAL_PORT 被占，换一个并同步改 NAT 映射" 4
  fi
done

dl() {
  if command -v curl >/dev/null; then curl -fL --retry 3 -o "$2" "$1";
  else wget -q -O "$2" "$1"; fi
}
command -v curl >/dev/null || command -v wget >/dev/null || {
  if command -v apk >/dev/null; then apk add --no-cache curl ca-certificates;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq curl ca-certificates;
  else die "缺少 curl/wget 且无法自动安装" 6; fi
}
command -v unzip >/dev/null || {
  if command -v apk >/dev/null; then apk add --no-cache unzip;
  elif command -v apt-get >/dev/null; then apt-get install -y -qq unzip;
  else die "缺少 unzip 且无法自动安装" 6; fi
}
# Alpine(musl)：官方二进制是 glibc 动态链接，需 gcompat + libstdc++ 兼容层
if [ -f /etc/alpine-release ] && command -v apk >/dev/null; then
  echo "NOTE Alpine 检测到：安装 glibc 兼容层 gcompat + libstdc++（官方 Snell 二进制需要）。"
  apk add --no-cache gcompat libstdc++ ca-certificates
fi

ASSET="snell-server-v$SNELL_VER-linux-$ARCH.zip"
mkdir -p /tmp/snell-dl
cd /tmp/snell-dl
echo "==DOWNLOAD SNELL v$SNELL_VER ($ARCH)=="
dl "https://dl.nssurge.com/snell/$ASSET" "$ASSET"
echo "$SNELL_SHA256  $ASSET" | sha256sum -c -
unzip -o -q "$ASSET" snell-server
mkdir -p "$INSTALL_DIR"
install -m 0755 snell-server "$INSTALL_DIR/snell-server"
cd "$INSTALL_DIR"
if ! "$INSTALL_DIR/snell-server" --version >/dev/null 2>&1; then
  echo "ERROR 二进制在本机跑不起来（glibc 兼容问题）。Alpine 请确认 gcompat + libstdc++ 已装；" >&2
  echo "手动试跑：$INSTALL_DIR/snell-server --version 看报错。文件保留在 $INSTALL_DIR，未建服务。" >&2
  exit 7
fi
"$INSTALL_DIR/snell-server" --version 2>&1 | head -1 || true

# 专用系统用户；建组/入组验证同 hysteria2.sh（真机教训）
RUN_USER=snell
RUN_GROUP=snell
group_exists() {
  if command -v getent >/dev/null 2>&1; then
    getent group "$1" >/dev/null 2>&1 && return 0
  fi
  grep -q "^$1:" /etc/group 2>/dev/null
}
safe_chown() {
  chown "$@" 2>/dev/null || echo "NOTE chown $* 失败，已跳过（若服务起不来请检查 $INSTALL_DIR 权限）。"
}
if command -v addgroup >/dev/null 2>&1; then
  addgroup -S snell 2>/dev/null || true
  if ! id snell >/dev/null 2>&1; then
    adduser -S -D -H -G snell -s /sbin/nologin snell 2>/dev/null || true
  fi
  if id -u snell >/dev/null 2>&1 && group_exists snell; then
    adduser snell snell 2>/dev/null || true
  fi
elif command -v groupadd >/dev/null 2>&1; then
  groupadd --system snell 2>/dev/null || true
  if ! id snell >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin -g snell snell 2>/dev/null || true
  fi
fi
if ! id -u snell >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 snell 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行。"
elif ! id -Gn snell 2>/dev/null | tr ' ' '\n' | grep -qx snell; then
  RUN_GROUP=$(id -gn snell 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE snell 用户不在 snell 组，文件属组改用其主组 $RUN_GROUP。"
fi

# 自动生成 PSK（32 位字母数字，与官方向导同长度；v6 要求 12-255 字节）
PSK=$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32)
[ "${#PSK}" -eq 32 ] || die "PSK 生成失败" 6

# 服务端配置（格式以 snell-server --help 为准）
{
  echo "[snell-server]"
  echo "listen = 0.0.0.0:$INTERNAL_PORT"
  echo "psk = $PSK"
  echo "mode = $MODE"
  echo "dns-ip-preference = $DNS_IP_PREFERENCE"
} > snell-server.conf

safe_chown -R "root:$RUN_GROUP" "$INSTALL_DIR"
chmod 0750 "$INSTALL_DIR"
chmod 0640 snell-server.conf
chmod 0755 snell-server

touch "$LOG"
safe_chown "$RUN_USER:$RUN_GROUP" "$LOG"
chmod 0644 "$LOG"
if [ "$RUN_USER" != root ] && [ "$INTERNAL_PORT" -lt 1024 ] && command -v setcap >/dev/null; then
  setcap cap_net_bind_service=+ep "$INSTALL_DIR/snell-server" || true
fi
if command -v systemctl >/dev/null 2>&1; then
  cat > "/etc/systemd/system/$SERVICE.service" <<EOS
[Unit]
Description=Snell v6 server (tunnel-forge)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/snell-server -c $INSTALL_DIR/snell-server.conf
User=$RUN_USER
Group=$RUN_GROUP
Restart=on-failure
RestartSec=3
AmbientCapabilities=CAP_NET_BIND_SERVICE
StandardOutput=append:$LOG
StandardError=append:$LOG

[Install]
WantedBy=multi-user.target
EOS
  systemctl daemon-reload
  systemctl enable --now "$SERVICE"
elif command -v rc-service >/dev/null 2>&1; then
  cat > "/etc/init.d/$SERVICE" <<EOS
#!/sbin/openrc-run
name="$SERVICE"
description="Snell v6 server (tunnel-forge)"
command="$INSTALL_DIR/snell-server"
command_args="-c $INSTALL_DIR/snell-server.conf"
command_user="$RUN_USER:$RUN_GROUP"
directory="$INSTALL_DIR"
command_background=true
pidfile="/run/$SERVICE.pid"
output_log="$LOG"
error_log="$LOG"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() { need net; after firewall; }
EOS
  chmod +x "/etc/init.d/$SERVICE"
  rc-update add "$SERVICE" default
  rc-service "$SERVICE" start
else
  die "UNSUPPORTED_INIT（需要 systemd 或 OpenRC）" 6
fi

sleep 3
echo "==STATUS=="
if command -v systemctl >/dev/null 2>&1; then systemctl is-active "$SERVICE" || true;
else rc-service "$SERVICE" status || true; fi
PROC_OK=0
if command -v pgrep >/dev/null 2>&1; then
  pgrep -f "$INSTALL_DIR/snell-server" >/dev/null 2>&1 && PROC_OK=1
elif [ -f "/run/$SERVICE.pid" ]; then
  kill -0 "$(cat "/run/$SERVICE.pid" 2>/dev/null)" 2>/dev/null && PROC_OK=1
else
  PROC_OK=1
fi
TCP_OK=1
if command -v ss >/dev/null 2>&1; then
  ss -tln 2>/dev/null | grep -q ":$INTERNAL_PORT " || TCP_OK=0
elif command -v netstat >/dev/null 2>&1; then
  netstat -tln 2>/dev/null | grep -q ":$INTERNAL_PORT " || TCP_OK=0
fi
if [ "$PROC_OK" -ne 1 ] || [ "$TCP_OK" -ne 1 ]; then
  echo "ERROR SERVICE_NOT_RUNNING 进程存活=$PROC_OK TCP监听=$TCP_OK（端口 $INTERNAL_PORT），最近日志：" >&2
  tail -30 "$LOG" >&2 2>/dev/null || echo "（无日志文件）" >&2
  echo "排查：手动前台跑 $INSTALL_DIR/snell-server -c $INSTALL_DIR/snell-server.conf 看报错。" >&2
  echo "Alpine 上若报 not found / readlink，多半是 gcompat 没装好：apk add gcompat libstdc++ 后重启服务。" >&2
  exit 8
fi
rm -rf /tmp/snell-dl

HOST_OUT="${SERVER_HOST:-<server-ip>}"
print_client_config() {
echo ""
echo "================ 客户端配置（Snell v6）================"
echo "-- Surge --"
echo "$NODE_NAME = snell, $HOST_OUT, $PUBLIC_PORT, psk=$PSK, version=6, mode=$MODE, reuse=true"
echo ""
echo "-- sing-box outbound JSON（需 sing-box 1.14+；未真机实测）--"
cat <<EOF
{
  "type": "snell",
  "tag": "$NODE_NAME",
  "server": "$HOST_OUT",
  "server_port": $PUBLIC_PORT,
  "version": 6,
  "psk": "$PSK",
  "reuse": true,
  "mode": "$MODE"
}
EOF
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node snell "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
unset PSK
echo ""
if [ -z "$SERVER_HOST" ]; then
  echo "NOTE 上面 <server-ip> 换成你的 VPS 公网 IP 或域名（生成器里填可自动带上）。"
fi
echo "NOTE Snell v6 仍是 beta：Surge 客户端与服务端保持兼容版本，协议可能有不兼容变更。"
echo "NOTE UDP 走 TCP 隧道转发，不用单独映射 UDP；NAT 机器在商家面板放行 TCP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT。"
echo "NOTE 配置含自动生成的 PSK，别发公开群。"
echo "DEPLOY_DONE"
