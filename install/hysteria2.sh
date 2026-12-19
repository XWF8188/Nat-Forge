#!/bin/sh
# tunnel-forge: Hysteria2 一键安装（UDP / QUIC）
# 客户端：Surge hysteria2 策略（优先）；另打印 hysteria2:// 分享链接
#   （v2rayN 等）、Clash/Mihomo YAML、sing-box JSON，后三者尚未真机实测。
# 端口跳跃：可选。服务端 listen 写端口段，客户端每 30 秒在段内换端口
#   （Surge port-hopping + port-hopping-interval=30）。需要一整段 UDP
#   端口直达服务器：独立 IP 放行整段 UDP；NAT 小鸡通常只有单个映射，
#   只能用默认的单端口模式（除非商家支持整段映射）。
#   服务端端口段监听仅 Linux，且需要 nftables 或 iptables 在系统里
#   （官方机制：监听首端口 + 内核重定向整段）；LXC 容器可能无权限，
#   失败时改单端口模式。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   单端口：... | env NODE_NAME='HY2-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
#   跳跃：  ... | env NODE_NAME='HY2-01' PORT_HOPPING=1 \
#             PUBLIC_PORT_RANGE='20000-30000' INTERNAL_PORT_RANGE='20000-30000' sh
# 官方二进制为静态链接 Go 程序，Alpine/OpenRC 与 Debian/Ubuntu systemd
# 都可跑。固定版本 + SHA256 校验，自签证书 + 指纹 pin，密码服务器
# 自动生成、不进命令。独立目录 /opt/hysteria2-forge 与服务名
# hysteria2-forge，不碰官方默认 /etc/hysteria 实例。obfs salamander
# 可选（OBFS=salamander，密码自动生成；默认不开，兼容性最好；
# 开了就不再是标准 HTTP/3 形态，masquerade 失效）。
# 端口被占或已有实例停下报错，绝不擅自换端口。
set -eu
HY2_TAG='app/v2.14.1'
HY2_VER=2.14.1
# 官方 release 资产 SHA256（2026-12-19 下载官方资产实算核对）
HY2_SHA256_AMD64=365d2ad2c8c3c5318930ed85f9ed2c204154af4159da327d44253f66fc200115
HY2_SHA256_ARM64=01dc94b66fbe0b59e8ccfcc9884bf86436f705aa85d5ad91b41e4392edc2ac18
INSTALL_DIR=/opt/hysteria2-forge
SERVICE=hysteria2-forge
LOG=/var/log/hysteria2-forge.log

NODE_NAME="${NODE_NAME:-HY2-01}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
PORT_HOPPING="${PORT_HOPPING:-0}"
PUBLIC_PORT_RANGE="${PUBLIC_PORT_RANGE:-}"
INTERNAL_PORT_RANGE="${INTERNAL_PORT_RANGE:-$PUBLIC_PORT_RANGE}"
HOP_INTERVAL="${HOP_INTERVAL:-30}"
SERVER_HOST="${SERVER_HOST:-}"
SNI="${SNI:-hysteria.internal}"
OBFS="${OBFS:-}"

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
# 校验端口段 START-END，设置 RANGE_START / RANGE_END
check_range() {
  case "$1" in *-*) ;; *) die "端口段格式应为 起始-结束，如 20000-30000: $1" 2;; esac
  RANGE_START=${1%%-*}; RANGE_END=${1##*-}
  check_port "$RANGE_START"; check_port "$RANGE_END"
  [ "$RANGE_START" -lt "$RANGE_END" ] || die "端口段起始必须小于结束: $1" 2
}
case "$SNI" in ''|*[!A-Za-z0-9._-]*)
  die "SNI 只能含字母数字 . _ -" 2;; esac
case "$OBFS" in ''|salamander) ;; *)
  die "OBFS 只能留空或 salamander" 2;; esac
case "$HOP_INTERVAL" in ''|*[!0-9]*) die "HOP_INTERVAL 必须是秒数数字" 2;; esac
[ "$HOP_INTERVAL" -ge 5 ] || die "HOP_INTERVAL 不能小于 5 秒（官方下限）" 2

