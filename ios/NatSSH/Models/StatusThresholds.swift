import Foundation

/// 状态圆环的三个指标（服务器卡与部署页共用同一套阈值）。
enum StatusMetric: String, CaseIterable {
    case cpu
    case memory
    case disk

    /// 默认黄线：占用达到黄线开始变黄提醒。
    var defaultYellow: Int {
        switch self {
        case .cpu: return 70
        case .memory: return 75
        case .disk: return 80
        }
    }

    /// 默认红线：占用达到红线变红警告。
    var defaultRed: Int { 90 }

    var yellowKey: String { "statusThresholds.\(rawValue).yellow" }
    var redKey: String { "statusThresholds.\(rawValue).red" }
}

/// 阈值判定结果：低于黄线正常、黄线到红线之间偏高、达到红线警告。
enum StatusLevel: Equatable {
    case normal
    case warning
    case critical
}

/// 状态阈值纯逻辑：判定、校验与 UserDefaults 键。
/// 不变量：0 ≤ 黄线 < 红线 ≤ 100。设置页拖动时靠 settingYellow/settingRed
/// 把另一条线自动让开，存储值被改坏时靠 normalized 兜底，判定永远不崩。
enum StatusThresholds {
    /// 总开关的 UserDefaults 键（默认开，关掉恢复固定色）。
    static let enabledKey = "statusThresholds.enabled"

    /// 占用百分比 → 等级。恰好等于黄线算偏高，恰好等于红线算警告。
    static func level(percent: Double, yellow: Int, red: Int) -> StatusLevel {
        let pair = normalized(yellow: yellow, red: red)
        if percent >= Double(pair.red) { return .critical }
        if percent >= Double(pair.yellow) { return .warning }
        return .normal
    }

    /// 把任意一对存量值修回不变量：先钳到 0...100，再保证黄线 < 红线
    /// （黄线 ≥ 红线时以红线为准，黄线退到红线下一格）。
    static func normalized(yellow: Int, red: Int) -> (yellow: Int, red: Int) {
        let r = min(max(red, 1), 100)
        let y = min(max(yellow, 0), r - 1)
        return (y, r)
    }

    /// 拖黄线：钳到 0...99；拖到红线或更右时把红线顶到黄线上一格。
    static func settingYellow(_ value: Int, red: Int) -> (yellow: Int, red: Int) {
        let y = min(max(value, 0), 99)
        return (y, min(max(red, y + 1), 100))
    }

    /// 拖红线：钳到 1...100；拖到黄线或更左时把黄线压到红线下一格。
    static func settingRed(_ value: Int, yellow: Int) -> (yellow: Int, red: Int) {
        let r = min(max(value, 1), 100)
        return (max(min(yellow, r - 1), 0), r)
    }

    /// 点百分比手输的解析：只收 0...100 的整数（可带尾随 % 与首尾空白）。
    /// 空、含小数点/字母/负号、超过 100 一律返回 nil，界面据此禁用「保存」，
    /// 不做钳制——手输错了让用户改，不悄悄改成别的数。
    static func parsePercentInput(_ text: String) -> Int? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("%") {
            trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(trimmed), (0...100).contains(value) else { return nil }
        return value
    }
}
