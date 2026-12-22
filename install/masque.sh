#!/bin/sh
# tunnel-forge: MASQUE（volto）一键安装（客户端：Surge masque 策略已真机实测 / sing-box 1.15+ http 出站 version 3 按 volto 官方文档输出、尚未真机实测；
#   v2rayN/Xray 的 masque 是 CONNECT-IP，不同协议，连不上）
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/masque.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/masque.sh) \
#     | env NODE_NAME='MASQUE-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# systemd（Debian/Ubuntu）：官方安装器固定版本、不开自动更新 timer，
#   安装器自带 release 签名 + SHA256SUMS 校验，先下载到文件再运行。
# OpenRC（Alpine）：手动适配——下载官方静态 musl 二进制（固定版本 + SHA256 校验，
#   并核对官方 SHA256SUMS），自签证书、生成配置、OpenRC 服务开机自启+守护。
# MASQUE 密码自动生成，不进命令。UDP 内部端口被占或已有 volto 配置时
# 停下报错，绝不擅自换端口。支持 amd64 / arm64。
set -eu
VOLTO_TAG=v2.8.1
VOLTO_VER=2.8.1
# 官方 release 资产 SHA256（GitHub API digest，2026-12-19 查证）
VOLTO_SHA256_AMD64=16b2cdf1a20f9ad5616ef2cab5c90831b10c6878e6c6aca7240e881fe542f2a0
VOLTO_SHA256_ARM64=b81e21420b72e2e00e6fc0da4469aa2cbc710cc389f40cf71468cbd5677030ec

NODE_NAME="${NODE_NAME:-MASQUE-01}"
MASQUE_USERNAME="${MASQUE_USERNAME:-surge}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
SERVER_HOST="${SERVER_HOST:-}"
SNI="${SNI:-volto.internal}"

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

for p in "$PUBLIC_PORT" "$INTERNAL_PORT"; do
  case "$p" in ''|*[!0-9]*) die "端口必须是数字: $p" 2;; esac
  [ "$p" -ge 1 ] && [ "$p" -le 65535 ] || die "端口超出 1-65535: $p" 2
done
case "$MASQUE_USERNAME" in ''|*[!A-Za-z0-9._-]*)
  die "MASQUE_USERNAME 只能含字母数字 . _ -" 2;; esac
[ "${#MASQUE_USERNAME}" -le 32 ] || die "MASQUE_USERNAME 不能超过 32 字节" 2

case "$(uname -m)" in
  x86_64|amd64) ARCH=x86_64; VOLTO_SHA256=$VOLTO_SHA256_AMD64 ;;
  aarch64|arm64) ARCH=aarch64; VOLTO_SHA256=$VOLTO_SHA256_ARM64 ;;
  *) die "UNSUPPORTED_ARCH $(uname -m)（只支持 amd64 / arm64）" 5 ;;
esac

if [ -e /etc/volto/config.toml ]; then die "ALREADY_EXISTS /etc/volto/config.toml（已有实例，清理或改名备份后重跑）" 3; fi
if ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
  die "PORT_OCCUPIED $INTERNAL_PORT（UDP 内部端口被占，换一个并同步改 NAT 映射）" 4
fi

# 下载工具：curl 优先，wget 兜底（极简 Alpine 无 curl）
dl() { # dl <url> <out>
  if command -v curl >/dev/null; then curl -fL --retry 3 -o "$2" "$1";
  else wget -q -O "$2" "$1"; fi
}

# sing-box outbound（volto 官方 deployment.md Clients 一节形态）：
# type http + version 3 + disable_version_fallback，tls.certificate_sha256
# 为证书 DER 的 SHA-256 base64（与 Surge 指纹同一哈希、不同编码）。
print_singbox() { # print_singbox <host> <password>
  SB_HOST="$1"; SB_PASS="$2"
  SB_PIN=""
  if command -v openssl >/dev/null 2>&1 && [ -f /etc/volto/cert.pem ]; then
    SB_PIN=$(openssl x509 -in /etc/volto/cert.pem -outform der 2>/dev/null \
      | openssl dgst -sha256 -binary 2>/dev/null | openssl enc -base64 2>/dev/null | tr -d '\n')
  fi
  [ -n "$SB_PIN" ] || SB_PIN="<cert-sha256-base64>"
  SB_TAG=$(printf '%s' "$NODE_NAME" | sed 's/\\/\\\\/g; s/"/\\"/g')
  echo ""
  echo "-- sing-box outbound（需 sing-box 1.15+；粘进配置 outbounds 数组；按 volto 官方文档输出，尚未真机实测）--"
  cat <<EOF
{
  "type": "http",
  "tag": "$SB_TAG",
  "server": "$SB_HOST",
  "server_port": $PUBLIC_PORT,
  "version": 3,
  "disable_version_fallback": true,
  "username": "$MASQUE_USERNAME",
  "password": "$SB_PASS",
  "tls": {
    "enabled": true,
    "server_name": "$SNI",
    "certificate_sha256": ["$SB_PIN"]
  }
}
EOF
  echo "NOTE v2rayN/Xray 的 masque 是 CONNECT-IP，与本服务不同协议，连不上，别往里填。"
}

