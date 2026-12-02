import Foundation

public enum QuotaSourceKind: String, Sendable, Codable {
    case subscription, balance, usage
    public var title: String {
        switch self {
        case .subscription: return "订阅额度"
        case .balance: return "余额"
        case .usage: return "已用量"
        }
    }
}

public enum QuotaLevel: String, Sendable, Codable {
    case healthy, warning, critical, unknown
}

/// One metered figure: a time window with a remaining fraction, or a prepaid balance.
public struct QuotaGauge: Sendable, Codable, Identifiable, Equatable {
    public enum Kind: String, Sendable, Codable { case window, balance }
    public var id: String
    public var label: String
    public var kind: Kind
    // 1.0 = nothing used yet; nil when the source reports no figure.
    public var remaining: Double?
    public var amount: String?
    public var currency: String?
    public var resetsAt: Date?
    public var limitReached: Bool

    public init(id: String, label: String, kind: Kind, remaining: Double? = nil, amount: String? = nil,
                currency: String? = nil, resetsAt: Date? = nil, limitReached: Bool = false) {
        self.id = id; self.label = label; self.kind = kind; self.remaining = remaining
        self.amount = amount; self.currency = currency; self.resetsAt = resetsAt; self.limitReached = limitReached
    }

    public var level: QuotaLevel { QuotaFormat.level(remaining: remaining, limitReached: limitReached) }
    /// The words that go with a warning or critical meter; nil when there is nothing to flag.
    public var statusLabel: String? {
        if limitReached { return "已达上限" }
        switch level {
        case .critical: return "即将耗尽"
        case .warning: return "余量偏低"
        case .healthy, .unknown: return nil
        }
    }
}

/// Models that draw on the same allowance.
public struct QuotaGroup: Sendable, Codable, Identifiable, Equatable {
    public var id: String
    public var models: [String]
    public var gauges: [QuotaGauge]
    public init(id: String, models: [String], gauges: [QuotaGauge]) {
        self.id = id; self.models = models; self.gauges = gauges
    }
}

/// A model the source calls out individually, such as one that is capped right now.
public struct QuotaNotice: Sendable, Codable, Identifiable, Equatable {
    public var id: String
    public var model: String
    public var status: String
    public var detail: String?
    public var level: QuotaLevel
    public init(id: String, model: String, status: String, detail: String? = nil, level: QuotaLevel = .warning) {
        self.id = id; self.model = model; self.status = status; self.detail = detail; self.level = level
    }
}

/// Spend recorded for a model whose provider exposes no allowance at all.
public struct QuotaUsage: Sendable, Codable, Identifiable, Equatable {
    public var id: String
    public var model: String
    public var requests: Int
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var failures: Int
    public var period: String
    public init(id: String, model: String, requests: Int, inputTokens: Int? = nil, outputTokens: Int? = nil,
                failures: Int = 0, period: String) {
        self.id = id; self.model = model; self.requests = requests; self.inputTokens = inputTokens
        self.outputTokens = outputTokens; self.failures = failures; self.period = period
    }
}

public enum QuotaSourceState: Sendable, Codable, Equatable {
    case idle, loading, refreshing, ready
    case unconfigured(String)
    case unauthorized(String)
    case offline
    case failed(String)

    // An earlier successful fetch is still on screen under these states.
    public var keepsData: Bool {
        switch self {
        case .refreshing, .ready, .offline, .failed: return true
        case .idle, .loading, .unconfigured, .unauthorized: return false
        }
    }

    public var problem: String? {
        switch self {
        case .unconfigured(let hint), .unauthorized(let hint), .failed(let hint): return hint
        case .offline: return "网络不可用"
        case .idle, .loading, .refreshing, .ready: return nil
        }
    }
}

public struct QuotaSource: Sendable, Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var badge: String?
    public var kind: QuotaSourceKind
    public var state: QuotaSourceState
    public var groups: [QuotaGroup] = []
    public var notices: [QuotaNotice] = []
    public var footnotes: [String] = []
    public var usage: [QuotaUsage] = []
    public var updatedAt: Date?
    // Age past which the figures are flagged as possibly out of date.
    public var staleAfter: TimeInterval = 900

    public init(id: String, name: String, badge: String? = nil, kind: QuotaSourceKind, state: QuotaSourceState = .idle,
                groups: [QuotaGroup] = [], notices: [QuotaNotice] = [], footnotes: [String] = [], usage: [QuotaUsage] = [],
                updatedAt: Date? = nil, staleAfter: TimeInterval = 900) {
        self.id = id; self.name = name; self.badge = badge; self.kind = kind; self.state = state
        self.groups = groups; self.notices = notices; self.footnotes = footnotes; self.usage = usage
        self.updatedAt = updatedAt; self.staleAfter = staleAfter
    }

    public func isStale(now: Date) -> Bool {
        guard kind != .usage, let updatedAt else { return false }
        return now.timeIntervalSince(updatedAt) > staleAfter
    }
}

