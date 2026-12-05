import Foundation

/// One request a model answered inside the recent window, with the timing the gateway kept for it.
public struct ConversationTiming: Sendable, Codable, Equatable {
    public var app: ConversationApp
    public var model: String
    public var at: Date
    public var outputTokens: Int
    /// From the start of the request to its first token; nil when nothing recorded the request.
    public var firstTokenMs: Int?
    /// From the start of the request to its last token.
    public var totalMs: Int?

    public init(app: ConversationApp, model: String, at: Date, outputTokens: Int,
                firstTokenMs: Int? = nil, totalMs: Int? = nil) {
        self.app = app; self.model = model; self.at = at
        self.outputTokens = outputTokens; self.firstTokenMs = firstTokenMs; self.totalMs = totalMs
    }

    public var isTimed: Bool { (firstTokenMs ?? 0) > 0 && (totalMs ?? 0) > 0 }

    /// The time spent after the first token. A reply that arrived in one piece has none to measure.
    public var decodeMs: Int? {
        guard isTimed, outputTokens > 1 else { return nil }
        let spent = totalMs! - firstTokenMs!
        return spent > 0 ? spent : nil
    }
}

/// How quickly the models answered during the short window that ends now.
public struct ConversationPace: Sendable, Codable, Equatable {
    public struct Model: Sendable, Codable, Equatable, Identifiable {
        public var app: ConversationApp
        public var model: String
        public var requests: Int
        public var timedRequests: Int
        public var firstTokenMs: Int?
        public var tokensPerSecond: Double?
        public var id: String { "\(app.rawValue)|\(model)" }
    }

    public static let windowSeconds: Double = 600

    /// Every request of the window, timed or not.
    public var requests: Int
    public var timedRequests: Int
    /// Output tokens of every request, per minute of the window.
    public var outputTokensPerMinute: Double
    /// The median time to the first token.
    public var firstTokenMs: Int?
    /// Output tokens per second spent decoding, so long replies weigh more than short ones.
    public var tokensPerSecond: Double?
    /// The right edge of the window.
    public var updatedAt: Date
    public var models: [Model]
    /// Who timed the requests.
    public var source: ConversationTimingSource

    /// The line shown under the figures that says where the timing comes from.
    public var sourceNote: String {
        switch source {
        case .gateway:
            return "计时取自 cc-switch 转发的请求。"
        case .local(let apps) where apps.isEmpty:
            return "本机记录不含请求计时，只统计输出速度；安装 cc-switch 后可以读取首 token 延迟与解码速度。"
        case .local(let apps):
            return "计时取自 \(apps.map(\.title).joined(separator: "、")) 的本地记录。"
        }
    }
}

/// A gateway times every request it forwards; without one, only the applications that keep a
/// timing of their own can say how fast their models answered.
public enum ConversationTimingSource: Sendable, Equatable, Codable {
    case gateway
    case local([ConversationApp])
}

public enum ConversationPaceState: Sendable, Equatable {
    case loading
    /// Nothing reached a model during the window.
    case idle
    case ready(ConversationPace)
    case unavailable(String)
}

public enum ConversationPaceRule {
    public static func state(for timings: [ConversationTiming],
                             windowSeconds: Double = ConversationPace.windowSeconds,
                             now: Date = Date(), source: ConversationTimingSource = .gateway) -> ConversationPaceState {
        timings.isEmpty ? .idle : .ready(measure(timings, windowSeconds: windowSeconds, now: now, source: source))
    }

    public static func measure(_ timings: [ConversationTiming],
                               windowSeconds: Double = ConversationPace.windowSeconds,
                               now: Date = Date(), source: ConversationTimingSource = .gateway) -> ConversationPace {
        struct Group {
            var requests = 0
            var timed = 0
            var firstTokens: [Int] = []
            var output = 0
            var decoded = 0
            var decodeMs = 0
        }
        struct Key: Hashable { let app: ConversationApp; let model: String }
        var groups: [Key: Group] = [:]
        var firstTokens: [Int] = []
        var output = 0
        var decoded = 0
        var decodeMs = 0
        var timed = 0
        for timing in timings {
            let key = Key(app: timing.app, model: timing.model)
            var group = groups[key] ?? Group()
            group.requests += 1
            output += timing.outputTokens
            group.output += timing.outputTokens
            defer { groups[key] = group }
            guard timing.isTimed else { continue }
            timed += 1
            group.timed += 1
            firstTokens.append(timing.firstTokenMs!)
            group.firstTokens.append(timing.firstTokenMs!)
            if let decode = timing.decodeMs {
                decodeMs += decode
                group.decodeMs += decode
                decoded += timing.outputTokens
                group.decoded += timing.outputTokens
            }
        }
        let order = Dictionary(uniqueKeysWithValues: ConversationApp.allCases.enumerated().map { ($1, $0) })
        let models = groups.map { key, group -> ConversationPace.Model in
            let decode = group.decodeMs > 0 ? Double(group.decoded) * 1_000 / Double(group.decodeMs) : nil
            return ConversationPace.Model(app: key.app, model: key.model, requests: group.requests,
                                          timedRequests: group.timed, firstTokenMs: median(group.firstTokens),
                                          tokensPerSecond: decode)
        }.sorted { left, right in
            if left.requests != right.requests { return left.requests > right.requests }
            if left.app != right.app { return (order[left.app] ?? 0) < (order[right.app] ?? 0) }
            return left.model < right.model
        }
        return ConversationPace(requests: timings.count, timedRequests: timed,
                                outputTokensPerMinute: Double(output) * 60 / windowSeconds,
                                firstTokenMs: median(firstTokens),
                                tokensPerSecond: decodeMs > 0 ? Double(decoded) * 1_000 / Double(decodeMs) : nil,
                                updatedAt: now, models: models, source: source)
    }

    private static func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        let value = sorted.count % 2 == 1 ? Double(sorted[middle]) : Double(sorted[middle - 1] + sorted[middle]) / 2
        return Int(value.rounded())
    }
}

public extension ConversationFormat {
    /// "184" or "2.4K" tokens a minute.
    static func tokensPerMinute(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0" }
        return QuotaFormat.tokens(Int(value.rounded()))
    }

    /// "860 ms", "1.2 s", "34.6 s", "72 s"; "—" without a reading.
    static func latency(ms: Int?) -> String {
        guard let ms, ms > 0 else { return "—" }
        if ms < 1_000 { return "\(ms) ms" }
        let seconds = Double(ms) / 1_000
        return seconds < 60 ? String(format: "%.1f s", seconds) : "\(Int(seconds.rounded())) s"
    }

    /// "88" or "7.4" tokens a second; "—" without a reading.
    static func tokensPerSecond(_ value: Double?) -> String {
        guard let value, value.isFinite, value > 0 else { return "—" }
        return value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }
}
