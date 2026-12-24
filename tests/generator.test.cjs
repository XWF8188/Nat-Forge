// 生成器命令拼接自测：从 site/index.html 抽取 generator-logic 段在 node 里验证。
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const html = fs.readFileSync(path.join(__dirname, "..", "site", "index.html"), "utf8");
const m = html.match(/\/\* === generator-logic-start[\s\S]*?=== generator-logic-end === \*\//);
assert(m, "index.html 里找不到 generator-logic 段");
const { buildCommand, buildUninstallCommand, buildInfoCommand, shellQuote, randomUuid, PROTOCOL_GROUPS, PROTOCOLS } = new Function(
  m[0] + "\nreturn { buildCommand, buildUninstallCommand, buildInfoCommand, shellQuote, randomUuid, PROTOCOL_GROUPS, PROTOCOLS };"
)();

// 基本拼接
let cmd = buildCommand("vless-xhttp.sh", {
  NODE_NAME: "NL-01",
  TUNNEL_DOMAIN: "node.example.com",
  INTERNAL_PORT: "10000",
  XHTTP_PATH: "/xhttp-abc123",
  CLIENT_UUID: "11111111-2222-4333-8444-555555555555",
});
assert.strictEqual(
  cmd,
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-xhttp.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-xhttp.sh)" +
    " | env NODE_NAME='NL-01' TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT='10000'" +
    " XHTTP_PATH='/xhttp-abc123' CLIENT_UUID='11111111-2222-4333-8444-555555555555' sh"
);

// 空值跳过（SERVER_HOST 留空不进命令）
cmd = buildCommand("masque.sh", { NODE_NAME: "M", SERVER_HOST: "", PUBLIC_PORT: "443" });
assert(!cmd.includes("SERVER_HOST"), "空值不应进命令");

// shell 注入转义：单引号、分号、命令替换都必须被单引号包住
const evil = "a'; rm -rf /; echo $(id) `whoami`";
cmd = buildCommand("masque.sh", { NODE_NAME: evil });
assert.strictEqual(shellQuote(evil), "'a'\\''; rm -rf /; echo $(id) `whoami`'");
assert(cmd.includes("NODE_NAME='a'\\''; rm -rf /;"), "注入内容未正确转义: " + cmd);
// 转义后整条命令里不应出现未被引号保护的 ; rm
assert(!/[^'] ; rm/.test(cmd.replace(/'\\''/g, "")), "疑似未转义注入");

// 卸载命令：无参 = 自适应菜单（不带 PROTOCOL），带 wget 兜底
assert.strictEqual(
  buildUninstallCommand(),
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh) | sh"
);
// 指定协议非交互：四档 + 旧版 Snell 清理都走 uninstall.sh + PROTOCOL
for (const p of ["masque", "vless", "vless-ws", "trusttunnel", "hysteria2", "tuic", "anytls", "snell", "all"]) {
  assert.strictEqual(
    buildUninstallCommand(p),
    "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh" +
      " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh)" +
      " | env PROTOCOL='" + p + "' sh"
  );
}

// 查看节点信息命令：无参 = 菜单，带统一短码打印全部 / 协议名只看单个，带 wget 兜底
assert.strictEqual(
  buildInfoCommand(),
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh) | sh"
);
for (const c of ["tf-a1b2c3", "all", "masque", "vless-ws", "tuic", "anytls"]) {
  assert.strictEqual(
    buildInfoCommand(c),
    "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh" +
      " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh)" +
      " | env CODE='" + c + "' sh"
  );
}

