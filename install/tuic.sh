#!/bin/sh
# tunnel-forge: TUIC v5 一键安装（UDP / QUIC）
# 服务端：Itsusinn/tuic 的 tuic-server（musl 静态链接，Alpine/OpenRC 与
#   Debian/Ubuntu systemd 都可跑）。固定版本 + SHA256 校验。
# 客户端：Surge tuic-v5 策略（优先，uuid+password，UDP relay 默认支持）；
#   另打印 tuic:// 分享链接、Clash/Mihomo YAML、sing-box JSON。
#   以上客户端输出均尚未真机实测（Surge 行含证书指纹 pin，待真机验证）。
# 证书：脚本用 openssl 自签证书落盘（certs/，私钥 0600），Surge 行带
#   server-cert-fingerprint-sha256 指纹 pin，不用 skip-cert-verify；
#   重启不换证书，指纹不变。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/tuic.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/tuic.sh) \
#     | env NODE_NAME='TUIC-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# 只需一个 UDP 端口映射（NAT 小鸡建 UDP 映射即可）。独立目录
# /opt/tuic-forge 与服务名 tuic-forge。监听 [::] 双栈。端口被占或已有
# 实例停下报错，绝不擅自换端口。UUID/密码留空服务器自动生成、不进命令。
set -eu
TUIC_TAG=v2.4.0
# 官方 release 资产 SHA256（2026-12-23 下载官方资产实算核对）
TUIC_SHA256_AMD64=b0953b6433d6f9592a6bea4b1a09a897e94910433854b44515fd6a60eabd99e4
TUIC_SHA256_ARM64=003534a2a4aabd5e46a652983af9d6a5107f2ec604cf9eee1fa4ac00df569a4d
INSTALL_DIR=/opt/tuic-forge
SERVICE=tuic-forge
LOG=/var/log/tuic-forge.log

NODE_NAME="${NODE_NAME:-TUIC-01}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
SERVER_HOST="${SERVER_HOST:-}"
SNI="${SNI:-tuic.internal}"
PASSWORD="${PASSWORD:-}"
UUID="${UUID:-}"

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
# 密码要进 TOML 配置字符串，只允许安全字符集（自动生成的满足）
if [ -n "$PASSWORD" ]; then
  case "$PASSWORD" in *[!A-Za-z0-9._~-]*)
    die "PASSWORD 只能含字母数字 . _ ~ -（留空则自动生成）" 2;; esac
  [ "${#PASSWORD}" -ge 8 ] || die "PASSWORD 至少 8 位（留空则自动生成）" 2
fi
if [ -n "$UUID" ]; then
  echo "$UUID" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' \
    || die "UUID 格式不对（应为 xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx，留空则自动生成）" 2
fi

case "$(uname -m)" in
  x86_64|amd64) ARCH=x86_64; TUIC_SHA256=$TUIC_SHA256_AMD64 ;;
  aarch64|arm64) ARCH=aarch64; TUIC_SHA256=$TUIC_SHA256_ARM64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac

if [ -e "$INSTALL_DIR/config.toml" ]; then
  die "ALREADY_EXISTS $INSTALL_DIR/config.toml（已有实例，清理或改名备份后重跑）" 3
fi
# UDP 占用检查
if command -v ss >/dev/null 2>&1; then
  if ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
    die "PORT_OCCUPIED UDP $INTERNAL_PORT 被占，换一个并同步改 NAT 映射" 4
  fi
elif command -v netstat >/dev/null 2>&1; then
  if netstat -uln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
    die "PORT_OCCUPIED UDP $INTERNAL_PORT 被占，换一个并同步改 NAT 映射" 4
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
# openssl 用来生成自签证书、密码与 UUID
if ! command -v openssl >/dev/null; then
  if command -v apk >/dev/null; then apk add --no-cache openssl ca-certificates;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq openssl ca-certificates;
  else die "缺少 openssl 且无法自动安装" 6; fi
fi

ASSET="tuic-server-$ARCH-linux-musl"
mkdir -p /tmp/tuic-dl
cd /tmp/tuic-dl
echo "==DOWNLOAD TUIC $TUIC_TAG ($ARCH)=="
dl "https://github.com/Itsusinn/tuic/releases/download/$TUIC_TAG/$ASSET" "$ASSET"
echo "$TUIC_SHA256  $ASSET" | sha256sum -c -

mkdir -p "$INSTALL_DIR/certs"
install -m 0755 "$ASSET" "$INSTALL_DIR/tuic-server"
cd "$INSTALL_DIR"

