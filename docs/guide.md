# Nat-Forge 新手教程

一行命令在自己的 VPS 上装节点：网页生成命令，SSH 粘贴回车，装完导入客户端。
不用在电脑装任何软件，不用把 SSH 密码告诉任何人。

## 这是什么，适合谁

- 你有一台 VPS（独立 IP 或 NAT 小鸡都行），想自建节点；
- 七种协议选一（生成器页面按传输层分 UDP / TCP 两栏：UDP 快但可能被网络压制，TCP 更稳；TrustTunnel 双栈放在 UDP 栏，两个 VLESS 与 AnyTLS 在 TCP 栏）：
  - **VLESS + XHTTP + Cloudflare Tunnel**：经隧道对外，客户端连你的隧道域名 443，
    全平台客户端都能用；需要一个 Cloudflare 账号和域名（免费套餐即可）。
    NAT 小鸡不用做端口映射，这是它最大的好处。
  - **VLESS + WS + Cloudflare Tunnel**：WebSocket 传输 + VLESS Encryption
    （enc，客户端与服务端之间再加一层加密），同样经隧道对外、不用端口映射。
    隧道二选一：**固定隧道**绑自己的域名（需 Cloudflare 账号，长期稳定）；
    **临时隧道**免账号免 token，装完给一个随机 `*.trycloudflare.com` 域名，
    但服务重启后域名会变，适合临时用。
  - **MASQUE**：走 UDP 的 HTTP/3 协议，延迟表现好，客户端 Surge 或 sing-box 1.15+（v2rayN 的 MASQUE 是另一种协议，连不上）；
    需要 UDP 端口可用，NAT 小鸡要先在商家面板做 UDP 映射。
  - **TrustTunnel**：AdGuard 的协议，TCP+UDP 同一个端口（HTTP/2 走 TCP、
    HTTP/3 走 UDP），客户端 Surge 或官方 App。
    NAT 小鸡要先在商家面板做 TCP 与 UDP 两个映射。
  - **Hysteria2**：走 UDP 的 QUIC 协议，抗丢包、速度快，Surge 优先；
    可选**端口跳跃**（客户端每 30 秒换一个 UDP 端口，绕单端口限速），
    但跳跃需要一整段 UDP 端口直达服务器，NAT 小鸡通常只有单个映射，
    只能用默认单端口模式。
  - **TUIC v5**：走 UDP 的 QUIC 协议，只需一个 UDP 端口映射，NAT 小鸡友好；
    客户端 Surge 用 `tuic-v5` 策略（uuid+password）。证书是脚本自签落盘 +
    指纹 pin，Surge 行带证书指纹、不用 skip-cert-verify。
  - **AnyTLS**：走 TCP 的 TLS 形态协议，UDP 包在 TCP 隧道里转发，
    只需一个 TCP 端口映射，NAT 小鸡友好；客户端 Surge。
    两个先说清的限制：服务端自带自签证书且每次重启指纹变化，
    客户端只能 skip-cert-verify（不验证服务端身份，有中间人风险）；
    密码在本机进程参数里 ps 可见。介意请选其他协议。

流程：

```
打开生成器网页 ──► 选协议填参数 ──► 复制一行命令
      ──► SSH 登录 VPS 粘贴回车 ──►（VLESS 固定隧道隐藏输入 Tunnel token）
      ──► 终端打印客户端配置 ──► 导入客户端测速
```

## 准备清单

| 需要 | 说明 |
|---|---|
| VPS 一台 | Alpine / Debian / Ubuntu，amd64 或 arm64，能 SSH 登录、能上网下载；root 或 sudo |
| SSH 终端 | Windows 用 PowerShell/Windows Terminal，Mac 用终端，手机可用 Termius 等 |
| 客户端 | Surge（七个协议都支持）；sing-box 1.15+（MASQUE 用 http 出站）；Shadowrocket / v2rayNG / Clash（VLESS、AnyTLS 等）；TrustTunnel 官方 App（仅 TrustTunnel）；v2rayN 不支持 AnyTLS |
| Cloudflare 账号+域名 | VLESS XHTTP 与 VLESS-WS 固定隧道需要，域名托管在 Cloudflare；VLESS-WS 临时隧道不需要 |

