#!/bin/sh
# tunnel-forge: VLESS + WS + Cloudflare Tunnel 一键安装（独立脚本版）
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   固定隧道（需 Cloudflare 账号 + 自有域名，token 运行时隐藏输入）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-ws.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-ws.sh) \
#     | env NODE_NAME='VLESS-WS' TUNNEL_MODE=fixed TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT=10001 sh
#   临时隧道（quick tunnel，免账号免 token，域名为随机 *.trycloudflare.com，重启后会变）：
#     | env NODE_NAME='VLESS-WS' TUNNEL_MODE=quick INTERNAL_PORT=10001 sh
# 启用 VLESS Encryption（mlkem768x25519plus，enc）；参数经环境变量传入；
# TUNNEL_TOKEN 不进命令，fixed 模式未提供时运行时隐藏输入。
# 固定版本 + SHA256 校验；独立目录 /opt/vless-ws 与独立服务名，不动已有服务；
# 内部端口被占或已有本实例配置时停下报错，绝不擅自换端口/停服务。
# 支持 Alpine/OpenRC 与 Debian/Ubuntu systemd，amd64 / arm64。
set -eu
DIR=/opt/vless-ws
XRAY_VERSION=v26.11.9
# 官方 release 资产 SHA256（GitHub API digest，2026-12-19 查证，与 vless-xhttp.sh 同值）
XRAY_SHA256_AMD64=b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82
XRAY_SHA256_ARM64=64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be
CLOUDFLARED_VERSION=2026.12.2
CLOUDFLARED_SHA256_AMD64=758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2
CLOUDFLARED_SHA256_ARM64=4dcab96c353485a9b7f3919c2762f2875560553469460c821a696b6f16e2d947
XRAY_LOG=/var/log/vless-ws.log
CF_LOG=/var/log/cloudflared-vless-ws.log

NODE_NAME="${NODE_NAME:-VLESS-WS}"
TUNNEL_MODE="${TUNNEL_MODE:-fixed}"
TUNNEL_DOMAIN="${TUNNEL_DOMAIN:-}"
INTERNAL_PORT="${INTERNAL_PORT:-10001}"
WS_PATH="${WS_PATH:-}"
CLIENT_UUID="${CLIENT_UUID:-}"
TUNNEL_TOKEN="${TUNNEL_TOKEN:-}"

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

# URL 百分号编码（分享链接的 path / encryption 参数用）
url_encode() {
  printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n' | sed 's/../& /g' | tr ' ' '\n' | while read -r hex; do
    [ -n "$hex" ] || continue
    case "$hex" in
      2d|2e|5f|7e|3[0-9]|4[1-9a-f]|5[0-9a]|6[1-9a-f]|7[0-9a])
        printf "\\$(printf '%03o' "0x$hex")" ;;
      *) printf '%%%s' "$(printf '%s' "$hex" | tr 'a-f' 'A-F')" ;;
    esac
  done
}

[ "$(id -u)" -eq 0 ] || die "需要 root 运行（sudo sh 或先 sudo -i）" 2
case "$TUNNEL_MODE" in
  fixed|quick) ;;
  *) die "TUNNEL_MODE 只能是 fixed（固定隧道）或 quick（临时隧道），收到: $TUNNEL_MODE" 2 ;;
esac
if [ "$TUNNEL_MODE" = fixed ]; then
  [ -n "$TUNNEL_DOMAIN" ] || die "fixed 模式缺少 TUNNEL_DOMAIN（Cloudflare Tunnel 绑定的主机名，如 node.example.com）" 2
  case "$TUNNEL_DOMAIN" in
    *[!A-Za-z0-9._-]*|.*|*.) die "TUNNEL_DOMAIN 格式不对（只填主机名，如 node.example.com，不要带 https:// 和路径）" 2 ;;
  esac
fi
case "$INTERNAL_PORT" in ''|*[!0-9]*) die "INTERNAL_PORT 必须是数字端口" 2;; esac
[ "$INTERNAL_PORT" -ge 1 ] && [ "$INTERNAL_PORT" -le 65535 ] || die "INTERNAL_PORT 超出 1-65535" 2
if [ -z "$WS_PATH" ]; then
  # 自动生成随机路径 /ws-<16位hex>
  if command -v openssl >/dev/null; then RAND=$(openssl rand -hex 8);
  else RAND=$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n'); fi
  WS_PATH="/ws-$RAND"
