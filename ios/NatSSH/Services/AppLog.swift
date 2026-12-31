import Foundation
import Combine

// MARK: - App 日志（结构化、脱敏、本机存储）
//
// 只收：时间、分类、级别、操作、服务器名、成败、错误码、耗时、App 版本。
// 不收：密码/Key/令牌/私钥、节点链接、命令原文、聊天内容、服务器地址。
// 写入前每个文本字段都过 AISecretRedactor 脱敏并截断、去换行；
// 错误只存错误码（HTTP 状态 / NSError domain+code / 错误类型名），
// 不存错误原文（原文可能带地址、回显内容）。
// 本机 UserDefaults 存最近 500 条，纳入备份与恢复；设置页可查看/导出/清空。

enum AppLogCategory: String, Codable, CaseIterable, Identifiable {
    case ssh        // SSH / 部署
    case ai         // AI / MCP
    case backup     // 备份 / 导入
    case app        // App 异常

    var id: String { rawValue }
    var titleKey: String { "applog.cat.\(rawValue)" }
    var icon: String {
        switch self {
        case .ssh: return "terminal"
        case .ai: return "bubble.left.and.bubble.right"
        case .backup: return "externaldrive"
        case .app: return "exclamationmark.triangle"
        }
    }
}

enum AppLogLevel: String, Codable, CaseIterable, Identifiable {
    case info
    case warning
    case error

    var id: String { rawValue }
    var titleKey: String { "applog.level.\(rawValue)" }
}

struct AppLogEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var date: Date
    var category: AppLogCategory
    var level: AppLogLevel
    /// 操作码（稳定标识，显示时按语言查 applog.op.<码>，查不到显示码本身）
    var operation: String
    var serverName: String?
    /// true 成功 / false 失败 / nil 不适用
    var success: Bool?
    var errorCode: String?
    var durationMs: Int?
    var appVersion: String
}

enum AppLogSanitizer {
    /// 脱敏 + 去换行 + 截断。空串返回 nil。
    static func clean(_ text: String?, limit: Int = 120) -> String? {
        guard let text else { return nil }
        let redacted = AISecretRedactor.redacted(text)
        let oneLine = redacted
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !oneLine.isEmpty else { return nil }
        return String(oneLine.prefix(limit))
    }
}

final class AppLogStore: ObservableObject {
    static let shared = AppLogStore()
    static let storageKey = "appLog.entries.v1"
    static let maxEntries = 500

    /// 给界面看的镜像（主线程更新）；真实数据在 storedEntries，锁保护。
    @Published private(set) var entries: [AppLogEntry] = []

