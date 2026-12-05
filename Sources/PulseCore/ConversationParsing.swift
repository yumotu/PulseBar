import Foundation

/// Turns one local record line into the shared conversation record used by the aggregator.
public enum ConversationParsing {
    private static let iso = ISO8601DateFormatter()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    public static func date(from value: Any?) -> Date? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return isoFractional.date(from: text) ?? iso.date(from: text)
    }

    /// One assistant message in a Claude Code project transcript.
    /// Duplicate ids appear while a reply streams, so the id is kept for the aggregator to dedupe.
    public static func claudeRecord(_ root: [String: Any], fallbackSession: String) -> ConversationRecord? {
        guard root["type"] as? String == "assistant",
              let message = root["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any] else { return nil }
        let input = usage["input_tokens"] as? Int ?? 0
        let output = usage["output_tokens"] as? Int ?? 0
        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
        let cacheWrite = usage["cache_creation_input_tokens"] as? Int ?? 0
        guard input + output + cacheRead + cacheWrite > 0 else { return nil }
        guard let model = message["model"] as? String, !model.isEmpty, model != "<synthetic>" else { return nil }
        guard let at = date(from: root["timestamp"]) else { return nil }
        let session = (root["sessionId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackSession
        let id = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(session)-\(Int(at.timeIntervalSince1970))-\(input)-\(output)-\(cacheRead)"
        return ConversationRecord(app: .claudeCode, id: id, model: model, at: at, inputTokens: input,
                                  outputTokens: output, cacheReadTokens: cacheRead,
                                  cacheWriteTokens: cacheWrite, session: session)
    }

    /// The model a Codex event reports, carried forward to the next token count.
    public static func codexModel(_ root: [String: Any]) -> String? {
        guard let payload = root["payload"] as? [String: Any],
              let model = payload["model"] as? String, !model.isEmpty else { return nil }
        return model
    }

    /// One `token_count` event. Its `last_token_usage` is the increment for that turn; the input
    /// figure includes cached tokens, which are stored separately.
    public static func codexRecord(_ root: [String: Any], model: String, session: String,
                                   sequence: Int) -> ConversationRecord? {
        guard let payload = root["payload"] as? [String: Any],
              payload["type"] as? String == "token_count",
              let info = payload["info"] as? [String: Any],
              let last = info["last_token_usage"] as? [String: Any] else { return nil }
        let rawInput = last["input_tokens"] as? Int ?? 0
        let cached = last["cached_input_tokens"] as? Int ?? 0
        let output = last["output_tokens"] as? Int ?? 0
        let written = last["cache_write_input_tokens"] as? Int ?? 0
        let input = max(0, rawInput - cached)
        guard input + output + cached + written > 0 else { return nil }
        guard let at = date(from: root["timestamp"]) else { return nil }
        return ConversationRecord(app: .codex, id: "\(session):\(sequence)",
                                  model: model.isEmpty ? "unknown" : model, at: at,
                                  inputTokens: input, outputTokens: output, cacheReadTokens: cached,
                                  cacheWriteTokens: written, session: session)
    }

    /// The end of a Codex turn, with the time its first token took when the rollout records one.
    /// The turn is the only thing a rollout times; the decoding that follows is not measured.
    public static func codexTurnEnd(_ root: [String: Any]) -> (at: Date, firstTokenMs: Int?)? {
        guard let payload = root["payload"] as? [String: Any], payload["type"] as? String == "task_complete",
              let at = date(from: root["timestamp"]) else { return nil }
        let first = (payload["time_to_first_token_ms"] as? NSNumber)?.intValue
        return (at, (first ?? 0) > 0 ? first : nil)
    }

    public static func codexTurnAborted(_ root: [String: Any]) -> Bool {
        (root["payload"] as? [String: Any])?["type"] as? String == "turn_aborted"
    }
}
