#!/bin/sh
# tunnel-forge: TrustTunnel（AdGuard）一键安装
# 客户端：Surge trust-tunnel 策略（默认 HTTP/2/TCP，可选 h3=true 走 HTTP/3；UDP 转发 Surge 不支持）；
#   官方 tt:// 深链（TrustTunnel App / CLI 客户端）。已真机实测连通。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/trusttunnel.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/trusttunnel.sh) \
#     | env NODE_NAME='TT-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# 官方 endpoint 预编译包为静态链接（static-pie），Alpine/OpenRC 与
# Debian/Ubuntu systemd 都可跑。固定版本 + SHA256 校验，自签证书，
# 密码服务器自动生成、不进命令。独立目录 /opt/trusttunnel-xhttp 与
# 服务名 trusttunnel-xhttp，不碰官方默认 /opt/trusttunnel 实例。
# TCP+UDP 同端口监听（HTTP/2 走 TCP、HTTP/3 走 UDP），NAT 机器需
# TCP 与 UDP 两个映射。端口被占或已有实例停下报错，绝不擅自换端口。
# 配置字段以官方 CONFIGURATION.md 为准；不用 setup wizard 是为了
# 避免密码出现在进程参数里。
set -eu
TT_TAG=v1.3.1
TT_VER=1.3.1
# 官方 release 资产 SHA256（GitHub API digest，2026-12-19 查证）
TT_SHA256_X86_64=29fd330eafab37eb8ab668dcbd57aa8f99b46e26b268e5dc9b416a483fadca97
TT_SHA256_AARCH64=b82795893d50ea1ffe92fe5712d14282a024e87ee968cca25afdc4cb0aae6238
INSTALL_DIR=/opt/trusttunnel-xhttp
SERVICE=trusttunnel-xhttp

NODE_NAME="${NODE_NAME:-TT-01}"
USERNAME="${USERNAME:-${TT_USERNAME:-surge}}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
SERVER_HOST="${SERVER_HOST:-}"
SNI="${SNI:-trusttunnel.internal}"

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
case "$USERNAME" in ''|*[!A-Za-z0-9._-]*)
  die "USERNAME 只能含字母数字 . _ -" 2;; esac
[ "${#USERNAME}" -le 32 ] || die "USERNAME 不能超过 32 字节" 2
case "$SNI" in ''|*[!A-Za-z0-9._-]*)
  die "SNI 只能含字母数字 . _ -" 2;; esac

case "$(uname -m)" in
  x86_64|amd64) ARCH=x86_64; TT_SHA256=$TT_SHA256_X86_64 ;;
  aarch64|arm64) ARCH=aarch64; TT_SHA256=$TT_SHA256_AARCH64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac

if [ -e "$INSTALL_DIR/vpn.toml" ]; then
  die "ALREADY_EXISTS $INSTALL_DIR/vpn.toml（已有实例，清理或改名备份后重跑）" 3
fi
# TCP 与 UDP 任一被占都停下（endpoint 两者同端口监听）
if command -v ss >/dev/null 2>&1; then
  if ss -tln 2>/dev/null | grep -q ":$INTERNAL_PORT " || \
     ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
    die "PORT_OCCUPIED $INTERNAL_PORT（TCP/UDP 内部端口被占，换一个并同步改 NAT 映射）" 4
  fi
elif command -v netstat >/dev/null 2>&1; then
  if netstat -tln 2>/dev/null | grep -q ":$INTERNAL_PORT " || \
     netstat -uln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
    die "PORT_OCCUPIED $INTERNAL_PORT（TCP/UDP 内部端口被占，换一个并同步改 NAT 映射）" 4
  fi
fi

dl() { # dl <url> <out>：curl 优先，wget 兜底（极简 Alpine 无 curl）
  if command -v curl >/dev/null; then curl -fL --retry 3 -o "$2" "$1";
  else wget -q -O "$2" "$1"; fi
}

# 依赖：openssl 生成自签证书与密码；tar 解包
if ! command -v openssl >/dev/null; then
  if command -v apk >/dev/null; then apk add --no-cache openssl ca-certificates;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq openssl ca-certificates;
  else die "缺少 openssl 且无法自动安装" 6; fi
fi
command -v curl >/dev/null || command -v wget >/dev/null || {
  if command -v apk >/dev/null; then apk add --no-cache curl ca-certificates;
  elif command -v apt-get >/dev/null; then apt-get update -qq && apt-get install -y -qq curl ca-certificates;
  else die "缺少 curl/wget 且无法自动安装" 6; fi
}

ASSET="trusttunnel-v$TT_VER-linux-$ARCH"
mkdir -p /tmp/trusttunnel-dl
cd /tmp/trusttunnel-dl
echo "==DOWNLOAD TRUSTTUNNEL $TT_TAG ($ARCH)=="
dl "https://github.com/TrustTunnel/TrustTunnel/releases/download/$TT_TAG/$ASSET.tar.gz" "$ASSET.tar.gz"
echo "$TT_SHA256  $ASSET.tar.gz" | sha256sum -c -
tar -xzf "$ASSET.tar.gz"
[ -f "$ASSET/trusttunnel_endpoint" ] || die "归档里没找到 trusttunnel_endpoint 二进制" 7

