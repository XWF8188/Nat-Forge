#!/bin/sh
# masque-xhttp: MASQUE（volto）一键安装（独立脚本版，Surge 专属协议）
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/masque-xhttp/main/install/masque.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/masque-xhttp/main/install/masque.sh) \
#     | env NODE_NAME='MASQUE-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# 官方安装器固定版本、不开自动更新 timer；安装器自带 release 签名 + SHA256SUMS 校验；
# 脚本先下载安装器到文件再运行。MASQUE 密码由安装器自动生成，不进命令。
# UDP 内部端口被占或已有 volto 配置时停下报错，绝不擅自换端口。
# 现状：systemd（Debian/Ubuntu）走官方安装器；Alpine/OpenRC 明确报错（见 README 已知限制）。
set -eu
VOLTO_TAG=v2.8.1

NODE_NAME="${NODE_NAME:-MASQUE-01}"
MASQUE_USERNAME="${MASQUE_USERNAME:-surge}"
PUBLIC_PORT="${PUBLIC_PORT:-443}"
INTERNAL_PORT="${INTERNAL_PORT:-$PUBLIC_PORT}"
SERVER_HOST="${SERVER_HOST:-}"

die() { echo "ERROR $1" >&2; exit "${2:-1}"; }
for p in "$PUBLIC_PORT" "$INTERNAL_PORT"; do
  case "$p" in ''|*[!0-9]*) die "端口必须是数字: $p" 2;; esac
  [ "$p" -ge 1 ] && [ "$p" -le 65535 ] || die "端口超出 1-65535: $p" 2
done

if [ -e /etc/volto/config.toml ]; then die "ALREADY_EXISTS /etc/volto/config.toml（已有实例，清理或改名备份后重跑）" 3; fi
if ss -uln 2>/dev/null | grep -q ":$INTERNAL_PORT "; then
  die "PORT_OCCUPIED $INTERNAL_PORT（UDP 内部端口被占，换一个并同步改 NAT 映射）" 4
fi
if ! command -v systemctl >/dev/null; then
  die "MANUAL_REQUIRED 本脚本当前只自动部署 systemd 系统（Debian/Ubuntu）；Alpine/OpenRC 需手动适配 volto 静态二进制" 6
fi
command -v curl >/dev/null || { apt-get update -qq && apt-get install -y -qq curl ca-certificates; }

mkdir -p /tmp/volto-dl
cd /tmp/volto-dl
echo "==DOWNLOAD INSTALLER (pinned $VOLTO_TAG)=="
curl -fL --retry 3 -o deploy.sh \
  "https://raw.githubusercontent.com/vcarus/volto/$VOLTO_TAG/script/deploy.sh"
# 先落盘再运行；不加 --enable-timer，首装不开自动更新；--port 直接指定内部端口
bash deploy.sh --tag "$VOLTO_TAG" --username "$MASQUE_USERNAME" --port "$INTERNAL_PORT" \
  > installer.log 2>&1 || {
  echo "INSTALLER_FAILED" >&2; tail -30 installer.log; exit 7; }
chmod 600 installer.log
sleep 3
echo "==STATUS=="
systemctl is-active volto || true
ss -ulnp 2>/dev/null | grep ":$INTERNAL_PORT" || echo "NOT_LISTENING"

echo ""
echo "================ 客户端配置（MASQUE 为 Surge 专属）================"
# 安装器输出的 Surge 行：换节点名、公网端口；给了 SERVER_HOST 再换主机
LINE=$(grep -E 'masque,' installer.log | head -1 || true)
if [ -n "$LINE" ]; then
  LINE=$(printf '%s' "$LINE" | sed -E "s/^[^=]+ = /$NODE_NAME = /; s/, [0-9]+, sni=/, $PUBLIC_PORT, sni=/")
  if [ -n "$SERVER_HOST" ]; then
    LINE=$(printf '%s' "$LINE" | sed -E "s/(masque, )[^,]+,/\1$SERVER_HOST,/")
  fi
  echo "-- Surge --"
  echo "$LINE"
else
  echo "installer log 里没找到 Surge 行，请查 /tmp/volto-dl/installer.log"
fi
echo ""
echo "NOTE 证书指纹是唯一信任锚，原样保留，不要用 skip-cert-verify 代替；"
echo "NOTE NAT 机器还需在商家面板放行 UDP $PUBLIC_PORT 映射到内部 $INTERNAL_PORT；"
echo "NOTE 配置行含自动生成的密码，别发公开群。"
echo "DEPLOY_DONE"
