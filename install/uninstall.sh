#!/bin/sh
# tunnel-forge: 卸载 MASQUE（volto）/ VLESS+XHTTP+Cloudflare Tunnel / VLESS+WS+Cloudflare Tunnel / TrustTunnel / Hysteria2 / TUIC / AnyTLS
# 另保留旧版 Snell v6（snell-forge）的清理能力：生成器已移除 Snell 入口，
# 但此前装过的机器仍可在此检测并卸载（PROTOCOL=snell 或菜单选择）。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh) | sh
# 不带参数：自动检测本机已装的协议，列菜单在终端里选（单选/多选如 1,3 / all / q 退出）。
# 指定协议（非交互）：| env PROTOCOL=masque sh   # masque|vless|vless-ws|trusttunnel|hysteria2|tuic|anytls|snell|all，参数形式也可
# 删前列出清单并在终端确认（输入 yes 才执行）；FORCE=1 跳过确认。
# 只删本项目安装的文件与服务，绝不碰其他实例（如 /root/agsbx）。
# 对应协议的节点信息存档（/etc/tunnel-forge/nodes/<协议>.txt）同步删除；
# 机器级统一短码（/etc/tunnel-forge/code）还有其他协议时保留，全部卸完才删。
# Cloudflare Tunnel 与 NAT 端口映射不在服务器上，需自行去后台删除。
set -u

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR 需要 root 运行（sudo sh 或先 sudo -i）" >&2; exit 2
fi

# SELECTED 是空格分隔的待卸载协议集合，如 "masque trusttunnel"
SELECTED=""
has() { case " $SELECTED " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
label() {
  case "$1" in
    masque) echo "MASQUE（volto）" ;;
    vless) echo "VLESS + XHTTP + Cloudflare Tunnel" ;;
    vless-ws) echo "VLESS + WS + Cloudflare Tunnel" ;;
    trusttunnel) echo "TrustTunnel" ;;
    hysteria2) echo "Hysteria2" ;;
    tuic) echo "TUIC v5" ;;
    anytls) echo "AnyTLS" ;;
    snell) echo "Snell v6（旧版清理）" ;;
  esac
}
# 管道运行时 stdin 是脚本本身，交互输入必须从终端读
read_tty() {
  if [ -r /dev/tty ]; then IFS= read -r REPLY < /dev/tty; else return 1; fi
}

# 检测已装协议：按本项目安装目录/服务文件判断，没装的不进菜单
detect_installed() {
  INSTALLED=""
  if [ -e /etc/volto ] || [ -e /usr/local/bin/volto ] || \
     [ -e /etc/init.d/volto ] || [ -e /etc/systemd/system/volto.service ]; then
    INSTALLED="$INSTALLED masque"
  fi
  if [ -e /opt/vless-xhttp ] || [ -e /etc/init.d/vless-xhttp ] || \
     [ -e /etc/systemd/system/vless-xhttp.service ]; then
    INSTALLED="$INSTALLED vless"
  fi
  if [ -e /opt/vless-ws ] || [ -e /etc/init.d/vless-ws ] || \
     [ -e /etc/systemd/system/vless-ws.service ]; then
    INSTALLED="$INSTALLED vless-ws"
  fi
  if [ -e /opt/trusttunnel-xhttp ] || [ -e /etc/init.d/trusttunnel-xhttp ] || \
     [ -e /etc/systemd/system/trusttunnel-xhttp.service ]; then
    INSTALLED="$INSTALLED trusttunnel"
  fi
  if [ -e /opt/hysteria2-forge ] || [ -e /etc/init.d/hysteria2-forge ] || \
     [ -e /etc/systemd/system/hysteria2-forge.service ]; then
    INSTALLED="$INSTALLED hysteria2"
  fi
  if [ -e /opt/tuic-forge ] || [ -e /etc/init.d/tuic-forge ] || \
     [ -e /etc/systemd/system/tuic-forge.service ]; then
    INSTALLED="$INSTALLED tuic"
  fi
  if [ -e /opt/anytls-forge ] || [ -e /etc/init.d/anytls-forge ] || \
     [ -e /etc/systemd/system/anytls-forge.service ]; then
    INSTALLED="$INSTALLED anytls"
  fi
  if [ -e /opt/snell-forge ] || [ -e /etc/init.d/snell-forge ] || \
     [ -e /etc/systemd/system/snell-forge.service ]; then
    INSTALLED="$INSTALLED snell"
  fi
  INSTALLED=$(echo $INSTALLED)
}

