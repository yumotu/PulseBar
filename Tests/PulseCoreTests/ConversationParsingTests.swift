import Foundation
import Testing
@testable import PulseCore

struct ConversationParsingTests {
    private func line(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    private func claude(_ usage: [String: Any], model: String = "GLM-5.4",
                        type: String = "assistant", session: String? = "s1",
                        id: String = "m1", timestamp: String = "2026-12-02T07:36:40.123Z") -> [String: Any] {
        var root: [String: Any] = ["type": type, "timestamp": timestamp,
                                   "message": ["id": id, "model": model, "usage": usage]]
        if let session { root["sessionId"] = session }
        return root
    }

    @Test func anAssistantMessageBecomesARecord() throws {
        let root = claude(["input_tokens": 100, "output_tokens": 20, "cache_read_input_tokens": 500,
                           "cache_creation_input_tokens": 0])
        let record = try #require(ConversationParsing.claudeRecord(root, fallbackSession: "file"))
        #expect(record.app == .claudeCode)
        #expect(record.model == "GLM-5.4")
        #expect(record.inputTokens == 100)
        #expect(record.outputTokens == 20)
        #expect(record.cacheReadTokens == 500)
        #expect(record.session == "s1")
        #expect(record.id == "m1")
        #expect(abs(record.at.timeIntervalSince1970 - 1_796_197_000) < 86_400)
    }

    @Test func syntheticAndEmptyMessagesAreSkipped() {
        #expect(ConversationParsing.claudeRecord(claude([:], model: "<synthetic>"), fallbackSession: "f") == nil)
        #expect(ConversationParsing.claudeRecord(
            claude(["input_tokens": 0, "output_tokens": 0, "cache_read_input_tokens": 0]),
            fallbackSession: "f") == nil)
        #expect(ConversationParsing.claudeRecord(claude([:], type: "user"), fallbackSession: "f") == nil)
    }

    @Test func aMissingSessionFallsBackToTheFile() throws {
        let root = claude(["input_tokens": 5], session: nil)
        let record = try #require(ConversationParsing.claudeRecord(root, fallbackSession: "session-file"))
        #expect(record.session == "session-file")
    }

    @Test func codexCountsOnlyTheUncachedInput() throws {
        let root: [String: Any] = [
            "timestamp": "2026-12-02T07:36:40.000Z",
            "payload": ["type": "token_count", "info": ["last_token_usage": [
                "input_tokens": 1_000, "cached_input_tokens": 900, "output_tokens": 50,
            ]]],
        ]
        let record = try #require(ConversationParsing.codexRecord(root, model: "gpt-6.1-terra",
                                                                  session: "s", sequence: 3))
        #expect(record.inputTokens == 100)
        #expect(record.cacheReadTokens == 900)
        #expect(record.outputTokens == 50)
        #expect(record.id == "s:3")
        #expect(record.model == "gpt-6.1-terra")
    }

    @Test func codexSkipsEmptyTurnsAndReadsTheModelEvent() {
        let empty: [String: Any] = [
            "timestamp": "2026-12-02T07:36:40.000Z",
            "payload": ["type": "token_count", "info": ["last_token_usage": [:]]],
        ]
        #expect(ConversationParsing.codexRecord(empty, model: "m", session: "s", sequence: 1) == nil)
        let context: [String: Any] = ["payload": ["type": "turn_context", "model": "gpt-6.2-sol"]]
        #expect(ConversationParsing.codexModel(context) == "gpt-6.2-sol")
    }
}

struct ConversationAggregatorTests {
    private let now: Date
    private let calendar: Calendar

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        self.calendar = calendar
        self.now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!
    }

    private func at(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func record(_ app: ConversationApp = .claudeCode, id: String, model: String = "GLM-5.4",
                        at date: Date? = nil, input: Int = 10, output: Int = 5, cache: Int = 0,
                        session: String = "s") -> ConversationRecord {
        ConversationRecord(app: app, id: id, model: model, at: date ?? at(2, 9),
                           inputTokens: input, outputTokens: output, cacheReadTokens: cache, session: session)
    }

    @Test func repeatedIdsKeepOnlyTheFullestFigure() {
        let report = ConversationAggregator.report(from: [
            record(id: "m1", input: 10, output: 5, cache: 100),
            record(id: "m1", input: 12, output: 6, cache: 120),
        ], period: .today, now: now, calendar: calendar)
        #expect(report.models.count == 1)
        #expect(report.models[0].turns == 1)
        #expect(report.models[0].inputTokens == 12)
        #expect(report.models[0].outputTokens == 6)
        #expect(report.models[0].cacheReadTokens == 120)
    }

    @Test func todayStartsAtMidnightAndWeekCoversSevenDays() {
        let today = ConversationAggregator.report(from: [
            record(id: "a", at: at(2, 0, 0)),
            record(id: "b", at: at(1, 23, 59)),
        ], period: .today, now: now, calendar: calendar)
        #expect(today.models.first?.turns == 1)

        let week = ConversationAggregator.report(from: [
            record(id: "a", at: at(26, month: 11), input: 1),   // six days before the 2nd
            record(id: "b", at: at(25, 23, 59, month: 11), input: 1),
        ], period: .week, now: now, calendar: calendar)
        #expect(week.models.first?.turns == 1)
    }

    @Test func sessionsCountOnceAcrossModelsAndOncePerApp() {
        let report = ConversationAggregator.report(from: [
            record(id: "a", model: "GLM-5.4", session: "same"),
            record(id: "b", model: "deepseek-flash", session: "same"),
            record(.codex, id: "c", model: "gpt-6.1-terra", session: "same"),
        ], period: .today, now: now, calendar: calendar)
        #expect(report.sessionCount == 2)
        #expect(report.models.first { $0.model == "GLM-5.4" }?.sessions == 1)
        #expect(report.models.first { $0.model == "deepseek-flash" }?.sessions == 1)
    }

    @Test func groupsFollowTheAppOrderThenSpend() {
        let report = ConversationAggregator.report(from: [
            record(.dsh, id: "d", model: "deepseek-flash", input: 1),
            record(.claudeCode, id: "c1", model: "deepseek-flash", input: 2),
            record(.claudeCode, id: "c2", model: "GLM-5.4", input: 90),
            record(.codex, id: "x", model: "gpt-6.1-terra", input: 30),
        ], period: .today, now: now, calendar: calendar)
        #expect(report.groupedModels.map(\.app) == [.claudeCode, .codex, .dsh])
        #expect(report.groupedModels[0].models.map(\.model) == ["GLM-5.4", "deepseek-flash"])
    }

    @Test func aWindowWithoutRecordsIsEmptyAndKeepsTheCallersNotes() {
        let report = ConversationAggregator.report(from: [], period: .week, now: now, calendar: calendar,
                                                   problems: ["一个文件读取失败"], footnotes: ["说明"])
        #expect(report.state == .empty)
        #expect(report.models.isEmpty)
        #expect(report.sessionCount == 0)
        #expect(report.problems == ["一个文件读取失败"])
        #expect(report.footnotes == ["说明"])
        #expect(report.updatedAt == now)
    }
}
