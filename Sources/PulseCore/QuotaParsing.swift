import Foundation

public struct CodexModelName: Sendable, Equatable {
    public var slug: String
    public var displayName: String
    public init(slug: String, displayName: String) {
        self.slug = slug; self.displayName = displayName
    }
}

/// Which quota card, if any, already accounts for a cc-switch request log row.
public enum QuotaCoverage: Sendable, Equatable {
    case codex, antigravity, deepSeek, none
}

public enum QuotaParsing {
    /// Which quota card, if any, already accounts for a cc-switch request log row.
    public static func coverage(appType: String, category: String?, baseURL: String?, model: String) -> QuotaCoverage {
        if appType == "agy" { return .antigravity }
        if category == "official" && appType == "codex" { return .codex }
        if let baseURL, baseURL.lowercased().contains("api.deepseek.com") { return .deepSeek }
        if appType == "codex" && model.lowercased().hasPrefix("gpt-") { return .codex }
        return .none
    }

    // MARK: - Codex (GET chatgpt.com/backend-api/wham/usage)

    public static func codex(from data: Data, models: [CodexModelName], now: Date) throws -> QuotaSource {
        let response = try JSONDecoder().decode(CodexUsage.self, from: data)
        guard let rate = response.rateLimit else { throw QuotaParseError.unexpected }
        var gauges: [QuotaGauge] = []
        if let primary = rate.primaryWindow, let gauge = gauge(primary, idPrefix: "codex", limitReached: rate.limitReached ?? false) {
            gauges.append(gauge)
        }
        if let secondary = rate.secondaryWindow, let gauge = gauge(secondary, idPrefix: "codex", limitReached: false) {
            gauges.append(gauge)
        }
        guard !gauges.isEmpty else { throw QuotaParseError.unexpected }

        var notices: [QuotaNotice] = []
        for (slug, usage) in (response.modelUsage ?? [:]).sorted(by: { $0.key < $1.key }) where usage.available == false {
            let name = models.first { $0.slug == slug }?.displayName ?? slug
            var detail: [String] = []
            if let availableAt = usage.availableAt.flatMap(Self.date) {
                detail.append(QuotaFormat.reset(availableAt, now: now, verb: "恢复") ?? "额度恢复后可用")
            }
            if usage.creditsWouldEnable == true { detail.append("使用重置券可立即恢复") }
            notices.append(QuotaNotice(id: "codex-\(slug)", model: name, status: "已达上限",
                                       detail: detail.isEmpty ? nil : detail.joined(separator: " · "), level: .critical))
        }

        var footnotes: [String] = []
        if let count = response.rateLimitResetCredits?.availableCount, count > 0 {
            footnotes.append("重置额度券 \(count) 张")
        }

        let group = QuotaGroup(id: "all", models: models.map(\.displayName), gauges: gauges)
        return QuotaSource(id: "codex", name: "Codex", badge: planBadge(response.planType), kind: .subscription, state: .ready,
                           groups: [group], notices: notices, footnotes: footnotes, updatedAt: now)
    }

    private static func gauge(_ window: CodexUsage.Window, idPrefix: String, limitReached: Bool) -> QuotaGauge? {
        guard let seconds = window.limitWindowSeconds else { return nil }
        let remaining = window.usedPercent.map { min(1, max(0, 1 - $0 / 100)) }
        return QuotaGauge(id: "\(idPrefix)-\(seconds)", label: windowLabel(seconds), kind: .window, remaining: remaining,
                          resetsAt: window.resetAt.map { Date(timeIntervalSince1970: $0) }, limitReached: limitReached)
    }

    static func windowLabel(_ seconds: Int) -> String {
        switch seconds {
        case 18000: return "5 小时"
        case 86400: return "每日"
        case 604800: return "每周"
        default:
            if seconds % 86400 == 0 { return "\(seconds / 86400) 天" }
            return "\(max(1, seconds / 3600)) 小时"
        }
    }

    static func planBadge(_ planType: String?) -> String? {
        switch planType?.lowercased() {
        case "plus": return "ChatGPT Plus"
        case "pro": return "ChatGPT Pro"
        case "team": return "ChatGPT Team"
        case "business": return "ChatGPT Business"
        case "enterprise": return "ChatGPT Enterprise"
        case "free": return "ChatGPT Free"
        case let other?: return "ChatGPT \(other.capitalized)"
        case nil: return nil
        }
    }

