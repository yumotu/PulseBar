import Foundation

/// Which application's own conversation record a figure came from.
public enum ConversationApp: String, Sendable, Codable, CaseIterable {
    case claudeCode, codex, antigravity, dsh, other
    public var title: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .dsh: return "dsh"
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

    public var id: String { "\(app.rawValue)|\(model)" }

    public init(app: ConversationApp, model: String, turns: Int? = nil, inputTokens: Int,
                outputTokens: Int, cacheReadTokens: Int = 0, sessions: Int) {
        self.app = app; self.model = model; self.turns = turns
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.sessions = sessions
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

    public init(period: ConversationPeriod, state: ConversationState, models: [ConversationModelUsage] = [],
                sessionCount: Int = 0, updatedAt: Date? = nil, problems: [String] = [], footnotes: [String] = []) {
        self.period = period; self.state = state; self.models = models; self.sessionCount = sessionCount
        self.updatedAt = updatedAt; self.problems = problems; self.footnotes = footnotes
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
