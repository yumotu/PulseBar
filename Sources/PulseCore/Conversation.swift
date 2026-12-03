import Foundation

/// Which application's own conversation record a figure came from.
public enum ConversationApp: String, Sendable, Codable, CaseIterable {
    case claudeCode, codex, antigravity, dsh, claudeDesktop, other
    public var title: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .dsh: return "dsh"
        case .claudeDesktop: return "Claude 桌面版"
        case .other: return "其他"
        }
    }
}

public enum ConversationPeriod: String, Sendable, Codable, CaseIterable, Identifiable {
    case today, week
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .today: return "今天"
        case .week: return "近 7 天"
        }
    }
}

public enum ConversationState: Sendable, Codable, Equatable {
    case loading
    case ready
    case empty
    case unavailable(String)
}

/// Whether a model's spend could be priced with official list prices.
public enum ConversationPricing: String, Sendable, Codable {
    /// Every token has a published price.
    case full
    /// The provider publishes no price for some token kind, so the figure is a floor.
    case partial
    /// The model is missing from the price table.
    case none
}

/// Tokens one model consumed as recorded by its own application. Inputs are the uncached part;
/// cached reads stay separate so a long conversation does not look like fresh input.
public struct ConversationModelUsage: Sendable, Codable, Identifiable, Equatable {
    public var app: ConversationApp
    public var model: String
    public var turns: Int?
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var sessions: Int
    /// The part of the spend that has an official price, in USD; nil when the model is unpriced.
    public var costUSD: Double?
    public var pricing: ConversationPricing

    public var id: String { "\(app.rawValue)|\(model)" }

    public init(app: ConversationApp, model: String, turns: Int? = nil, inputTokens: Int,
                outputTokens: Int, cacheReadTokens: Int = 0, sessions: Int,
                costUSD: Double? = nil, pricing: ConversationPricing = .none) {
        self.app = app; self.model = model; self.turns = turns
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.sessions = sessions
        self.costUSD = costUSD; self.pricing = pricing
    }
}

/// What one application's local records say about conversation spend in a period.
public struct ConversationReport: Sendable, Codable, Equatable {
    public var period: ConversationPeriod
    public var state: ConversationState
    public var models: [ConversationModelUsage]
    /// Distinct conversations across every source; a session that used two models counts once.
    public var sessionCount: Int
    public var updatedAt: Date?
    /// Sources that could not be read while others could; the page still shows the rest.
    public var problems: [String]
    public var footnotes: [String]
    public var cost: ConversationCost?

    public init(period: ConversationPeriod, state: ConversationState, models: [ConversationModelUsage] = [],
                sessionCount: Int = 0, updatedAt: Date? = nil, problems: [String] = [], footnotes: [String] = [],
                cost: ConversationCost? = nil) {
        self.period = period; self.state = state; self.models = models; self.sessionCount = sessionCount
        self.updatedAt = updatedAt; self.problems = problems; self.footnotes = footnotes; self.cost = cost
    }

    public var totalInput: Int { models.reduce(0) { $0 + $1.inputTokens } }
    public var totalOutput: Int { models.reduce(0) { $0 + $1.outputTokens } }
    public var totalCacheRead: Int { models.reduce(0) { $0 + $1.cacheReadTokens } }

    /// Models grouped in display order; empty groups are dropped.
    public var groupedModels: [(app: ConversationApp, models: [ConversationModelUsage])] {
        ConversationApp.allCases.compactMap { app in
            let rows = models.filter { $0.app == app }.sorted {
                ($0.inputTokens + $0.outputTokens) > ($1.inputTokens + $1.outputTokens)
            }
            return rows.isEmpty ? nil : (app, rows)
        }
    }
}

/// The priced spend of one calendar day.
public struct ConversationDay: Sendable, Codable, Equatable, Identifiable {
    /// Local midnight.
    public var date: Date
    public var costUSD: Double
    public var id: Date { date }

    public init(date: Date, costUSD: Double) {
        self.date = date; self.costUSD = costUSD
    }
}

/// Spend converted to money with the providers' official list prices. Subscription and gateway
/// traffic is not billed this way in reality; the figure is what the same tokens would cost.
public struct ConversationCost: Sendable, Codable, Equatable {
    /// The priced part of the whole period; a floor when some tokens have no published price.
    public var total: Double
    /// One entry per calendar day of the period, oldest first.
    public var days: [ConversationDay]
    public var partialModels: [String]
    public var unpricedModels: [String]
    public var asOf: String

    public init(total: Double, days: [ConversationDay], partialModels: [String] = [],
                unpricedModels: [String] = [], asOf: String = ModelPricing.asOf) {
        self.total = total; self.days = days; self.partialModels = partialModels
        self.unpricedModels = unpricedModels; self.asOf = asOf
    }

    public var isPartial: Bool { !partialModels.isEmpty }

    /// What must be read next to the figure for it to be understood correctly.
    public var notes: [String] {
        var notes = ["按各厂商官方 API 美元标价折算（价格截至 \(asOf)）；订阅或网关内的实际用量不按此计费。"]
        if !partialModels.isEmpty { notes.append("\(Self.list(partialModels)) 的部分 token 没有公开的官方价格，未计入。") }
        if !unpricedModels.isEmpty { notes.append("\(Self.list(unpricedModels)) 没有官方 API 价格，未计入。") }
        return notes
    }

    private static func list(_ names: [String]) -> String { names.joined(separator: "、") }
}

public enum ConversationFormat {
    /// "$12.34"; an amount too small to show in cents is never rounded down to zero.
    public static func cost(_ value: Double, atLeast: Bool = false) -> String {
        let prefix = atLeast ? "≥" : ""
        guard value.isFinite, value > 0 else { return "$0" }
        let cents = Int((value * 100).rounded())
        guard cents > 0 else { return prefix + "<$0.01" }
        if value >= 1_000_000 { return prefix + "$" + compact(value / 1_000_000) + "M" }
        if value >= 10_000 { return prefix + "$" + compact(value / 1_000) + "K" }
        let whole = String(cents / 100)
        var grouped = ""
        for (index, character) in whole.enumerated() {
            if index > 0, (whole.count - index) % 3 == 0 { grouped += "," }
            grouped.append(character)
        }
        return prefix + "$" + grouped + "." + String(format: "%02d", cents % 100)
    }

    // One decimal until it would carry into the fourth digit: 12.3K, 123K.
    private static func compact(_ value: Double) -> String {
        value < 99.95 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    /// "12-03" for a day label; the caller marks today itself.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%02d-%02d", parts.month ?? 0, parts.day ?? 0)
    }
}