    private let lock = NSLock()
    private var storedEntries: [AppLogEntry] = []
    /// 变更序号：publish 乱序到达主线程时丢弃旧快照，不让界面回退到旧日志
    private var mutationGeneration = 0
    private var publishedGeneration = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([AppLogEntry].self, from: data) {
            storedEntries = Array(decoded.suffix(Self.maxEntries))
            entries = storedEntries
        }
    }

    /// 线程安全快照（按时间正序）。
    func snapshot() -> [AppLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return storedEntries
    }

    @discardableResult
    func record(category: AppLogCategory, level: AppLogLevel, operation: String,
                serverName: String? = nil, success: Bool? = nil,
                errorCode: String? = nil, durationMs: Int? = nil,
                date: Date = Date()) -> AppLogEntry {
        let entry = AppLogEntry(
            id: UUID(), date: date, category: category, level: level,
            operation: AppLogSanitizer.clean(operation, limit: 64) ?? "unknown",
            serverName: AppLogSanitizer.clean(serverName),
            success: success,
            errorCode: AppLogSanitizer.clean(errorCode, limit: 80),
            durationMs: durationMs.map { max(0, $0) },
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"]
                as? String ?? "")
        lock.lock()
        // 状态探测每轮轮询一次：同一类（分类+操作+服务器+错误码）失败
        // 5 分钟内只记一条，免得离线服务器把 500 条上限刷满、挤掉其它日志。
        // 按类查窗口内任意一条，不只看最后一条——多台服务器/其它日志
        // 交错写入时只看尾条会漏去重，照样刷满。
        if operation == "ssh.status", success == false,
           let duplicate = storedEntries.last(where: {
               $0.category == category && $0.operation == operation
                   && $0.serverName == entry.serverName
                   && $0.errorCode == entry.errorCode
                   && $0.success == false
                   && abs(date.timeIntervalSince($0.date)) < 300
           }) {
            lock.unlock()
            return duplicate
        }
        storedEntries.append(entry)
        if storedEntries.count > Self.maxEntries {
            storedEntries.removeFirst(storedEntries.count - Self.maxEntries)
        }
        let snapshot = storedEntries
        // 持锁持久化（串行化）：并发 record/clear/reload 的落盘顺序
        // 与内存顺序一致，不会出现旧快照后落盘盖掉新日志、
        // clear 后被在途 persist 复活、恢复后被旧 persist 盖回。
        persist(snapshot)
        mutationGeneration += 1
        let generation = mutationGeneration
        lock.unlock()
        publish(snapshot, generation: generation)
        return entry
    }

    /// 备份恢复后热刷新：重读 defaults 里的日志条目。
    func reloadFromDefaults() {
        // 读 defaults 与换内存同锁：不和在途 persist 交错，
        // 读到的要么是恢复后的新值，要么 persist 已先落盘完毕。
        lock.lock()
        var loaded: [AppLogEntry] = []
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([AppLogEntry].self, from: data) {
            loaded = Array(decoded.suffix(Self.maxEntries))
        }
        storedEntries = loaded
        mutationGeneration += 1
        let generation = mutationGeneration
        lock.unlock()
        publish(loaded, generation: generation)
    }

    func clear() {
        lock.lock()
        storedEntries = []
        defaults.removeObject(forKey: Self.storageKey)
        mutationGeneration += 1
        let generation = mutationGeneration
        lock.unlock()
        publish([], generation: generation)
    }

    /// 调用方必须持 lock（串行持久化，见 record）。
    private func persist(_ snapshot: [AppLogEntry]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func publish(_ snapshot: [AppLogEntry], generation: Int) {
        let apply = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stale = generation < self.publishedGeneration
            if !stale { self.publishedGeneration = generation }
            self.lock.unlock()
            if !stale { self.entries = snapshot }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    // MARK: - 导出（纯文本，导出前再脱敏一遍）

    func exportText(language: AppLanguage) -> String {
        let formatter = ISO8601DateFormatter()
        var lines = [L10n.t("applog.exportHeader", language)]
        for entry in snapshot() {
            var parts = [
                formatter.string(from: entry.date),
                L10n.t(entry.level.titleKey, language),
                L10n.t(entry.category.titleKey, language),
                Self.operationTitle(entry.operation, language: language),
            ]
            if let serverName = entry.serverName {
                parts.append("\(L10n.t("applog.server", language)): \(serverName)")
            }
            if let success = entry.success {
                parts.append(L10n.t(success ? "applog.success" : "applog.failure",
                                    language))
            }
            if let errorCode = entry.errorCode {
                parts.append("\(L10n.t("applog.errorCode", language)): \(errorCode)")
            }
            if let durationMs = entry.durationMs {
                parts.append("\(durationMs) ms")
            }
            if !entry.appVersion.isEmpty {
                parts.append("v\(entry.appVersion)")
            }
            lines.append(parts.joined(separator: " | "))
        }
        return AISecretRedactor.redacted(lines.joined(separator: "\n"))
    }

    static func operationTitle(_ operation: String, language: AppLanguage) -> String {
        let key = "applog.op.\(operation)"
        let title = L10n.t(key, language)
        return title == key ? operation : title
    }

    /// 错误只留码：HTTP 状态优先，其次 NSError domain+code，
    /// 再其次错误类型名。不存错误原文。
    static func errorCode(for error: Error) -> String {
        let message = error.localizedDescription
        if let range = message.range(
            of: #"(?i)\bHTTP\s*([1-5][0-9][0-9])\b"#,
            options: .regularExpression) {
            let digits = message[range].filter { $0.isNumber }
            if digits.count == 3 { return "HTTP \(digits)" }
        }
        let nsError = error as NSError
        // AIClientError/AIMCPError 等自有错误桥接后 domain 是模块名、
        // code 恒为 1，没有区分度，只报类型名。
        if nsError.code != 1 || nsError.domain.hasPrefix("NS")
            || nsError.domain.contains("CFNetwork") {
            return AppLogSanitizer.clean(
                "\(nsError.domain) \(nsError.code)", limit: 80)
                ?? String(describing: type(of: error))
        }
        return String(describing: type(of: error))
    }

    static func durationMs(since start: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(start) * 1000))
    }
}

/// 埋点入口：一行调用，失败不影响主流程。
enum AppLog {
    static func record(_ category: AppLogCategory, _ level: AppLogLevel,
                       operation: String, serverName: String? = nil,
                       success: Bool? = nil, errorCode: String? = nil,
                       durationMs: Int? = nil) {
        AppLogStore.shared.record(
            category: category, level: level, operation: operation,
            serverName: serverName, success: success,
            errorCode: errorCode, durationMs: durationMs)
    }

    static func success(_ category: AppLogCategory, operation: String,
                        serverName: String? = nil, since start: Date? = nil) {
        record(category, .info, operation: operation, serverName: serverName,
               success: true,
               durationMs: start.map { AppLogStore.durationMs(since: $0) })
    }

    static func failure(_ category: AppLogCategory, operation: String,
                        serverName: String? = nil, error: Error,
                        since start: Date? = nil, level: AppLogLevel = .error) {
        record(category, level, operation: operation, serverName: serverName,
               success: false, errorCode: AppLogStore.errorCode(for: error),
               durationMs: start.map { AppLogStore.durationMs(since: $0) })
    }
}
