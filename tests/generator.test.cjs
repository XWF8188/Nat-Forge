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
// 指定协议非交互：四档都走 uninstall.sh + PROTOCOL
for (const p of ["masque", "vless", "trusttunnel", "hysteria2", "snell", "all"]) {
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
for (const c of ["tf-a1b2c3", "all", "masque", "snell"]) {
  assert.strictEqual(
    buildInfoCommand(c),
    "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh" +
      " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/info.sh)" +
      " | env CODE='" + c + "' sh"
  );
}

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

// Snell v6 命令拼接（TCP 栏，mode 带进命令）
cmd = buildCommand("snell.sh", {
  NODE_NAME: "SNELL-01", PUBLIC_PORT: "443", INTERNAL_PORT: "443",
  SERVER_HOST: "203.0.113.10", MODE: "default",
});
assert.strictEqual(
  cmd,
  "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/snell.sh" +
    " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/snell.sh)" +
    " | env NODE_NAME='SNELL-01' PUBLIC_PORT='443' INTERNAL_PORT='443'" +
    " SERVER_HOST='203.0.113.10' MODE='default' sh"
);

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
// TrustTunnel 双栈只放一处（UDP 组）并标注双栈
assert.strictEqual(byId.trusttunnel.group, "udp");
assert(byId.trusttunnel.transport.includes("双栈") && byId.trusttunnel.dual);
assert.strictEqual(byId.hysteria2.group, "udp");
assert.strictEqual(byId.hysteria2.script, "hysteria2.sh");
assert.strictEqual(byId.snell.group, "tcp");
assert.strictEqual(byId.snell.script, "snell.sh");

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