## 第一步（VLESS 固定隧道）：在 Cloudflare 建 Tunnel

1. 登录 Cloudflare 后台，左侧 **Zero Trust** → **Networks** → **Tunnels**
   → **Create a tunnel**，类型选 Cloudflared，起个名字；
2. 页面会给一串 **Tunnel token**（一长串字符），先复制保存好，
   等下命令运行时粘贴。**不要发到聊天或公开群**；
3. 继续到 **Public Hostname**：Subdomain 填一个子域名（如 `node`），
   Domain 选你的域名，Service 类型选 `HTTP`，
   URL 填 `localhost:10000`（端口与生成器里填的内部端口一致；VLESS-WS 默认 10001）；
4. 保存。隧道状态暂时不是 Healthy 没关系，服务器上 cloudflared 跑起来后会自动变。

VLESS-WS 选**临时隧道**的跳过这一步：不用 Cloudflare 账号、不用域名、
不用 token，装完终端会打印随机临时域名。代价是域名在服务重启后会变，
客户端配置要跟着换，适合临时用；长期用还是固定隧道。

## 第二步：打开生成器填参数

打开 https://nat.weibreeze.com/generator.html ，选协议标签。

VLESS 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 | 客户端里显示的名字，如 `NL-01` |
| 隧道域名 | 第一步建的主机名，如 `node.example.com` |
| Xray 内部端口 | 默认 10000；改了要同步改 Cloudflare 的 Service URL 端口 |
| XHTTP 路径 / UUID | 留空，页面自动随机生成并显示 |

VLESS-WS 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 | 客户端里显示的名字，如 `VLESS-WS` |
| 隧道模式 | **固定隧道**：绑自有域名，长期用（先做第一步）；**临时隧道**：免账号，装完给随机域名，重启会变 |
| 隧道域名 | 仅固定模式填，第一步建的主机名，如 `node.example.com`；临时模式不用填 |
| Xray 内部端口 | 默认 10001；固定模式改了要同步改 Cloudflare 的 Service URL 端口 |
| WS 路径 / UUID | 留空，页面自动随机生成并显示 |

MASQUE 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 / 用户名 | 自己起；密码不用填，服务器自动生成 |
| UDP 公网端口 | Surge 连的端口。独立 IP 填 443；NAT 小鸡填商家面板 UDP 映射的**外侧**端口 |
| UDP 内部端口 | volto 监听端口。无 NAT 与公网相同；NAT 填映射的**内侧**端口 |
| 服务器公网 IP | NAT 机器建议填商家给的公网 IP；独立 IP 可留空 |

TrustTunnel 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 / 用户名 | 自己起；密码不用填，服务器自动生成 |
| 公网端口 | 客户端连的端口（TCP+UDP 同号）。独立 IP 填 443；NAT 小鸡填商家面板映射的**外侧**端口 |
| 内部端口 | endpoint 监听端口。无 NAT 与公网相同；NAT 填映射的**内侧**端口 |
| 服务器公网 IP | 建议填，填了会一并导出官方 tt:// 深链；留空则配置行里是占位符 |

Hysteria2 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 | 自己起；密码不用填，服务器自动生成 |
| 端口模式 | 默认**单端口**（NAT 小鸡用这个）；独立 IP 想绕单端口限速可选**端口跳跃** |
| UDP 公网/内部端口（单端口） | 同 MASQUE 填法：NAT 填映射外侧/内侧端口 |
| 公网/内部端口段（跳跃） | 如 `20000-30000`，两段等长，无 NAT 时相同；防火墙要放行整段 UDP，系统需有 nftables/iptables |
| 服务器公网 IP | NAT 机器建议填；独立 IP 可留空 |
| 混淆 obfs | 默认不开；QUIC 被封时可选 salamander |

TUIC 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 | 自己起；UUID 与密码不用填，服务器自动生成 |
| UDP 公网/内部端口 | 同 MASQUE 填法：NAT 填映射外侧/内侧端口，只需一个 **UDP** 映射 |
| 服务器公网 IP | NAT 机器建议填；独立 IP 可留空 |

AnyTLS 逐项：

