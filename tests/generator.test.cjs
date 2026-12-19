// 生成器命令拼接自测：从 site/index.html 抽取 generator-logic 段在 node 里验证。
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const html = fs.readFileSync(path.join(__dirname, "..", "site", "index.html"), "utf8");
const m = html.match(/\/\* === generator-logic-start[\s\S]*?=== generator-logic-end === \*\//);
assert(m, "index.html 里找不到 generator-logic 段");
const { buildCommand, buildUninstallCommand, shellQuote, randomUuid } = new Function(
  m[0] + "\nreturn { buildCommand, buildUninstallCommand, shellQuote, randomUuid };"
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
for (const p of ["masque", "vless", "trusttunnel", "all"]) {
  assert.strictEqual(
    buildUninstallCommand(p),
    "(curl -fsSL https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh" +
      " || wget -qO- https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/uninstall.sh)" +
      " | env PROTOCOL='" + p + "' sh"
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

// UUID 格式
assert(/^[0-9a-f-]{36}$/.test(randomUuid()), "UUID 格式不对");

console.log("generator tests PASS");