fi
case "$WS_PATH" in /*) ;; *) WS_PATH="/$WS_PATH";; esac
case "$WS_PATH" in *[!A-Za-z0-9._~/-]*) die "WS_PATH 只能含字母数字 . _ ~ - /" 2 ;; esac
if [ -n "$CLIENT_UUID" ]; then
  case "$CLIENT_UUID" in
    ????????-????-????-????-????????????) ;;
    *) die "CLIENT_UUID 格式不对（留空则自动生成）" 2 ;;
  esac
fi

# Tunnel token：仅 fixed 模式需要；环境变量没有就在终端隐藏输入，绝不进命令历史
if [ "$TUNNEL_MODE" = fixed ] && [ -z "$TUNNEL_TOKEN" ]; then
  if [ -r /dev/tty ]; then
    printf '请粘贴 Cloudflare Tunnel token（输入不显示，回车确认）: ' > /dev/tty
    stty -echo < /dev/tty 2>/dev/null || true
    IFS= read -r TUNNEL_TOKEN < /dev/tty || true
    stty echo < /dev/tty 2>/dev/null || true
    printf '\n' > /dev/tty
  fi
fi
if [ "$TUNNEL_MODE" = fixed ]; then
  [ -n "$TUNNEL_TOKEN" ] || die "缺少 TUNNEL_TOKEN（Cloudflare Zero Trust 后台建 Tunnel 时复制的那串）" 2
fi

if [ -e "$DIR/config.json" ]; then die "ALREADY_EXISTS $DIR/config.json（已有实例，清理或改名备份后重跑）" 3; fi
if ss -tln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
  die "PORT_OCCUPIED $INTERNAL_PORT（换一个内部端口，fixed 模式还要同步改 Cloudflare ingress）" 4
fi
case "$(uname -m)" in
  x86_64|amd64)
    XRAY_ASSET=Xray-linux-64.zip; XRAY_SHA256=$XRAY_SHA256_AMD64
    CLOUDFLARED_ASSET=cloudflared-linux-amd64; CLOUDFLARED_SHA256=$CLOUDFLARED_SHA256_AMD64 ;;
  aarch64|arm64)
    XRAY_ASSET=Xray-linux-arm64-v8a.zip; XRAY_SHA256=$XRAY_SHA256_ARM64
    CLOUDFLARED_ASSET=cloudflared-linux-arm64; CLOUDFLARED_SHA256=$CLOUDFLARED_SHA256_ARM64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac
command -v curl >/dev/null || { command -v apk >/dev/null && apk add --no-cache curl ca-certificates; } \
  || { command -v apt-get >/dev/null && apt-get update -qq && apt-get install -y -qq curl ca-certificates; }
command -v unzip >/dev/null || { command -v apk >/dev/null && apk add --no-cache unzip; } \
  || { command -v apt-get >/dev/null && apt-get install -y -qq unzip; }

mkdir -p "$DIR" /tmp/vless-ws-dl
cd /tmp/vless-ws-dl
echo "==DOWNLOAD XRAY $XRAY_VERSION ($XRAY_ASSET)=="
curl -fL --retry 3 -o xray.zip \
  "https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION/$XRAY_ASSET"
echo "$XRAY_SHA256  xray.zip" | sha256sum -c -
unzip -o -q xray.zip xray geoip.dat geosite.dat -d "$DIR"
echo "==DOWNLOAD CLOUDFLARED $CLOUDFLARED_VERSION ($CLOUDFLARED_ASSET)=="
curl -fL --retry 3 -o "$DIR/cloudflared" \
  "https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION/$CLOUDFLARED_ASSET"
echo "$CLOUDFLARED_SHA256  $DIR/cloudflared" | sha256sum -c -
chmod +x "$DIR/xray" "$DIR/cloudflared"
"$DIR/xray" version | head -1
"$DIR/cloudflared" --version

# 专用系统用户（无登录 shell、无家目录）；建不出来降级 root（仿 tuic.sh）
RUN_USER=vlessws
RUN_GROUP=vlessws
group_exists() {
  if command -v getent >/dev/null 2>&1; then
    getent group "$1" >/dev/null 2>&1 && return 0
  fi
  grep -q "^$1:" /etc/group 2>/dev/null
}
safe_chown() {
  chown "$@" 2>/dev/null || echo "NOTE chown $* 失败，已跳过（若服务起不来请检查 $DIR 权限）。"
}
if command -v addgroup >/dev/null 2>&1; then
  addgroup -S vlessws 2>/dev/null || true
  if ! id vlessws >/dev/null 2>&1; then
    adduser -S -D -H -G vlessws -s /sbin/nologin vlessws 2>/dev/null || true
  fi
  if id -u vlessws >/dev/null 2>&1 && group_exists vlessws; then
    adduser vlessws vlessws 2>/dev/null || true
  fi
elif command -v groupadd >/dev/null 2>&1; then
  groupadd --system vlessws 2>/dev/null || true
  if ! id vlessws >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin -g vlessws vlessws 2>/dev/null || true
  fi
fi
if ! id -u vlessws >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 vlessws 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行（功能不受影响，隔离性弱一些）。"
elif ! id -Gn vlessws 2>/dev/null | tr ' ' '\n' | grep -qx vlessws; then
  RUN_GROUP=$(id -gn vlessws 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE vlessws 用户不在 vlessws 组，文件属组改用其主组 $RUN_GROUP（功能不受影响）。"
fi

# 生成 VLESS Encryption 密钥对（ML-KEM-768 一对 = vlessenc 输出的第二对）
"$DIR/xray" vlessenc > "$DIR/vlessenc.txt"
chmod 600 "$DIR/vlessenc.txt"
DECRYPTION=$(grep '"decryption"' "$DIR/vlessenc.txt" | sed -n '2p' | sed 's/.*: *"//;s/".*//')
ENCRYPTION=$(grep '"encryption"' "$DIR/vlessenc.txt" | sed -n '2p' | sed 's/.*: *"//;s/".*//')
UUID="$CLIENT_UUID"
if [ -z "$UUID" ]; then UUID=$("$DIR/xray" uuid); fi
# wsSettings.host：fixed 模式填隧道域名；quick 模式安装时域名还不知道，
# 不写 host（Xray 接受缺省，客户端 Host 头不校验）。
if [ "$TUNNEL_MODE" = fixed ]; then
  WS_SETTINGS="{\"path\": \"$WS_PATH\", \"host\": \"$TUNNEL_DOMAIN\"}"