if [ "$PORT_HOPPING" = 1 ]; then
  [ -n "$PUBLIC_PORT_RANGE" ] || die "端口跳跃模式需填 PUBLIC_PORT_RANGE，如 20000-30000" 2
  check_range "$PUBLIC_PORT_RANGE"; PUB_START=$RANGE_START; PUB_END=$RANGE_END
  check_range "$INTERNAL_PORT_RANGE"; INT_START=$RANGE_START; INT_END=$RANGE_END
  [ $((PUB_END - PUB_START)) -eq $((INT_END - INT_START)) ] || \
    die "公网端口段与内部端口段长度必须一致（NAT 整段映射一一对应）" 2
  LISTEN=":$INTERNAL_PORT_RANGE"
  FIRST_PORT=$INT_START
  echo "NOTE 端口跳跃模式：服务端监听 UDP $INTERNAL_PORT_RANGE，客户端每 ${HOP_INTERVAL} 秒在公网段 $PUBLIC_PORT_RANGE 内换端口。"
  echo "NOTE 需要整段 UDP 端口直达本机（独立 IP 放行整段；NAT 单映射机器请改单端口模式）。"
  if ! command -v nft >/dev/null 2>&1 && ! command -v iptables >/dev/null 2>&1; then
    die "端口段监听需要 nftables 或 iptables，系统里都没有。请安装其一，或改单端口模式" 6
  fi
else
  check_port "$PUBLIC_PORT"; check_port "$INTERNAL_PORT"
  LISTEN=":$INTERNAL_PORT"
  FIRST_PORT=$INTERNAL_PORT
fi

case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64; HY2_SHA256=$HY2_SHA256_AMD64 ;;
  aarch64|arm64) ARCH=arm64; HY2_SHA256=$HY2_SHA256_ARM64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac

if [ -e "$INSTALL_DIR/config.yaml" ]; then
  die "ALREADY_EXISTS $INSTALL_DIR/config.yaml（已有实例，清理或改名备份后重跑）" 3
fi
# UDP 占用检查：单端口查该端口；端口段查段内任一被占
if command -v ss >/dev/null 2>&1; then
  USED=$(ss -uln 2>/dev/null | awk 'NR>1 {n=split($5,a,":"); print a[n]}' | grep -E '^[0-9]+$' || true)
elif command -v netstat >/dev/null 2>&1; then
  USED=$(netstat -uln 2>/dev/null | awk 'NR>2 {n=split($4,a,":"); print a[n]}' | grep -E '^[0-9]+$' || true)
else
  USED=""
fi
for p in $USED; do
  if [ "$PORT_HOPPING" = 1 ]; then
    if [ "$p" -ge "$INT_START" ] && [ "$p" -le "$INT_END" ]; then
      die "PORT_OCCUPIED UDP $p 在端口段 $INTERNAL_PORT_RANGE 内被占，换一段" 4
    fi
  elif [ "$p" -eq "$INTERNAL_PORT" ]; then
    die "PORT_OCCUPIED UDP $INTERNAL_PORT 被占，换一个并同步改 NAT 映射" 4
  fi
done

dl() {
  if command -v curl >/dev/null; then curl -fL --retry 3 -o "$2" "$1";
  else wget -q -O "$2" "$1"; fi
}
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

ASSET="hysteria-linux-$ARCH"
mkdir -p /tmp/hysteria2-dl
cd /tmp/hysteria2-dl
echo "==DOWNLOAD HYSTERIA2 $HY2_TAG ($ARCH)=="
dl "https://github.com/apernet/hysteria/releases/download/app%2Fv$HY2_VER/$ASSET" "$ASSET"
echo "$HY2_SHA256  $ASSET" | sha256sum -c -

mkdir -p "$INSTALL_DIR/certs"
install -m 0755 "$ASSET" "$INSTALL_DIR/hysteria"
"$INSTALL_DIR/hysteria" version 2>/dev/null | grep -i '^Version' || true
cd "$INSTALL_DIR"

# 专用系统用户；建组/入组验证同 trusttunnel.sh（真机教训）
RUN_USER=hysteria2
RUN_GROUP=hysteria2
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
  addgroup -S hysteria2 2>/dev/null || true
  if ! id hysteria2 >/dev/null 2>&1; then
    adduser -S -D -H -G hysteria2 -s /sbin/nologin hysteria2 2>/dev/null || true
  fi
  if id -u hysteria2 >/dev/null 2>&1 && group_exists hysteria2; then
    adduser hysteria2 hysteria2 2>/dev/null || true
  fi
elif command -v groupadd >/dev/null 2>&1; then
  groupadd --system hysteria2 2>/dev/null || true
  if ! id hysteria2 >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin -g hysteria2 hysteria2 2>/dev/null || true
  fi
