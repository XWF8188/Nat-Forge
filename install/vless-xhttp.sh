#!/bin/sh
# tunnel-forge: VLESS + XHTTP + Cloudflare Tunnel 一键安装（独立脚本版）
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-xhttp.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-xhttp.sh) \
#     | env NODE_NAME='NL-01' TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT=10000 sh
# 参数经环境变量传入；TUNNEL_TOKEN 不进命令，未提供时运行时隐藏输入。
# 固定版本 + SHA256 校验；独立目录 /opt/vless-xhttp 与独立服务名，不动已有服务；
# 内部端口被占或已有本实例配置时停下报错，绝不擅自换端口/停服务。
# 支持 Alpine/OpenRC 与 Debian/Ubuntu systemd，amd64 / arm64。
set -eu
DIR=/opt/vless-xhttp
XRAY_VERSION=v26.11.9
# 官方 release 资产 SHA256（GitHub API digest，2026-12-19 查证）
XRAY_SHA256_AMD64=b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82
XRAY_SHA256_ARM64=64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be
CLOUDFLARED_VERSION=2026.12.2
CLOUDFLARED_SHA256_AMD64=758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2
CLOUDFLARED_SHA256_ARM64=4dcab96c353485a9b7f3919c2762f2875560553469460c821a696b6f16e2d947

NODE_NAME="${NODE_NAME:-VLESS-XHTTP}"
TUNNEL_DOMAIN="${TUNNEL_DOMAIN:-}"
INTERNAL_PORT="${INTERNAL_PORT:-10000}"
XHTTP_PATH="${XHTTP_PATH:-}"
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

[ -n "$TUNNEL_DOMAIN" ] || die "缺少 TUNNEL_DOMAIN（Cloudflare Tunnel 绑定的主机名，如 node.example.com）" 2
case "$INTERNAL_PORT" in ''|*[!0-9]*) die "INTERNAL_PORT 必须是数字端口" 2;; esac
[ "$INTERNAL_PORT" -ge 1 ] && [ "$INTERNAL_PORT" -le 65535 ] || die "INTERNAL_PORT 超出 1-65535" 2
if [ -z "$XHTTP_PATH" ]; then
  # 自动生成随机路径 /xhttp-<16位hex>
  if command -v openssl >/dev/null; then RAND=$(openssl rand -hex 8);
  else RAND=$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n'); fi
  XHTTP_PATH="/xhttp-$RAND"