else
  WS_SETTINGS="{\"path\": \"$WS_PATH\"}"
fi
cat > "$DIR/config.json" <<EOF
{
  "log": {"loglevel": "warning"},
  "inbounds": [{
    "tag": "vless-ws-in",
    "listen": "127.0.0.1",
    "port": $INTERNAL_PORT,
    "protocol": "vless",
    "settings": {
      "clients": [{"id": "$UUID"}],
      "decryption": "$DECRYPTION"
    },
    "streamSettings": {
      "network": "ws",
      "security": "none",
      "wsSettings": $WS_SETTINGS
    },
    "sniffing": {"enabled": true, "destOverride": ["http", "tls", "quic"]}
  }],
  "outbounds": [
    {"tag": "direct", "protocol": "freedom"},
    {"tag": "block", "protocol": "blackhole"}
  ]
}
EOF
chmod 600 "$DIR/config.json"
# 节点元信息（info.sh 补档读回用；quick 域名抓到后回填 TUNNEL_DOMAIN）
cat > "$DIR/node.env" <<EOF
NODE_NAME=$NODE_NAME
TUNNEL_MODE=$TUNNEL_MODE
TUNNEL_DOMAIN=$TUNNEL_DOMAIN
INTERNAL_PORT=$INTERNAL_PORT
WS_PATH=$WS_PATH
EOF
chmod 600 "$DIR/node.env"
if [ "$TUNNEL_MODE" = fixed ]; then
  printf '%s' "$TUNNEL_TOKEN" > "$DIR/tunnel.token"
  chmod 600 "$DIR/tunnel.token"
fi
unset TUNNEL_TOKEN
echo "==CONFIG TEST=="
"$DIR/xray" run -test -c "$DIR/config.json"

safe_chown -R "root:$RUN_GROUP" "$DIR"
chmod 0750 "$DIR"
safe_chown "$RUN_USER:$RUN_GROUP" "$DIR/config.json" "$DIR/vlessenc.txt" "$DIR/node.env"
chmod 0600 "$DIR/config.json" "$DIR/vlessenc.txt" "$DIR/node.env"
if [ "$TUNNEL_MODE" = fixed ]; then
  safe_chown "$RUN_USER:$RUN_GROUP" "$DIR/tunnel.token"
  chmod 0600 "$DIR/tunnel.token"
