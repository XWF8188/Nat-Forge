#!/bin/sh
# tunnel-forge: AnyTLS 一键安装（TCP，UDP 走 TCP 隧道转发）
# 服务端：官方参考实现 anytls/anytls-go 的 anytls-server（静态链接 Go，
#   Alpine/OpenRC 与 Debian/Ubuntu systemd 都可跑）。固定版本 + SHA256 校验。
# 客户端：Surge anytls 策略（v2，iOS 5.17.0+/Mac 6.4.3+，优先，待真机实测）；
#   另打印 anytls:// 分享链接、Clash/Mihomo YAML、sing-box JSON，
#   后三者尚未真机实测。v2rayN/Xray 不支持 AnyTLS。
# 证书限制（如实标注）：anytls-server 无证书参数，自带空 SAN 自签证书、
#   每次重启指纹变化，无法做指纹 pin，所以 Surge 行必须
#   skip-cert-verify=true、sni=anytls.internal（服务端不校验 SNI）。
#   这意味着连接不验证服务端身份，存在中间人风险，介意者请用其他协议。
# 密码限制：anytls-server 只能用 -p 传密码，密码会出现在进程参数里
#   （本机 ps 可见）。本脚本把密码存配置文件（0600），启动脚本从文件读
#   再 exec，避免密码进生成命令与服务定义，但 ps 可见这一点改不掉。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/anytls.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/anytls.sh) \
#     | env NODE_NAME='ANYTLS-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# 只需一个 TCP 端口映射（NAT 小鸡建 TCP 映射即可）。独立目录
# /opt/anytls-forge 与服务名 anytls-forge。端口被占或已有实例停下报错，
# 绝不擅自换端口。密码留空服务器自动生成、不进命令。
set -eu
AT_TAG=v0.0.13
AT_VER=0.0.13
# 官方 release 资产 SHA256（2026-12-22 查证）
AT_SHA256_AMD64=7e80fc099ea54a71110d256dd60648c47c63c70a3c499eb1f6d7aaa4edb7016f
AT_SHA256_ARM64=88cb762c3c8eb56b46a2d8d6feab9c0858655192143fc164874229499246a956
INSTALL_DIR=/opt/anytls-forge
SERVICE=anytls-forge
LOG=/var/log/anytls-forge.log

NODE_NAME="${NODE_NAME:-ANYTLS-01}"
PASSWORD="${PASSWORD:-}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
SERVER_HOST="${SERVER_HOST:-}"
SNI="${SNI:-anytls.internal}"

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
for p in "$PUBLIC_PORT" "$INTERNAL_PORT"; do
  case "$p" in ''|*[!0-9]*) die "端口必须是数字: $p" 2;; esac
  [ "$p" -ge 1 ] && [ "$p" -le 65535 ] || die "端口超出 1-65535: $p" 2
done
case "$SNI" in ''|*[!A-Za-z0-9._-]*)
  die "SNI 只能含字母数字 . _ -" 2;; esac
# 密码要进配置文件并被启动脚本 source，只允许安全字符集（自动生成的满足）
if [ -n "$PASSWORD" ]; then
  case "$PASSWORD" in *[!A-Za-z0-9._~-]*)
    die "PASSWORD 只能含字母数字 . _ ~ -（留空则自动生成）" 2;; esac
  [ "${#PASSWORD}" -ge 8 ] || die "PASSWORD 至少 8 位（留空则自动生成）" 2
fi

case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64; AT_SHA256=$AT_SHA256_AMD64 ;;
  aarch64|arm64) ARCH=arm64; AT_SHA256=$AT_SHA256_ARM64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac

if [ -e "$INSTALL_DIR/config.env" ]; then
  die "ALREADY_EXISTS $INSTALL_DIR/config.env（已有实例，清理或改名备份后重跑）" 3
fi
# TCP 占用检查
if command -v ss >/dev/null 2>&1; then
  if ss -tln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
    die "PORT_OCCUPIED TCP $INTERNAL_PORT 被占，换一个并同步改 NAT 映射" 4
  fi
elif command -v netstat >/dev/null 2>&1; then
  if netstat -tln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
    die "PORT_OCCUPIED TCP $INTERNAL_PORT 被占，换一个并同步改 NAT 映射" 4
  fi
fi