PROTOCOL="${1:-${PROTOCOL:-}}"
if [ -n "$PROTOCOL" ]; then
  case "$PROTOCOL" in
    masque|vless|vless-ws|trusttunnel|hysteria2|tuic|anytls|snell) SELECTED="$PROTOCOL" ;;
    all) SELECTED="masque vless vless-ws trusttunnel hysteria2 tuic anytls snell" ;;
    *) echo "ERROR PROTOCOL 只能是 masque / vless / vless-ws / trusttunnel / hysteria2 / tuic / anytls / snell / all，收到: $PROTOCOL" >&2; exit 2 ;;
  esac
else
  # 自适应交互：检测已装 -> 菜单选择
  detect_installed
  if [ -z "$INSTALLED" ]; then
    echo "未检测到本项目安装的协议（MASQUE / VLESS / VLESS-WS / TrustTunnel / Hysteria2 / TUIC / AnyTLS / Snell 都没装），无需卸载。"
    exit 0
  fi
  if [ ! -r /dev/tty ]; then
    echo "ERROR 当前没有可交互的终端。请在 SSH 终端里运行，或指定协议：env PROTOCOL=masque|vless|vless-ws|trusttunnel|hysteria2|tuic|anytls|snell|all" >&2
    exit 2
  fi
  while :; do
    echo "检测到本机已安装以下协议，选择要卸载的："
    i=0
    for p in $INSTALLED; do
      i=$((i + 1))
      echo "  $i) $(label "$p")"
    done
    echo "  all) 全部卸载（上面列出的）"
    echo "  q) 退出，什么都不删"
    printf '输入编号（多选如 1,3）: '
    read_tty || { echo; echo "已取消，未删除任何东西。"; exit 0; }
    CHOICE=$(echo "$REPLY" | tr 'A-Z,' 'a-z ' | tr -s ' ')
    case " $CHOICE " in
      *" q "*) echo "已取消，未删除任何东西。"; exit 0 ;;
      *" all "*|*" a "*) SELECTED="$INSTALLED"; break ;;
    esac
    SELECTED=""; OK=1
    for tok in $CHOICE; do
      case "$tok" in
        ''|*[!0-9]*) OK=0; break ;;
      esac
      # 编号 -> 协议名
      j=0; FOUND=""
      for p in $INSTALLED; do
        j=$((j + 1))
        [ "$j" -eq "$tok" ] && FOUND="$p"
      done
      if [ -z "$FOUND" ]; then OK=0; break; fi
      has "$FOUND" || SELECTED="$SELECTED $FOUND"
    done
    SELECTED=$(echo $SELECTED)
    if [ "$OK" -eq 1 ] && [ -n "$SELECTED" ]; then break; fi
    echo "输入无效，请输入菜单编号（多选如 1,3）、all 或 q。"
    echo
  done
fi
SELECTED_NAMES=""
for p in $SELECTED; do SELECTED_NAMES="$SELECTED_NAMES $(label "$p")"; done

# 将删除的路径清单（按协议拼装；不存在的会跳过并说明）
PATHS=""
SERVICES=""
if has masque; then
  SERVICES="$SERVICES volto"
  PATHS="$PATHS /etc/init.d/volto /etc/systemd/system/volto.service"
  PATHS="$PATHS /etc/systemd/system/volto-update.service /etc/systemd/system/volto-update.timer"
  PATHS="$PATHS /usr/local/bin/volto /etc/volto /var/log/volto.log /run/volto.pid /tmp/volto-dl"
fi
if has vless; then
  SERVICES="$SERVICES vless-xhttp cloudflared-vless"
  PATHS="$PATHS /etc/init.d/vless-xhttp /etc/init.d/cloudflared-vless"
  PATHS="$PATHS /etc/systemd/system/vless-xhttp.service /etc/systemd/system/cloudflared-vless.service"
  PATHS="$PATHS /opt/vless-xhttp /var/log/vless-xhttp.log /var/log/cloudflared-vless.log"
  PATHS="$PATHS /run/vless-xhttp.pid /run/cloudflared-vless.pid /tmp/vless-dl"