fi
touch "$XRAY_LOG" "$CF_LOG"
safe_chown "$RUN_USER:$RUN_GROUP" "$XRAY_LOG" "$CF_LOG"
chmod 0644 "$XRAY_LOG" "$CF_LOG"
# quick 模式靠日志抓域名：先清空旧日志，避免抓到上次的过期域名
if [ "$TUNNEL_MODE" = quick ]; then : > "$CF_LOG"; fi

# cloudflared 启动参数：fixed 走 token 文件；quick 走临时隧道（免账号）
if [ "$TUNNEL_MODE" = fixed ]; then
  CF_ARGS="tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run --token-file $DIR/tunnel.token"
else
  CF_ARGS="tunnel --no-autoupdate --url http://127.0.0.1:$INTERNAL_PORT"
fi

# 服务：OpenRC（Alpine）与 systemd（Debian/Ubuntu）二选一，服务名独立
if command -v rc-service >/dev/null; then
  cat > /etc/init.d/vless-ws <<EOS
#!/sbin/openrc-run
name="vless-ws"
description="Xray VLESS WS (CF Tunnel)"
command="$DIR/xray"
command_args="run -c $DIR/config.json"
command_user="$RUN_USER:$RUN_GROUP"
command_background=true
pidfile="/run/vless-ws.pid"
output_log="$XRAY_LOG"
error_log="$XRAY_LOG"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() { need net; after firewall; }
EOS
  cat > /etc/init.d/cloudflared-vless-ws <<EOS
#!/sbin/openrc-run
name="cloudflared-vless-ws"
description="Cloudflare Tunnel for VLESS WS"
command="$DIR/cloudflared"
command_args="$CF_ARGS"
command_user="$RUN_USER:$RUN_GROUP"
command_background=true
pidfile="/run/cloudflared-vless-ws.pid"
output_log="$CF_LOG"
error_log="$CF_LOG"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() { need net; after vless-ws; }
EOS
  chmod +x /etc/init.d/vless-ws /etc/init.d/cloudflared-vless-ws
  rc-update add vless-ws default
  rc-update add cloudflared-vless-ws default
  rc-service vless-ws start
  sleep 2
  rc-service cloudflared-vless-ws start
elif command -v systemctl >/dev/null; then
  cat > /etc/systemd/system/vless-ws.service <<EOS
[Unit]
Description=Xray VLESS WS (CF Tunnel)
After=network-online.target
Wants=network-online.target
[Service]
User=$RUN_USER
Group=$RUN_GROUP
ExecStart=$DIR/xray run -c $DIR/config.json
Restart=on-failure
RestartSec=5
StandardOutput=append:$XRAY_LOG
StandardError=append:$XRAY_LOG
[Install]
WantedBy=multi-user.target
EOS
  cat > /etc/systemd/system/cloudflared-vless-ws.service <<EOS
[Unit]
Description=Cloudflare Tunnel for VLESS WS
After=network-online.target vless-ws.service
Wants=network-online.target
[Service]
User=$RUN_USER
Group=$RUN_GROUP
ExecStart=$DIR/cloudflared $CF_ARGS
Restart=on-failure
RestartSec=5
StandardOutput=append:$CF_LOG
StandardError=append:$CF_LOG
[Install]
WantedBy=multi-user.target
EOS
  systemctl daemon-reload
  systemctl enable --now vless-ws cloudflared-vless-ws
else
  die "UNSUPPORTED_INIT（需要 OpenRC 或 systemd）" 6
fi
sleep 5
echo "==LISTEN=="
ss -tlnp 2>/dev/null | grep ":$INTERNAL_PORT" || echo "NOT_LISTENING"
echo "==LOCAL CURL=="
# 普通 GET 访问 WS 路径返回 400（缺 Upgrade 头）属正常，说明 Xray WS 入站在听
curl -s -o /dev/null -w "local_http=%{http_code}\n" "http://127.0.0.1:$INTERNAL_PORT$WS_PATH" || true