    // MARK: - Antigravity (agy --print /usage --output-format json)

    public static func antigravity(from data: Data, now: Date) throws -> QuotaSource {
        let response = try JSONDecoder().decode(AntigravityUsage.self, from: data)
        guard response.status == "SUCCESS" else { throw QuotaParseError.unexpected }
        let rawGroups = response.command?.data?.groups ?? []
        var groups: [QuotaGroup] = []
        for (index, raw) in rawGroups.enumerated() {
            let gauges = raw.buckets.map { bucket -> QuotaGauge in
                let reset: Date? = bucket.resetTime.flatMap(Self.date).flatMap { date in
                    Calendar.current.component(.year, from: date) > 2000 ? date : nil
                }
                return QuotaGauge(id: bucket.id, label: bucketLabel(bucket.window), kind: .window,
                                  remaining: bucket.remainingFraction.map { min(1, max(0, $0)) },
                                  resetsAt: reset, limitReached: (bucket.remainingFraction ?? 1) <= 0)
            }
            guard !gauges.isEmpty else { continue }
            let id = raw.buckets.first.map { bucketID($0.id) } ?? "group-\(index)"
            groups.append(QuotaGroup(id: id, models: models(from: raw.description), gauges: gauges))
        }
        guard !groups.isEmpty else { throw QuotaParseError.unexpected }
        return QuotaSource(id: "antigravity", name: "Google Antigravity", kind: .subscription, state: .ready,
                           groups: groups, updatedAt: now, staleAfter: 5400)
    }

