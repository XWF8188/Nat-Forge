#!/bin/sh
# tunnel-forge: 查看已保存的节点信息（安装成功时自动存档）
# 短码是机器级统一的（形如 tf-a1b2c3）：一台机器全部协议共用同一个短码，
# 存在 /etc/tunnel-forge/code；节点信息按协议存在 /etc/tunnel-forge/nodes/<协议>.txt。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh) | sh
# 不带参数：菜单选择（全部 / 单个协议，q 退出）。
# 带统一短码：| env CODE=tf-a1b2c3 sh   # 打印本机全部协议节点信息（参数形式也可）
# 只看单个协议：| env CODE=masque sh     # masque / vless / vless-ws / trusttunnel / hysteria2 / tuic / anytls；CODE=all 同全部
# 节点信息含密码/密钥，只存在本机 /etc/tunnel-forge/（0600），别外发。
# 老节点（旧版脚本装的）无存档时会自动从现有配置读回参数补档并生成统一短码；
# 公网 IP 自动探测填入（NAT 机器出站 IP 即公网入口 IP），探测失败才用
# <server-ip> 占位；端口为内部端口，商家映射端口不同时需手动替换。
# 已补档的旧存档若仍含 <server-ip>，运行时也会自动探测并更新填入。
set -u

BASE_DIR="${TF_BASE_DIR:-/etc/tunnel-forge}"
NODES_DIR="${TF_NODES_DIR:-$BASE_DIR/nodes}"
CODE_FILE="$BASE_DIR/code"

if [ "$(id -u)" -ne 0 ] && [ -z "${TF_BASE_DIR:-}" ] && [ -z "${TF_NODES_DIR:-}" ]; then
  echo "ERROR 需要 root 运行（节点信息文件 0600，仅 root 可读；sudo sh 或先 sudo -i）" >&2; exit 2
fi

label() {
  case "$1" in
    masque) echo "MASQUE（volto）" ;;
    vless) echo "VLESS + XHTTP + Cloudflare Tunnel" ;;
    vless-ws) echo "VLESS + WS + Cloudflare Tunnel" ;;
    trusttunnel) echo "TrustTunnel" ;;
    hysteria2) echo "Hysteria2" ;;
    tuic) echo "TUIC v5" ;;
    anytls) echo "AnyTLS" ;;
    *) echo "$1" ;;
  esac
}
print_proto() {
  echo "================ 节点信息：$(label "$1") ================"
  sed '1{/^# tunnel-forge protocol=/d;}' "$NODES_DIR/$1.txt"
  echo "=================================================================="
}
print_all() {
  for p in $PROTOS; do print_proto "$p"; echo; done
}
read_tty() {
  if [ -r /dev/tty ]; then IFS= read -r REPLY < /dev/tty; else return 1; fi
}

MACHINE_CODE=""
if [ -f "$CODE_FILE" ]; then
  MACHINE_CODE=$(head -n 1 "$CODE_FILE" 2>/dev/null | tr -d ' \t\r')
  case "$MACHINE_CODE" in
    tf-[a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9]) ;;
    *) MACHINE_CODE="" ;;
  esac
fi

# ---------- 老节点自动补档 ----------
# 旧版脚本装的节点没有存档/短码：检测本机已装协议，从其现有配置读回
# 参数重建节点信息存档并生成统一短码。读不到的字段标注「未记录」，
# 公网 IP 自动探测填入（NAT 出站 IP 即公网入口 IP），探测失败才用
# <server-ip> 占位；端口为内部端口，商家映射端口不同时需手动替换。
VOLTO_DIR="${TF_VOLTO_DIR:-/etc/volto}"
VLESS_DIR="${TF_VLESS_DIR:-/opt/vless-xhttp}"
VW_DIR="${TF_VLESS_WS_DIR:-/opt/vless-ws}"
VW_CF_LOG="${TF_VLESS_WS_CF_LOG:-/var/log/cloudflared-vless-ws.log}"
TT_DIR="${TF_TT_DIR:-/opt/trusttunnel-xhttp}"
HY2_DIR="${TF_HY2_DIR:-/opt/hysteria2-forge}"
TUIC_DIR="${TF_TUIC_DIR:-/opt/tuic-forge}"
AT_DIR="${TF_AT_DIR:-/opt/anytls-forge}"
UNREC="<未记录>"