fi
case "$XHTTP_PATH" in /*) ;; *) XHTTP_PATH="/$XHTTP_PATH";; esac

# Tunnel token：环境变量没有就在终端隐藏输入，绝不进命令历史
if [ -z "$TUNNEL_TOKEN" ]; then
  if [ -r /dev/tty ]; then
    printf '请粘贴 Cloudflare Tunnel token（输入不显示，回车确认）: ' > /dev/tty
    stty -echo < /dev/tty 2>/dev/null || true
    IFS= read -r TUNNEL_TOKEN < /dev/tty || true
    stty echo < /dev/tty 2>/dev/null || true
    printf '\n' > /dev/tty
  fi
fi
[ -n "$TUNNEL_TOKEN" ] || die "缺少 TUNNEL_TOKEN（Cloudflare Zero Trust 后台建 Tunnel 时复制的那串）" 2

if [ -e "$DIR/config.json" ]; then die "ALREADY_EXISTS $DIR/config.json（已有实例，清理或改名备份后重跑）" 3; fi
if ss -tln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
  die "PORT_OCCUPIED $INTERNAL_PORT（换一个内部端口，并同步改 Cloudflare ingress）" 4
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

mkdir -p "$DIR" /tmp/vless-dl
cd /tmp/vless-dl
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

# 生成 VLESS Encryption 密钥对（ML-KEM-768 一对 = vlessenc 输出的第二对）
"$DIR/xray" vlessenc > "$DIR/vlessenc.txt"
chmod 600 "$DIR/vlessenc.txt"
DECRYPTION=$(grep '"decryption"' "$DIR/vlessenc.txt" | sed -n '2p' | sed 's/.*: *"//;s/".*//')
ENCRYPTION=$(grep '"encryption"' "$DIR/vlessenc.txt" | sed -n '2p' | sed 's/.*: *"//;s/".*//')
UUID="$CLIENT_UUID"
if [ -z "$UUID" ]; then UUID=$("$DIR/xray" uuid); fi
cat > "$DIR/config.json" <<EOF
{
  "log": {"loglevel": "warning"},
  "inbounds": [{
    "tag": "vless-xhttp-in",
    "listen": "127.0.0.1",
    "port": $INTERNAL_PORT,
    "protocol": "vless",
    "settings": {
      "clients": [{"id": "$UUID", "flow": "xtls-rprx-vision"}],
      "decryption": "$DECRYPTION"
    },
    "streamSettings": {
      "network": "xhttp",
      "security": "none",
      "xhttpSettings": {"path": "$XHTTP_PATH", "host": "$TUNNEL_DOMAIN", "mode": "packet-up"}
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
printf '%s' "$TUNNEL_TOKEN" > "$DIR/tunnel.token"
chmod 600 "$DIR/tunnel.token"
unset TUNNEL_TOKEN
echo "==CONFIG TEST=="
"$DIR/xray" run -test -c "$DIR/config.json"

# 服务：OpenRC（Alpine）与 systemd（Debian/Ubuntu）二选一，服务名独立
if command -v rc-service >/dev/null; then
  cat > /etc/init.d/vless-xhttp <<'EOS'
#!/sbin/openrc-run
name="vless-xhttp"
description="Xray VLESS XHTTP (CF Tunnel)"
command="/opt/vless-xhttp/xray"
command_args="run -c /opt/vless-xhttp/config.json"
command_background=true
pidfile="/run/vless-xhttp.pid"
output_log="/var/log/vless-xhttp.log"
error_log="/var/log/vless-xhttp.log"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() { need net; after firewall; }
EOS
  cat > /etc/init.d/cloudflared-vless <<'EOS'
#!/sbin/openrc-run
name="cloudflared-vless"
description="Cloudflare Tunnel for VLESS XHTTP"
command="/opt/vless-xhttp/cloudflared"
command_args="tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run --token-file /opt/vless-xhttp/tunnel.token"
command_background=true
pidfile="/run/cloudflared-vless.pid"
output_log="/var/log/cloudflared-vless.log"
error_log="/var/log/cloudflared-vless.log"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() { need net; after vless-xhttp; }
EOS
  chmod +x /etc/init.d/vless-xhttp /etc/init.d/cloudflared-vless
  rc-update add vless-xhttp default
  rc-update add cloudflared-vless default
  rc-service vless-xhttp start
  sleep 2
  rc-service cloudflared-vless start
elif command -v systemctl >/dev/null; then
  cat > /etc/systemd/system/vless-xhttp.service <<'EOS'
[Unit]
Description=Xray VLESS XHTTP (CF Tunnel)
After=network-online.target
Wants=network-online.target
[Service]
ExecStart=/opt/vless-xhttp/xray run -c /opt/vless-xhttp/config.json
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOS
  cat > /etc/systemd/system/cloudflared-vless.service <<'EOS'
[Unit]
Description=Cloudflare Tunnel for VLESS XHTTP
After=network-online.target vless-xhttp.service
Wants=network-online.target
[Service]
ExecStart=/opt/vless-xhttp/cloudflared tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run --token-file /opt/vless-xhttp/tunnel.token
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOS
  systemctl daemon-reload
  systemctl enable --now vless-xhttp cloudflared-vless
else
  die "UNSUPPORTED_INIT（需要 OpenRC 或 systemd）" 6
fi
sleep 8
echo "==LISTEN=="
ss -tlnp 2>/dev/null | grep ":$INTERNAL_PORT" || echo "NOT_LISTENING"
echo "==LOCAL CURL=="
curl -s -o /dev/null -w "local_http=%{http_code}\n" "http://127.0.0.1:$INTERNAL_PORT$XHTTP_PATH" || true
echo "==EXTERNAL CURL=="
# 普通 GET 访问 XHTTP 路径返回 404 属正常；与本机一致说明隧道 ingress 已通
curl -s -o /dev/null -w "external_http=%{http_code} time=%{time_total}\n" --max-time 20 \
  "https://$TUNNEL_DOMAIN$XHTTP_PATH" || echo "external_curl_failed"
rm -rf /tmp/vless-dl

# ---- 客户端配置（全平台）----
PATH_ENC=$(printf '%s' "$XHTTP_PATH" | sed 's|/|%2F|g')
print_client_config() {
echo ""
echo "================ 客户端配置 ================"
echo "节点名: $NODE_NAME"
echo "UUID: $UUID"
echo "XHTTP 路径: $XHTTP_PATH"
echo ""
echo "-- Surge --"
echo "$NODE_NAME = vless, $TUNNEL_DOMAIN, 443, username=$UUID, flow=xtls-rprx-vision, encryption=$ENCRYPTION, xhttp=true, xhttp-path=$XHTTP_PATH, sni=$TUNNEL_DOMAIN, xhttp-host=$TUNNEL_DOMAIN, tls=true, client-fingerprint=chromium-155"
echo ""
echo "-- 分享链接 vless://（Shadowrocket / v2rayNG / Streisand 等；实验性，encryption 参数支持程度因客户端而异）--"
echo "vless://$UUID@$TUNNEL_DOMAIN:443?encryption=$ENCRYPTION&flow=xtls-rprx-vision&security=tls&sni=$TUNNEL_DOMAIN&type=xhttp&host=$TUNNEL_DOMAIN&path=$PATH_ENC&mode=packet-up#$NODE_NAME"
echo ""
echo "-- Clash / Mihomo YAML 片段（实验性：需支持 xhttp 与 VLESS encryption 的内核版本）--"
cat <<EOF
- name: $NODE_NAME
  type: vless
  server: $TUNNEL_DOMAIN
  port: 443
  uuid: $UUID
  flow: xtls-rprx-vision
  encryption: $ENCRYPTION
  tls: true
  servername: $TUNNEL_DOMAIN
  network: xhttp
  xhttp-opts:
    path: $XHTTP_PATH
    host: $TUNNEL_DOMAIN
    mode: packet-up
EOF
echo ""
echo "-- sing-box JSON outbound 片段（实验性：xhttp transport 与 encryption 支持程度因版本而异）--"
cat <<EOF
{
  "type": "vless",
  "tag": "$NODE_NAME",
  "server": "$TUNNEL_DOMAIN",
  "server_port": 443,
  "uuid": "$UUID",
  "flow": "xtls-rprx-vision",
  "encryption": "$ENCRYPTION",
  "tls": {"enabled": true, "server_name": "$TUNNEL_DOMAIN"},
  "transport": {"type": "xhttp", "host": "$TUNNEL_DOMAIN", "path": "$XHTTP_PATH", "mode": "packet-up"}
}
EOF
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node vless "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
echo ""
echo "NOTE Cloudflare 后台 Public Hostname 须指向 http://127.0.0.1:$INTERNAL_PORT，"
echo "NOTE external_http=404 与 local_http=404 一致即隧道已通；配置含 UUID/加密密钥，别发公开群。"
echo "DEPLOY_DONE"
