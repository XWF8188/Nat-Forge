#!/bin/sh
# tunnel-forge: 查看已保存的节点信息（安装成功时自动存档）
# 短码是机器级统一的（形如 tf-a1b2c3）：一台机器全部协议共用同一个短码，
# 存在 /etc/tunnel-forge/code；节点信息按协议存在 /etc/tunnel-forge/nodes/<协议>.txt。
# 用法（在 VPS 终端粘贴生成器给出的命令）：
#   (curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh \
#     || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh) | sh
# 不带参数：菜单选择（全部 / 单个协议，q 退出）。
# 带统一短码：| env CODE=tf-a1b2c3 sh   # 打印本机全部协议节点信息（参数形式也可）
# 只看单个协议：| env CODE=masque sh     # masque / vless / trusttunnel / hysteria2；CODE=all 同全部
# 节点信息含密码/密钥，只存在本机 /etc/tunnel-forge/（0600），别外发。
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
    vless) echo "VLESS + XHTTP" ;;
    trusttunnel) echo "TrustTunnel" ;;
    hysteria2) echo "Hysteria2" ;;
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

PROTOS=""
for p in masque vless trusttunnel hysteria2; do
  [ -f "$NODES_DIR/$p.txt" ] && PROTOS="$PROTOS $p"
done
PROTOS=$(echo $PROTOS)

if [ -z "$PROTOS" ]; then
  echo "本机没有已保存的 tunnel-forge 节点信息（$NODES_DIR 为空）。"
  echo "说明：只有用新版安装脚本装的节点才会自动存档；老节点可从客户端配置里找回。"
  exit 0
fi

CODE="${1:-${CODE:-}}"
if [ -n "$CODE" ]; then
  CODE=$(echo "$CODE" | tr 'A-Z' 'a-z')
  case "$CODE" in
    all)
      print_all; exit 0 ;;
    masque|vless|trusttunnel|hysteria2)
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
    masque|vless|trusttunnel|hysteria2)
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