if [ "$TUNNEL_MODE" = quick ]; then
  echo "==QUICK TUNNEL 等待临时域名（最多约 60 秒）=="
  TUNNEL_DOMAIN=""
  i=0
  while [ "$i" -lt 30 ]; do
    TUNNEL_DOMAIN=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' "$CF_LOG" 2>/dev/null | head -n 1 | sed 's|https://||')
    [ -n "$TUNNEL_DOMAIN" ] && break
    i=$((i + 1))
    sleep 2
  done
  if [ -z "$TUNNEL_DOMAIN" ]; then
    echo "---- $CF_LOG 最后 30 行 ----" >&2
    tail -n 30 "$CF_LOG" >&2 || true
    die "QUICK_TUNNEL_FAILED 60 秒内没抓到 trycloudflare.com 临时域名（看上面日志排查，服务已注册可稍后查日志）" 7
  fi
  echo "临时隧道域名: $TUNNEL_DOMAIN"
  # 回填 node.env，info.sh 补档/查看时能读到本次域名
  sed -i "s|^TUNNEL_DOMAIN=.*|TUNNEL_DOMAIN=$TUNNEL_DOMAIN|" "$DIR/node.env" 2>/dev/null || true
fi
echo "==EXTERNAL CURL=="
curl -s -o /dev/null -w "external_http=%{http_code} time=%{time_total}\n" --max-time 20 \
  "https://$TUNNEL_DOMAIN$WS_PATH" || echo "external_curl_failed"
rm -rf /tmp/vless-ws-dl

# ---- 客户端配置（全平台）----
PATH_ENC=$(url_encode "$WS_PATH")
ENC_ENC=$(url_encode "$ENCRYPTION")
print_client_config() {
echo ""
echo "================ 客户端配置 ================"
echo "节点名: $NODE_NAME"
echo "UUID: $UUID"
echo "WS 路径: $WS_PATH"
if [ "$TUNNEL_MODE" = quick ]; then
  echo "隧道模式: 临时隧道（quick tunnel）"
  echo "临时域名: $TUNNEL_DOMAIN"
  echo "NOTE 临时隧道域名在 cloudflared 服务重启后会变（每次重启换新随机域名），"
  echo "NOTE 变了客户端配置里的域名要跟着换：运行 info.sh 查看会按日志抓最新域名补档，"
  echo "NOTE 短码存档里存的是本次域名，可能已过期，以 info.sh 最新输出为准。"
else
  echo "隧道模式: 固定隧道"
  echo "隧道域名: $TUNNEL_DOMAIN"
fi
echo ""
echo "-- Surge --"
echo "$NODE_NAME = vless, $TUNNEL_DOMAIN, 443, username=$UUID, encryption=$ENCRYPTION, ws=true, ws-path=$WS_PATH, sni=$TUNNEL_DOMAIN, tls=true"
echo ""
echo "-- 分享链接 vless://（Shadowrocket / v2rayNG / Streisand 等；encryption 参数支持程度因客户端而异）--"
echo "vless://$UUID@$TUNNEL_DOMAIN:443?encryption=$ENC_ENC&security=tls&sni=$TUNNEL_DOMAIN&type=ws&host=$TUNNEL_DOMAIN&path=$PATH_ENC#$NODE_NAME"
echo ""
echo "-- Clash / Mihomo YAML 片段（需支持 VLESS encryption 的内核版本）--"
cat <<EOF
- name: $NODE_NAME
  type: vless
  server: $TUNNEL_DOMAIN
  port: 443
  uuid: $UUID
  encryption: $ENCRYPTION
  tls: true
  servername: $TUNNEL_DOMAIN
  network: ws
  ws-opts:
    path: $WS_PATH
    headers:
      Host: $TUNNEL_DOMAIN
EOF
echo ""
echo "-- sing-box JSON outbound 片段（encryption 支持程度因版本而异）--"
cat <<EOF
{
  "type": "vless",
  "tag": "$NODE_NAME",
  "server": "$TUNNEL_DOMAIN",
  "server_port": 443,
  "uuid": "$UUID",
  "encryption": "$ENCRYPTION",
  "tls": {"enabled": true, "server_name": "$TUNNEL_DOMAIN"},
  "transport": {"type": "ws", "path": "$WS_PATH", "headers": {"Host": "$TUNNEL_DOMAIN"}}
}
EOF
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node vless-ws "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
echo ""
if [ "$TUNNEL_MODE" = fixed ]; then
  echo "NOTE Cloudflare 后台 Public Hostname 须指向 http://127.0.0.1:$INTERNAL_PORT，"
  echo "NOTE external_http 与 local_http 一致（普通 GET 均为 400）即隧道已通；配置含 UUID/加密密钥，别发公开群。"
else
  echo "NOTE 临时隧道免账号，但域名重启即变、稳定性不如固定隧道，适合临时使用；"
  echo "NOTE 长期用请改 fixed 模式绑自己的域名。配置含 UUID/加密密钥，别发公开群。"
fi
echo "DEPLOY_DONE"
