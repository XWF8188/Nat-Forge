#!/bin/sh
# tunnel-forge: 卸载 MASQUE（volto）/ VLESS+XHTTP（Xray + cloudflared）/ TrustTunnel
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh) \
#     | env PROTOCOL=masque sh
# PROTOCOL=masque|vless|trusttunnel|all（环境变量或第一个参数都可，默认 all）。
# 删前列出清单并在终端确认（输入 yes 才执行）；FORCE=1 跳过确认。
# 只删本项目安装的文件与服务，绝不碰其他实例（如 /root/agsbx）。
# Cloudflare Tunnel 与 NAT 端口映射不在服务器上，需自行去后台删除。
set -u

PROTOCOL="${1:-${PROTOCOL:-all}}"
case "$PROTOCOL" in
  masque|vless|trusttunnel|all) ;;
  *) echo "ERROR PROTOCOL 只能是 masque / vless / trusttunnel / all，收到: $PROTOCOL" >&2; exit 2 ;;
esac

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR 需要 root 运行（sudo sh 或先 sudo -i）" >&2; exit 2
fi

# 将删除的路径清单（按协议拼装；不存在的会跳过并说明）
PATHS=""
SERVICES=""
if [ "$PROTOCOL" = masque ] || [ "$PROTOCOL" = all ]; then
  SERVICES="$SERVICES volto"
  PATHS="$PATHS /etc/init.d/volto /etc/systemd/system/volto.service"
  PATHS="$PATHS /etc/systemd/system/volto-update.service /etc/systemd/system/volto-update.timer"
  PATHS="$PATHS /usr/local/bin/volto /etc/volto /var/log/volto.log /run/volto.pid /tmp/volto-dl"
fi
if [ "$PROTOCOL" = vless ] || [ "$PROTOCOL" = all ]; then
  SERVICES="$SERVICES vless-xhttp cloudflared-vless"
  PATHS="$PATHS /etc/init.d/vless-xhttp /etc/init.d/cloudflared-vless"
  PATHS="$PATHS /etc/systemd/system/vless-xhttp.service /etc/systemd/system/cloudflared-vless.service"
  PATHS="$PATHS /opt/vless-xhttp /var/log/vless-xhttp.log /var/log/cloudflared-vless.log"
  PATHS="$PATHS /run/vless-xhttp.pid /run/cloudflared-vless.pid /tmp/vless-dl"
fi

if [ "$PROTOCOL" = trusttunnel ] || [ "$PROTOCOL" = all ]; then
  SERVICES="$SERVICES trusttunnel-xhttp"
  PATHS="$PATHS /etc/init.d/trusttunnel-xhttp /etc/systemd/system/trusttunnel-xhttp.service"
  PATHS="$PATHS /opt/trusttunnel-xhttp /var/log/trusttunnel-xhttp.log /run/trusttunnel-xhttp.pid /tmp/trusttunnel-dl"
fi

echo "==UNINSTALL PLAN (PROTOCOL=$PROTOCOL)=="
echo "将停止并禁用服务:$SERVICES"
echo "将删除以下路径（不存在的跳过）:"
for p in $PATHS; do
  if [ -e "$p" ] || [ -L "$p" ]; then echo "  $p"; else echo "  $p（不存在，跳过）"; fi
done
if [ "$PROTOCOL" = masque ] || [ "$PROTOCOL" = all ]; then
  echo "将删除系统用户/组: volto（不存在或删不掉不中断）"
fi
if [ "$PROTOCOL" = trusttunnel ] || [ "$PROTOCOL" = all ]; then
  echo "将删除系统用户/组: trusttunnel（不存在或删不掉不中断）；官方默认 /opt/trusttunnel 不动"
fi
echo "不会动其他实例（如 /root/agsbx）、不会动 Cloudflare Tunnel 与 NAT 端口映射（需去后台删）。"
echo "注意：/etc/volto、/opt/vless-xhttp、/opt/trusttunnel-xhttp 里有已生成的密码/密钥/token，删了客户端配置即失效。"