mkdir -p "$INSTALL_DIR/certs"
install -m 0755 "$ASSET/trusttunnel_endpoint" "$INSTALL_DIR/trusttunnel_endpoint"
"$INSTALL_DIR/trusttunnel_endpoint" --version || true
cd "$INSTALL_DIR"

# 专用系统用户（无登录 shell、无家目录）；建不出来降级 root。
# 组存在性查组数据库、强制加入组，教训同 masque.sh（真机踩过）。
RUN_USER=trusttunnel
RUN_GROUP=trusttunnel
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
  addgroup -S trusttunnel 2>/dev/null || true
  if ! id trusttunnel >/dev/null 2>&1; then
    adduser -S -D -H -G trusttunnel -s /sbin/nologin trusttunnel 2>/dev/null || true
  fi
  if id -u trusttunnel >/dev/null 2>&1 && group_exists trusttunnel; then
    adduser trusttunnel trusttunnel 2>/dev/null || true
  fi
elif command -v groupadd >/dev/null 2>&1; then
  groupadd --system trusttunnel 2>/dev/null || true
  if ! id trusttunnel >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin -g trusttunnel trusttunnel 2>/dev/null || true
  fi
fi
if ! id -u trusttunnel >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 trusttunnel 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行（功能不受影响，隔离性弱一些）。"
elif ! id -Gn trusttunnel 2>/dev/null | tr ' ' '\n' | grep -qx trusttunnel; then
  RUN_GROUP=$(id -gn trusttunnel 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE trusttunnel 用户不在 trusttunnel 组，文件属组改用其主组 $RUN_GROUP（功能不受影响）。"
fi

# 自签证书（EC prime256v1、3650 天、SAN=$SNI）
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

# 自动生成 144-bit 密码（base64url，无需转义进 TOML/Surge 行）
PASSWORD=$(openssl rand 18 | openssl enc -base64 -A | tr '+/' '-_' | tr -d '=')

# 配置（字段以官方 CONFIGURATION.md 为准；http1/http2/quic 全开，
# 空节用官方默认值；forward direct；不允许访问内网）
cat > vpn.toml <<EOF
listen_address = "0.0.0.0:$INTERNAL_PORT"
credentials_file = "credentials.toml"
rules_file = "rules.toml"
ipv6_available = true
allow_private_network_connections = false
tls_handshake_timeout_secs = 10
client_listener_timeout_secs = 600
connection_establishment_timeout_secs = 30
tcp_connections_timeout_secs = 604800
udp_connections_timeout_secs = 300

[listen_protocols.http1]

[listen_protocols.http2]

[listen_protocols.quic]

[forward_protocol.direct]
EOF
cat > hosts.toml <<EOF
[[main_hosts]]
hostname = "$SNI"
cert_chain_path = "certs/cert.pem"
private_key_path = "certs/key.pem"
EOF
cat > credentials.toml <<EOF
[[client]]
username = "$USERNAME"
password = "$PASSWORD"
EOF
: > rules.toml

safe_chown -R "root:$RUN_GROUP" "$INSTALL_DIR"
chmod 0750 "$INSTALL_DIR" certs
chmod 0640 vpn.toml hosts.toml credentials.toml rules.toml certs/key.pem
chmod 0644 certs/cert.pem
# 运行用户需能读配置与证书；属组已按上面逻辑保证，root 降级时无碍
if [ "$RUN_USER" != root ]; then
  safe_chown -R "$RUN_USER:$RUN_GROUP" certs
  chmod 0750 certs
fi

# 服务注册：systemd 优先，其次 OpenRC
touch /var/log/trusttunnel-xhttp.log
safe_chown "$RUN_USER:$RUN_GROUP" /var/log/trusttunnel-xhttp.log
chmod 0644 /var/log/trusttunnel-xhttp.log
# 绑低端口（<1024）需 CAP_NET_BIND_SERVICE
if [ "$INTERNAL_PORT" -lt 1024 ] && [ "$RUN_USER" != root ] && command -v setcap >/dev/null; then
  setcap cap_net_bind_service=+ep "$INSTALL_DIR/trusttunnel_endpoint" || true
fi
if command -v systemctl >/dev/null 2>&1; then
  cat > "/etc/systemd/system/$SERVICE.service" <<EOS
[Unit]
Description=TrustTunnel endpoint (tunnel-forge)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/trusttunnel_endpoint vpn.toml hosts.toml --logfile /var/log/trusttunnel-xhttp.log
User=$RUN_USER
Group=$RUN_GROUP
Restart=on-failure
RestartSec=3
AmbientCapabilities=CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
EOS
  systemctl daemon-reload
  systemctl enable --now "$SERVICE"
elif command -v rc-service >/dev/null 2>&1; then
  cat > "/etc/init.d/$SERVICE" <<EOS
#!/sbin/openrc-run
name="$SERVICE"
description="TrustTunnel endpoint (tunnel-forge)"
command="$INSTALL_DIR/trusttunnel_endpoint"
command_args="vpn.toml hosts.toml --logfile /var/log/trusttunnel-xhttp.log"
command_user="$RUN_USER:$RUN_GROUP"
directory="$INSTALL_DIR"
command_background=true
pidfile="/run/$SERVICE.pid"
output_log="/var/log/trusttunnel-xhttp.log"
error_log="/var/log/trusttunnel-xhttp.log"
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
# 启动验证：进程存活且 TCP+UDP 都在监听，任一失败打印日志报错退出
PROC_OK=0
if command -v pgrep >/dev/null 2>&1; then
  pgrep -f "$INSTALL_DIR/trusttunnel_endpoint" >/dev/null 2>&1 && PROC_OK=1
elif [ -f "/run/$SERVICE.pid" ]; then
  kill -0 "$(cat "/run/$SERVICE.pid" 2>/dev/null)" 2>/dev/null && PROC_OK=1
else
  PROC_OK=1
fi
TCP_OK=1; UDP_OK=1
if command -v ss >/dev/null 2>&1; then
  ss -tln 2>/dev/null | grep -q ":$INTERNAL_PORT " || TCP_OK=0
  ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT " || UDP_OK=0
elif command -v netstat >/dev/null 2>&1; then
  netstat -tln 2>/dev/null | grep -q ":$INTERNAL_PORT " || TCP_OK=0
  netstat -uln 2>/dev/null | grep -q ":$INTERNAL_PORT " || UDP_OK=0
fi
if [ "$PROC_OK" -ne 1 ] || [ "$TCP_OK" -ne 1 ] || [ "$UDP_OK" -ne 1 ]; then
  echo "ERROR SERVICE_NOT_RUNNING 进程存活=$PROC_OK TCP监听=$TCP_OK UDP监听=$UDP_OK（端口 $INTERNAL_PORT），最近日志：" >&2
  tail -30 /var/log/trusttunnel-xhttp.log >&2 2>/dev/null || echo "（无日志文件）" >&2
  echo "排查：手动前台跑 cd $INSTALL_DIR && ./trusttunnel_endpoint vpn.toml hosts.toml 看报错。修好后重启服务，配置与密码都在 $INSTALL_DIR，不用重装。" >&2
  exit 8
fi
rm -rf /tmp/trusttunnel-dl

FINGERPRINT=$(openssl x509 -in certs/cert.pem -noout -fingerprint -sha256 | sed 's/^[^=]*=//')
HOST_OUT="${SERVER_HOST:-<server-ip>}"
print_client_config() {
echo ""
echo "================ 客户端配置（TrustTunnel）================"
echo "-- Surge --"
echo "$NODE_NAME = trust-tunnel, $HOST_OUT, $PUBLIC_PORT, username=$USERNAME, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FINGERPRINT"
echo "-- Surge 可选（HTTP/3，UDP 网络好时用）--"
echo "$NODE_NAME-h3 = trust-tunnel, $HOST_OUT, $PUBLIC_PORT, username=$USERNAME, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FINGERPRINT, h3=true"
echo "NOTE 默认行走 HTTP/2（TCP），更稳；可选行 h3=true 走 HTTP/3（UDP），UDP 被压/不通时用默认行。Surge 的 TrustTunnel 不支持 UDP 转发。"
if [ -n "$SERVER_HOST" ]; then
  echo ""
  echo "-- TrustTunnel App / CLI 深链 tt:// --"
  # 官方导出命令（deeplink 为默认格式，自签证书自动内嵌）
  "$INSTALL_DIR/trusttunnel_endpoint" vpn.toml hosts.toml \
    -c "$USERNAME" -a "$SERVER_HOST:$PUBLIC_PORT" --name "$NODE_NAME" 2>/dev/null \
    | grep -E '^tt://' | head -1 || echo "深链导出失败，可手动跑：cd $INSTALL_DIR && ./trusttunnel_endpoint vpn.toml hosts.toml -c $USERNAME -a $SERVER_HOST:$PUBLIC_PORT"
else
  echo "NOTE 上面 <server-ip> 换成你的 VPS 公网 IP 或域名（生成器里填 SERVER_HOST 可自动带上并导出 tt:// 深链）。"
  echo "NOTE tt:// 深链手动导出：cd $INSTALL_DIR && ./trusttunnel_endpoint vpn.toml hosts.toml -c $USERNAME -a <公网IP或域名>:$PUBLIC_PORT"
fi
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node trusttunnel "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
unset PASSWORD
echo ""
echo "NOTE 证书指纹是唯一信任锚，原样保留，不要用 skip-cert-verify 代替；"
echo "NOTE NAT 机器还需在商家面板放行 TCP 与 UDP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT（两个都要）；"
echo "NOTE 配置行含自动生成的密码，别发公开群。"
echo "DEPLOY_DONE"