print_notes() {
  echo ""
  echo "NOTE 证书指纹是唯一信任锚，原样保留，不要用 skip-cert-verify 代替；"
  echo "NOTE NAT 机器还需在商家面板放行 UDP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT；"
  echo "NOTE 配置行含自动生成的密码，别发公开群。"
  echo "DEPLOY_DONE"
}

if command -v systemctl >/dev/null; then
  # ---------- systemd：官方安装器 ----------
  command -v curl >/dev/null || { apt-get update -qq && apt-get install -y -qq curl ca-certificates; }
  mkdir -p /tmp/volto-dl
  cd /tmp/volto-dl
  echo "==DOWNLOAD INSTALLER (pinned $VOLTO_TAG, $ARCH)=="
  dl "https://raw.githubusercontent.com/vcarus/volto/$VOLTO_TAG/script/deploy.sh" deploy.sh
  # 先落盘再运行；不加 --enable-timer，首装不开自动更新；--port 直接指定内部端口
  bash deploy.sh --tag "$VOLTO_TAG" --username "$MASQUE_USERNAME" --port "$INTERNAL_PORT" \
    > installer.log 2>&1 || {
    echo "INSTALLER_FAILED" >&2; tail -30 installer.log; exit 7; }
  chmod 600 installer.log
  # 官方安装器默认只监听 IPv4（0.0.0.0），改双栈 [::] 让 IPv6 地址也能连
  if [ -f /etc/volto/config.toml ] && grep -q 'listen = "0.0.0.0:' /etc/volto/config.toml; then
    sed -i 's/listen = "0.0.0.0:/listen = "[::]:/' /etc/volto/config.toml
    systemctl restart volto || true
  fi
  sleep 3
  echo "==STATUS=="
  systemctl is-active volto || true
  ss -ulnp 2>/dev/null | grep ":$INTERNAL_PORT" || echo "NOT_LISTENING"
  print_client_config() {
  echo ""
  echo "================ 客户端配置（Surge / sing-box）================"
  LINE=$(grep -E 'masque,' installer.log | head -1 || true)
  if [ -n "$LINE" ]; then
    LINE=$(printf '%s' "$LINE" | sed -E "s/^[^=]+ = /$NODE_NAME = /; s/, [0-9]+, sni=/, $PUBLIC_PORT, sni=/")
    if [ -n "$SERVER_HOST" ]; then
      LINE=$(printf '%s' "$LINE" | sed -E "s/(masque, )[^,]+,/\1$SERVER_HOST,/")
    fi
    echo "-- Surge --"
    echo "$LINE"
    SB_PASS=$(printf '%s' "$LINE" | sed -n 's/.*password=//p')
    SB_HOST=$(printf '%s' "$LINE" | sed -E 's/^[^=]+ = masque, ([^,]+),.*/\1/')
    print_singbox "$SB_HOST" "$SB_PASS"
  else
    echo "installer log 里没找到 Surge 行，请查 /tmp/volto-dl/installer.log"
  fi
  }
  TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
  print_client_config | tee "$TF_NODE_TMP"
  tf_save_node masque "$TF_NODE_TMP"
  rm -f "$TF_NODE_TMP"
  print_notes
  exit 0
fi

if ! command -v rc-service >/dev/null; then
  die "UNSUPPORTED_INIT（需要 systemd 或 OpenRC）" 6
fi

# ---------- OpenRC（Alpine）：手动适配 ----------
# 依赖：openssl 生成自签证书；tar 解包（BusyBox tar 可解 .tar.gz）
command -v openssl >/dev/null || apk add --no-cache openssl ca-certificates
command -v curl >/dev/null || command -v wget >/dev/null || apk add --no-cache curl ca-certificates

ASSET="volto-$VOLTO_VER-$ARCH-unknown-linux-musl.tar.gz"
mkdir -p /tmp/volto-dl
cd /tmp/volto-dl
echo "==DOWNLOAD VOLTO $VOLTO_TAG ($ARCH)=="
dl "https://github.com/vcarus/volto/releases/download/$VOLTO_TAG/$ASSET" "$ASSET"
echo "$VOLTO_SHA256  $ASSET" | sha256sum -c -
# 再核对官方 SHA256SUMS 里同一资产的哈希（签名文件 SHA256SUMS.sig 一并下载留档；
# 本脚本不验签，信任锚是上面写死的固定哈希，两者不一致即停下）
dl "https://github.com/vcarus/volto/releases/download/$VOLTO_TAG/SHA256SUMS" SHA256SUMS
dl "https://github.com/vcarus/volto/releases/download/$VOLTO_TAG/SHA256SUMS.sig" SHA256SUMS.sig
grep -q "$VOLTO_SHA256  $ASSET" SHA256SUMS \
  || die "CHECKSUM_MISMATCH 官方 SHA256SUMS 与脚本固定哈希不一致，停下" 7
