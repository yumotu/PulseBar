import Foundation

/// One model request as Antigravity's own conversation database keeps it: a protobuf blob whose
/// fields are known by number only.
public struct AntigravityRequest: Equatable, Sendable {
    public var index: Int
    /// The number the record gives its model; see `AntigravityRecords.modelName`.
    public var modelID: Int
    public var startedAt: Date
    /// The part of the prompt that was not read from a cache.
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var firstTokenMs: Int?
    public var totalMs: Int?

    public init(index: Int, modelID: Int, startedAt: Date, inputTokens: Int, outputTokens: Int,
                cacheReadTokens: Int, firstTokenMs: Int? = nil, totalMs: Int? = nil) {
        self.index = index; self.modelID = modelID; self.startedAt = startedAt
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.firstTokenMs = firstTokenMs; self.totalMs = totalMs
    }
}

public enum AntigravityRecords {
    /// A request step, the only step that carries a model's usage.
    public static let requestStepType = 15

    /// The names behind the model numbers seen so far. A number missing here is shown as unpriced
    /// rather than guessed; the name itself only appears in a gateway's log.
    public static let modelNames: [Int: String] = [
        1402: "claude-opus-5-5-high", 1404: "claude-sonnet-5-5-medium",
        1525: "gemini-4-hydrogen-high", 1526: "gemini-4-hydrogen-medium", 1527: "gemini-4-hydrogen-low",
        1530: "gemini-4-hydrogen-tiered-high", 1531: "gemini-4-hydrogen-tiered-xhigh",
        1532: "gemini-4-neon-high", 1533: "gemini-4-neon-medium", 1535: "gemini-4-neon-xhigh",
    ]

    /// The placeholder a number without a name is recorded under.
    public static let unnamedPrefix = "模型 #"

    public static func modelName(_ id: Int) -> String { modelNames[id] ?? unnamedPrefix + String(id) }

    /// Gives records that were parsed before their model number had a name the name it has now.
    public static func naming(_ records: [ConversationRecord]) -> [ConversationRecord] {
        records.map { record in
            guard record.model.hasPrefix(unnamedPrefix), let id = Int(record.model.dropFirst(unnamedPrefix.count)),
                  let name = modelNames[id] else { return record }
            var named = record
            named.model = name
            return named
        }
    }

    /// Reads the `step_payload` of one step; nil for anything that is not a complete model request.
    public static func request(index: Int, stepPayload: Data) -> AntigravityRequest? {
        guard let step = Protobuf.fields(in: stepPayload), Protobuf.int(1, in: step) == requestStepType,
              let request = Protobuf.message(5, in: step),
              let start = instant(1, in: request), start > 1_000_000_000_000_000_000,
              let usage = Protobuf.message(9, in: request), let modelID = Protobuf.int(1, in: usage) else { return nil }
        let output = Protobuf.int(3, in: usage) ?? 0
        let cacheRead = Protobuf.int(5, in: usage) ?? 0
        let input = Protobuf.int(2, in: usage) ?? 0
        guard input + output + cacheRead > 0 else { return nil }
        return AntigravityRequest(
            index: index, modelID: modelID, startedAt: Date(timeIntervalSince1970: TimeInterval(start) / 1_000_000_000),
            inputTokens: input, outputTokens: output, cacheReadTokens: cacheRead,
            firstTokenMs: elapsed(from: start, to: instant(6, in: request)),
            totalMs: elapsed(from: start, to: instant(7, in: request)))
    }

    /// A protobuf timestamp as nanoseconds since the epoch: seconds in field 1, nanoseconds in field 2.
    private static func instant(_ number: Int, in fields: [Protobuf.Field]) -> Int64? {
        guard let time = Protobuf.message(number, in: fields), let seconds = Protobuf.int(1, in: time),
              seconds < Int(Int64.max / 1_000_000_000) else { return nil }
        return Int64(seconds) * 1_000_000_000 + Int64(Protobuf.int(2, in: time) ?? 0)
    }

    /// Whole milliseconds from one moment to a later one, rounded down as a gateway reports them.
    private static func elapsed(from start: Int64, to end: Int64?) -> Int? {
        guard let end, end >= start else { return nil }
        let ms = Int((end - start) / 1_000_000)
        return ms > 0 ? ms : nil
    }
}
