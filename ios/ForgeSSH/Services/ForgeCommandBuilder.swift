import Foundation

/// 命令生成：逐字对齐站点生成器 site/index.html 的 generator-logic 段
/// （buildCommand / shellQuote / render 里的 env 拼接顺序与默认值）。
/// Tunnel token 永不进这里生成的命令——部署时经 SSHService 的
/// secretToken 通道单独喂给服务器（见 SSHService）。
enum ForgeCommandBuilder {
    static let rawBase = "https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/"

    /// 与站点 shellQuote 一致：单引号包裹，内部单引号转义为 '\''。
    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 与站点 buildCommand 一致：空值跳过，curl 失败 wget 兜底。
    /// env 用有序键值对，顺序与站点 render() 里对象字面量顺序相同。
    static func buildCommand(script: String, env: [(String, String)]) -> String {
        let parts = env
            .filter { !$0.1.isEmpty }
            .map { "\($0.0)=\(shellQuoted($0.1))" }
        let url = rawBase + script
        let tail = parts.isEmpty ? "sh" : "env " + parts.joined(separator: " ") + " sh"
        return "(curl -fsSL \(url) || wget -qO- \(url)) | \(tail)"
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }

    /// 站点 val() 后 `|| 默认值` 的等价：去空白，空则用默认值。
    private static func value(_ text: String, default fallback: String) -> String {
        let v = trimmed(text)
        return v.isEmpty ? fallback : v
    }

    /// 七协议安装命令。路径/UUID 的自动生成在 ForgeConfig.fillGeneratedFields
    /// 里回填（与站点把生成值写回输入框一致），这里只做拼接。
    static func deployCommand(protocolID: String, config: ForgeConfig) -> String {
        let script = ForgeCatalog.protocol(id: protocolID).script
        switch protocolID {
        case "vless":
            let p = config.vless
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "VLESS-XHTTP")),
                ("TUNNEL_DOMAIN", value(p.domain, default: "node.example.com")),
                ("INTERNAL_PORT", value(p.internalPort, default: "10000")),
                ("XHTTP_PATH", trimmed(p.path)),
                ("CLIENT_UUID", trimmed(p.uuid)),
            ])
        case "vless-ws":
            let p = config.vlessWS
            if p.mode == "quick" {
                return buildCommand(script: script, env: [
                    ("NODE_NAME", value(p.name, default: "VLESS-WS")),
                    ("TUNNEL_MODE", "quick"),
                    ("INTERNAL_PORT", value(p.internalPort, default: "10001")),
                    ("WS_PATH", trimmed(p.path)),
                    ("CLIENT_UUID", trimmed(p.uuid)),
                ])
            }
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "VLESS-WS")),
                ("TUNNEL_MODE", "fixed"),
                ("TUNNEL_DOMAIN", value(p.domain, default: "node.example.com")),
                ("INTERNAL_PORT", value(p.internalPort, default: "10001")),
                ("WS_PATH", trimmed(p.path)),
                ("CLIENT_UUID", trimmed(p.uuid)),
            ])
        case "hysteria2":
            let p = config.hysteria2
            if p.mode == "hop" {
                return buildCommand(script: script, env: [
                    ("NODE_NAME", value(p.name, default: "HY2-01")),
                    ("PORT_HOPPING", "1"),
                    ("PUBLIC_PORT_RANGE", value(p.publicRange, default: "20000-30000")),
                    ("INTERNAL_PORT_RANGE", value(p.internalRange, default: value(p.publicRange, default: "20000-30000"))),
                    ("HOP_INTERVAL", "30"),
                    ("SERVER_HOST", trimmed(p.serverHost)),
                    ("OBFS", trimmed(p.obfs)),
                ])
            }
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "HY2-01")),
                ("PUBLIC_PORT", value(p.publicPort, default: "443")),
                ("INTERNAL_PORT", value(p.internalPort, default: value(p.publicPort, default: "443"))),
                ("SERVER_HOST", trimmed(p.serverHost)),
                ("OBFS", trimmed(p.obfs)),
            ])
        case "tuic":
            let p = config.tuic
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "TUIC-01")),
                ("PUBLIC_PORT", value(p.publicPort, default: "443")),
                ("INTERNAL_PORT", value(p.internalPort, default: value(p.publicPort, default: "443"))),
                ("SERVER_HOST", trimmed(p.serverHost)),
            ])
        case "anytls":
            let p = config.anytls
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "ANYTLS-01")),
                ("PUBLIC_PORT", value(p.publicPort, default: "443")),
                ("INTERNAL_PORT", value(p.internalPort, default: value(p.publicPort, default: "443"))),
                ("SERVER_HOST", trimmed(p.serverHost)),
            ])
        case "trusttunnel":
            let p = config.trusttunnel
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "TT-01")),
                ("USERNAME", value(p.username, default: "surge")),
                ("PUBLIC_PORT", value(p.publicPort, default: "443")),
                ("INTERNAL_PORT", value(p.internalPort, default: value(p.publicPort, default: "443"))),
                ("SERVER_HOST", trimmed(p.serverHost)),
            ])
        default: // masque
            let p = config.masque
            return buildCommand(script: script, env: [
                ("NODE_NAME", value(p.name, default: "MASQUE-01")),
                ("MASQUE_USERNAME", value(p.username, default: "surge")),
                ("PUBLIC_PORT", value(p.publicPort, default: "443")),
                ("INTERNAL_PORT", value(p.internalPort, default: value(p.publicPort, default: "443"))),
                ("SERVER_HOST", trimmed(p.serverHost)),
            ])
        }
    }

    /// 查看节点：code 为协议 id / all / 统一短码 tf-xxxxxx。
    /// 与站点 buildInfoCommand 一致（无参菜单版 App 里不用，必须带参非交互）。
    static func infoCommand(code: String) -> String {
        buildCommand(script: "info.sh", env: [("CODE", code)])
    }

    /// 卸载：指定协议（或 all）非交互执行。
    /// 站点版靠终端菜单 + 输入 yes 确认；App 里已做二次确认弹窗，
    /// 这里带 FORCE=1 跳过脚本内的终端确认（uninstall.sh 支持）。
    static func uninstallCommand(protocolID: String) -> String {
        buildCommand(script: "uninstall.sh", env: [
            ("PROTOCOL", protocolID),
            ("FORCE", "1"),
        ])
    }

    static func randomHex(bytes: Int) -> String {
        (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }
}