public enum QuotaSummary {
    public struct Tightest: Equatable, Sendable {
        public let source: String
        public let gauge: QuotaGauge
    }

    /// The subscription window closest to running out, across every source that currently shows figures.
    public static func tightest(in sources: [QuotaSource]) -> Tightest? {
        var best: Tightest?
        var bestRemaining = 0.0
        for source in sources where source.kind == .subscription && source.state.keepsData {
            for group in source.groups {
                for gauge in group.gauges where gauge.kind == .window {
                    guard let remaining = gauge.remaining, remaining.isFinite else { continue }
                    let candidate = Tightest(source: source.id, gauge: gauge)
                    guard let current = best else { best = candidate; bestRemaining = remaining; continue }
                    if remaining != bestRemaining {
                        if remaining < bestRemaining { best = candidate; bestRemaining = remaining }
                    } else if gauge.limitReached != current.gauge.limitReached {
                        if gauge.limitReached { best = candidate }
                    } else if let left = gauge.resetsAt, let right = current.gauge.resetsAt, left < right {
                        best = candidate
                    }
                }
            }
        }
        return best
    }
}

public enum QuotaFormat {
    public static func remaining(_ value: Double?, limitReached: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        // A sliver left is never shown as 0%; that is reserved for a window that is really spent.
        if limitReached || value <= 0 { return "0%" }
        let percent = min(1, value) * 100
        if percent < 1 { return "<1%" }
        return "\(Int(percent.rounded()))%"
    }

    public static func level(remaining: Double?, limitReached: Bool) -> QuotaLevel {
        if limitReached { return .critical }
        guard let remaining, remaining.isFinite else { return .unknown }
        if remaining < 0.08 { return .critical }
        if remaining < 0.25 { return .warning }
        return .healthy
    }

    /// Relative while under a day away, otherwise the calendar moment. The verb is 重置 for windows
    /// and 恢复 for a model that is capped right now.
    public static func reset(_ date: Date?, now: Date, verb: String = "重置", calendar: Calendar = .current) -> String? {
        guard let date else { return nil }
        let seconds = date.timeIntervalSince(now)
        if seconds <= 60 { return "1 分钟内\(verb)" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟后\(verb)" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时 \(Int(seconds / 60) % 60) 分后\(verb)" }
        return dateTime(date, now: now, calendar: calendar) + " \(verb)"
    }

    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    public static func dateTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let currentYear = calendar.component(.year, from: now)
        let day = String(format: "%02d-%02d %02d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
        return parts.year == currentYear ? day : "\(parts.year ?? 0)-\(day)"
    }

    public static func tokens(_ value: Int?) -> String {
        guard let value, value >= 0 else { return "—" }
        let units = ["", "K", "M", "B", "T"]
        var amount = Double(value), index = 0
        // 999 500 is 1.0M, not 1000K.
        while amount >= 999.5, index < units.count - 1 { amount /= 1000; index += 1 }
        let digits = index > 0 && amount < 10 ? 1 : 0
        return String(format: "%.\(digits)f", amount) + units[index]
    }

    private static let grouping: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        return formatter
    }()

    public static func count(_ value: Int) -> String {
        grouping.string(from: NSNumber(value: max(0, value))) ?? "\(max(0, value))"
    }

    public static func models(_ models: [String], limit: Int = 3) -> String {
        guard models.count > limit else { return models.joined(separator: " · ") }
        return models.prefix(limit).joined(separator: " · ") + " 等 \(models.count) 个模型"
    }

    private static let currencySymbols = ["CNY": "¥", "USD": "$", "EUR": "€", "GBP": "£"]

    public static func balance(_ gauge: QuotaGauge) -> String {
        guard let amount = gauge.amount, !amount.isEmpty else { return "—" }
        let code = gauge.currency?.uppercased() ?? ""
        if let symbol = currencySymbols[code] { return symbol + amount }
        return [gauge.currency, amount].compactMap { $0 }.joined(separator: " ")
    }
}
