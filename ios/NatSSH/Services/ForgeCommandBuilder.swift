import Foundation

/// 命令生成：逐字对齐站点生成器 site/index.html 的 generator-logic 段
/// （buildCommand / shellQuote / render 里的 env 拼接顺序与默认值）。
/// Tunnel token 永不进这里生成的命令——部署时经 SSHService 的
/// secretToken 通道单独喂给服务器（见 SSHService）。
enum ForgeCommandBuilder {
    static let rawBase = "https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/"

    /// 与站点 shellQuote 一致：单引号包裹，内部单引号转义为 '\''。
    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// env 拼接与站点 buildCommand 一致（空值跳过、顺序相同），
    /// 但执行形态改为先下载到临时文件再 sh 执行：旧管道形态在脚本
    /// 提前 die（如 ALREADY_EXISTS）时会因管道关闭报 curl (23) 噪音，
    /// 且 wget 兜底会重复下载。与站点生成器命令的差异仅此执行形态，
    /// env 参数逐字相同；临时文件用后删除，退出码透传脚本本身。
    static func buildCommand(script: String, env: [(String, String)]) -> String {
        let parts = env
            .filter { !$0.1.isEmpty }
            .map { "\($0.0)=\(shellQuoted($0.1))" }
        let url = rawBase + script
        let run = parts.isEmpty ? "sh \"$f\"" : "env " + parts.joined(separator: " ") + " sh \"$f\""
        return "f=$(mktemp /tmp/natforge.XXXXXX) || exit 1; "
            + "(curl -fsSL \(url) -o \"$f\" || wget -qO \"$f\" \(url)); rc=$?; "
            + "if [ $rc -eq 0 ]; then \(run); rc=$?; fi; rm -f \"$f\"; exit $rc"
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

/// 节点配置行提取：双通道逐行提取——Surge 策略行（名称 = 类型, 整行，
/// MASQUE 只有这种形态）与 URI 分享链接。空地址（scheme 后无内容，
/// 如 tt://、hysteria2://）必须过滤；去重保序。
enum NodeLineExtractor {
    private static let linkSchemes = [
        "tt://", "vless://", "hysteria2://", "hy2://", "tuic://", "anytls://",
    ]
    private static let surgeTypes = [
        "masque", "trust-tunnel", "hysteria2", "tuic-v5", "vless", "anytls",
    ]

    static func extract(from text: String) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if let surge = surgeLine(line) {
                if seen.insert(surge).inserted { found.append(surge) }
                continue
            }
            for link in links(in: line) where seen.insert(link).inserted {
                found.append(link)
            }
        }
        return found
    }

    /// Surge 策略行：名称 = 类型, ... 整行保留（名称可含中文/连字符）。
    private static func surgeLine(_ line: String) -> String? {
        for type in surgeTypes {
            for marker in [" = \(type),", "=\(type),"] {
                if let range = line.range(of: marker) {
                    let name = line[..<range.lowerBound]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    // 名称非空且不含 scheme/等号，避免把说明文字误认成策略行
                    guard !name.isEmpty, !name.contains("://"),
                          !name.contains("=") else { continue }
                    return line
                }
            }
        }
        return nil
    }

    /// 一行内的全部 URI 链接：取到空白/引号/尖括号为止，
    /// tt 长 base64（+/=）与 vless extra（{}| 等）不截断。
    private static func links(in line: String) -> [String] {
        var result: [String] = []
        var searchStart = line.startIndex
        while searchStart < line.endIndex {
            var best: (scheme: String, range: Range<String.Index>)?
            for scheme in linkSchemes {
                if let range = line.range(of: scheme, range: searchStart..<line.endIndex),
                   best == nil || range.lowerBound < best!.range.lowerBound {
                    best = (scheme, range)
                }
            }
            guard let hit = best else { break }
            var end = hit.range.upperBound
            while end < line.endIndex,
                  !" \t\r\n<>".contains(line[end]) {
                end = line.index(after: end)
            }
            var link = String(line[hit.range.lowerBound..<end])
            while let last = link.last, "，。；、,.);".contains(last) {
                link.removeLast()
            }
            while link.hasSuffix("]"),
                  link.filter({ $0 == "]" }).count > link.filter({ $0 == "[" }).count {
                link.removeLast()
            }
            if isUsableLink(link, scheme: hit.scheme) {
                result.append(link)
            }
            searchStart = end > hit.range.lowerBound ? end : hit.range.upperBound
        }
        return result
    }

    /// scheme 后须有实际内容：含字母数字，且带 @（凭据）、.（主机）
    /// 或 ? 后有参数（如 tt://?AAEC... 深链）。空地址过滤。
    static func isUsableLink(_ candidate: String, scheme: String) -> Bool {
        let rest = String(candidate.dropFirst(scheme.count))
        guard rest.count >= 4, rest.contains(where: { $0.isLetter || $0.isNumber }) else {
            return false
        }
        if rest.contains("@") || rest.contains(".") { return true }
        if let q = rest.firstIndex(of: "?") {
            return rest[rest.index(after: q)...].contains { $0.isLetter || $0.isNumber }
        }
        return false
    }

    /// 给配置行生成注释：Surge 行取 = 前名称与类型；链接取协议 · 节点名。
    static func annotate(_ link: String) -> String {
        if let surge = surgeLine(link),
           let eq = surge.range(of: "=") {
            let name = surge[..<eq.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let type = surge[eq.upperBound...]
                .split(separator: ",").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return type.isEmpty ? name : "\(type) · \(name)"
        }
        let scheme = link.components(separatedBy: "://").first ?? ""
        let name = link.components(separatedBy: "#").dropFirst().joined(separator: "#")
            .removingPercentEncoding ?? ""
        return name.isEmpty ? scheme : "\(scheme) · \(name)"
    }
}

/// RunLogView 沿用 Argo 的 LinkExtractor 名字，实现为 Nat 节点行提取。
typealias LinkExtractor = NodeLineExtractor

/// 已装过判定：结构化标记行（整行以 ERROR ALREADY_EXISTS 开头）
/// + 专用退出码 3 双条件。日志任意位置含子串（如节点名/说明文字）
/// 不触发中性提示，避免把真故障误报成已部署。
enum AlreadyInstalledDetector {
    static func isAlreadyInstalled(log: String, exitCode: Int?) -> Bool {
        guard exitCode == 3 else { return false }
        return log.split(separator: "\n").contains { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            return line == "ERROR ALREADY_EXISTS"
                || line.hasPrefix("ERROR ALREADY_EXISTS ")
        }
    }
}
