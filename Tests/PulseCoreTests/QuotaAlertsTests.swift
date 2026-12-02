import Foundation
import Testing
@testable import PulseCore

struct QuotaAlertsTests {
    private let now = Date(timeIntervalSince1970: 1_793_000_000)

    private func source(_ remaining: Double?, sourceID: String = "codex", name: String = "Codex",
                        resetsAt: Date? = nil, state: QuotaSourceState = .ready,
                        kind: QuotaSourceKind = .subscription) -> QuotaSource {
        let gauge = QuotaGauge(id: "5h", label: "5 小时", kind: .window, remaining: remaining, resetsAt: resetsAt)
        return QuotaSource(id: sourceID, name: name, kind: kind, state: state,
                           groups: [QuotaGroup(id: "account", models: [], gauges: [gauge])], updatedAt: now)
    }

    private func evaluate(_ remaining: Double?, _ state: inout QuotaAlertRules.State,
                          resetsAt: Date? = nil, sourceState: QuotaSourceState = .ready) -> [QuotaAlertRules.Alert] {
        QuotaAlertRules.evaluate(sources: [source(remaining, resetsAt: resetsAt, state: sourceState)], state: &state)
    }

    @Test func firstReadingBelowAQuarterAnnouncesOnlyOnce() {
        var state = QuotaAlertRules.State()
        let first = evaluate(0.22, &state)
        #expect(first.count == 1)
        #expect(first.first?.threshold == 25)
        #expect(first.first?.remaining == 0.22)
        #expect(evaluate(0.22, &state).isEmpty)
    }

    @Test func everyStepAnnouncesOnce() {
        var state = QuotaAlertRules.State()
        let reset = now.addingTimeInterval(3_600)
        #expect(evaluate(0.76, &state).isEmpty)
        #expect(evaluate(0.74, &state).map(\.threshold) == [75])
        #expect(evaluate(0.49, &state).map(\.threshold) == [50])
        #expect(evaluate(0.24, &state).map(\.threshold) == [25])
        #expect(evaluate(0.09, &state).map(\.threshold) == [10])
        #expect(evaluate(0.049, &state).map(\.threshold) == [5])
        #expect(evaluate(0.0, &state).map(\.threshold) == [0])
        #expect(evaluate(0.0, &state).isEmpty)
        // A new cycle re-arms even though the previous one had announced every step.
        #expect(evaluate(0.74, &state, resetsAt: reset).map(\.threshold) == [75])
    }

    @Test func exactThresholdCountsAsCrossed() {
        var state = QuotaAlertRules.State()
        #expect(evaluate(1.0, &state).isEmpty)
        #expect(evaluate(0.75, &state).map(\.threshold) == [75])
    }

    @Test func oneIntervalThatSkipsStepsFoldsIntoOneReminder() {
        var state = QuotaAlertRules.State()
        _ = evaluate(0.8, &state)
        let jump = evaluate(0.2, &state)
        #expect(jump.count == 1)
        #expect(jump.first?.threshold == 25)
        #expect(jump.first?.remaining == 0.2)
        #expect(evaluate(0.2, &state).isEmpty)
        #expect(evaluate(0.0, &state).map(\.threshold) == [0])
    }

    @Test func aNewResetTimeStartsTheStepsOver() {
        var state = QuotaAlertRules.State()
        let firstReset = now.addingTimeInterval(1_800)
        let nextReset = now.addingTimeInterval(7 * 86_400)
        _ = evaluate(0.1, &state, resetsAt: firstReset)
        #expect(evaluate(1.0, &state, resetsAt: nextReset).isEmpty)
        #expect(evaluate(0.7, &state, resetsAt: nextReset).map(\.threshold) == [75])
    }

    @Test func aFigureThatJumpsBackUpRearmsWithoutAResetTime() {
        var state = QuotaAlertRules.State()
        _ = evaluate(0.1, &state)
        #expect(evaluate(0.95, &state).isEmpty)
        #expect(evaluate(0.7, &state).map(\.threshold) == [75])
    }

    @Test func onlyFreshSubscriptionWindowsAreConsidered() {
        var state = QuotaAlertRules.State()
        #expect(evaluate(0.2, &state, sourceState: .offline).isEmpty)
        #expect(evaluate(0.2, &state, sourceState: .loading).isEmpty)
        #expect(evaluate(0.2, &state, sourceState: .failed("x")).isEmpty)
        #expect(QuotaAlertRules.evaluate(sources: [source(0.2, kind: .balance)], state: &state).isEmpty)
        #expect(QuotaAlertRules.evaluate(sources: [source(nil)], state: &state).isEmpty)
        // Stale figures shown while a refresh is in flight still advance the steps.
        #expect(evaluate(0.2, &state, sourceState: .refreshing).map(\.threshold) == [25])
    }

    @Test func sourcesAreTrackedSeparately() {
        var state = QuotaAlertRules.State()
        let antigravity = source(0.6, sourceID: "antigravity", name: "Google Antigravity")
        let codex = source(0.6, sourceID: "codex", name: "Codex")
        #expect(QuotaAlertRules.evaluate(sources: [antigravity], state: &state).map(\.threshold) == [75])
        #expect(QuotaAlertRules.evaluate(sources: [antigravity, codex], state: &state).map(\.threshold) == [75])
        #expect(QuotaAlertRules.evaluate(sources: [antigravity, codex], state: &state).isEmpty)
    }

    @Test func stateSurvivesEncoding() throws {
        var state = QuotaAlertRules.State()
        _ = evaluate(0.4, &state)
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(QuotaAlertRules.State.self, from: data)
        #expect(decoded == state)
    }

    @Test func messagesCarryTheRealFigureAndReset() {
        let reset = now.addingTimeInterval(1_800)
        let alert = QuotaAlertRules.Alert(sourceID: "antigravity", sourceName: "Google Antigravity",
                                          gaugeID: "gemini", label: "5 小时", remaining: 0.24,
                                          resetsAt: reset, threshold: 25)
        let message = QuotaAlertRules.message(alert, now: now)
        #expect(message.title == "额度提醒")
        #expect(message.body == "Google Antigravity · 5 小时 剩余 24%，30 分钟后重置")

        let spent = QuotaAlertRules.Alert(sourceID: "codex", sourceName: "Codex", gaugeID: "weekly",
                                          label: "每周", remaining: 0, resetsAt: nil, threshold: 0)
        #expect(QuotaAlertRules.message(spent, now: now).title == "额度已用尽")
        #expect(QuotaAlertRules.message(spent, now: now).body == "Codex · 每周 已用尽")
    }
}