dl() { # dl <url> <out>：curl 优先，wget 兜底（极简 Alpine 无 curl）
  if command -v curl >/dev/null; then curl -fL --retry 3 -o "$2" "$1";
  else wget -q -O "$2" "$1"; fi
}
command -v curl >/dev/null || command -v wget >/dev/null || {
  if command -v apk >/dev/null; then apk add --no-cache curl ca-certificates;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq curl ca-certificates;
  else die "缺少 curl/wget 且无法自动安装" 6; fi
}
# openssl 只用来自动生成密码；自带密码时不需要
if [ -z "$PASSWORD" ] && ! command -v openssl >/dev/null; then
  if command -v apk >/dev/null; then apk add --no-cache openssl ca-certificates;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq openssl ca-certificates;
  else die "缺少 openssl 且无法自动安装（或用 PASSWORD 环境变量自带密码）" 6; fi
fi
# zip 解包：unzip 优先，缺了试装，再不行 python3 / busybox unzip 兜底
extract_zip() { # extract_zip <zip> <目标目录>
  if command -v unzip >/dev/null 2>&1; then
    unzip -o -q "$1" -d "$2"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
  elif command -v busybox >/dev/null 2>&1; then
    mkdir -p "$2" && busybox unzip -o -q "$1" -d "$2"
  else
    return 1
  fi
}
if ! command -v unzip >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1 \
   && ! command -v busybox >/dev/null 2>&1; then
  if command -v apk >/dev/null; then apk add --no-cache unzip;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq unzip;
  else die "缺少 unzip/python3/busybox 且无法自动安装" 6; fi
fi

ASSET="anytls_${AT_VER}_linux_${ARCH}.zip"
mkdir -p /tmp/anytls-dl
cd /tmp/anytls-dl
echo "==DOWNLOAD ANYTLS $AT_TAG ($ARCH)=="
dl "https://github.com/anytls/anytls-go/releases/download/$AT_TAG/$ASSET" "$ASSET"
echo "$AT_SHA256  $ASSET" | sha256sum -c -
extract_zip "$ASSET" extract || die "zip 解包失败（unzip/python3/busybox 都不可用）" 6
[ -f extract/anytls-server ] || die "归档里没找到 anytls-server 二进制" 7

mkdir -p "$INSTALL_DIR"
install -m 0755 extract/anytls-server "$INSTALL_DIR/anytls-server"
cd "$INSTALL_DIR"

# 专用系统用户（无登录 shell、无家目录）；建不出来降级 root。
# 组存在性查组数据库、强制加入组，教训同 masque.sh（真机踩过）。
RUN_USER=anytls
RUN_GROUP=anytls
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
  addgroup -S anytls 2>/dev/null || true
  if ! id anytls >/dev/null 2>&1; then
    adduser -S -D -H -G anytls -s /sbin/nologin anytls 2>/dev/null || true
  fi
  if id -u anytls >/dev/null 2>&1 && group_exists anytls; then
    adduser anytls anytls 2>/dev/null || true
  fi
elif command -v groupadd >/dev/null 2>&1; then
  groupadd --system anytls 2>/dev/null || true
  if ! id anytls >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin -g anytls anytls 2>/dev/null || true
  fi