fi
if has vless-ws; then
  SERVICES="$SERVICES vless-ws cloudflared-vless-ws"
  PATHS="$PATHS /etc/init.d/vless-ws /etc/init.d/cloudflared-vless-ws"
  PATHS="$PATHS /etc/systemd/system/vless-ws.service /etc/systemd/system/cloudflared-vless-ws.service"
  PATHS="$PATHS /opt/vless-ws /var/log/vless-ws.log /var/log/cloudflared-vless-ws.log"
  PATHS="$PATHS /run/vless-ws.pid /run/cloudflared-vless-ws.pid /tmp/vless-ws-dl"
fi

if has hysteria2; then
  SERVICES="$SERVICES hysteria2-forge"
  PATHS="$PATHS /etc/init.d/hysteria2-forge /etc/systemd/system/hysteria2-forge.service"
  PATHS="$PATHS /opt/hysteria2-forge /var/log/hysteria2-forge.log /run/hysteria2-forge.pid /tmp/hysteria2-dl"
fi
if has tuic; then
  SERVICES="$SERVICES tuic-forge"
  PATHS="$PATHS /etc/init.d/tuic-forge /etc/systemd/system/tuic-forge.service"
  PATHS="$PATHS /opt/tuic-forge /var/log/tuic-forge.log /run/tuic-forge.pid /tmp/tuic-dl"
fi
if has anytls; then
  SERVICES="$SERVICES anytls-forge"
  PATHS="$PATHS /etc/init.d/anytls-forge /etc/systemd/system/anytls-forge.service"
  PATHS="$PATHS /opt/anytls-forge /var/log/anytls-forge.log /run/anytls-forge.pid /tmp/anytls-dl"
fi
if has snell; then
  SERVICES="$SERVICES snell-forge"
  PATHS="$PATHS /etc/init.d/snell-forge /etc/systemd/system/snell-forge.service"
  PATHS="$PATHS /opt/snell-forge /var/log/snell-forge.log /run/snell-forge.pid /tmp/snell-dl"
fi
if has trusttunnel; then
  SERVICES="$SERVICES trusttunnel-xhttp"
  PATHS="$PATHS /etc/init.d/trusttunnel-xhttp /etc/systemd/system/trusttunnel-xhttp.service"
  PATHS="$PATHS /opt/trusttunnel-xhttp /var/log/trusttunnel-xhttp.log /run/trusttunnel-xhttp.pid /tmp/trusttunnel-dl"
fi

# 节点信息存档：/etc/tunnel-forge/nodes/<协议>.txt（旧版为 <短码>.txt，首行标记协议），
# 选中协议的同步删除。机器级统一短码 /etc/tunnel-forge/code：
# 删完选中协议后若还有其他协议存档则保留，全部卸完才连短码一起删。
TF_BASE="${TF_BASE_DIR:-/etc/tunnel-forge}"
NODE_FILES=""
REMAINING_NODES=0
if [ -d "$TF_BASE/nodes" ]; then
  for f in "$TF_BASE/nodes"/*.txt; do
    [ -f "$f" ] || continue
    NP=$(sed -n '1s/^# tunnel-forge protocol=\([a-z0-9-]*\).*/\1/p' "$f" 2>/dev/null)
    [ -n "$NP" ] || NP=$(basename "$f" .txt)
    if has "$NP"; then
      NODE_FILES="$NODE_FILES $f"
    else
      REMAINING_NODES=$((REMAINING_NODES + 1))
    fi
  done
fi
NODE_FILES=$(echo $NODE_FILES)
DELETE_CODE=""
if [ "$REMAINING_NODES" -eq 0 ] && [ -f "$TF_BASE/code" ]; then
  DELETE_CODE="$TF_BASE/code"
fi

echo "==UNINSTALL PLAN== 将卸载:$SELECTED_NAMES"
echo "将停止并禁用服务:$SERVICES"
echo "将删除以下路径（不存在的跳过）:"
for p in $PATHS; do
  if [ -e "$p" ] || [ -L "$p" ]; then echo "  $p"; else echo "  $p（不存在，跳过）"; fi
done
if [ -n "$NODE_FILES" ]; then
  echo "将删除节点信息存档（含密码）:"
  for f in $NODE_FILES; do echo "  $f"; done