// VLESS-WS 命令拼接：固定隧道（token 不进命令）与临时隧道（免域名/token）
cmd = buildCommand("vless-ws.sh", {
  NODE_NAME: "VLESS-WS",
  TUNNEL_MODE: "fixed",
  TUNNEL_DOMAIN: "node.example.com",
  INTERNAL_PORT: "10001",
  WS_PATH: "/ws-abc123",
  CLIENT_UUID: "11111111-2222-4333-8444-555555555555",
});
assert.strictEqual(
  cmd,
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-ws.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/vless-ws.sh)" +
    " | env NODE_NAME='VLESS-WS' TUNNEL_MODE='fixed' TUNNEL_DOMAIN='node.example.com'" +
    " INTERNAL_PORT='10001' WS_PATH='/ws-abc123'" +
    " CLIENT_UUID='11111111-2222-4333-8444-555555555555' sh"
);
assert(!cmd.includes("TUNNEL_TOKEN"), "VLESS-WS token 不应进命令");
cmd = buildCommand("vless-ws.sh", {
  NODE_NAME: "VLESS-WS",
  TUNNEL_MODE: "quick",
  INTERNAL_PORT: "10001",
  WS_PATH: "/ws-abc123",
  CLIENT_UUID: "11111111-2222-4333-8444-555555555555",
});
assert(cmd.includes("install/vless-ws.sh") && cmd.includes("TUNNEL_MODE='quick'"), "vless-ws quick 拼接不对: " + cmd);
assert(!cmd.includes("TUNNEL_DOMAIN") && !cmd.includes("TUNNEL_TOKEN"), "quick 模式不应带域名/token: " + cmd);

// TrustTunnel 命令拼接（与生成器表单字段一致）
cmd = buildCommand("trusttunnel.sh", {
  NODE_NAME: "TT-01",
  USERNAME: "surge",
  PUBLIC_PORT: "443",
  INTERNAL_PORT: "443",
  SERVER_HOST: "203.0.113.10",
});
assert.strictEqual(
  cmd,
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/trusttunnel.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/trusttunnel.sh)" +
    " | env NODE_NAME='TT-01' USERNAME='surge' PUBLIC_PORT='443' INTERNAL_PORT='443'" +
    " SERVER_HOST='203.0.113.10' sh"
);

// Hysteria2 命令拼接：单端口与端口跳跃（30 秒）
cmd = buildCommand("hysteria2.sh", {
  NODE_NAME: "HY2-01", PUBLIC_PORT: "443", INTERNAL_PORT: "443", SERVER_HOST: "203.0.113.10",
});
assert(cmd.includes("install/hysteria2.sh") && cmd.includes("PUBLIC_PORT='443'"), "hy2 单端口拼接不对: " + cmd);
cmd = buildCommand("hysteria2.sh", {
  NODE_NAME: "HY2-01", PORT_HOPPING: "1",
  PUBLIC_PORT_RANGE: "20000-30000", INTERNAL_PORT_RANGE: "20000-30000", HOP_INTERVAL: "30",
});
assert(cmd.includes("PORT_HOPPING='1'") && cmd.includes("PUBLIC_PORT_RANGE='20000-30000'") &&
  cmd.includes("HOP_INTERVAL='30'"), "hy2 跳跃拼接不对: " + cmd);

// AnyTLS 命令拼接（TCP 栏；密码不进命令，服务器自动生成）
cmd = buildCommand("anytls.sh", {
  NODE_NAME: "ANYTLS-01", PUBLIC_PORT: "443", INTERNAL_PORT: "443", SERVER_HOST: "203.0.113.10",
});
assert.strictEqual(
  cmd,
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/anytls.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/anytls.sh)" +
    " | env NODE_NAME='ANYTLS-01' PUBLIC_PORT='443' INTERNAL_PORT='443'" +
    " SERVER_HOST='203.0.113.10' sh"
);
assert(!cmd.includes("PASSWORD"), "AnyTLS 密码不应进命令");

