# Nat-Forge

> **English summary:** Nat-Forge is a one-line-command node installer.
> Pick a protocol on the generator page, fill a few parameters, paste the
> generated command into your VPS terminal, and it installs MASQUE
> (volto, HTTP/3, Surge), VLESS + XHTTP + Cloudflare Tunnel
> (all major clients), VLESS + WS + Cloudflare Tunnel (VLESS Encryption,
> named tunnel or account-free quick tunnel), TrustTunnel (AdGuard,
> Surge / official app), Hysteria2 (QUIC/UDP, optional 30-second port
> hopping), TUIC v5 (QUIC/UDP, Surge tuic-v5), or AnyTLS (TCP, Surge). Pinned versions with checksum verification, isolated
> directories/services, secrets never embedded in the command — the tunnel
> token is prompted hidden at runtime, the MASQUE / TrustTunnel / Hysteria2 / TUIC / AnyTLS passwords are generated
> server-side.

网页选协议填参数 → 生成一行命令 → SSH 粘贴到 VPS 回车安装。
不用在电脑装任何依赖，不用把 SSH 密码交给任何人。

**介绍站：https://nat.weibreeze.com/ · 生成器：https://nat.weibreeze.com/generator.html**
新手先看 [docs/guide.md](docs/guide.md) 详细教程。

## NatSSH（iOS App）

不想粘贴命令也可以用原生 iOS App **NatSSH**：SSH 连上服务器，选协议填参数，一键部署、查看节点、卸载，七个协议与生成器一致。固定隧道 Tunnel token 部署时弹窗输入，经加密通道送达，不进命令与日志。

NatSSH v1.0.0 起与 ArgoSSH 同一套完整形态（协议为 Nat-Forge 七协议）：Liquid Glass 渐变玻璃 UI（日间/夜间/跟随系统、玻璃强度可调）、服务器状态监控（CPU/内存/硬盘阈值变色）、密码+私钥双套登录、真终端、AI 聊天（多服务商、流式、工具调用确认分档、Plan 模式）、人格与规则文件、记忆库、技能与远程 MCP、加密备份与恢复（逐项勾选、删除保护）、面容解锁、8 种语言。AI 的 Key 只存 Keychain，出站内容脱敏，SSH 密码与节点配置不进模型上下文。