    static func models(from description: String?) -> [String] {
        guard let description, let range = description.range(of: "Models within this group:") else { return [] }
        return description[range.upperBound...]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func bucketLabel(_ window: String) -> String {
        switch window {
        case "5h": return "5 小时"
        case "weekly": return "每周"
        case "daily": return "每日"
        default: return window
        }
    }

    static func bucketID(_ id: String) -> String {
        for suffix in ["-weekly", "-5h", "-daily"] where id.hasSuffix(suffix) {
            return String(id.dropLast(suffix.count))
        }
        return id
    }

    // MARK: - DeepSeek (GET api.deepseek.com/user/balance)

    public static func deepSeek(label: String, data: Data, index: Int) throws -> (QuotaGroup, QuotaNotice?) {
        let response = try JSONDecoder().decode(DeepSeekBalance.self, from: data)
        let info = response.balanceInfos?.first
        let gauge = QuotaGauge(id: "deepseek-balance-\(index)", label: "余额", kind: .balance,
                               amount: info?.totalBalance, currency: info?.currency)
        let group = QuotaGroup(id: "deepseek-\(index)", models: [label], gauges: [gauge])
        let notice = response.isAvailable == false
            ? QuotaNotice(id: "deepseek-\(index)", model: label, status: "余额不足", detail: "请前往 DeepSeek 平台充值", level: .critical)
            : nil
        return (group, notice)
    }

    // MARK: - cc-switch request logs (providers without any allowance)

    public struct GatewayRow: Sendable, Equatable {
        public var model: String
        public var requests: Int
        public var inputTokens: Int
        public var outputTokens: Int
        public var failures: Int
        public init(model: String, requests: Int, inputTokens: Int, outputTokens: Int, failures: Int) {
            self.model = model; self.requests = requests; self.inputTokens = inputTokens
            self.outputTokens = outputTokens; self.failures = failures
        }
    }

    public static func gatewayUsage(rows: [GatewayRow], now: Date, period: String = "近 24 小时", limit: Int = 6) -> QuotaSource {
        struct Merged { var display: String; var requests = 0; var input = 0; var output = 0; var failures = 0; var hasCasedSpelling = false }
        var merged: [String: Merged] = [:]
        for row in rows {
            let name = row.model.split(separator: "/").last.map(String.init) ?? row.model
            let key = name.lowercased()
            guard !key.isEmpty else { continue }
            var entry = merged[key] ?? Merged(display: name)
            entry.requests += row.requests; entry.input += row.inputTokens
            entry.output += row.outputTokens; entry.failures += row.failures
            // Prefer a spelling that carries the model's own capitalisation, such as Qwen4-Max.
            if !entry.hasCasedSpelling, name != name.lowercased() {
                entry.display = name; entry.hasCasedSpelling = true
            }
            merged[key] = entry
        }
        let sorted = merged.sorted { $0.value.requests == $1.value.requests ? $0.key < $1.key : $0.value.requests > $1.value.requests }
        let shown = sorted.prefix(limit)
        let usage = shown.map { key, entry in
            QuotaUsage(id: "gateway-\(key)", model: entry.display, requests: entry.requests, inputTokens: entry.input,
                       outputTokens: entry.output, failures: entry.failures, period: period)
        }
        var footnotes: [String] = []
        if sorted.count > limit { footnotes.append("另有 \(sorted.count - limit) 个模型未显示") }
        footnotes.append("这些来源不提供额度接口，这里只有 cc-switch 记录的已用量")
        return QuotaSource(id: "gateway", name: "其他提供方", badge: "无额度接口", kind: .usage, state: .ready,
                           footnotes: footnotes, usage: Array(usage), updatedAt: now)
    }

    // MARK: - Shared

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

public enum QuotaParseError: Error {
    case unexpected
}

/// The fixed set of surfaces and the empty shell each one starts from.
public enum QuotaCatalog {
    public static let order = ["antigravity", "codex", "deepseek", "gateway"]

    public static func placeholder(_ id: String, state: QuotaSourceState = .idle) -> QuotaSource {
        let source: QuotaSource
        switch id {
        case "antigravity":
            source = QuotaSource(id: id, name: "Google Antigravity", kind: .subscription, staleAfter: 5400)
        case "codex":
            source = QuotaSource(id: id, name: "Codex", kind: .subscription)
        case "deepseek":
            source = QuotaSource(id: id, name: "DeepSeek", badge: "官方 API", kind: .balance)
        default:
            source = QuotaSource(id: "gateway", name: "其他提供方", badge: "无额度接口", kind: .usage)
        }
        var result = source
        result.state = state
        return result
    }
}

// MARK: - Wire formats

private struct CodexUsage: Decodable {
    struct Window: Decodable {
        let usedPercent: Double?
        let limitWindowSeconds: Int?
        let resetAt: Double?
        enum CodingKeys: String, CodingKey {
            case usedPercent = "used_percent", limitWindowSeconds = "limit_window_seconds", resetAt = "reset_at"
        }
    }
    struct RateLimit: Decodable {
        let limitReached: Bool?
        let primaryWindow: Window?
        let secondaryWindow: Window?
        enum CodingKeys: String, CodingKey {
            case limitReached = "limit_reached", primaryWindow = "primary_window", secondaryWindow = "secondary_window"
        }
    }
    struct ModelUsage: Decodable {
        let available: Bool?
        let availableAt: String?
        let creditsWouldEnable: Bool?
        enum CodingKeys: String, CodingKey {
            case available, availableAt = "available_at", creditsWouldEnable = "credits_would_enable"
        }
    }
    struct ResetCredits: Decodable {
        let availableCount: Int?
        enum CodingKeys: String, CodingKey { case availableCount = "available_count" }
    }
    let planType: String?
    let rateLimit: RateLimit?
    let modelUsage: [String: ModelUsage]?
    let rateLimitResetCredits: ResetCredits?
    enum CodingKeys: String, CodingKey {
        case planType = "plan_type", rateLimit = "rate_limit", modelUsage = "model_usage"
        case rateLimitResetCredits = "rate_limit_reset_credits"
    }
}

private struct AntigravityUsage: Decodable {
    struct Command: Decodable { let data: Data? }
    struct Data: Decodable { let groups: [Group]? }
    struct Group: Decodable {
        let name: String?
        let description: String?
        let buckets: [Bucket]
    }
    struct Bucket: Decodable {
        let id: String
        let window: String
        let remainingFraction: Double?
        let resetTime: String?
        enum CodingKeys: String, CodingKey {
            case id, window, remainingFraction = "remaining_fraction", resetTime = "reset_time"
        }
    }
    let status: String?
    let command: Command?
}

private struct DeepSeekBalance: Decodable {
    struct Info: Decodable {
        let currency: String?
        let totalBalance: String?
        enum CodingKeys: String, CodingKey { case currency, totalBalance = "total_balance" }
    }
    let isAvailable: Bool?
    let balanceInfos: [Info]?
    enum CodingKeys: String, CodingKey { case isAvailable = "is_available", balanceInfos = "balance_infos" }
}