| 栏位 | 填什么 |
|---|---|
| 节点名称 | 自己起；密码不用填，服务器自动生成 |
| TCP 公网/内部端口 | 同 MASQUE 填法：NAT 填映射外侧/内侧端口，只需一个 **TCP** 映射 |
| 服务器公网 IP | NAT 机器建议填；独立 IP 可留空 |

NAT 小鸡提醒：先在商家面板确认映射协议对——MASQUE / Hysteria2 / TUIC 只走 **UDP**；
AnyTLS 只走 **TCP**（一个映射）；
TrustTunnel **TCP 与 UDP 两个映射都要建**（同端口号）；
外侧端口→内侧端口对上生成器里填的两个数。两个 VLESS 走隧道都不需要映射。

## 第三步：SSH 粘贴命令

1. 复制生成器给出的一行命令；
2. SSH 登录 VPS（`ssh root@你的IP -p 端口`，或商家面板的网页终端）；
3. 粘贴回车。脚本会下载固定版本的程序并校验、写配置、注册开机自启、启动自测，
   半分钟到几分钟，中途不要关终端；
4. VLESS 固定隧道会出现提示 `请粘贴 Cloudflare Tunnel token（输入不显示…）`：
   粘贴第一步复制的 token 回车。输入不显示是正常的，不进命令历史。
   VLESS-WS 临时隧道没有这一步，脚本会等临时域名生成（最多约一分钟）再打印配置。

命令以 `(curl ... || wget ...)` 开头：极简 Alpine 没预装 curl 时会自动改用自带的 wget，不用手动装。
不放心 `curl | sh`：生成器页面有「先看脚本源码」链接，审完再跑；
也可以先 `curl -fsSLO <脚本地址>` 下载到文件、看完再 `sh 文件名`。

## 第四步：导入客户端

装完终端打印「客户端配置」段：

- **Surge**：整行复制（`名字 = vless, ...` / `名字 = masque, ...` / `名字 = trust-tunnel, ...` / `名字 = tuic-v5, ...` / `名字 = anytls, ...`），
  发到手机，Surge → 策略 → 从剪贴板导入，点测速，有延迟数字就是通了；
- **Shadowrocket / v2rayNG 等**：复制 `vless://` 分享链接导入
  （实验性，个别客户端对 xhttp/encryption 支持不全，连不上换 Surge 验证服务端）；
- **Clash/Mihomo、sing-box**：把 YAML/JSON 片段粘进配置对应位置
  （VLESS 的为实验性，需较新内核）；
- **MASQUE 的 sing-box 输出**：把打印的 outbound JSON 粘进 sing-box 配置
  `outbounds` 数组（需 sing-box 1.15+，套壳如 Hiddify 看内核版本）；
  连不上先用 Surge 验证服务端；
  v2rayN 里没有能导入的 MASQUE 格式，它的 MASQUE 是 CONNECT-IP，
  与本服务不同协议，手动填也连不上；
- **Hysteria2**：Surge 整行复制导入（`名字 = hysteria2, ...`）；
  跳跃模式的行带 `port-hopping` 与 `port-hopping-interval=30`，即每 30 秒换端口。
  另有 hysteria2:// 分享链接（v2rayN 等）、Clash YAML、sing-box JSON，
  连不上先用 Surge 验证服务端；
- **TrustTunnel 官方 App**：复制 `tt://` 深链导入（生成器填了公网 IP/域名
  才会打印；没填可按终端提示的命令手动导出）。Surge 默认行走 HTTP/2（TCP），
  另有一行带 `h3=true` 的可选行走 HTTP/3（UDP 网络好时用）；
  Surge 的 TrustTunnel 不支持 UDP 转发；连不上把终端输出与 Surge 报错发来排查；
- **TUIC**：Surge 整行复制导入（`名字 = tuic-v5, ...`）；
  行里的 `server-cert-fingerprint-sha256` 是证书指纹 pin，原样保留、不要删，
  也不要改成 skip-cert-verify。另有 tuic:// 分享链接、Clash YAML、sing-box JSON，
  连不上先核对 UDP 映射与指纹是否复制完整；