fi
if [ -n "$DELETE_CODE" ]; then
  echo "全部协议卸完，将删除机器级统一短码文件: $DELETE_CODE"
elif [ -f "$TF_BASE/code" ]; then
  echo "机器级统一短码保留（还有其他协议节点信息）: $TF_BASE/code"
fi
if has masque; then
  echo "将删除系统用户/组: volto（不存在或删不掉不中断）"
fi
if has hysteria2; then
  echo "将删除系统用户/组: hysteria2（不存在或删不掉不中断）；官方默认 /etc/hysteria 不动"
fi
if has tuic; then
  echo "将删除系统用户/组: tuic（不存在或删不掉不中断）"
fi
if has vless-ws; then
  echo "将删除系统用户/组: vlessws（不存在或删不掉不中断）"
fi
if has anytls; then
  echo "将删除系统用户/组: anytls（不存在或删不掉不中断）"
fi
if has snell; then
  echo "将删除系统用户/组: snell（不存在或删不掉不中断）；gcompat/libstdc++ 兼容包保留不动"
fi
if has trusttunnel; then
  echo "将删除系统用户/组: trusttunnel（不存在或删不掉不中断）；官方默认 /opt/trusttunnel 不动"
fi
echo "不会动其他实例（如 /root/agsbx）、不会动 Cloudflare Tunnel 与 NAT 端口映射（需去后台删）。"
echo "注意：/etc/volto、/opt/vless-xhttp、/opt/vless-ws、/opt/trusttunnel-xhttp、/opt/hysteria2-forge、/opt/tuic-forge、/opt/anytls-forge、/opt/snell-forge 里有已生成的密码/密钥/token，删了客户端配置即失效。"

if [ "${FORCE:-}" != 1 ]; then
  printf '确认卸载？输入 yes 继续，其他任意输入取消: '
  if read_tty; then ANSWER="$REPLY"; else IFS= read -r ANSWER || ANSWER=""; fi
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
if has masque && command -v systemctl >/dev/null; then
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

for f in $NODE_FILES; do
  rm -f "$f" && echo "已删除节点信息: $f" || echo "WARN 节点信息删除失败: $f（手动 rm）"
done
if [ -n "$DELETE_CODE" ]; then
  rm -f "$DELETE_CODE" && echo "已删除统一短码: $DELETE_CODE" || echo "WARN 短码删除失败: $DELETE_CODE（手动 rm）"
fi
# 存档目录空了就一并清掉（还有其他协议节点/短码时保留）
rmdir "$TF_BASE/nodes" "$TF_BASE" 2>/dev/null || true

if command -v systemctl >/dev/null; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl reset-failed >/dev/null 2>&1 || true
fi

if has masque; then
  if id volto >/dev/null 2>&1; then
    deluser volto >/dev/null 2>&1 || userdel volto >/dev/null 2>&1 || \
      echo "WARN volto 用户删除失败（手动 deluser volto）"
  fi
  if grep -q '^volto:' /etc/group 2>/dev/null; then
    delgroup volto >/dev/null 2>&1 || groupdel volto >/dev/null 2>&1 || \
      echo "WARN volto 组删除失败（手动 delgroup volto）"
  fi
fi

if has trusttunnel; then
  if id trusttunnel >/dev/null 2>&1; then
    deluser trusttunnel >/dev/null 2>&1 || userdel trusttunnel >/dev/null 2>&1 || \
      echo "WARN trusttunnel 用户删除失败（手动 deluser trusttunnel）"
  fi
  if grep -q '^trusttunnel:' /etc/group 2>/dev/null; then
    delgroup trusttunnel >/dev/null 2>&1 || groupdel trusttunnel >/dev/null 2>&1 || \
      echo "WARN trusttunnel 组删除失败（手动 delgroup trusttunnel）"
  fi
fi

if has snell; then
  if id snell >/dev/null 2>&1; then
    deluser snell >/dev/null 2>&1 || userdel snell >/dev/null 2>&1 || \
      echo "WARN snell 用户删除失败（手动 deluser snell）"
  fi
  if grep -q '^snell:' /etc/group 2>/dev/null; then
    delgroup snell >/dev/null 2>&1 || groupdel snell >/dev/null 2>&1 || \
      echo "WARN snell 组删除失败（手动 delgroup snell）"
  fi
