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
    public var cacheWriteTokens: Int
    public var session: String
    /// From the start of the request to its first token and to its last one; nil when the record
    /// was not timed.
    public var firstTokenMs: Int?
    public var totalMs: Int?

    public init(app: ConversationApp, id: String, model: String, at: Date, inputTokens: Int,
                outputTokens: Int, cacheReadTokens: Int, cacheWriteTokens: Int = 0, session: String,
                firstTokenMs: Int? = nil, totalMs: Int? = nil) {
        self.app = app; self.id = id; self.model = model; self.at = at
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.cacheWriteTokens = cacheWriteTokens; self.session = session
        self.firstTokenMs = firstTokenMs; self.totalMs = totalMs
    }

    /// The whole prompt of the request, which is what a long-context price depends on.
    public var promptTokens: Int { inputTokens + cacheReadTokens + cacheWriteTokens }

    public var weight: Int { inputTokens + outputTokens + cacheReadTokens }

    /// The request as one entry of the recent window, carrying whatever timing the record kept.
    public var timing: ConversationTiming {
        ConversationTiming(app: app, model: model, at: at, outputTokens: outputTokens,
                           firstTokenMs: firstTokenMs, totalMs: totalMs)
    }
}

public enum ConversationAggregator {
    public static let defaultFootnotes = footnotes(for: [.claudeCode, .codex, .antigravity, .dsh])

    /// The notes under the figures; the first names the applications whose records are counted.
    public static func footnotes(for apps: [ConversationApp]) -> [String] {
        let names = apps.map(\.title).joined(separator: "、")
        return ["统计自本机会话记录：\(names)；不读取对话内容。",
                "输入为非缓存部分，缓存读取单列；同一会话可能使用多个模型。"]
    }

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
            var cost = 0.0
        }
        var buckets: [Key: Bucket] = [:]
        var allSessions = Set<String>()
        var partialKeys = Set<Key>()
        var unpricedKeys = Set<Key>()
        var dayCosts: [Date: Double] = [:]
        for record in unique.values {
            let key = Key(app: record.app, model: record.model)
            var bucket = buckets[key] ?? Bucket()
            bucket.turns += 1
            bucket.input += record.inputTokens
            bucket.output += record.outputTokens
            bucket.cacheRead += record.cacheReadTokens
            bucket.sessions.insert(record.session)
            // The list price of one request depends on when it ran and how long its prompt was.
            if let rate = ModelPricing.rate(for: record.model, at: record.at, promptTokens: record.promptTokens) {
                let charge = rate.charge(inputTokens: record.inputTokens, cachedTokens: record.cacheReadTokens,
                                         writtenTokens: record.cacheWriteTokens, outputTokens: record.outputTokens)
                bucket.cost += charge.priced
                if charge.unpricedTokens > 0 { partialKeys.insert(key) }
                dayCosts[calendar.startOfDay(for: record.at), default: 0] += charge.priced
            } else {
                unpricedKeys.insert(key)
            }
            buckets[key] = bucket
            allSessions.insert("\(record.app.rawValue)|\(record.session)")
        }

        let appOrder = Dictionary(uniqueKeysWithValues: ConversationApp.allCases.enumerated().map { ($1, $0) })
        let models = buckets.map { key, bucket in
            let unpriced = unpricedKeys.contains(key)
            return ConversationModelUsage(app: key.app, model: key.model, turns: bucket.turns,
                                          inputTokens: bucket.input, outputTokens: bucket.output,
                                          cacheReadTokens: bucket.cacheRead, sessions: bucket.sessions.count,
                                          costUSD: unpriced ? nil : bucket.cost,
                                          pricing: unpriced ? .none : partialKeys.contains(key) ? .partial : .full)
        }.sorted { left, right in
            let leftOrder = appOrder[left.app] ?? 0
            let rightOrder = appOrder[right.app] ?? 0
            if leftOrder != rightOrder { return leftOrder < rightOrder }
            return (left.inputTokens + left.outputTokens) > (right.inputTokens + right.outputTokens)
        }

        var days: [ConversationDay] = []
        for offset in 0..<(period == .today ? 1 : 7) {
            let date = calendar.date(byAdding: .day, value: offset, to: start) ?? start
            days.append(ConversationDay(date: date, costUSD: dayCosts[date] ?? 0))
        }
        let cost = ConversationCost(total: models.reduce(0) { $0 + ($1.costUSD ?? 0) }, days: days,
                                    partialModels: models.filter { $0.pricing == .partial }.map(\.model),
                                    unpricedModels: models.filter { $0.pricing == .none }.map(\.model))
        return ConversationReport(period: period, state: models.isEmpty ? .empty : .ready, models: models,
                                  sessionCount: allSessions.count, updatedAt: now,
                                  problems: problems, footnotes: footnotes, cost: models.isEmpty ? nil : cost)
    }
}