- 下载：[Releases](https://github.com/XWF8188/Nat-Forge/releases) 里的 `NatSSH-vX.Y.Z-unsigned.ipa`（未签名，需自备证书签名安装；最低系统 iOS 26）
- 源码：[ios/](ios/)，构建 workflow 手动触发

## 快速开始

打开生成器，选协议填参数，复制命令，SSH 登录 VPS 粘贴回车。生成器按传输层分 UDP / TCP 两栏（MASQUE、TrustTunnel 双栈、Hysteria2、TUIC 在 UDP 栏，VLESS + XHTTP + Cloudflare Tunnel、VLESS + WS + Cloudflare Tunnel、AnyTLS 在 TCP 栏）：UDP 快但可能被网络压制，TCP 更稳。手动拼命令也可以：

```bash
# VLESS + XHTTP + Cloudflare Tunnel（token 运行时隐藏输入）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/vless-xhttp.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/vless-xhttp.sh) \
  | env NODE_NAME='NL-01' TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT=10000 sh

# VLESS + WS + Cloudflare Tunnel（启用 enc；固定隧道 token 运行时隐藏输入）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/vless-ws.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/vless-ws.sh) \
  | env NODE_NAME='VLESS-WS' TUNNEL_MODE=fixed TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT=10001 sh
# 临时隧道版（免账号免 token，随机 trycloudflare.com 域名，重启后会变）：
#   | env NODE_NAME='VLESS-WS' TUNNEL_MODE=quick INTERNAL_PORT=10001 sh

# MASQUE（volto，Surge / sing-box；密码服务器自动生成）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/masque.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/masque.sh) \
  | env NODE_NAME='MASQUE-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh

# TrustTunnel（AdGuard，TCP+UDP 同端口；Surge / 官方 App；密码服务器自动生成）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/trusttunnel.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/trusttunnel.sh) \
  | env NODE_NAME='TT-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh

# Hysteria2（UDP/QUIC，Surge 优先；密码服务器自动生成。默认单端口）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/hysteria2.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/hysteria2.sh) \
  | env NODE_NAME='HY2-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
# 端口跳跃版（每 30 秒换端口；需整段 UDP 直达，NAT 单映射机器不能用）：
#   | env NODE_NAME='HY2-01' PORT_HOPPING=1 PUBLIC_PORT_RANGE='20000-30000' INTERNAL_PORT_RANGE='20000-30000' sh

# TUIC v5（UDP/QUIC，只需一个 UDP 映射；Surge tuic-v5；UUID/密码服务器自动生成）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/tuic.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/tuic.sh) \
  | env NODE_NAME='TUIC-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh

# AnyTLS（TCP，只需一个 TCP 映射；Surge；密码服务器自动生成）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/anytls.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/anytls.sh) \
  | env NODE_NAME='ANYTLS-01' PUBLIC_PORT=443 INTERNAL_PORT=443 sh
```

命令自带 wget 兜底：极简 Alpine 没预装 curl 时会自动改用 wget。装完终端直接打印客户端配置并给出本机统一短码（见下「查看节点信息」），导入测速即可。

## 查看节点信息（短码）

短码是**机器级统一**的：一台机器全部协议共用同一个短码（形如 `tf-a1b2c3`），
首次安装任一协议时生成并存到 `/etc/tunnel-forge/code`（权限 0600），
之后装其他协议复用同一短码；每个协议的客户端配置全文按协议存到
`/etc/tunnel-forge/nodes/<协议>.txt`（0600，含密码）。以后忘了配置，
在服务器 SSH 里运行：

```bash
# 菜单选择：全部协议一起看，或只看单个协议（q 退出）
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/info.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/info.sh) | sh
# 输统一短码打印本机全部协议节点信息：末尾 | sh 改成 | env CODE=tf-a1b2c3 sh
# 只看单个协议：| env CODE=masque sh（CODE=all 同全部）
```

生成器页面也有「查看节点信息」区可复制命令。节点信息含密码/密钥，
只存在服务器本机，别外发。卸载某协议时其节点存档同步删除，
统一短码在还有其他协议时保留、全部卸完才删。
旧版脚本装的老节点没有存档也不怕：运行查看命令会自动检测本机已装协议，
从现有配置读回参数补档并生成统一短码；公网 IP 会自动探测填入
（NAT 机器出站 IP 即公网入口 IP），探测失败才用 `<server-ip>` 占位；
端口为内部端口，商家映射端口不同时需按面板手动替换，
读不到的字段标注「未记录」。已补档的旧存档若仍含 `<server-ip>`，
再运行查看命令也会自动探测并更新填入。

## 卸载

生成器页面有「卸载」区，复制一条命令即可；手动拼也可以：

```bash
# 自适应：自动检测本机已装协议，终端列菜单选择（单选/多选如 1,3 / all / q），
# 选完列清单，输入 yes 才执行；一个都没装会提示退出
(curl -fsSL https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/uninstall.sh \
  || wget -qO- https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/uninstall.sh) | sh
# 可选：跳过菜单指定协议，把末尾 | sh 改成 | env PROTOCOL=masque sh
# （PROTOCOL=masque / vless / vless-ws / trusttunnel / hysteria2 / tuic / anytls / all；旧版 Snell 清理用 PROTOCOL=snell）
```

删什么：MASQUE 停并禁用 volto 服务，删程序、`/etc/volto` 配置与证书、
日志及 volto 用户/组；VLESS 停并禁用 `vless-xhttp` 与 `cloudflared-vless`，
删 `/opt/vless-xhttp`（含 Xray、cloudflared、配置与 token）及日志；
VLESS-WS 停并禁用 `vless-ws` 与 `cloudflared-vless-ws`，删 `/opt/vless-ws`
（含 Xray、cloudflared、配置与 token）及日志、vlessws 用户/组；
TrustTunnel 停并禁用 `trusttunnel-xhttp` 服务，删 `/opt/trusttunnel-xhttp`
（含 endpoint、配置、证书）及日志、trusttunnel 用户/组
（官方默认 `/opt/trusttunnel` 实例不动）；Hysteria2 停并禁用
`hysteria2-forge` 服务，删 `/opt/hysteria2-forge`（含程序、配置、证书）
及日志、hysteria2 用户/组（官方默认 `/etc/hysteria` 不动）；
TUIC 停并禁用 `tuic-forge` 服务，删 `/opt/tuic-forge`
（含程序、配置、证书）及日志、tuic 用户/组；
AnyTLS 停并禁用 `anytls-forge` 服务，删 `/opt/anytls-forge`
（含程序与密码配置）及日志、anytls 用户/组。
旧版 Snell（生成器已移除入口）此前装过的机器，卸载脚本仍能检测并清理
`snell-forge` 服务、`/opt/snell-forge`、日志与 snell 用户/组（gcompat/libstdc++
兼容包保留不动）。systemd 与 OpenRC 都适配，不存在的跳过，最后打印残留检查。

不删什么：其他实例（如自己另装的 `/root/agsbx`）一律不动；
Cloudflare Tunnel 要去 Zero Trust 后台删，NAT 端口映射要去商家面板删。
注意配置里有已生成的密码/密钥/token，删了客户端配置即失效，不确定先备份。

## 协议与客户端支持

与生成器一样按传输层分两组：UDP 快但可能被网络压制，TCP 更稳。

### UDP 协议

| 协议 | 服务端 | 客户端 | 装完输出 |
|---|---|---|---|
| MASQUE | volto v2.8.1，HTTP/3 CONNECT + CONNECT-UDP | Surge；sing-box 1.15+（v2rayN/Xray 的 masque 是 CONNECT-IP，不兼容） | Surge 配置行（含证书指纹）、sing-box outbound JSON |
| TrustTunnel | TrustTunnel endpoint v1.3.1，HTTP/2（TCP）+ HTTP/3（UDP）同端口 | Surge `trust-tunnel` 策略（默认 HTTP/2/TCP，可选 h3=true 走 HTTP/3；UDP 转发 Surge 不支持）、TrustTunnel 官方 App / CLI | Surge 配置行（含证书指纹）、官方 tt:// 深链（填了公网 IP/域名时） |
| Hysteria2 | Hysteria v2.14.1，QUIC/UDP；可选端口跳跃（服务端监听端口段，客户端每 30 秒换端口）；可选 obfs salamander | Surge `hysteria2` 策略（优先，含 port-hopping）；v2rayN / Clash / sing-box | Surge 配置行（含证书指纹；跳跃模式带 `port-hopping` + `port-hopping-interval=30`）、hysteria2:// 分享链接、Clash YAML、sing-box JSON |
| TUIC v5 | Itsusinn/tuic tuic-server v2.4.0（musl 静态链接），QUIC/UDP，BBR 拥塞控制，[::] 双栈监听 | Surge `tuic-v5` 策略（uuid+password，alpn h3，UDP relay 默认支持）；tuic:// 分享链接 / Clash-Mihomo / sing-box | Surge 配置行（含证书指纹）、tuic:// 分享链接、Clash YAML、sing-box JSON |

> TrustTunnel 是 TCP+UDP 双栈（HTTP/2 走 TCP、HTTP/3 走 UDP 同端口），生成器里只放 UDP 栏，避免同一协议两张卡看混。

### TCP 协议

| 协议 | 服务端 | 客户端 | 装完输出 |
|---|---|---|---|
| VLESS + XHTTP + Cloudflare Tunnel | Xray v26.11.9 + cloudflared 2026.12.2，经 Cloudflare Tunnel 对外（域名:443） | Surge、Shadowrocket、v2rayNG、Streisand、Clash/Mihomo、sing-box 等全平台 | Surge 行、vless:// 分享链接、Clash YAML、sing-box JSON（后三者实验性，视内核对 xhttp/encryption 的支持） |
| VLESS + WS + Cloudflare Tunnel | Xray v26.11.9 + cloudflared 2026.12.2，WS 传输 + VLESS Encryption（mlkem768x25519plus），固定隧道（自有域名）或临时隧道（quick tunnel，免账号、域名重启会变） | Surge（`ws=true` + `encryption`）、Shadowrocket、v2rayNG、Streisand、Clash/Mihomo、sing-box 等 | Surge 行、vless:// 分享链接、Clash YAML、sing-box JSON（后三者视内核对 encryption 的支持） |
| AnyTLS | anytls-go anytls-server v0.0.13（官方参考实现，静态链接 Go），TCP，UDP 走 TCP 隧道 | Surge `anytls` 策略 v2（iOS 5.17.0+/Mac 6.4.3+）；sing-box 1.12+ / Clash-Mihomo / Shadowrocket 2.2.65+；v2rayN/Xray 不支持 | Surge 配置行（`skip-cert-verify=true`，见下）、anytls:// 分享链接、Clash YAML、sing-box JSON |

MASQUE 客户端兼容（volto 是 HTTP/3 CONNECT + CONNECT-UDP）：

| 客户端 | 能否连 MASQUE | 说明 |
|---|---|---|
| Surge（iOS/macOS） | ✅ 支持 | `masque` 策略，装完打印配置行 |
| sing-box 1.15+（含 Windows/Android/iOS 套壳，如 Hiddify，内核须 ≥1.15） | ✅ 支持 | `http` 出站 `"version": 3`，装完打印 outbound JSON；注意不是 sing-box 的 `masque-client` |
| v2rayN / Xray `masque` | ❌ | 那是 CONNECT-IP（给 WARP 用），与本服务不同协议，填了也连不上 |
| Clash/Mihomo | 未验证 | 不承诺能连 |

服务器支持 Alpine/OpenRC 与 Debian/Ubuntu systemd，amd64 / arm64，七个协议都支持。Hysteria2 / AnyTLS 官方二进制为静态链接 Go 程序，TUIC 为 musl 静态链接。
TrustTunnel 官方预编译包为静态链接（static-pie）；
独立目录 `/opt/trusttunnel-xhttp`、服务名 `trusttunnel-xhttp`，不碰官方默认实例。
MASQUE 在 systemd 走 volto 官方安装器，Alpine/OpenRC 走手动适配分支
（官方静态二进制 + 自签证书 + OpenRC 服务）。

七个脚本共同规则：独立目录/服务名、不动服务器已有服务、指定端口被占
或已有实例就停下报错、绝不擅自换端口、下载固定版本并校验 SHA256
（volto 安装器自带 release 签名校验）。

## 参数说明

VLESS（`install/vless-xhttp.sh`，环境变量）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `TUNNEL_DOMAIN` | 是 | Cloudflare Tunnel 绑定的主机名，ingress 指向 `http://127.0.0.1:INTERNAL_PORT` |
| `INTERNAL_PORT` | 否（10000） | Xray 内部监听端口，只绑 127.0.0.1 |
| `XHTTP_PATH` | 否 | 留空自动生成随机路径 |
| `CLIENT_UUID` | 否 | 留空自动生成 |
| `NODE_NAME` | 否 | 节点名 |
| `TUNNEL_TOKEN` | 否 | **不要写进命令**；不提供时运行时隐藏输入 |

VLESS-WS（`install/vless-ws.sh`，环境变量）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `TUNNEL_MODE` | 否（fixed） | `fixed` 固定隧道（自有域名，长期用）/ `quick` 临时隧道（免账号，随机 trycloudflare.com 域名，重启后会变） |
| `TUNNEL_DOMAIN` | fixed 时是 | Cloudflare Tunnel 绑定的主机名，ingress 指向 `http://127.0.0.1:INTERNAL_PORT`；quick 时不用填 |
| `INTERNAL_PORT` | 否（10001） | Xray 内部监听端口，只绑 127.0.0.1 |
| `WS_PATH` | 否 | 留空自动生成随机路径 |
| `CLIENT_UUID` | 否 | 留空自动生成 |
| `NODE_NAME` | 否（VLESS-WS） | 节点名 |
| `TUNNEL_TOKEN` | 否 | **不要写进命令**；fixed 时不提供则运行时隐藏输入，quick 不需要 |

MASQUE（`install/masque.sh`）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `PUBLIC_PORT` | 否（443） | Surge 连的 UDP 公网端口；NAT 机器填映射外侧端口 |
| `INTERNAL_PORT` | 否（同公网） | volto 监听的 UDP 内部端口；NAT 填映射内侧端口 |
| `MASQUE_USERNAME` | 否（surge） | 用户名；密码自动生成 |
| `SERVER_HOST` | 否 | 公网 IP/域名；NAT 机器建议填 |
| `NODE_NAME` | 否 | 节点名 |

TrustTunnel（`install/trusttunnel.sh`）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `PUBLIC_PORT` | 否（443） | 客户端连的公网端口（TCP+UDP）；NAT 机器填映射外侧端口，TCP/UDP 两个映射都要建 |
| `INTERNAL_PORT` | 否（同公网） | endpoint 监听的内部端口（TCP+UDP）；NAT 填映射内侧端口 |
| `USERNAME` | 否（surge） | 用户名；密码自动生成 |
| `SERVER_HOST` | 否 | 公网 IP/域名；填了会导出 tt:// 深链，NAT 机器建议填 |
| `NODE_NAME` | 否 | 节点名 |
| `SNI` | 否（trusttunnel.internal） | 自签证书的 SNI/主机名 |

Hysteria2（`install/hysteria2.sh`）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `PUBLIC_PORT` | 否（443） | 单端口模式客户端连的 UDP 公网端口；NAT 填映射外侧端口 |
| `INTERNAL_PORT` | 否（同公网） | 服务端监听的 UDP 内部端口；NAT 填映射内侧端口 |
| `PORT_HOPPING` | 否（0） | 填 `1` 开端口跳跃（每 30 秒换端口） |
| `PUBLIC_PORT_RANGE` | 跳跃时是 | 公网 UDP 端口段，如 `20000-30000`；需整段直达，NAT 单映射不能用 |
| `INTERNAL_PORT_RANGE` | 否（同公网段） | 服务端监听端口段，与公网段等长；需系统有 nftables/iptables |
| `HOP_INTERVAL` | 否（30） | 跳跃间隔秒数，官方下限 5 |
| `OBFS` | 否 | 填 `salamander` 开混淆（密码自动生成）；默认不开 |
| `SERVER_HOST` | 否 | 公网 IP/域名；NAT 机器建议填 |
| `NODE_NAME` / `SNI` | 否 | 节点名 / 自签证书 SNI（默认 hysteria.internal） |

TUIC（`install/tuic.sh`）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `PUBLIC_PORT` | 否（443） | 客户端连的 UDP 公网端口；NAT 填映射外侧端口，只需一个 UDP 映射 |
| `INTERNAL_PORT` | 否（同公网） | 服务端监听的 UDP 内部端口（[::] 双栈）；NAT 填映射内侧端口 |
| `UUID` | 否 | 留空自动生成；自带时须为标准 UUID 格式 |
| `PASSWORD` | 否 | 留空自动生成（建议留空，密码不进命令）；自带时只能含字母数字 `. _ ~ -` |
| `SERVER_HOST` | 否 | 公网 IP/域名；NAT 机器建议填 |
| `NODE_NAME` / `SNI` | 否 | 节点名 / 自签证书 SNI（默认 tuic.internal） |

AnyTLS（`install/anytls.sh`）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `PUBLIC_PORT` | 否（443） | 客户端连的 TCP 公网端口；NAT 填映射外侧端口，只需一个 TCP 映射 |
| `INTERNAL_PORT` | 否（同公网） | 服务端监听的 TCP 内部端口；NAT 填映射内侧端口 |
| `PASSWORD` | 否 | 留空自动生成（建议留空，密码不进命令）；自带时只能含字母数字 `. _ ~ -` |
| `SERVER_HOST` | 否 | 公网 IP/域名；NAT 机器建议填 |
| `NODE_NAME` / `SNI` | 否 | 节点名 / 客户端 SNI（默认 anytls.internal，服务端不校验） |

## 安全说明

- **秘密不进命令**：Tunnel token 运行时隐藏输入（不显示、不进 shell 历史），
  MASQUE / TrustTunnel / Hysteria2 / TUIC / AnyTLS 密码服务器自动生成。命令本身可以截图、转发，不含凭据。
- **`curl | sh` 的信任**：命令从本仓库 main 分支拉脚本，等于信任仓库当前内容。
  不放心就先看脚本源码（生成器页面有链接），或下载到文件审完再跑；
  脚本下载的程序固定版本并校验 SHA256（volto 另有 release 签名校验）。
- **装完的配置是钥匙**：输出含 UUID、加密密钥、MASQUE / TrustTunnel / Hysteria2 / TUIC / AnyTLS 密码和证书指纹，
  别发公开群；证书指纹是信任锚，不要用 `skip-cert-verify` 代替。
- **撤销**：用卸载脚本删掉服务与目录（VLESS：`/opt/vless-xhttp`；
  VLESS-WS：`/opt/vless-ws`；
  MASQUE：`/etc/volto` 与 volto 服务；TrustTunnel：`/opt/trusttunnel-xhttp`
  与 trusttunnel-xhttp 服务；Hysteria2：`/opt/hysteria2-forge` 与 hysteria2-forge 服务；
  TUIC：`/opt/tuic-forge` 与 tuic-forge 服务；
  AnyTLS：`/opt/anytls-forge` 与 anytls-forge 服务），并在 Cloudflare 后台删除 Tunnel。

## 已知限制

- 只支持 amd64 / arm64，其他架构明确报错。
- MASQUE 的 Alpine/OpenRC 分支为手动适配（未走官方安装器）：下载官方
  静态二进制并校验固定 SHA256 与官方 SHA256SUMS 一致，但不验发布签名；
  systemd 分支走官方安装器，自带签名校验。
- VLESS 的分享链接 / Clash / sing-box 输出为实验性：xhttp transport 与
  VLESS encryption（mlkem768x25519plus）的支持程度因客户端版本而异。
- VLESS-WS 临时隧道（quick）域名为随机 `*.trycloudflare.com`，cloudflared
  服务重启后会变，客户端配置里的域名要跟着换（运行 info.sh 会按日志抓
  最新域名刷新存档）；稳定性不如固定隧道，长期用请绑自有域名走 fixed。
- Hysteria2 端口跳跃需要整段 UDP 端口直达服务器
  （独立 IP 放行整段；NAT 小鸡通常只有单个映射，只能单端口），且服务端
  端口段监听需要 nftables/iptables 与相应权限，LXC 容器可能被拒；
  单端口模式无此限制。
- TUIC v5 服务端为 Itsusinn/tuic tuic-server v2.4.0，自签证书落盘 + 指纹 pin
  （Surge 行带 `server-cert-fingerprint-sha256`，不用 skip-cert-verify）。
- AnyTLS 客户端为 Surge（另输出 anytls:// / Clash / sing-box 配置）。
  服务端 anytls-server 无证书参数、自带空 SAN 自签证书且每次重启指纹变化，
  无法指纹 pin，客户端只能 `skip-cert-verify=true`，即不验证服务端身份、
  存在中间人风险；密码经 `-p` 传入，本机进程参数 `ps` 可见
  （脚本已把密码存 0600 配置文件、启动时读入，但 ps 可见改不掉）。
  介意这两点请用其他协议。v2rayN/Xray 不支持 AnyTLS。
- TrustTunnel 的 Surge 策略不支持 UDP 转发（默认行走 HTTP/2/TCP；可选行 h3=true 只是隧道本身走 HTTP/3，UDP 网络好时用）。

## 合规声明

本项目是通用的服务器部署工具，请仅在你拥有或获授权管理的服务器上使用，
并遵守所在地区法律法规与服务商条款。使用者自行承担使用后果。
与 Surge、Cloudflare、Xray、volto、TrustTunnel、Hysteria、TUIC、AnyTLS 等上游项目无隶属关系。

## 许可证

MIT，见 [LICENSE](LICENSE)。