- **AnyTLS**：Surge 整行复制导入（`名字 = anytls, ...`）；
  行里的 `skip-cert-verify=true` 是因为服务端自签证书每次重启指纹变化、
  无法指纹 pin，不要删（删了连不上），但要知道这等于不验证服务端身份。
  另有 anytls:// 分享链接、Clash YAML、sing-box JSON；
  v2rayN/Xray 不支持 AnyTLS，导入不了是正常的。

VLESS 输出里 `local_http=404`、`external_http=404` 是**正常**的：
普通 GET 访问 XHTTP 路径本就返回 404，两边一致说明隧道已通；
VLESS-WS 普通 GET 访问 WS 路径返回 400（缺 Upgrade 头）同样正常，
两边一致即通。若 `external_curl_failed`，固定隧道多半是 Cloudflare
Public Hostname 没配对，回第一步核对域名与端口，等一两分钟再测；
临时隧道先看服务器上 `/var/log/cloudflared-vless-ws.log` 有没有报错。

## 常见问题

**端口被占（PORT_OCCUPIED）**：内部端口已被别的程序占用。
换一个端口重新生成命令；VLESS 固定隧道还要同步改 Cloudflare Service URL 的端口。
脚本绝不会擅自换端口或停掉你的已有服务。

**已有实例（ALREADY_EXISTS）**：之前装过（或装一半失败）。
确认不要旧配置后删掉再重跑：VLESS 删 `/opt/vless-xhttp`、VLESS-WS 删 `/opt/vless-ws` 及对应服务文件；
MASQUE 删 `/etc/volto`；TrustTunnel 删 `/opt/trusttunnel-xhttp`；Hysteria2 删 `/opt/hysteria2-forge`；TUIC 删 `/opt/tuic-forge`；AnyTLS 删 `/opt/anytls-forge`。里面有已生成的密钥/token，删了客户端配置要换新的，
不确定先改名备份。

**MASQUE 在 Alpine 上**：已支持，脚本自动走 OpenRC 手动适配分支
（官方静态二进制、自签证书、OpenRC 服务）。若报 UNSUPPORTED_INIT，
说明系统既不是 systemd 也不是 OpenRC。

**arm64 机器**：已支持，脚本按架构自动选 arm64 包。
报 UNSUPPORTED_ARCH 说明是其他架构（如 armv7、riscv），当前不支持。

**Hysteria2 跳跃模式装不上/连不上**：端口段监听需要 nftables/iptables
与 NET_ADMIN 权限，LXC 容器常被拒；NAT 单映射机器整段端口到不了服务器。
这两种情况改单端口模式。独立 IP 记得防火墙放行整段 UDP。

**测速不通**：MASQUE / Hysteria2 / TUIC 查商家面板 UDP 映射与防火墙是否放行 UDP；
AnyTLS 查 TCP 映射/放行，Surge 需 5.17.0+（iOS）才有 anytls 策略；
TrustTunnel 查 TCP 与 UDP 两个映射/放行是否齐，Surge 先用默认 HTTP/2 行（不带 `h3=true`）
走 TCP 验证；VLESS 固定隧道查 Cloudflare Tunnel 是否 Healthy、Public Hostname
域名端口对不对；VLESS-WS 临时隧道先确认域名没变（重启过就运行查看
节点信息命令刷新最新域名）；都确认配置复制完整、无多余空格换行。

**命令能转发给别人吗**：命令不含密码/token，可以。但装完打印的客户端
配置含钥匙，不要发公开群。

**怎么卸载/撤销**：用卸载脚本一行命令，见下面「卸载」一节。

## 查看节点信息（短码）

短码是机器级统一的：一台机器全部协议共用同一个短码（形如 `tf-a1b2c3`），
首次安装任一协议时生成，之后装其他协议还是这个短码，装完终端会打印它。
每个协议的配置全文按协议存到服务器本机
`/etc/tunnel-forge/nodes/<协议>.txt`（权限 0600，含密码）。
以后忘了配置、换手机要重新导入时，SSH 登录服务器，
复制生成器页面「查看节点信息」区的命令粘贴回车：
菜单里选全部一起看、或只看单个协议；记得统一短码的话
把命令末尾 `| sh` 改成 `| env CODE=tf-a1b2c3 sh`，
一次打印本机全部协议的节点信息；只看单个协议用 `| env CODE=masque sh`。
节点信息含密码，只存在服务器本机，别外发。
卸载某协议时其节点存档同步删除，统一短码还有其他协议时保留、全部卸完才删。
旧版脚本装的老节点没有存档也不怕：运行查看命令会自动检测本机已装协议，
从现有配置读回参数补档并生成统一短码，然后照常菜单/短码查看；
公网 IP 会自动探测填入（NAT 机器出站 IP 即公网入口 IP），
探测失败才用 `<server-ip>` 占位；端口为内部端口，
商家映射端口不同时需按面板手动替换，读不到的字段标注「未记录」。
已补档的旧存档若仍含 `<server-ip>`，再运行查看命令也会自动探测并更新填入。

