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
                        written: Int = 0, session: String = "s") -> ConversationRecord {
        ConversationRecord(app: app, id: id, model: model, at: date ?? at(2, 9),
                           inputTokens: input, outputTokens: output, cacheReadTokens: cache,
                           cacheWriteTokens: written, session: session)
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
        #expect(report.cost == nil)
    }

    private func cost(_ model: String, in report: ConversationReport) -> ConversationModelUsage? {
        report.models.first { $0.model == model }
    }

    @Test func eachRequestIsPricedAtItsOwnMomentAndLength() throws {
        // 10:00 and 12:30 on Wednesday the 2nd in Beijing, an hour either side of the midday break.
        let beijingMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 2))!
        let beijingNoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 4, minute: 30))!
        let report = ConversationAggregator.report(from: [
            record(.dsh, id: "p", model: "deepseek-flash", at: beijingMorning, input: 1_000_000, output: 0),
            record(.dsh, id: "o", model: "deepseek-flash", at: beijingNoon, input: 1_000_000, output: 0),
            record(.codex, id: "s", model: "gpt-6.1-terra", input: 100_000, output: 0),
            record(.codex, id: "l", model: "gpt-6.1-terra", input: 300_000, output: 0),
            record(.codex, id: "q", model: "qwen4-max", input: 1_000_000, output: 0, cache: 5_000_000),
            record(.claudeCode, id: "u", model: "internal-v9", input: 900_000),
        ], period: .today, now: now, calendar: calendar)
        let deepSeek = try #require(cost("deepseek-flash", in: report))
        #expect(abs((deepSeek.costUSD ?? 0) - 0.45) < 1e-9)
        #expect(deepSeek.pricing == .full)
        let terra = try #require(cost("gpt-6.1-terra", in: report))
        #expect(abs((terra.costUSD ?? 0) - 0.70) < 1e-9)
        let qwen = try #require(cost("qwen4-max", in: report))
        #expect(abs((qwen.costUSD ?? 0) - 1.413) < 1e-9)
        #expect(qwen.pricing == .partial)
        let unknown = try #require(cost("internal-v9", in: report))
        #expect(unknown.costUSD == nil)
        #expect(unknown.pricing == .none)

        let total = try #require(report.cost)
        #expect(abs(total.total - 2.563) < 1e-9)
        #expect(total.isPartial)
        #expect(total.partialModels == ["qwen4-max"])
        #expect(total.unpricedModels == ["internal-v9"])
        #expect(total.days.count == 1)
        #expect(abs((total.days.first?.costUSD ?? 0) - 2.563) < 1e-9)
    }

    @Test func cacheWritesAreBilledAtTheModelsOwnPrice() throws {
        let report = ConversationAggregator.report(from: [
            record(.claudeCode, id: "c", model: "claude-sonnet-5-5", input: 0, output: 0, cache: 1_000_000),
            record(.claudeCode, id: "w", model: "claude-sonnet-5-5", input: 0, output: 0, written: 1_000_000),
            record(.codex, id: "o", model: "gpt-6.1-sol", input: 100_000, output: 0),
        ], period: .today, now: now, calendar: calendar)
        // A cached read at $0.10 plus a cache write at 1.25x the $2.00 input price.
        let claude = try #require(cost("claude-sonnet-5-5", in: report))
        #expect(abs((claude.costUSD ?? 0) - 2.60) < 1e-9)
        #expect(claude.pricing == .full)
        let openAI = try #require(cost("gpt-6.1-sol", in: report))
        #expect(abs((openAI.costUSD ?? 0) - 0.20) < 1e-9)
    }

    @Test func aWeekListsSevenDaysIncludingTheQuietOnes() throws {
        let report = ConversationAggregator.report(from: [
            record(.codex, id: "old", model: "gpt-6-luna", at: at(27, month: 11), input: 100_000, output: 0),
            record(.codex, id: "new", model: "gpt-6-luna", at: at(2, 9), input: 200_000, output: 0),
        ], period: .week, now: now, calendar: calendar)
        let days = try #require(report.cost?.days)
        #expect(days.count == 7)
        #expect(ConversationFormat.day(days.first!.date) == "11-26")
        #expect(ConversationFormat.day(days.last!.date) == "12-02")
        let expected: [Double] = [0, 0.01, 0, 0, 0, 0, 0.02]
        #expect(days.count == expected.count)
        for (day, figure) in zip(days, expected) { #expect(abs(day.costUSD - figure) < 1e-9) }
        #expect(abs((report.cost?.total ?? 0) - 0.03) < 1e-9)
    }

    @Test func anUnpricedModelKeepsTheFigureAtZeroAndSaysSo() throws {
        let report = ConversationAggregator.report(from: [
            record(.claudeCode, id: "u", model: "internal-v9", input: 500_000, output: 0),
        ], period: .today, now: now, calendar: calendar)
        let total = try #require(report.cost)
        #expect(total.total == 0)
        #expect(!total.isPartial)
        #expect(total.unpricedModels == ["internal-v9"])
        #expect(total.notes.count == 2)
    }

    @Test func aFinishedCodexTurnKeepsWhenItEndedAndItsFirstToken() throws {
        let end = try #require(ConversationParsing.codexTurnEnd([
            "timestamp": "2026-12-04T08:00:00.250Z",
            "payload": ["type": "task_complete", "time_to_first_token_ms": 1234, "duration_ms": 9000],
        ]))
        #expect(end.firstTokenMs == 1234)
        #expect(abs(end.at.timeIntervalSince1970 - 1_796_371_200.25) < 1)
        let unmeasured: [String: Any] = ["timestamp": "2026-12-04T08:00:00Z",
                                         "payload": ["type": "task_complete", "time_to_first_token_ms": NSNull()]]
        #expect(ConversationParsing.codexTurnEnd(unmeasured)?.firstTokenMs == nil)
        let counted: [String: Any] = ["timestamp": "2026-12-04T08:00:00Z", "payload": ["type": "token_count"]]
        #expect(ConversationParsing.codexTurnEnd(counted) == nil)
        #expect(ConversationParsing.codexTurnAborted(["payload": ["type": "turn_aborted"]]))
        #expect(!ConversationParsing.codexTurnAborted(["payload": ["type": "task_complete"]]))
    }
}