fi
if ! id -u anytls >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 anytls 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行（功能不受影响，隔离性弱一些）。"
elif ! id -Gn anytls 2>/dev/null | tr ' ' '\n' | grep -qx anytls; then
  RUN_GROUP=$(id -gn anytls 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE anytls 用户不在 anytls 组，文件属组改用其主组 $RUN_GROUP（功能不受影响）。"
fi

# 密码：留空自动生成（base64url，无需转义进配置行/分享链接）
if [ -z "$PASSWORD" ]; then
  PASSWORD=$(openssl rand -base64 24 | tr '+/' '-_' | tr -d '=\n')
fi

# 配置文件（0600，属主为运行用户）：启动脚本 source 后 exec，
# 密码不进服务定义；但 anytls-server 的 -p 参数仍会让密码在 ps 可见。
( umask 077
  {
    echo "PORT=$INTERNAL_PORT"
    echo "PASSWORD=$PASSWORD"
    echo "SNI=$SNI"
  } > config.env )
cat > run.sh <<'EOS'
#!/bin/sh
# tunnel-forge: 从配置文件读端口/密码再 exec anytls-server。
# 密码经 -p 传入，本机 ps 可见（anytls-server 参考实现限制）。
set -eu
cd /opt/anytls-forge
. ./config.env
exec /opt/anytls-forge/anytls-server -l "0.0.0.0:$PORT" -p "$PASSWORD"
EOS
chmod 0755 run.sh
safe_chown -R "root:$RUN_GROUP" "$INSTALL_DIR"
chmod 0750 "$INSTALL_DIR"
safe_chown "$RUN_USER:$RUN_GROUP" config.env
chmod 0600 config.env

# 服务注册：systemd 优先，其次 OpenRC
touch "$LOG"
safe_chown "$RUN_USER:$RUN_GROUP" "$LOG"
chmod 0644 "$LOG"
# 绑低端口（<1024）需 CAP_NET_BIND_SERVICE
if [ "$INTERNAL_PORT" -lt 1024 ] && [ "$RUN_USER" != root ] && command -v setcap >/dev/null; then
  setcap cap_net_bind_service=+ep "$INSTALL_DIR/anytls-server" || true
fi
if command -v systemctl >/dev/null 2>&1; then
  cat > "/etc/systemd/system/$SERVICE.service" <<EOS
[Unit]
Description=AnyTLS server (tunnel-forge)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
ExecStart=/bin/sh $INSTALL_DIR/run.sh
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
description="AnyTLS server (tunnel-forge)"
command="/bin/sh"
command_args="$INSTALL_DIR/run.sh"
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
# 启动验证：进程存活且 TCP 在监听，任一失败打印日志报错退出
PROC_OK=0
if command -v pgrep >/dev/null 2>&1; then
  pgrep -f "$INSTALL_DIR/anytls-server" >/dev/null 2>&1 && PROC_OK=1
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
  echo "排查：手动前台跑 $INSTALL_DIR/run.sh 看报错（密码在 $INSTALL_DIR/config.env，0600）。修好后重启服务，不用重装。" >&2
  exit 8
fi
rm -rf /tmp/anytls-dl

HOST_OUT="${SERVER_HOST:-<server-ip>}"
print_client_config() {
echo ""
echo "================ 客户端配置（AnyTLS）================"
echo "-- Surge --"
echo "$NODE_NAME = anytls, $HOST_OUT, $PUBLIC_PORT, password=$PASSWORD, sni=$SNI, skip-cert-verify=true"
echo "NOTE anytls-server 自带自签证书且每次重启指纹变化，无法指纹 pin，只能 skip-cert-verify=true（不验证服务端身份，有中间人风险）。"
echo ""
echo "-- anytls:// 分享链接（Shadowrocket 等导入；未真机实测）--"
echo "anytls://$PASSWORD@$HOST_OUT:$PUBLIC_PORT/?sni=$SNI&insecure=1#$NODE_NAME"
echo ""
echo "-- Clash/Mihomo YAML（未真机实测）--"
echo "proxies:"
echo "  - name: $NODE_NAME"
echo "    type: anytls"
echo "    server: $HOST_OUT"
echo "    port: $PUBLIC_PORT"
echo "    password: $PASSWORD"
echo "    sni: $SNI"
echo "    skip-cert-verify: true"
echo "    udp: true"
echo ""
echo "-- sing-box outbound JSON（未真机实测，需 sing-box 1.12+）--"
cat <<EOF
{
  "type": "anytls",
  "tag": "$NODE_NAME",
  "server": "$HOST_OUT",
  "server_port": $PUBLIC_PORT,
  "password": "$PASSWORD",
  "tls": {
    "enabled": true,
    "server_name": "$SNI",
    "insecure": true
  }
}
EOF
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node anytls "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
unset PASSWORD
echo ""
if [ -z "$SERVER_HOST" ]; then
  echo "NOTE 上面 <server-ip> 换成你的 VPS 公网 IP 或域名（生成器里填可自动带上）。"
fi
echo "NOTE NAT 机器还需在商家面板放行 TCP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT（只需 TCP 一个映射）。"
echo "NOTE 密码在本机进程参数里 ps 可见（anytls-server 限制），别让不可信用户登录这台机器。"
echo "NOTE 配置含自动生成的密码，别发公开群。"
echo "DEPLOY_DONE"