# ---------- 公网 IP 自动探测 ----------
# 只在补档或旧存档含 <server-ip> 占位时才探测（结果缓存，只探一次）；
# 多个 IP 回显服务兜底、短超时；NAT 机器出站 IP 即公网入口 IP。
# 探测失败保留 <server-ip> 占位并在存档 NOTE 里注明。
PUBLIC_IP=""
PUBLIC_IP_TRIED=0
SERVER_HOST="<server-ip>"
valid_ipv4() {
  echo "$1" | awk -F. 'NF==4 { for (i=1;i<=4;i++) { if ($i !~ /^[0-9]+$/ || $i+0>255) exit 1 } exit 0 } { exit 1 }'
}
fetch_ip_url() { # fetch_ip_url <url>：curl 优先，失败/无 curl 再 wget
  OUT=""
  if command -v curl >/dev/null 2>&1; then
    OUT=$(curl -4 -fsS --connect-timeout 2 --max-time 3 "$1" 2>/dev/null || true)
  fi
  if [ -z "$OUT" ] && command -v wget >/dev/null 2>&1; then
    OUT=$(wget -q -O - -T 3 "$1" 2>/dev/null || true)
  fi
  printf '%s' "$OUT"
}
detect_public_ip() {
  [ "$PUBLIC_IP_TRIED" -eq 1 ] && { [ -n "$PUBLIC_IP" ]; return; }
  PUBLIC_IP_TRIED=1
  for URL in \
    "https://api.ipify.org" \
    "https://icanhazip.com" \
    "https://ifconfig.me/ip" \
    "https://ipinfo.io/ip"; do
    IP=$(fetch_ip_url "$URL" | tr -d ' \t\r' | head -n 1)
    if valid_ipv4 "$IP"; then
      PUBLIC_IP="$IP"
      SERVER_HOST="$IP"
      return 0
    fi
  done
  return 1
}
# 已有存档若含 <server-ip> 占位，探测到公网 IP 后原地更新填入
update_placeholder_archives() {
  NEED=0
  for p in masque vless vless-ws trusttunnel hysteria2 tuic anytls; do
    if [ -f "$NODES_DIR/$p.txt" ] && grep -q '<server-ip>' "$NODES_DIR/$p.txt" 2>/dev/null; then
      NEED=1
    fi
  done
  [ "$NEED" -eq 1 ] || return 0
  if ! detect_public_ip; then
    echo "未能自动探测公网 IP，已有存档保留 <server-ip> 占位，请按商家面板手动替换。"
    return 0
  fi
  for p in masque vless vless-ws trusttunnel hysteria2 tuic anytls; do
    F="$NODES_DIR/$p.txt"
    [ -f "$F" ] && grep -q '<server-ip>' "$F" 2>/dev/null || continue
    TMPF="$NODES_DIR/.$p.ip.tmp"
    if ( umask 077; sed \
        -e 's|NOTE 本条为老节点自动补档：公网 IP 与商家映射端口配置里没有，|NOTE 本条为老节点自动补档：公网 IP 已自动探测填入（NAT 出站 IP），|' \
        -e 's|NOTE <server-ip> 与端口请按商家面板实际映射手动替换；|NOTE 端口为内部端口，商家映射端口不同时请按面板实际映射替换；|' \
        -e "s|<server-ip>|$PUBLIC_IP|g" "$F" > "$TMPF" ) 2>/dev/null \
       && chmod 600 "$TMPF" && mv "$TMPF" "$F"; then
      echo "已为 $(label "$p") 存档自动填入公网 IP $PUBLIC_IP。"
    else
      rm -f "$TMPF" 2>/dev/null || true
    fi
  done
}