fi
if ! id -u hysteria2 >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 hysteria2 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行。"
elif ! id -Gn hysteria2 2>/dev/null | tr ' ' '\n' | grep -qx hysteria2; then
  RUN_GROUP=$(id -gn hysteria2 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE hysteria2 用户不在 hysteria2 组，文件属组改用其主组 $RUN_GROUP。"
fi

# 自签证书（EC prime256v1、3650 天、SAN=$SNI；不要用 Ed25519，
# 官方客户端 Chrome 伪装握手不认 Ed25519 签名）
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

# 自动生成密码（base64url，无需转义进 YAML/配置行/分享链接）
PASSWORD=$(openssl rand -base64 24 | tr '+/' '-_' | tr -d '=\n')
OBFS_PASSWORD=""
if [ "$OBFS" = salamander ]; then
  OBFS_PASSWORD=$(openssl rand -base64 24 | tr '+/' '-_' | tr -d '=\n')
fi

# 服务端配置（字段以官方 Full Server Config 为准；masquerade 省略
# 即官方默认 404；sniGuard disable 允许自签 SNI 与连接 SNI 不一致时
# 仍按指纹 pin 验证——客户端 SNI 固定填 $SNI）
{
  echo "listen: $LISTEN"
  echo "tls:"
  echo "  cert: $INSTALL_DIR/certs/cert.pem"
  echo "  key: $INSTALL_DIR/certs/key.pem"
  echo "  sniGuard: disable"
  if [ "$OBFS" = salamander ]; then
    echo "obfs:"
    echo "  type: salamander"
    echo "  salamander:"
    echo "    password: $OBFS_PASSWORD"
  fi
  echo "auth:"
  echo "  type: password"
  echo "  password: $PASSWORD"
} > config.yaml

safe_chown -R "root:$RUN_GROUP" "$INSTALL_DIR"
chmod 0750 "$INSTALL_DIR" certs
chmod 0640 config.yaml certs/key.pem
chmod 0644 certs/cert.pem
if [ "$RUN_USER" != root ]; then
  safe_chown -R "$RUN_USER:$RUN_GROUP" certs
  chmod 0750 certs
fi

touch "$LOG"
safe_chown "$RUN_USER:$RUN_GROUP" "$LOG"
chmod 0644 "$LOG"
# 低端口需 CAP_NET_BIND_SERVICE；端口段重定向需 CAP_NET_ADMIN
if [ "$RUN_USER" != root ] && command -v setcap >/dev/null; then
  if [ "$PORT_HOPPING" = 1 ]; then
    setcap cap_net_bind_service,cap_net_admin=+ep "$INSTALL_DIR/hysteria" || true
  elif [ "$FIRST_PORT" -lt 1024 ]; then
    setcap cap_net_bind_service=+ep "$INSTALL_DIR/hysteria" || true
  fi
fi
if command -v systemctl >/dev/null 2>&1; then
  cat > "/etc/systemd/system/$SERVICE.service" <<EOS
[Unit]
Description=Hysteria2 server (tunnel-forge)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/hysteria server -c $INSTALL_DIR/config.yaml
User=$RUN_USER
Group=$RUN_GROUP
Restart=on-failure
RestartSec=3
AmbientCapabilities=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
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
description="Hysteria2 server (tunnel-forge)"
command="$INSTALL_DIR/hysteria"
command_args="server -c $INSTALL_DIR/config.yaml"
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
  pgrep -f "$INSTALL_DIR/hysteria" >/dev/null 2>&1 && PROC_OK=1
elif [ -f "/run/$SERVICE.pid" ]; then
  kill -0 "$(cat "/run/$SERVICE.pid" 2>/dev/null)" 2>/dev/null && PROC_OK=1
else
  PROC_OK=1
fi
UDP_OK=1
if command -v ss >/dev/null 2>&1; then
  ss -uln 2>/dev/null | grep -q ":$FIRST_PORT " || UDP_OK=0
elif command -v netstat >/dev/null 2>&1; then
  netstat -uln 2>/dev/null | grep -q ":$FIRST_PORT " || UDP_OK=0
fi
if [ "$PROC_OK" -ne 1 ] || [ "$UDP_OK" -ne 1 ]; then
  echo "ERROR SERVICE_NOT_RUNNING 进程存活=$PROC_OK UDP监听=$UDP_OK（首端口 $FIRST_PORT），最近日志：" >&2
  tail -30 "$LOG" >&2 2>/dev/null || echo "（无日志文件）" >&2
  if [ "$PORT_HOPPING" = 1 ]; then
    echo "排查：端口段监听需要 nftables/iptables 且有 NET_ADMIN 权限，LXC 容器常被拒；不行就卸载后改单端口模式重装。" >&2
  fi
  echo "排查：手动前台跑 $INSTALL_DIR/hysteria server -c $INSTALL_DIR/config.yaml 看报错。配置与密码都在 $INSTALL_DIR，不用重装。" >&2
  exit 8
fi
rm -rf /tmp/hysteria2-dl

FINGERPRINT=$(openssl x509 -in certs/cert.pem -noout -fingerprint -sha256 | sed 's/^[^=]*=//')
FP_HEX=$(echo "$FINGERPRINT" | tr -d ':' | tr 'A-F' 'a-f')
# sing-box tls.certificate_public_key_sha256 用 SPKI 的 SHA256 base64
SPKI_B64=$(openssl x509 -in certs/cert.pem -pubkey -noout 2>/dev/null \
  | openssl pkey -pubin -outform der 2>/dev/null \
  | openssl dgst -sha256 -binary | openssl base64 -A)
HOST_OUT="${SERVER_HOST:-<server-ip>}"
OBFS_SURGE=""; OBFS_LINK=""; OBFS_CLASH=""; OBFS_SINGBOX=""
if [ "$OBFS" = salamander ]; then
  OBFS_SURGE=", salamander-password=$OBFS_PASSWORD"
  OBFS_LINK="&obfs=salamander&obfs-password=$OBFS_PASSWORD"
  OBFS_CLASH="
    obfs: salamander
    obfs-password: $OBFS_PASSWORD"
  OBFS_SINGBOX=",
    \"obfs\": { \"type\": \"salamander\", \"password\": \"$OBFS_PASSWORD\" }"
fi
print_client_config() {
echo ""
echo "================ 客户端配置（Hysteria2）================"
echo "-- Surge --"
if [ "$PORT_HOPPING" = 1 ]; then
  echo "$NODE_NAME = hysteria2, $HOST_OUT, $PUB_START, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP_HEX, port-hopping=\"$PUBLIC_PORT_RANGE\", port-hopping-interval=$HOP_INTERVAL$OBFS_SURGE"
  echo "NOTE 已启用端口跳跃：Surge 每 ${HOP_INTERVAL} 秒在 $PUBLIC_PORT_RANGE 内换 UDP 端口（前面的主端口被忽略）。"
else
  echo "$NODE_NAME = hysteria2, $HOST_OUT, $PUBLIC_PORT, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP_HEX$OBFS_SURGE"
fi
echo ""
echo "-- hysteria2:// 分享链接（v2rayN 等导入；未真机实测）--"
if [ "$PORT_HOPPING" = 1 ]; then
  echo "hysteria2://$PASSWORD@$HOST_OUT:$PUB_START/?insecure=1&pinSHA256=$FP_HEX&sni=$SNI&mport=$PUBLIC_PORT_RANGE&mportHopInt=$HOP_INTERVAL$OBFS_LINK#$NODE_NAME"
else
  echo "hysteria2://$PASSWORD@$HOST_OUT:$PUBLIC_PORT/?insecure=1&pinSHA256=$FP_HEX&sni=$SNI$OBFS_LINK#$NODE_NAME"
fi
echo ""
echo "-- Clash/Mihomo YAML（未真机实测）--"
echo "proxies:"
echo "  - name: $NODE_NAME"
echo "    type: hysteria2"
echo "    server: $HOST_OUT"
if [ "$PORT_HOPPING" = 1 ]; then
  echo "    port: $PUB_START"
  echo "    ports: \"$PUBLIC_PORT_RANGE\""
  echo "    hop-interval: $HOP_INTERVAL"
else
  echo "    port: $PUBLIC_PORT"
fi
echo "    password: $PASSWORD"
echo "    sni: $SNI"
echo "    skip-cert-verify: true"
echo "    fingerprint: $FP_HEX$OBFS_CLASH"
echo ""
echo "-- sing-box outbound JSON（未真机实测）--"
if [ "$PORT_HOPPING" = 1 ]; then
  PORTS_JSON="\"server_ports\": [\"$PUB_START:$PUB_END\"], \"hop_interval\": \"${HOP_INTERVAL}s\","
else
  PORTS_JSON="\"server_port\": $PUBLIC_PORT,"
fi
cat <<EOF
{
  "type": "hysteria2",
  "tag": "$NODE_NAME",
  "server": "$HOST_OUT",
  $PORTS_JSON
  "password": "$PASSWORD",
  "tls": {
    "enabled": true,
    "server_name": "$SNI",
    "insecure": true,
    "certificate_public_key_sha256": ["$SPKI_B64"]
  }$OBFS_SINGBOX
}
EOF
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node hysteria2 "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
unset PASSWORD OBFS_PASSWORD
echo ""
if [ -z "$SERVER_HOST" ]; then
  echo "NOTE 上面 <server-ip> 换成你的 VPS 公网 IP 或域名（生成器里填可自动带上）。"
fi
echo "NOTE 证书指纹是唯一信任锚，原样保留；insecure 只与指纹 pin 一起用，不要单独开。"
if [ "$PORT_HOPPING" = 1 ]; then
  echo "NOTE 防火墙/商家面板需放行整段 UDP $PUBLIC_PORT_RANGE；NAT 单映射机器用不了跳跃，改单端口。"
else
  echo "NOTE NAT 机器还需在商家面板放行 UDP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT。"
fi
echo "NOTE 配置含自动生成的密码，别发公开群。"
echo "DEPLOY_DONE"