## 卸载

打开生成器页面「卸载」区，复制那条卸载命令，SSH 粘贴回车。脚本会自动检测
这台机器装了哪些协议并列成菜单（没装的不出现），在终端输入编号选择要删的：
单选如 `1`，多选如 `1,3`，`all` 全部删，`q` 退出什么都不删。
选完先列出将删清单，输入 `yes` 才执行（输错或直接回车即取消，什么都不删）。
一个协议都没装时脚本会直接提示退出。想跳过菜单直接指定协议，把命令末尾
`| sh` 改成 `| env PROTOCOL=masque sh`（可选 `vless` / `vless-ws` / `trusttunnel` / `hysteria2` / `tuic` / `anytls` / `all`；
旧版 Snell 清理用 `PROTOCOL=snell`）。

删什么：MASQUE 停并禁用 volto 服务，删程序、`/etc/volto` 配置与证书、
日志及 volto 用户/组；VLESS 停并禁用 `vless-xhttp` 与 `cloudflared-vless`，
删 `/opt/vless-xhttp`（含配置与 Tunnel token）及日志；VLESS-WS 停并禁用
`vless-ws` 与 `cloudflared-vless-ws`，删 `/opt/vless-ws`（含配置与 token）
及日志、vlessws 用户/组；TrustTunnel 停并
禁用 `trusttunnel-xhttp` 服务，删 `/opt/trusttunnel-xhttp`（含配置与证书）
及日志、trusttunnel 用户/组（官方默认 `/opt/trusttunnel` 不动）；
Hysteria2 停并禁用 `hysteria2-forge`，删 `/opt/hysteria2-forge`
及日志、hysteria2 用户/组（官方默认 `/etc/hysteria` 不动）；
TUIC 停并禁用 `tuic-forge`，删 `/opt/tuic-forge`
及日志、tuic 用户/组；
AnyTLS 停并禁用 `anytls-forge`，删 `/opt/anytls-forge`
及日志、anytls 用户/组。
旧版 Snell（生成器已移除入口）此前装过的机器，卸载脚本仍能检测并清理
`snell-forge` 服务、`/opt/snell-forge`、日志与 snell 用户/组。
删完打印残留检查，看到 `UNINSTALL_DONE` 即完成。

不删什么：你自己另装的其他实例一律不动。还有两处要手动收尾：
VLESS 固定隧道去 Cloudflare Zero Trust 后台删除 Tunnel（及对应 DNS 记录），
临时隧道不用；
MASQUE / TrustTunnel / Hysteria2 / TUIC / AnyTLS 的 NAT 端口映射去商家面板删除。配置里有密码/密钥/token，
删了客户端配置即失效，不确定先改名备份再卸载。

## 安全须知

- Tunnel token 只在终端隐藏输入，不进命令、不进历史；谁拿到 token
  就能冒充你的隧道，泄露了去 Cloudflare 后台重置/删除重建。
- 脚本固定版本 + SHA256 校验下载文件，volto 安装器另有 release 签名校验；
  但 `curl | sh` 本身信任本仓库，先看源码再跑是你的权利。
- MASQUE / TrustTunnel / Hysteria2 / TUIC 配置行里的证书指纹是信任锚，原样保留，不要用 skip-cert-verify 代替。
- AnyTLS 是例外：服务端自签证书每次重启指纹变化、无法 pin，只能 skip-cert-verify，
  等于不验证服务端身份（中间人风险）；密码在本机 ps 可见。介意就别用 AnyTLS。