fi

if has anytls; then
  if id anytls >/dev/null 2>&1; then
    deluser anytls >/dev/null 2>&1 || userdel anytls >/dev/null 2>&1 || \
      echo "WARN anytls 用户删除失败（手动 deluser anytls）"
  fi
  if grep -q '^anytls:' /etc/group 2>/dev/null; then
    delgroup anytls >/dev/null 2>&1 || groupdel anytls >/dev/null 2>&1 || \
      echo "WARN anytls 组删除失败（手动 delgroup anytls）"
  fi
fi

if has tuic; then
  if id tuic >/dev/null 2>&1; then
    deluser tuic >/dev/null 2>&1 || userdel tuic >/dev/null 2>&1 || \
      echo "WARN tuic 用户删除失败（手动 deluser tuic）"
  fi
  if grep -q '^tuic:' /etc/group 2>/dev/null; then
    delgroup tuic >/dev/null 2>&1 || groupdel tuic >/dev/null 2>&1 || \
      echo "WARN tuic 组删除失败（手动 delgroup tuic）"
  fi
fi

if has vless-ws; then
  if id vlessws >/dev/null 2>&1; then
    deluser vlessws >/dev/null 2>&1 || userdel vlessws >/dev/null 2>&1 || \
      echo "WARN vlessws 用户删除失败（手动 deluser vlessws）"
  fi
  if grep -q '^vlessws:' /etc/group 2>/dev/null; then
    delgroup vlessws >/dev/null 2>&1 || groupdel vlessws >/dev/null 2>&1 || \
      echo "WARN vlessws 组删除失败（手动 delgroup vlessws）"
  fi
fi

if has hysteria2; then
  if id hysteria2 >/dev/null 2>&1; then
    deluser hysteria2 >/dev/null 2>&1 || userdel hysteria2 >/dev/null 2>&1 || \
      echo "WARN hysteria2 用户删除失败（手动 deluser hysteria2）"
  fi
  if grep -q '^hysteria2:' /etc/group 2>/dev/null; then
    delgroup hysteria2 >/dev/null 2>&1 || groupdel hysteria2 >/dev/null 2>&1 || \
      echo "WARN hysteria2 组删除失败（手动 delgroup hysteria2）"
  fi
fi

echo "==RESIDUAL CHECK=="
RESIDUAL=0
# 进程残留：只查本项目二进制路径，不误报其他实例
for pat in /usr/local/bin/volto /opt/vless-xhttp/xray /opt/vless-xhttp/cloudflared /opt/vless-ws/xray /opt/vless-ws/cloudflared /opt/trusttunnel-xhttp/trusttunnel_endpoint /opt/hysteria2-forge/hysteria /opt/tuic-forge/tuic-server /opt/anytls-forge/anytls-server /opt/snell-forge/snell-server; do
  case "$pat" in
    *volto*) has masque || continue ;;
    *vless-xhttp*) has vless || continue ;;
    *vless-ws*) has vless-ws || continue ;;
    *trusttunnel-xhttp*) has trusttunnel || continue ;;
    *hysteria2-forge*) has hysteria2 || continue ;;
    *tuic-forge*) has tuic || continue ;;
    *anytls-forge*) has anytls || continue ;;
    *snell-forge*) has snell || continue ;;
  esac
  if command -v pgrep >/dev/null && pgrep -f "$pat" >/dev/null 2>&1; then
    echo "WARN 仍有进程在跑: $pat（手动 kill 后再查）"; RESIDUAL=1
  fi
done
for p in $PATHS; do
  if [ -e "$p" ]; then echo "WARN 路径仍存在: $p"; RESIDUAL=1; fi
done
for f in $NODE_FILES; do
  if [ -e "$f" ]; then echo "WARN 节点信息仍存在: $f"; RESIDUAL=1; fi
done
if [ -n "$DELETE_CODE" ] && [ -e "$DELETE_CODE" ]; then
  echo "WARN 统一短码仍存在: $DELETE_CODE"; RESIDUAL=1
fi
[ "$RESIDUAL" -eq 0 ] && echo "无残留：相关进程与路径已清干净。"
echo "提醒：Cloudflare Tunnel 请去 Zero Trust 后台删除；NAT 端口映射请去商家面板删除。"
echo "UNINSTALL_DONE"