# 专用系统用户（无登录 shell、无家目录）；建不出来降级 root。
# 组存在性查组数据库、强制加入组，教训同 masque.sh（真机踩过）。
RUN_USER=tuic
RUN_GROUP=tuic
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
  addgroup -S tuic 2>/dev/null || true
  if ! id tuic >/dev/null 2>&1; then
    adduser -S -D -H -G tuic -s /sbin/nologin tuic 2>/dev/null || true
  fi
  if id -u tuic >/dev/null 2>&1 && group_exists tuic; then
    adduser tuic tuic 2>/dev/null || true
  fi
elif command -v groupadd >/dev/null 2>&1; then
  groupadd --system tuic 2>/dev/null || true
  if ! id tuic >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin -g tuic tuic 2>/dev/null || true
  fi
fi
if ! id -u tuic >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 tuic 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行（功能不受影响，隔离性弱一些）。"
elif ! id -Gn tuic 2>/dev/null | tr ' ' '\n' | grep -qx tuic; then
  RUN_GROUP=$(id -gn tuic 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE tuic 用户不在 tuic 组，文件属组改用其主组 $RUN_GROUP（功能不受影响）。"
fi

# 自签证书（EC prime256v1、3650 天、SAN=$SNI，仿 hysteria2.sh）
if [ ! -f certs/cert.pem ] || [ ! -f certs/key.pem ]; then
  ( umask 077
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -sha256 \
      -keyout certs/key.pem -out certs/cert.pem \
      -days 3650 -nodes -subj "/CN=$SNI" \
      -addext "subjectAltName=DNS:$SNI" \
      -addext "basicConstraints=critical,CA:FALSE" \
      -addext "keyUsage=critical,digitalSignature" \
      -addext "extendedKeyUsage=serverAuth" >/dev/null 2>&1 )
fi

# UUID：留空自动生成（/proc 优先，openssl 拼 v4 兜底）
if [ -z "$UUID" ]; then
  if [ -r /proc/sys/kernel/random/uuid ]; then
    UUID=$(cat /proc/sys/kernel/random/uuid)
  else
    H=$(openssl rand -hex 16)
    UUID=$(printf '%s-%s-4%s-%s-%s' \
      "$(echo "$H" | cut -c1-8)" "$(echo "$H" | cut -c9-12)" \
      "$(echo "$H" | cut -c14-16)" \
      "$(printf '%x%s' $((8 + $(printf '%d' "0x$(echo "$H" | cut -c17)") % 4)) "$(echo "$H" | cut -c18-20)")" \
      "$(echo "$H" | cut -c21-32)")
  fi
fi
# 密码：留空自动生成（base64url，无需转义进 TOML/配置行/分享链接）
if [ -z "$PASSWORD" ]; then
  PASSWORD=$(openssl rand -base64 24 | tr '+/' '-_' | tr -d '=\n')
fi

# 服务端配置（字段以 tuic-server --init 示例为准核对：[tls] certificate/
# private_key 落盘证书、self_sign=false；alpn h3 与 Surge 默认一致）
( umask 077
  cat > config.toml <<EOF
log_level = "info"
server = "[::]:$INTERNAL_PORT"
udp_relay_ipv6 = true
zero_rtt_handshake = false
dual_stack = true

[users]
$UUID = "$PASSWORD"

[tls]
self_sign = false
certificate = "$INSTALL_DIR/certs/cert.pem"
private_key = "$INSTALL_DIR/certs/key.pem"
alpn = ["h3"]
hostname = "$SNI"

[backend.quinn.congestion_control]
controller = "bbr"
EOF
)

safe_chown -R "root:$RUN_GROUP" "$INSTALL_DIR"
chmod 0750 "$INSTALL_DIR" certs
chmod 0644 certs/cert.pem
safe_chown "$RUN_USER:$RUN_GROUP" config.toml certs/key.pem
chmod 0600 config.toml certs/key.pem
if [ "$RUN_USER" != root ]; then
  safe_chown -R "$RUN_USER:$RUN_GROUP" certs
  chmod 0750 certs
  chmod 0600 certs/key.pem
fi

# 服务注册：systemd 优先，其次 OpenRC
touch "$LOG"
safe_chown "$RUN_USER:$RUN_GROUP" "$LOG"
chmod 0644 "$LOG"
# 绑低端口（<1024）需 CAP_NET_BIND_SERVICE
if [ "$INTERNAL_PORT" -lt 1024 ] && [ "$RUN_USER" != root ] && command -v setcap >/dev/null; then
  setcap cap_net_bind_service=+ep "$INSTALL_DIR/tuic-server" || true
fi
if command -v systemctl >/dev/null 2>&1; then
  cat > "/etc/systemd/system/$SERVICE.service" <<EOS
[Unit]
Description=TUIC v5 server (tunnel-forge)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/tuic-server -c $INSTALL_DIR/config.toml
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
description="TUIC v5 server (tunnel-forge)"
command="$INSTALL_DIR/tuic-server"
command_args="-c $INSTALL_DIR/config.toml"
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
# 启动验证：进程存活且 UDP 在监听，任一失败打印日志报错退出
PROC_OK=0
if command -v pgrep >/dev/null 2>&1; then
  pgrep -f "$INSTALL_DIR/tuic-server" >/dev/null 2>&1 && PROC_OK=1
elif [ -f "/run/$SERVICE.pid" ]; then
  kill -0 "$(cat "/run/$SERVICE.pid" 2>/dev/null)" 2>/dev/null && PROC_OK=1
else
  PROC_OK=1
fi
UDP_OK=1
if command -v ss >/dev/null 2>&1; then
  ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT " || UDP_OK=0
elif command -v netstat >/dev/null 2>&1; then
  netstat -uln 2>/dev/null | grep -q ":$INTERNAL_PORT " || UDP_OK=0
fi
if [ "$PROC_OK" -ne 1 ] || [ "$UDP_OK" -ne 1 ]; then
  echo "ERROR SERVICE_NOT_RUNNING 进程存活=$PROC_OK UDP监听=$UDP_OK（端口 $INTERNAL_PORT），最近日志：" >&2
  tail -30 "$LOG" >&2 2>/dev/null || echo "（无日志文件）" >&2
  echo "排查：手动前台跑 $INSTALL_DIR/tuic-server -c $INSTALL_DIR/config.toml 看报错。配置与密码都在 $INSTALL_DIR，不用重装。" >&2
  exit 8
fi
rm -rf /tmp/tuic-dl

FINGERPRINT=$(openssl x509 -in certs/cert.pem -noout -fingerprint -sha256 | sed 's/^[^=]*=//')
FP_HEX=$(echo "$FINGERPRINT" | tr -d ':' | tr 'A-F' 'a-f')
# sing-box tls.certificate_public_key_sha256 用 SPKI 的 SHA256 base64
SPKI_B64=$(openssl x509 -in certs/cert.pem -pubkey -noout 2>/dev/null \
  | openssl pkey -pubin -outform der 2>/dev/null \
  | openssl dgst -sha256 -binary | openssl base64 -A)
HOST_OUT="${SERVER_HOST:-<server-ip>}"
print_client_config() {
echo ""
echo "================ 客户端配置（TUIC v5）================"
echo "-- Surge（tuic-v5，待真机实测）--"
echo "$NODE_NAME = tuic-v5, $HOST_OUT, $PUBLIC_PORT, uuid=$UUID, password=$PASSWORD, alpn=h3, sni=$SNI, server-cert-fingerprint-sha256=$FP_HEX"
echo "NOTE 证书指纹是唯一信任锚，原样保留；不要改成 skip-cert-verify 单独用。"
echo ""
echo "-- tuic:// 分享链接（未真机实测）--"
echo "tuic://$UUID:$PASSWORD@$HOST_OUT:$PUBLIC_PORT?sni=$SNI&alpn=h3&congestion_control=bbr&udp_relay_mode=native&allow_insecure=1#$NODE_NAME"
echo ""
echo "-- Clash/Mihomo YAML（未真机实测）--"
echo "proxies:"
echo "  - name: $NODE_NAME"
echo "    type: tuic"
echo "    server: $HOST_OUT"
echo "    port: $PUBLIC_PORT"
echo "    uuid: $UUID"
echo "    password: $PASSWORD"
echo "    alpn: [h3]"
echo "    congestion-controller: bbr"
echo "    udp-relay-mode: native"
echo "    sni: $SNI"
echo "    skip-cert-verify: true"
echo "    fingerprint: $FP_HEX"
echo ""
echo "-- sing-box outbound JSON（未真机实测）--"
cat <<EOF
{
  "type": "tuic",
  "tag": "$NODE_NAME",
  "server": "$HOST_OUT",
  "server_port": $PUBLIC_PORT,
  "uuid": "$UUID",
  "password": "$PASSWORD",
  "congestion_control": "bbr",
  "udp_relay_mode": "native",
  "tls": {
    "enabled": true,
    "server_name": "$SNI",
    "insecure": true,
    "alpn": ["h3"],
    "certificate_public_key_sha256": ["$SPKI_B64"]
  }
}
EOF
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node tuic "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
unset PASSWORD
echo ""
if [ -z "$SERVER_HOST" ]; then
  echo "NOTE 上面 <server-ip> 换成你的 VPS 公网 IP 或域名（生成器里填可自动带上）。"
fi
echo "NOTE NAT 机器还需在商家面板放行 UDP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT（只需 UDP 一个映射）。"
echo "NOTE 配置含自动生成的 UUID 与密码，别发公开群。"
echo "DEPLOY_DONE"