if [ "${FORCE:-}" != 1 ]; then
  printf '确认卸载？输入 yes 继续，其他任意输入取消: '
  # 管道运行时 stdin 是脚本本身，必须从终端读
  if [ -r /dev/tty ]; then
    IFS= read -r ANSWER < /dev/tty || ANSWER=""
  else
    IFS= read -r ANSWER || ANSWER=""
  fi
  if [ "$ANSWER" != yes ]; then
    echo "已取消，未删除任何东西。"
    exit 0
  fi
fi

# 停并禁用服务（systemd 与 OpenRC 都试，哪个在用哪个；失败不中断）
for svc in $SERVICES; do
  if command -v systemctl >/dev/null; then
    systemctl disable --now "$svc" >/dev/null 2>&1 || true
  fi
  if command -v rc-service >/dev/null; then
    rc-service "$svc" stop >/dev/null 2>&1 || true
    rc-update del "$svc" >/dev/null 2>&1 || true
  fi
  echo "服务已停: $svc"
done
# volto 自动更新 timer（如官方安装器开过）
if command -v systemctl >/dev/null; then
  systemctl disable --now volto-update.timer >/dev/null 2>&1 || true
fi
sleep 1

for p in $PATHS; do
  if [ -e "$p" ] || [ -L "$p" ]; then
    rm -rf "$p" && echo "已删除: $p" || echo "WARN 删除失败: $p（手动 rm -rf）"
  else
    echo "跳过（不存在）: $p"
  fi
done

if command -v systemctl >/dev/null; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl reset-failed >/dev/null 2>&1 || true
fi

if [ "$PROTOCOL" = masque ] || [ "$PROTOCOL" = all ]; then
  if id volto >/dev/null 2>&1; then
    deluser volto >/dev/null 2>&1 || userdel volto >/dev/null 2>&1 || \
      echo "WARN volto 用户删除失败（手动 deluser volto）"
  fi
  if grep -q '^volto:' /etc/group 2>/dev/null; then
    delgroup volto >/dev/null 2>&1 || groupdel volto >/dev/null 2>&1 || \
      echo "WARN volto 组删除失败（手动 delgroup volto）"
  fi
fi

if [ "$PROTOCOL" = trusttunnel ] || [ "$PROTOCOL" = all ]; then
  if id trusttunnel >/dev/null 2>&1; then
    deluser trusttunnel >/dev/null 2>&1 || userdel trusttunnel >/dev/null 2>&1 || \
      echo "WARN trusttunnel 用户删除失败（手动 deluser trusttunnel）"
  fi
  if grep -q '^trusttunnel:' /etc/group 2>/dev/null; then
    delgroup trusttunnel >/dev/null 2>&1 || groupdel trusttunnel >/dev/null 2>&1 || \
      echo "WARN trusttunnel 组删除失败（手动 delgroup trusttunnel）"
  fi
fi

echo "==RESIDUAL CHECK=="
RESIDUAL=0
# 进程残留：只查本项目二进制路径，不误报其他实例
for pat in /usr/local/bin/volto /opt/vless-xhttp/xray /opt/vless-xhttp/cloudflared /opt/trusttunnel-xhttp/trusttunnel_endpoint; do
  case "$PROTOCOL:$pat" in
    masque:*vless-xhttp*) continue ;;
    masque:*trusttunnel-xhttp*) continue ;;
    vless:*volto*) continue ;;
    vless:*trusttunnel-xhttp*) continue ;;
    trusttunnel:*volto*) continue ;;
    trusttunnel:*vless-xhttp*) continue ;;
  esac
  if command -v pgrep >/dev/null && pgrep -f "$pat" >/dev/null 2>&1; then
    echo "WARN 仍有进程在跑: $pat（手动 kill 后再查）"; RESIDUAL=1
  fi
done
for p in $PATHS; do
  if [ -e "$p" ]; then echo "WARN 路径仍存在: $p"; RESIDUAL=1; fi
done
[ "$RESIDUAL" -eq 0 ] && echo "无残留：相关进程与路径已清干净。"
echo "提醒：Cloudflare Tunnel 请去 Zero Trust 后台删除；NAT 端口映射请去商家面板删除。"
echo "UNINSTALL_DONE"