// TUIC 命令拼接（UDP 栏；UUID/密码不进命令，服务器自动生成）
cmd = buildCommand("tuic.sh", {
  NODE_NAME: "TUIC-01", PUBLIC_PORT: "443", INTERNAL_PORT: "443", SERVER_HOST: "203.0.113.10",
});
assert.strictEqual(
  cmd,
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/tuic.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/tuic.sh)" +
    " | env NODE_NAME='TUIC-01' PUBLIC_PORT='443' INTERNAL_PORT='443'" +
    " SERVER_HOST='203.0.113.10' sh"
);
assert(!cmd.includes("PASSWORD") && !cmd.includes("UUID"), "TUIC UUID/密码不应进命令");

// UUID 格式
assert(/^[0-9a-f-]{36}$/.test(randomUuid()), "UUID 格式不对");

// 传输层分区：UDP / TCP 两组，每协议只出现一次且 group 合法
assert.deepStrictEqual(PROTOCOL_GROUPS.map((g) => g.id), ["udp", "tcp"]);
const groupIds = new Set(PROTOCOL_GROUPS.map((g) => g.id));
const seen = new Set();
for (const pr of PROTOCOLS) {
  assert(groupIds.has(pr.group), pr.id + " 的 group 不在分区表里");
  assert(!seen.has(pr.id), pr.id + " 重复出现");
  seen.add(pr.id);
  assert(pr.script.endsWith(".sh") && pr.name && pr.transport, pr.id + " 数据不完整");
}
const byId = Object.fromEntries(PROTOCOLS.map((pr) => [pr.id, pr]));
assert.strictEqual(byId.masque.group, "udp");
assert.strictEqual(byId.vless.group, "tcp");
assert.strictEqual(byId["vless-ws"].group, "tcp");
assert.strictEqual(byId["vless-ws"].transport, "TCP");
assert.strictEqual(byId["vless-ws"].script, "vless-ws.sh");
assert.strictEqual(PROTOCOLS.length, 7);
assert(html.includes('id="form-vless-ws"'), "缺少 VLESS-WS 表单");
assert(html.includes("VLESS + WS + Cloudflare Tunnel"), "兼容表缺少 VLESS-WS 行");
// TrustTunnel 双栈只放一处（UDP 组）并标注双栈
assert.strictEqual(byId.trusttunnel.group, "udp");
assert(byId.trusttunnel.transport.includes("双栈") && byId.trusttunnel.dual);
assert.strictEqual(byId.hysteria2.group, "udp");
assert.strictEqual(byId.hysteria2.script, "hysteria2.sh");
assert.strictEqual(byId.anytls.group, "tcp");
assert.strictEqual(byId.anytls.transport, "TCP");
assert.strictEqual(byId.anytls.script, "anytls.sh");
assert.strictEqual(byId.tuic.group, "udp");
assert.strictEqual(byId.tuic.transport, "UDP");
assert.strictEqual(byId.tuic.script, "tuic.sh");
assert(html.includes('id="form-tuic"'), "缺少 TUIC 表单");
assert(html.includes("TUIC"), "兼容表缺少 TUIC 行");
assert(html.includes('id="form-anytls"'), "缺少 AnyTLS 表单");
assert(html.includes("AnyTLS"), "兼容表缺少 AnyTLS 行");

// 自适应布局钩子：桌面左右分栏 + 右侧 sticky，协议卡自动换行，手机两列紧凑卡
for (const hook of [
  'class="generator-layout"',
  'class="generator-main"',
  'class="generator-side"',
  "grid-template-columns:repeat(auto-fit,minmax(12rem,1fr))",
  "position:sticky",
  "grid-template-columns:repeat(2,minmax(0,1fr))",
]) {
  assert(html.includes(hook), "缺少自适应布局钩子: " + hook);
}
// 生成器在三步说明之前，打开页面先看到选协议与命令
assert(html.indexOf('class="generator-section"') < html.indexOf('class="steps-section"'));

console.log("generator tests PASS");

// Snell 已从生成器移除（卸载清理保留在 uninstall.sh，不在协议列表）
assert.ok(!PROTOCOLS.some((p) => p.id === "snell"));