tar -xzf "$ASSET"
# 归档内含 volto 二进制（可能在子目录），定位后安装
BIN_SRC=$(find . -type f -name volto | head -1)
[ -n "$BIN_SRC" ] || die "归档里没找到 volto 二进制" 7
install -m 0755 "$BIN_SRC" /usr/local/bin/volto
/usr/local/bin/volto --version || true

# 专用系统用户（无登录 shell、无家目录）：先建组再建用户并验证。
# 容器环境可能建不出用户/组（如只读 /etc/passwd），此时降级 root 运行，
# 不让 chown unknown user/group 把脚本打断（真机已踩过这个坑）。
RUN_USER=volto
RUN_GROUP=volto
# 组存在性必须查组数据库：id -g <user> 查的是该用户的主组 gid，
# 用户存在但同名组不存在时它照样成功，会误判（真机已踩过这个坑）。
group_exists() {
  if command -v getent >/dev/null 2>&1; then
    getent group "$1" >/dev/null 2>&1 && return 0
  fi
  grep -q "^$1:" /etc/group 2>/dev/null
}
# chown 兜底：环境差异导致失败时不打断安装，只提示
safe_chown() {
  chown "$@" 2>/dev/null || echo "NOTE chown $* 失败，已跳过（不影响安装；若服务起不来请检查 /etc/volto 权限）。"
}
addgroup -S volto 2>/dev/null || true
if ! id volto >/dev/null 2>&1; then
  adduser -S -D -H -G volto -s /sbin/nologin volto 2>/dev/null || true
fi
# 用户可能已存在但主组是 nogroup、不在 volto 组（真机已踩过：文件
# root:volto 0640 它读不了，服务启动即崩）。强制加入组并验证成员关系。
if id -u volto >/dev/null 2>&1 && group_exists volto; then
  adduser volto volto 2>/dev/null || true
fi
if ! id -u volto >/dev/null 2>&1; then
  RUN_USER=root
  if group_exists nogroup; then RUN_GROUP=nogroup; else RUN_GROUP=root; fi
  echo "NOTE 本环境建不出 volto 系统用户，降级以 $RUN_USER:$RUN_GROUP 运行（功能不受影响，隔离性弱一些）。"
elif ! id -Gn volto 2>/dev/null | tr ' ' '\n' | grep -qx volto; then
  # 仍不在 volto 组：文件属组改用其主组，保证 0640 它能读
  RUN_GROUP=$(id -gn volto 2>/dev/null || echo nogroup)
  group_exists "$RUN_GROUP" || RUN_GROUP=root
  echo "NOTE volto 用户不在 volto 组，文件属组改用其主组 $RUN_GROUP（功能不受影响）。"
fi
mkdir -p /etc/volto
safe_chown "root:$RUN_GROUP" /etc/volto
chmod 0750 /etc/volto

# 自签证书（与官方安装器同形态：EC secp384r1、3650 天、SAN=$SNI）
if [ ! -f /etc/volto/cert.pem ] || [ ! -f /etc/volto/key.pem ]; then
  ( umask 077
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -sha384 \
      -keyout /etc/volto/key.pem -out /etc/volto/cert.pem \
      -days 3650 -nodes -subj "/CN=$SNI" \
      -addext "subjectAltName=DNS:$SNI" \
      -addext "basicConstraints=critical,CA:FALSE" \
      -addext "keyUsage=critical,digitalSignature" \
      -addext "extendedKeyUsage=serverAuth" >/dev/null 2>&1 )
fi
safe_chown "root:$RUN_GROUP" /etc/volto/cert.pem /etc/volto/key.pem
chmod 0644 /etc/volto/cert.pem
chmod 0640 /etc/volto/key.pem

# 自动生成 144-bit 密码（base64url，无需转义进 TOML/Surge 行）
PASSWORD=$(openssl rand -base64 18 | tr '+/' '-_' | tr -d '=')
cat > /etc/volto/config.toml <<EOF
[server]
listen = "[::]:$INTERNAL_PORT"
cert = "/etc/volto/cert.pem"
key = "/etc/volto/key.pem"

[auth]
users = [
  { username = "$MASQUE_USERNAME", password = "$PASSWORD" },
]

[limits]
initial_mtu = 1242
mtu_upper_bound = 1436
initial_rtt_ms = 150

