import Foundation

/// One counted unit of conversation spend: a Claude message, a Codex model turn, or one recorded
/// gateway request. Duplicates carry the same `id` so the aggregator can keep a single copy.
public struct ConversationRecord: Codable, Sendable, Equatable {
    public var app: ConversationApp
    public var id: String
    public var model: String
    public var at: Date
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var session: String

    public init(app: ConversationApp, id: String, model: String, at: Date, inputTokens: Int,
                outputTokens: Int, cacheReadTokens: Int, session: String) {
        self.app = app; self.id = id; self.model = model; self.at = at
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.session = session
    }

    public var weight: Int { inputTokens + outputTokens + cacheReadTokens }
}

public enum ConversationAggregator {
    public static let defaultFootnotes = [
        "统计自本机会话记录：Claude Code、Codex、Antigravity、dsh；不读取对话内容。",
        "输入为非缓存部分，缓存读取单列；同一会话可能使用多个模型。",
    ]

    /// The window is the current calendar day, or that day plus the six before it.
    public static func start(of period: ConversationPeriod, now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        switch period {
        case .today: return today
        case .week: return calendar.date(byAdding: .day, value: -6, to: today) ?? today.addingTimeInterval(-6 * 86_400)
        }
    }

    /// Deduplicates repeated messages, keeps the reported period, then groups by app and model.
    public static func report(from records: [ConversationRecord], period: ConversationPeriod,
                              now: Date = Date(), calendar: Calendar = .current,
                              problems: [String] = [], footnotes: [String] = defaultFootnotes) -> ConversationReport {
        let end = now
        let start = start(of: period, now: now, calendar: calendar)

        var unique: [String: ConversationRecord] = [:]
        for record in records {
            guard record.at >= start, record.at <= end else { continue }
            let key = "\(record.app.rawValue)|\(record.id)"
            if let existing = unique[key] {
                // A repeated id can be a streaming snapshot; keep the fullest figure.
                if record.weight > existing.weight { unique[key] = record }
            } else {
                unique[key] = record
            }
        }

        struct Key: Hashable { let app: ConversationApp; let model: String }
        struct Bucket {
            var turns = 0
            var input = 0
            var output = 0
            var cacheRead = 0
            var sessions = Set<String>()
        }
        var buckets: [Key: Bucket] = [:]
        var allSessions = Set<String>()
        for record in unique.values {
            let key = Key(app: record.app, model: record.model)
            var bucket = buckets[key] ?? Bucket()
            bucket.turns += 1
            bucket.input += record.inputTokens
            bucket.output += record.outputTokens
            bucket.cacheRead += record.cacheReadTokens
            bucket.sessions.insert(record.session)
            buckets[key] = bucket
            allSessions.insert("\(record.app.rawValue)|\(record.session)")
        }

        let appOrder = Dictionary(uniqueKeysWithValues: ConversationApp.allCases.enumerated().map { ($1, $0) })
        let models = buckets.map { key, bucket in
            ConversationModelUsage(app: key.app, model: key.model, turns: bucket.turns,
                                   inputTokens: bucket.input, outputTokens: bucket.output,
                                   cacheReadTokens: bucket.cacheRead, sessions: bucket.sessions.count)
        }.sorted { left, right in
            let leftOrder = appOrder[left.app] ?? 0
            let rightOrder = appOrder[right.app] ?? 0
            if leftOrder != rightOrder { return leftOrder < rightOrder }
            return (left.inputTokens + left.outputTokens) > (right.inputTokens + right.outputTokens)
        }

        return ConversationReport(period: period, state: models.isEmpty ? .empty : .ready, models: models,
                                  sessionCount: allSessions.count, updatedAt: now,
                                  problems: problems, footnotes: footnotes)
    }
}