toml_str() { # toml_str <文件> <键>：取第一个 key = "value"
  sed -n "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$1" 2>/dev/null | head -n 1
}
json_str() { # json_str <文件> <键>：取第一个 "key": "value"
  sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$1" 2>/dev/null | head -n 1
}
cert_fp() { # cert_fp <cert.pem>：SHA256 指纹（冒号分隔大写），失败为空
  if command -v openssl >/dev/null 2>&1 && [ -f "$1" ]; then
    openssl x509 -in "$1" -noout -fingerprint -sha256 2>/dev/null | sed 's/^[^=]*=//'
  fi
}
cert_san() { # cert_san <cert.pem>：证书 SAN 第一个 DNS 名，失败为空
  if command -v openssl >/dev/null 2>&1 && [ -f "$1" ]; then
    openssl x509 -in "$1" -noout -ext subjectAltName 2>/dev/null \
      | tr ',' '\n' | sed -n 's/.*DNS:\([^[:space:]]*\).*/\1/p' | head -n 1
  fi
}
ensure_code() { # 无统一短码则生成（与安装脚本同一格式）
  [ -n "$MACHINE_CODE" ] && return 0
  mkdir -p "$NODES_DIR" 2>/dev/null || return 1
  chmod 700 "$BASE_DIR" "$NODES_DIR" 2>/dev/null || true
  SUFFIX=$(tr -dc 'a-z0-9' < /dev/urandom 2>/dev/null | head -c 6)
  [ "${#SUFFIX}" -eq 6 ] || SUFFIX=$(printf '%06x' "$(od -An -tu4 -N4 /dev/urandom 2>/dev/null | tr -d ' ')" | cut -c1-6)
  [ -n "$SUFFIX" ] || return 1
  MACHINE_CODE="tf-$SUFFIX"
  TMPF="$BASE_DIR/.code.tmp"
  if ( umask 077; printf '%s\n' "$MACHINE_CODE" > "$TMPF" ) 2>/dev/null \
     && chmod 600 "$TMPF" && mv "$TMPF" "$CODE_FILE"; then
    return 0
  fi
  rm -f "$TMPF" 2>/dev/null || true
  MACHINE_CODE=""
  return 1
}
save_backfill() { # save_backfill <协议> <临时文件>
  ensure_code || return 1
  mkdir -p "$NODES_DIR" 2>/dev/null || return 1
  chmod 700 "$BASE_DIR" "$NODES_DIR" 2>/dev/null || true
  TMPF="$NODES_DIR/.$1.tmp"
  if ( umask 077; { echo "# tunnel-forge protocol=$1 code=$MACHINE_CODE"; cat "$2"; } > "$TMPF" ) 2>/dev/null \
     && chmod 600 "$TMPF" && mv "$TMPF" "$NODES_DIR/$1.txt"; then
    echo "已为老节点 $(label "$1") 自动补档（从现有配置读回，统一短码: $MACHINE_CODE）。"
    return 0
  fi
  rm -f "$TMPF" 2>/dev/null || true
  return 1
}
backfill_note() {
  if [ -n "$PUBLIC_IP" ]; then
    echo "NOTE 本条为老节点自动补档：公网 IP 已自动探测填入（NAT 出站 IP），"
    echo "NOTE 端口为内部端口，商家映射端口不同时请按面板实际映射替换；标 $UNREC 的字段未能从配置读回。"
  else
    echo "NOTE 本条为老节点自动补档：未能自动探测公网 IP，"
    echo "NOTE <server-ip> 与端口请按商家面板实际映射手动替换；标 $UNREC 的字段未能从配置读回。"
  fi
}