[log]
level = "info"
EOF
safe_chown "root:$RUN_GROUP" /etc/volto/config.toml
chmod 0640 /etc/volto/config.toml
echo "==CONFIG TEST=="
/usr/local/bin/volto --check-config --config /etc/volto/config.toml

# OpenRC 服务：专用用户运行、supervise-daemon 守护、开机自启
# 绑低端口（<1024）需 CAP_NET_BIND_SERVICE，Alpine 用 setcap 授予二进制
if [ "$INTERNAL_PORT" -lt 1024 ] && command -v setcap >/dev/null; then
  setcap cap_net_bind_service=+ep /usr/local/bin/volto || true
fi
cat > /etc/init.d/volto <<EOS
#!/sbin/openrc-run
name="volto"
description="volto MASQUE proxy (HTTP/3 CONNECT + CONNECT-UDP)"
command="/usr/local/bin/volto"
command_args="--config /etc/volto/config.toml"
command_user="$RUN_USER:$RUN_GROUP"
command_background=true
pidfile="/run/volto.pid"
output_log="/var/log/volto.log"
error_log="/var/log/volto.log"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() { need net; after firewall; }
EOS
chmod +x /etc/init.d/volto
# 日志文件必须预先建好并归运行用户：/var/log 一般 root 所有，
# volto 无权在里面建文件，supervise-daemon 会直接起不来（真机已踩过）。
touch /var/log/volto.log
safe_chown "$RUN_USER:$RUN_GROUP" /var/log/volto.log
chmod 0644 /var/log/volto.log
rc-update add volto default
rc-service volto start
sleep 3
echo "==STATUS=="
rc-service volto status || true
# 启动验证：进程存活且 UDP 端口在监听，任一失败打印日志并报错退出，
# 不假装成功（曾出现 status started 但进程已崩、节点行照样打印）。
PROC_OK=0
if command -v pgrep >/dev/null 2>&1; then
  pgrep -x volto >/dev/null 2>&1 && PROC_OK=1
elif command -v pidof >/dev/null 2>&1; then
  pidof volto >/dev/null 2>&1 && PROC_OK=1
elif [ -f /run/volto.pid ]; then
  kill -0 "$(cat /run/volto.pid 2>/dev/null)" 2>/dev/null && PROC_OK=1
else
  PROC_OK=1  # 无检测工具时不误杀，靠下面的监听检查
fi
LISTEN_OK=1
if command -v ss >/dev/null 2>&1; then
  ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT " || LISTEN_OK=0
elif command -v netstat >/dev/null 2>&1; then
  netstat -uln 2>/dev/null | grep -q ":$INTERNAL_PORT " || LISTEN_OK=0
fi
if [ "$PROC_OK" -ne 1 ] || [ "$LISTEN_OK" -ne 1 ]; then
  echo "ERROR SERVICE_NOT_RUNNING 进程存活=$PROC_OK UDP监听=$LISTEN_OK（端口 $INTERNAL_PORT），最近日志：" >&2
  tail -30 /var/log/volto.log >&2 2>/dev/null || echo "（无日志文件）" >&2
  echo "排查：rc-service volto status；手动前台跑 su $RUN_USER -s /bin/sh -c '/usr/local/bin/volto --config /etc/volto/config.toml' 看报错。修好后 rc-service volto restart，配置与密码都在 /etc/volto/config.toml，不用重装。" >&2
  exit 8
fi
ss -ulnp 2>/dev/null | grep ":$INTERNAL_PORT" || netstat -ulnp 2>/dev/null | grep ":$INTERNAL_PORT" || true
rm -rf /tmp/volto-dl

FINGERPRINT=$(openssl x509 -in /etc/volto/cert.pem -noout -fingerprint -sha256 | sed 's/^[^=]*=//')
HOST_OUT="${SERVER_HOST:-<server-ip>}"
print_client_config() {
echo ""
echo "================ 客户端配置（Surge / sing-box）================"
echo "-- Surge --"
echo "$NODE_NAME = masque, $HOST_OUT, $PUBLIC_PORT, sni=$SNI, server-cert-fingerprint-sha256=$FINGERPRINT, username=$MASQUE_USERNAME, password=$PASSWORD"
print_singbox "$HOST_OUT" "$PASSWORD"
if [ -z "$SERVER_HOST" ]; then
  echo "NOTE 上面 <server-ip> 换成你的 VPS 公网 IP 或域名（生成器里填 SERVER_HOST 可自动带上）。"
fi
}
TF_NODE_TMP=$(mktemp /tmp/tf-node.XXXXXX)
print_client_config | tee "$TF_NODE_TMP"
tf_save_node masque "$TF_NODE_TMP"
rm -f "$TF_NODE_TMP"
unset PASSWORD
print_notes
