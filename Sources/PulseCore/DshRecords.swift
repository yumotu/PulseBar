import Foundation

/// Reads the session files dsh keeps: zstd-compressed JSON lines, one record per line.
public enum DshRecords {
    /// The messages of one compressed session file; nil when the file is not zstd.
    public static func records(inCompressed data: Data, session: String) -> [ConversationRecord]? {
        guard let plain = Zstd.inflate(data) else { return nil }
        return records(in: plain, session: session)
    }
    private struct Step: Hashable {
        let turn: Int
        let step: Int

        init?(_ data: [String: Any]) {
            guard let turn = data["turn"] as? Int, let step = data["step"] as? Int else { return nil }
            self.turn = turn
            self.step = step
        }
    }

    /// The model messages of one session file, each timed from the start of its step. A message
    /// only carries a first-token time in session files that kept the stream of its reply.
    public static func records(in data: Data, session: String) -> [ConversationRecord] {
        var starts: [Step: Double] = [:]
        var records: [ConversationRecord] = []
        for (index, line) in data.split(separator: 0x0A).enumerated() where !line.isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let payload = object["data"] as? [String: Any] else { continue }
            switch object["type"] as? String {
            case "step/start":
                if let step = Step(payload), let time = milliseconds(object["time"]) { starts[step] = time }
            case "assistant/message":
                if let record = message(object, payload: payload, session: session,
                                        start: Step(payload).flatMap { starts[$0] }, sequence: index) {
                    records.append(record)
                }
            default:
                continue
            }
        }
        return records
    }

    private static func message(_ object: [String: Any], payload: [String: Any], session: String,
                                start: Double?, sequence: Int) -> ConversationRecord? {
        guard let usage = payload["usage"] as? [String: Any],
              let source = (payload["message"] as? [String: Any])?["source"] as? [String: Any],
              let name = source["model"] as? String, !name.isEmpty,
              let end = milliseconds(object["time"]) else { return nil }
        let input = usage["inputTokens"] as? Int ?? 0
        let output = usage["outputTokens"] as? Int ?? 0
        let cacheRead = usage["cacheReadTokens"] as? Int ?? 0
        let cacheWrite = usage["cacheWriteTokens"] as? Int ?? 0
        guard input + output + cacheRead + cacheWrite > 0 else { return nil }
        let firstChunk = (payload["stream"] as? [[String: Any]])?.first
            .flatMap { milliseconds($0["time"]) ?? milliseconds($0["time0"]) }
        let id = (object["seq"] as? Int).map { "\(session):\($0)" } ?? "\(session):\(sequence)"
        return ConversationRecord(app: .dsh, id: id, model: name,
                                  at: Date(timeIntervalSince1970: end / 1_000),
                                  inputTokens: input, outputTokens: output,
                                  cacheReadTokens: cacheRead, cacheWriteTokens: cacheWrite, session: session,
                                  firstTokenMs: elapsed(from: start, to: firstChunk),
                                  totalMs: elapsed(from: start, to: end))
    }

    private static func milliseconds(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, number.doubleValue > 0 else { return nil }
        return number.doubleValue
    }

    private static func elapsed(from start: Double?, to end: Double?) -> Int? {
        guard let start, let end, end >= start else { return nil }
        let ms = Int((end - start).rounded(.down))
        return ms > 0 ? ms : nil
    }
}