// AnyTLS 接入卸载与 info（自适应检测 / PROTOCOL / CODE / 补档）
const uninstallSh = fs.readFileSync(path.join(__dirname, "..", "install", "uninstall.sh"), "utf8");
assert(uninstallSh.includes("/opt/anytls-forge"), "uninstall 未检测 AnyTLS");
assert(uninstallSh.includes("anytls-forge"), "uninstall 未含 anytls 服务");
const infoSh = fs.readFileSync(path.join(__dirname, "..", "install", "info.sh"), "utf8");
assert(infoSh.includes("backfill_anytls"), "info 未含 AnyTLS 补档");
assert(infoSh.includes("anytls"), "info 未含 anytls 入口");
// TUIC 接入卸载与 info（自适应检测 / PROTOCOL / CODE / 补档）
assert(uninstallSh.includes("/opt/tuic-forge"), "uninstall 未检测 TUIC");
assert(uninstallSh.includes("tuic-forge"), "uninstall 未含 tuic 服务");
assert(infoSh.includes("backfill_tuic"), "info 未含 TUIC 补档");
assert(infoSh.includes("tuic"), "info 未含 tuic 入口");
const tuicSh = fs.readFileSync(path.join(__dirname, "..", "install", "tuic.sh"), "utf8");
assert(tuicSh.includes("v2.4.0"), "tuic.sh 未固定版本");
assert(tuicSh.includes("tuic-v5"), "tuic.sh Surge 行缺 tuic-v5");
assert(tuicSh.includes("server-cert-fingerprint-sha256"), "tuic.sh Surge 行缺证书指纹 pin");
assert(tuicSh.includes("tf_save_node tuic"), "tuic.sh 未接入统一短码存档");
// VLESS-WS 接入卸载与 info（自适应检测 / PROTOCOL / CODE / 补档 / quick 域名刷新）
assert(uninstallSh.includes("/opt/vless-ws"), "uninstall 未检测 VLESS-WS");
assert(uninstallSh.includes("cloudflared-vless-ws"), "uninstall 未含 cloudflared-vless-ws 服务");
assert(infoSh.includes("backfill_vless_ws"), "info 未含 VLESS-WS 补档");
assert(infoSh.includes("vless-ws"), "info 未含 vless-ws 入口");
assert(infoSh.includes("trycloudflare"), "info 未含 quick 域名日志刷新");
const vlessWsSh = fs.readFileSync(path.join(__dirname, "..", "install", "vless-ws.sh"), "utf8");
assert(vlessWsSh.includes("v26.11.9") && vlessWsSh.includes("2026.12.2"), "vless-ws.sh 未固定版本");
assert(vlessWsSh.includes("ws=true") && vlessWsSh.includes("encryption="), "vless-ws.sh Surge 行缺 ws/encryption");
assert(vlessWsSh.includes("trycloudflare.com"), "vless-ws.sh 缺临时隧道域名抓取");
assert(vlessWsSh.includes("tf_save_node vless-ws"), "vless-ws.sh 未接入统一短码存档");
const anytlsSh = fs.readFileSync(path.join(__dirname, "..", "install", "anytls.sh"), "utf8");
assert(anytlsSh.includes("v0.0.13"), "anytls.sh 未固定版本");
assert(anytlsSh.includes("skip-cert-verify=true"), "anytls.sh Surge 行缺 skip-cert-verify");
assert(anytlsSh.includes("tf_save_node anytls"), "anytls.sh 未接入统一短码存档");

// 显示模式：日间/夜间/跟随系统，默认跟随系统并记住选择
for (const hook of [
  'data-theme="auto"',
  'data-theme-choice="light"',
  'data-theme-choice="dark"',
  'data-theme-choice="auto"',
  "prefers-color-scheme:dark",
  "localStorage.getItem('tf-theme')",
  "localStorage.setItem('tf-theme',t)",
]) {
  assert(html.includes(hook), "缺少显示模式钩子: " + hook);
}