backfill_masque() {
  CFG="$VOLTO_DIR/config.toml"
  [ -f "$CFG" ] || return 1
  detect_public_ip || true
  LISTEN=$(toml_str "$CFG" listen)
  PORT=$(echo "$LISTEN" | sed 's/.*://')
  case "$PORT" in ''|*[!0-9]*) PORT="$UNREC" ;; esac
  USERNAME=$(sed -n 's/.*username[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
  PASSWORD=$(sed -n 's/.*password[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
  CERT=$(toml_str "$CFG" cert); [ -n "$CERT" ] || CERT="$VOLTO_DIR/cert.pem"
  FP=$(cert_fp "$CERT"); [ -n "$FP" ] || FP="$UNREC"
  SNI=$(cert_san "$CERT"); [ -n "$SNI" ] || SNI="$UNREC"
  [ -n "$USERNAME" ] || USERNAME="$UNREC"
  [ -n "$PASSWORD" ] || PASSWORD="$UNREC"
  SB_PIN=""
  if command -v openssl >/dev/null 2>&1 && [ -f "$CERT" ]; then
    SB_PIN=$(openssl x509 -in "$CERT" -outform der 2>/dev/null \
      | openssl dgst -sha256 -binary 2>/dev/null | openssl base64 -A 2>/dev/null)
  fi
  [ -n "$SB_PIN" ] || SB_PIN="$UNREC"
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（Surge / sing-box，老节点补档）================"
    echo "-- Surge --"
    echo "MASQUE-01 = masque, $SERVER_HOST, $PORT, sni=$SNI, server-cert-fingerprint-sha256=$FP, username=$USERNAME, password=$PASSWORD"
    echo ""
    echo "-- sing-box outbound JSON --"
    cat <<EOF
{
  "type": "http",
  "tag": "MASQUE-01",
  "server": "$SERVER_HOST",
  "server_port": $PORT,
  "username": "$USERNAME",
  "password": "$PASSWORD",
  "tls": {
    "enabled": true,
    "server_name": "$SNI",
    "certificate_sha256": ["$SB_PIN"]
  }
}
EOF
    backfill_note
  } > "$TMP"
  save_backfill masque "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

backfill_vless() {
  CFG="$VLESS_DIR/config.json"
  [ -f "$CFG" ] || return 1
  UUID=$(json_str "$CFG" id)
  XPATH=$(json_str "$CFG" path)
  DOMAIN=$(json_str "$CFG" host)
  FLOW=$(json_str "$CFG" flow); [ -n "$FLOW" ] || FLOW="xtls-rprx-vision"
  IPORT=$(sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$CFG" | head -n 1)
  ENCRYPTION=""
  if [ -f "$VLESS_DIR/vlessenc.txt" ]; then
    ENCRYPTION=$(grep '"encryption"' "$VLESS_DIR/vlessenc.txt" 2>/dev/null | sed -n '2p' | sed 's/.*: *"//;s/".*//')
  fi
  [ -n "$UUID" ] || UUID="$UNREC"
  [ -n "$XPATH" ] || XPATH="$UNREC"
  [ -n "$DOMAIN" ] || DOMAIN="$UNREC"
  [ -n "$ENCRYPTION" ] || ENCRYPTION="$UNREC"
  [ -n "$IPORT" ] || IPORT="$UNREC"
  PATH_ENC=$(printf '%s' "$XPATH" | sed 's|/|%2F|g')
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（老节点补档）================"
    echo "节点名: VLESS-XHTTP（原节点名未记录，可自改）"
    echo "UUID: $UUID"
    echo "XHTTP 路径: $XPATH"
    echo "隧道域名: $DOMAIN"
    echo "内部端口: $IPORT（Cloudflare Public Hostname 应指向 http://127.0.0.1:$IPORT）"
    echo ""
    echo "-- Surge --"
    echo "VLESS-XHTTP = vless, $DOMAIN, 443, username=$UUID, flow=$FLOW, encryption=$ENCRYPTION, xhttp=true, xhttp-path=$XPATH, sni=$DOMAIN, xhttp-host=$DOMAIN, tls=true, client-fingerprint=chromium-155"
    echo ""
    echo "-- 分享链接 vless://（实验性）--"
    echo "vless://$UUID@$DOMAIN:443?encryption=$ENCRYPTION&flow=$FLOW&security=tls&sni=$DOMAIN&type=xhttp&host=$DOMAIN&path=$PATH_ENC&mode=packet-up#VLESS-XHTTP"
    echo "NOTE 本条为老节点自动补档：域名取自配置 xhttpSettings.host，"
    echo "NOTE 若与 Cloudflare 后台隧道域名不一致，以后台为准手动替换；标 $UNREC 的字段未能读回。"
  } > "$TMP"
  save_backfill vless "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

backfill_vless_ws() {
  CFG="$VW_DIR/config.json"
  [ -f "$CFG" ] || return 1
  UUID=$(json_str "$CFG" id)
  WPATH=$(json_str "$CFG" path)
  HOST=$(json_str "$CFG" host)
  IPORT=$(sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$CFG" | head -n 1)
  ENCRYPTION=""
  if [ -f "$VW_DIR/vlessenc.txt" ]; then
    ENCRYPTION=$(grep '"encryption"' "$VW_DIR/vlessenc.txt" 2>/dev/null | sed -n '2p' | sed 's/.*: *"//;s/".*//')
  fi
  MODE=""; DOMAIN=""; NNAME="VLESS-WS"
  if [ -f "$VW_DIR/node.env" ]; then
    MODE=$(sed -n 's/^TUNNEL_MODE=//p' "$VW_DIR/node.env" | head -n 1 | tr -d ' \t\r')
    DOMAIN=$(sed -n 's/^TUNNEL_DOMAIN=//p' "$VW_DIR/node.env" | head -n 1 | tr -d ' \t\r')
    ENV_NAME=$(sed -n 's/^NODE_NAME=//p' "$VW_DIR/node.env" | head -n 1)
    [ -n "$ENV_NAME" ] && NNAME="$ENV_NAME"
    ENV_PORT=$(sed -n 's/^INTERNAL_PORT=//p' "$VW_DIR/node.env" | head -n 1 | tr -d ' \t\r')
    [ -n "$IPORT" ] || IPORT="$ENV_PORT"
  fi
  # 域名判定：quick 以 cloudflared 日志里最新 trycloudflare 域名为准；
  # fixed 取 node.env / 配置 host，token 本身无法反推域名。
  DOMAIN_NOTE=""
  if [ "$MODE" = quick ]; then
    LOG_DOMAIN=""
    if [ -f "$VW_CF_LOG" ]; then
      LOG_DOMAIN=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' "$VW_CF_LOG" 2>/dev/null | tail -n 1 | sed 's|https://||')
    fi
    if [ -n "$LOG_DOMAIN" ]; then
      DOMAIN="$LOG_DOMAIN"
      DOMAIN_NOTE="临时隧道域名取自 cloudflared 日志最新一条；服务重启后域名会变，变了再运行本命令刷新。"
    elif [ -n "$DOMAIN" ]; then
      DOMAIN_NOTE="日志里没抓到临时域名，下面域名为安装时记录，可能已过期；查 $VW_CF_LOG 里最新 trycloudflare.com 域名手动替换。"
    else
      DOMAIN="$UNREC"
      DOMAIN_NOTE="临时隧道域名未能从日志读回（查 $VW_CF_LOG 里最新 trycloudflare.com 域名手动替换）；域名重启后会变。"
    fi
  else
    [ -n "$DOMAIN" ] || DOMAIN="$HOST"
    if [ -n "$DOMAIN" ]; then
      DOMAIN_NOTE="固定隧道域名取自安装记录/配置 host；若与 Cloudflare 后台不一致，以后台为准手动替换。"
    else
      DOMAIN="$UNREC"
      DOMAIN_NOTE="固定隧道域名未能读回（token 无法反推域名），请按 Cloudflare 后台 Public Hostname 手动替换。"
    fi
  fi
  [ -n "$UUID" ] || UUID="$UNREC"
  [ -n "$WPATH" ] || WPATH="$UNREC"
  [ -n "$ENCRYPTION" ] || ENCRYPTION="$UNREC"
  [ -n "$IPORT" ] || IPORT="$UNREC"
  PATH_ENC=$(printf '%s' "$WPATH" | sed 's|/|%2F|g')
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（VLESS + WS，老节点补档）================"
    echo "节点名: $NNAME"
    echo "UUID: $UUID"
    echo "WS 路径: $WPATH"
    echo "隧道模式: ${MODE:-$UNREC}"
    echo "隧道域名: $DOMAIN"
    echo "内部端口: $IPORT（fixed 模式 Cloudflare Public Hostname 应指向 http://127.0.0.1:$IPORT）"
    echo ""
    echo "-- Surge --"
    echo "$NNAME = vless, $DOMAIN, 443, username=$UUID, encryption=$ENCRYPTION, ws=true, ws-path=$WPATH, sni=$DOMAIN, tls=true"
    echo ""
    echo "-- 分享链接 vless:// --"
    echo "vless://$UUID@$DOMAIN:443?encryption=$ENCRYPTION&security=tls&sni=$DOMAIN&type=ws&host=$DOMAIN&path=$PATH_ENC#$NNAME"
    echo "NOTE 本条为老节点自动补档：$DOMAIN_NOTE"
    echo "NOTE 标 $UNREC 的字段未能从配置读回。"
  } > "$TMP"
  save_backfill vless-ws "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

backfill_trusttunnel() {
  [ -f "$TT_DIR/vpn.toml" ] || return 1
  detect_public_ip || true
  LISTEN=$(toml_str "$TT_DIR/vpn.toml" listen_address)
  PORT=$(echo "$LISTEN" | sed 's/.*://')
  case "$PORT" in ''|*[!0-9]*) PORT="$UNREC" ;; esac
  USERNAME=$(toml_str "$TT_DIR/credentials.toml" username)
  PASSWORD=$(toml_str "$TT_DIR/credentials.toml" password)
  SNI=$(toml_str "$TT_DIR/hosts.toml" hostname)
  CERT=$(toml_str "$TT_DIR/hosts.toml" cert_chain_path)
  case "$CERT" in
    /*) ;;
    '') CERT="$TT_DIR/certs/cert.pem" ;;
    *) CERT="$TT_DIR/$CERT" ;;
  esac
  FP=$(cert_fp "$CERT"); [ -n "$FP" ] || FP="$UNREC"
  [ -n "$USERNAME" ] || USERNAME="$UNREC"
  [ -n "$PASSWORD" ] || PASSWORD="$UNREC"
  [ -n "$SNI" ] || SNI="$UNREC"
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（TrustTunnel，老节点补档）================"
    echo "-- Surge --"
    echo "TT-01 = trust-tunnel, $SERVER_HOST, $PORT, username=$USERNAME, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP"
    echo "-- Surge 可选（HTTP/3，UDP 网络好时用）--"
    echo "TT-01-h3 = trust-tunnel, $SERVER_HOST, $PORT, username=$USERNAME, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP, h3=true"
    echo "NOTE tt:// 深链手动导出：cd $TT_DIR && ./trusttunnel_endpoint vpn.toml hosts.toml -c $USERNAME -a $SERVER_HOST:<公网端口>"
    backfill_note
  } > "$TMP"
  save_backfill trusttunnel "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

backfill_hysteria2() {
  CFG="$HY2_DIR/config.yaml"
  [ -f "$CFG" ] || return 1
  detect_public_ip || true
  LISTEN=$(sed -n 's/^listen:[[:space:]]*//p' "$CFG" | head -n 1 | tr -d '"'"'"' ')
  PORTSPEC=$(echo "$LISTEN" | sed 's/.*://')
  PASSWORD=$(awk '/^auth:/{f=1} f && /^[[:space:]]*password:/{sub(/^[[:space:]]*password:[[:space:]]*/,""); print; exit}' "$CFG")
  OBFS_PW=$(awk '/^obfs:/{f=1} f && /^[[:space:]]*password:/{sub(/^[[:space:]]*password:[[:space:]]*/,""); print; exit}' "$CFG")
  CERT=$(sed -n 's/^[[:space:]]*cert:[[:space:]]*//p' "$CFG" | head -n 1 | tr -d '"'"'"'')
  case "$CERT" in
    /*) ;;
    '') CERT="$HY2_DIR/certs/cert.pem" ;;
    *) CERT="$HY2_DIR/$CERT" ;;
  esac
  FP=$(cert_fp "$CERT"); [ -n "$FP" ] || FP="$UNREC"
  FP_HEX=$(echo "$FP" | tr -d ':' | tr 'A-F' 'a-f')
  SNI=$(cert_san "$CERT"); [ -n "$SNI" ] || SNI="$UNREC"
  [ -n "$PASSWORD" ] || PASSWORD="$UNREC"
  OBFS_SURGE=""; OBFS_LINK=""
  if [ -n "$OBFS_PW" ]; then
    OBFS_SURGE=", salamander-password=$OBFS_PW"
    OBFS_LINK="&obfs=salamander&obfs-password=$OBFS_PW"
  fi
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（Hysteria2，老节点补档）================"
    echo "-- Surge --"
    case "$PORTSPEC" in
      *-*)
        PSTART=$(echo "$PORTSPEC" | cut -d- -f1)
        echo "HY2-01 = hysteria2, $SERVER_HOST, $PSTART, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP, port-hopping=\"$PORTSPEC\", port-hopping-interval=30$OBFS_SURGE"
        echo "NOTE 配置为端口跳跃段 $PORTSPEC（内部段）；公网段未记录，需整段 UDP 映射且与内部段对应。"
        echo ""
        echo "-- hysteria2:// 分享链接 --"
        echo "hysteria2://$PASSWORD@$SERVER_HOST:$PSTART/?insecure=1&pinSHA256=$FP_HEX&sni=$SNI&mport=$PORTSPEC&mportHopInt=30$OBFS_LINK#HY2-01"
        ;;
      ''|*[!0-9]*)
        echo "HY2-01 = hysteria2, $SERVER_HOST, $UNREC, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP$OBFS_SURGE"
        ;;
      *)
        echo "HY2-01 = hysteria2, $SERVER_HOST, $PORTSPEC, password=$PASSWORD, sni=$SNI, server-cert-fingerprint-sha256=$FP$OBFS_SURGE"
        echo ""
        echo "-- hysteria2:// 分享链接 --"
        echo "hysteria2://$PASSWORD@$SERVER_HOST:$PORTSPEC/?insecure=1&pinSHA256=$FP_HEX&sni=$SNI$OBFS_LINK#HY2-01"
        ;;
    esac
    backfill_note
  } > "$TMP"
  save_backfill hysteria2 "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

backfill_tuic() {
  CFG="$TUIC_DIR/config.toml"
  [ -f "$CFG" ] || return 1
  detect_public_ip || true
  LISTEN=$(toml_str "$CFG" server)
  PORT=$(echo "$LISTEN" | sed 's/.*://')
  case "$PORT" in ''|*[!0-9]*) PORT="$UNREC" ;; esac
  # [users] 段第一行：<uuid> = "<password>"
  USERLINE=$(awk '/^\[users\]/{f=1;next} f && /=/{print;exit}' "$CFG")
  UUID=$(echo "$USERLINE" | sed 's/[[:space:]]*=.*//' | tr -d ' \t\r')
  PASSWORD=$(echo "$USERLINE" | sed 's/.*=[[:space:]]*"\([^"]*\)".*/\1/')
  SNI=$(toml_str "$CFG" hostname)
  CERT=$(toml_str "$CFG" certificate)
  case "$CERT" in
    /*) ;;
    '') CERT="$TUIC_DIR/certs/cert.pem" ;;
    *) CERT="$TUIC_DIR/$CERT" ;;
  esac
  FP=$(cert_fp "$CERT"); [ -n "$FP" ] || FP="$UNREC"
  FP_HEX=$(echo "$FP" | tr -d ':' | tr 'A-F' 'a-f')
  [ -n "$UUID" ] || UUID="$UNREC"
  [ -n "$PASSWORD" ] || PASSWORD="$UNREC"
  [ -n "$SNI" ] || SNI="tuic.internal"
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（TUIC v5，老节点补档）================"
    echo "-- Surge（tuic-v5）--"
    echo "TUIC-01 = tuic-v5, $SERVER_HOST, $PORT, uuid=$UUID, password=$PASSWORD, alpn=h3, sni=$SNI, server-cert-fingerprint-sha256=$FP_HEX"
    echo ""
    echo "-- tuic:// 分享链接 --"
    echo "tuic://$UUID:$PASSWORD@$SERVER_HOST:$PORT?sni=$SNI&alpn=h3&congestion_control=bbr&udp_relay_mode=native&allow_insecure=1#TUIC-01"
    backfill_note
  } > "$TMP"
  save_backfill tuic "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

backfill_anytls() {
  CFG="$AT_DIR/config.env"
  [ -f "$CFG" ] || return 1
  detect_public_ip || true
  PORT=$(sed -n 's/^PORT=//p' "$CFG" | head -n 1 | tr -d ' \t\r')
  case "$PORT" in ''|*[!0-9]*) PORT="$UNREC" ;; esac
  PASSWORD=$(sed -n 's/^PASSWORD=//p' "$CFG" | head -n 1 | tr -d ' \t\r')
  SNI=$(sed -n 's/^SNI=//p' "$CFG" | head -n 1 | tr -d ' \t\r')
  [ -n "$PASSWORD" ] || PASSWORD="$UNREC"
  [ -n "$SNI" ] || SNI="anytls.internal"
  TMP=$(mktemp /tmp/tf-backfill.XXXXXX) || return 1
  {
    echo ""
    echo "================ 客户端配置（AnyTLS，老节点补档）================"
    echo "-- Surge --"
    echo "ANYTLS-01 = anytls, $SERVER_HOST, $PORT, password=$PASSWORD, sni=$SNI, skip-cert-verify=true"
    echo "NOTE anytls-server 自带自签证书且每次重启指纹变化，无法指纹 pin，只能 skip-cert-verify=true（不验证服务端身份，有中间人风险）。"
    echo ""
    echo "-- anytls:// 分享链接 --"
    echo "anytls://$PASSWORD@$SERVER_HOST:$PORT/?sni=$SNI&insecure=1#ANYTLS-01"
    backfill_note
  } > "$TMP"
  save_backfill anytls "$TMP"; RC=$?
  rm -f "$TMP"
  return $RC
}

# 已有存档含占位的先自动更新填入公网 IP（探测结果缓存，补档复用）
update_placeholder_archives
# 已装但无存档的协议逐个补档（有存档的不动）
[ -f "$NODES_DIR/masque.txt" ] || backfill_masque || true
[ -f "$NODES_DIR/vless.txt" ] || backfill_vless || true
# vless-ws：无存档补档；quick 模式存档域名与日志最新域名不一致时刷新补档
if [ ! -f "$NODES_DIR/vless-ws.txt" ]; then
  backfill_vless_ws || true
elif [ -f "$VW_DIR/node.env" ] && grep -q '^TUNNEL_MODE=quick' "$VW_DIR/node.env" 2>/dev/null && [ -f "$VW_CF_LOG" ]; then
  VW_LOG_DOMAIN=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' "$VW_CF_LOG" 2>/dev/null | tail -n 1 | sed 's|https://||')
  if [ -n "$VW_LOG_DOMAIN" ] && ! grep -q "$VW_LOG_DOMAIN" "$NODES_DIR/vless-ws.txt" 2>/dev/null; then
    echo "检测到临时隧道域名已变为 $VW_LOG_DOMAIN，刷新 VLESS + WS 节点存档。"
    backfill_vless_ws || true
  fi
fi
[ -f "$NODES_DIR/trusttunnel.txt" ] || backfill_trusttunnel || true
[ -f "$NODES_DIR/hysteria2.txt" ] || backfill_hysteria2 || true
[ -f "$NODES_DIR/tuic.txt" ] || backfill_tuic || true
[ -f "$NODES_DIR/anytls.txt" ] || backfill_anytls || true
# ---------- 补档结束 ----------


PROTOS=""
for p in masque vless vless-ws trusttunnel hysteria2 tuic anytls; do
  [ -f "$NODES_DIR/$p.txt" ] && PROTOS="$PROTOS $p"
done
PROTOS=$(echo $PROTOS)

if [ -z "$PROTOS" ]; then
  echo "本机没有已保存的 tunnel-forge 节点信息（$NODES_DIR 为空）。"
  echo "说明：本机未检测到 tunnel-forge 已装协议（老节点会自动补档，检测不到说明没装或已卸载）。"
  exit 0
fi

CODE="${1:-${CODE:-}}"
if [ -n "$CODE" ]; then
  CODE=$(echo "$CODE" | tr 'A-Z' 'a-z')
  case "$CODE" in
    all)
      print_all; exit 0 ;;
    masque|vless|vless-ws|trusttunnel|hysteria2|tuic|anytls)
      if [ -f "$NODES_DIR/$CODE.txt" ]; then
        print_proto "$CODE"; exit 0
      fi
      echo "ERROR 本机没有 $(label "$CODE") 的节点信息存档（已保存：$PROTOS）" >&2; exit 3 ;;
    tf-*) ;;
    *) CODE="tf-$CODE" ;;
  esac
  case "$CODE" in
    tf-[a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9]) ;;
    *) echo "ERROR 短码格式不对（应为 tf- 加 6 位小写字母数字，如 tf-a1b2c3），收到: $CODE" >&2; exit 2 ;;
  esac
  if [ -z "$MACHINE_CODE" ]; then
    echo "ERROR 本机还没有统一短码（$CODE_FILE 不存在），用无参菜单或 CODE=all 查看。" >&2; exit 3
  fi
  if [ "$CODE" != "$MACHINE_CODE" ]; then
    echo "ERROR 短码不对（不是这台机器的统一短码）。忘了短码可无参运行看菜单。" >&2; exit 3
  fi
  echo "本机统一短码: $MACHINE_CODE，共 $(echo $PROTOS | wc -w | tr -d ' ') 个协议节点信息："
  echo
  print_all
  exit 0
fi

if [ ! -r /dev/tty ]; then
  echo "ERROR 当前没有可交互的终端。请在 SSH 终端里运行，或指定统一短码：env CODE=tf-xxxxxx（CODE=all 打印全部，CODE=<协议> 只看单个）" >&2
  exit 2
fi
while :; do
  echo "本机 tunnel-forge 节点信息${MACHINE_CODE:+（统一短码: $MACHINE_CODE）}，选择要查看的："
  echo "  all) 全部协议一起打印"
  i=0
  for p in $PROTOS; do
    i=$((i + 1))
    echo "  $i) 只看 $(label "$p")"
  done
  echo "  q) 退出"
  printf '输入编号、协议名、统一短码、all 或 q: '
  read_tty || { echo; echo "已退出。"; exit 0; }
  CHOICE=$(echo "$REPLY" | tr 'A-Z' 'a-z' | tr -s ' ')
  CHOICE=$(echo $CHOICE)
  case "$CHOICE" in
    q) echo "已退出。"; exit 0 ;;
    all) print_all; exit 0 ;;
    masque|vless|vless-ws|trusttunnel|hysteria2|tuic|anytls)
      if [ -f "$NODES_DIR/$CHOICE.txt" ]; then
        print_proto "$CHOICE"; exit 0
      fi
      echo "本机没有 $(label "$CHOICE") 的存档，重新选择。"; echo; continue ;;
    tf-*)
      if [ -n "$MACHINE_CODE" ] && [ "$CHOICE" = "$MACHINE_CODE" ]; then
        print_all; exit 0
      fi
      echo "短码不对，重新选择。"; echo; continue ;;
    ''|*[!0-9]*)
      echo "输入无效，请输入编号、协议名、统一短码、all 或 q。"; echo; continue ;;
  esac
  j=0; FOUND=""
  for p in $PROTOS; do
    j=$((j + 1))
    [ "$j" -eq "$CHOICE" ] && FOUND="$p"
  done
  if [ -n "$FOUND" ]; then
    print_proto "$FOUND"; exit 0
  fi
  echo "编号超出范围，重新选择。"; echo
done
