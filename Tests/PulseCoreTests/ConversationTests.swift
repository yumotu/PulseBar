import Foundation
import Testing
@testable import PulseCore

struct ConversationTests {
    private func row(_ app: ConversationApp, _ model: String, input: Int = 0, output: Int = 0,
                     cache: Int = 0, sessions: Int = 1) -> ConversationModelUsage {
        ConversationModelUsage(app: app, model: model, inputTokens: input, outputTokens: output,
                               cacheReadTokens: cache, sessions: sessions)
    }

    @Test func totalsAddOnlyTheUncachedInput() {
        let report = ConversationReport(period: .today, state: .ready, models: [
            row(.claudeCode, "GLM-5.4", input: 100, output: 20, cache: 1_000),
            row(.codex, "gpt-6.1-terra", input: 50, output: 5, cache: 300),
        ])
        #expect(report.totalInput == 150)
        #expect(report.totalOutput == 25)
        #expect(report.totalCacheRead == 1_300)
    }

    @Test func groupingFollowsTheAppOrderAndSortsBySpend() {
        let report = ConversationReport(period: .week, state: .ready, models: [
            row(.dsh, "deepseek-flash", input: 10),
            row(.claudeCode, "deepseek-flash", input: 4),
            row(.claudeCode, "GLM-5.4", input: 90),
            row(.codex, "gpt-6.1-terra", input: 30),
        ])
        let groups = report.groupedModels
        #expect(groups.map(\.app) == [.claudeCode, .codex, .dsh])
        #expect(groups[0].models.map(\.model) == ["GLM-5.4", "deepseek-flash"])
        #expect(groups[1].models.map(\.model) == ["gpt-6.1-terra"])
    }

    @Test func theSameModelNameInTwoAppsStaysTwoRows() {
        let claude = row(.claudeCode, "deepseek-flash", input: 1)
        let dsh = row(.dsh, "deepseek-flash", input: 1)
        #expect(claude.id != dsh.id)
        let report = ConversationReport(period: .today, state: .ready, models: [claude, dsh])
        #expect(report.groupedModels.count == 2)
    }

    @Test func anEmptyReportHasNoGroupsOrSpend() {
        let report = ConversationReport(period: .today, state: .empty)
        #expect(report.groupedModels.isEmpty)
        #expect(report.totalInput == 0)
        #expect(report.totalOutput == 0)
        #expect(report.totalCacheRead == 0)
    }

    @Test func reportStatesRoundTripThroughJSON() throws {
        let states: [ConversationState] = [.loading, .ready, .empty, .unavailable("权限不足")]
        for state in states {
            let report = ConversationReport(period: .week, state: state, models: [row(.codex, "gpt-6.2-sol")])
            let data = try JSONEncoder().encode(report)
            #expect(try JSONDecoder().decode(ConversationReport.self, from: data) == report)
        }
    }
}
