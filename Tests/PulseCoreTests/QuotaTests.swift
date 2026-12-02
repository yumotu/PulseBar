import Foundation
import Testing
@testable import PulseCore

struct QuotaTests {
    private let epoch = Date(timeIntervalSince1970: 1_793_000_000)
    private func later(_ seconds: TimeInterval) -> Date { epoch.addingTimeInterval(seconds) }

    private func window(_ remaining: Double?, label: String = "5 小时", resetsAt: Date? = nil,
                        limitReached: Bool = false) -> QuotaGauge {
        QuotaGauge(id: label, label: label, kind: .window, remaining: remaining, resetsAt: resetsAt, limitReached: limitReached)
    }

    @Test func remainingRoundsAndKeepsUnknownApartFromEmpty() {
        #expect(QuotaFormat.remaining(nil) == "—")
        #expect(QuotaFormat.remaining(.nan) == "—")
        #expect(QuotaFormat.remaining(0.5726) == "57%")
        #expect(QuotaFormat.remaining(0.7607) == "76%")
        #expect(QuotaFormat.remaining(0.004) == "<1%")
        #expect(QuotaFormat.remaining(0.004, limitReached: true) == "0%")
        #expect(QuotaFormat.remaining(0) == "0%")
        #expect(QuotaFormat.remaining(1) == "100%")
        #expect(QuotaFormat.remaining(1.4) == "100%")
        #expect(QuotaFormat.remaining(-0.2) == "0%")
    }

    @Test func levelIsJudgedOnWhatIsLeft() {
        #expect(QuotaFormat.level(remaining: 0.76, limitReached: false) == .healthy)
        #expect(QuotaFormat.level(remaining: 0.25, limitReached: false) == .healthy)
        #expect(QuotaFormat.level(remaining: 0.249, limitReached: false) == .warning)
        #expect(QuotaFormat.level(remaining: 0.08, limitReached: false) == .warning)
        #expect(QuotaFormat.level(remaining: 0.079, limitReached: false) == .critical)
        #expect(QuotaFormat.level(remaining: 0.6, limitReached: true) == .critical)
        #expect(QuotaFormat.level(remaining: nil, limitReached: false) == .unknown)
        #expect(QuotaFormat.level(remaining: nil, limitReached: true) == .critical)
        #expect(QuotaFormat.level(remaining: .nan, limitReached: false) == .unknown)
        #expect(QuotaFormat.level(remaining: .infinity, limitReached: false) == .unknown)
        #expect(QuotaFormat.level(remaining: -.infinity, limitReached: false) == .unknown)
        #expect(QuotaFormat.level(remaining: .infinity, limitReached: true) == .critical)
        #expect(window(.infinity).statusLabel == nil)
        #expect(window(.infinity).level == .unknown)
    }

    @Test func resetCountsDownWithinADayThenNamesTheMoment() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        #expect(QuotaFormat.reset(nil, now: epoch) == nil)
        #expect(QuotaFormat.reset(later(-50), now: epoch) == "1 分钟内重置")
        #expect(QuotaFormat.reset(later(60), now: epoch) == "1 分钟内重置")
        #expect(QuotaFormat.reset(later(5 * 60), now: epoch) == "5 分钟后重置")
        #expect(QuotaFormat.reset(later(2 * 3600 + 21 * 60 + 30), now: epoch) == "2 小时 21 分后重置")
        let far = later(6 * 86400 + 3600)
        #expect(QuotaFormat.reset(far, now: epoch, calendar: calendar) == QuotaFormat.dateTime(far, now: epoch, calendar: calendar) + " 重置")

        let thisYear = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 14, minute: 13, second: 9)))
        let nextYear = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 8, minute: 0)))
        #expect(QuotaFormat.clock(thisYear, calendar: calendar) == "14:13")
        #expect(QuotaFormat.dateTime(thisYear, now: epoch, calendar: calendar) == "12-08 14:13")
        #expect(QuotaFormat.dateTime(nextYear, now: epoch, calendar: calendar) == "2027-01-02 08:00")
    }

    @Test func figuresUseGroupingAndCompactUnits() {
        #expect(QuotaFormat.tokens(nil) == "—")
        #expect(QuotaFormat.tokens(999) == "999")
        #expect(QuotaFormat.tokens(2_505) == "2.5K")
        #expect(QuotaFormat.tokens(16_750) == "17K")
        #expect(QuotaFormat.tokens(167_506) == "168K")
        #expect(QuotaFormat.tokens(999_499) == "999K")
        #expect(QuotaFormat.tokens(999_500) == "1.0M")
        #expect(QuotaFormat.tokens(999_999) == "1.0M")
        #expect(QuotaFormat.tokens(318_450_279) == "318M")
        #expect(QuotaFormat.tokens(598_022_602) == "598M")
        #expect(QuotaFormat.tokens(2_100_000_000) == "2.1B")
        #expect(QuotaFormat.tokens(-5) == "—")
        #expect(QuotaFormat.count(0) == "0")
        #expect(QuotaFormat.count(2658) == "2,658")
        #expect(QuotaFormat.count(1_234_567) == "1,234,567")
    }

    @Test func statusWordsSeparateRunningLowFromActuallyCapped() {
        #expect(window(0.76).statusLabel == nil)
        #expect(window(nil).statusLabel == nil)
        #expect(window(0.12).statusLabel == "余量偏低")
        #expect(window(0.04).statusLabel == "即将耗尽")
        #expect(window(0, limitReached: true).statusLabel == "已达上限")
        #expect(window(0.05, limitReached: true).statusLabel == "已达上限")
    }

    @Test func balancePutsAKnownCurrencySymbolInFrontAndOtherwiseNamesTheCode() {
        func balance(_ amount: String?, _ currency: String?) -> String {
            QuotaFormat.balance(QuotaGauge(id: "b", label: "余额", kind: .balance, amount: amount, currency: currency))
        }
        #expect(balance("217.05", "CNY") == "¥217.05")
        #expect(balance("3.5", "usd") == "$3.5")
        #expect(balance("12", "EUR") == "€12")
        #expect(balance("12", "GBP") == "£12")
        #expect(balance("1000", "JPY") == "JPY 1000")
        #expect(balance("1000", nil) == "1000")
        #expect(balance(nil, "CNY") == "—")
        #expect(balance("", "CNY") == "—")
    }

    @Test func modelListsFoldLongGroups() {
        #expect(QuotaFormat.models([]) == "")
        #expect(QuotaFormat.models(["A", "B"]) == "A · B")
        #expect(QuotaFormat.models(["A", "B", "C"]) == "A · B · C")
        #expect(QuotaFormat.models(["A", "B", "C", "D"]) == "A · B · C 等 4 个模型")
    }

    @Test func tightestIsTheLowestWindowAcrossSourcesWithFigures() throws {
        let gemini = QuotaSource(id: "antigravity", name: "Antigravity", kind: .subscription, state: .ready, groups: [
            QuotaGroup(id: "gemini", models: ["Neon"], gauges: [window(0.76, label: "每周"), window(0.57)]),
            QuotaGroup(id: "3p", models: ["Opus"], gauges: [window(0.5, label: "每周"), window(1)])
        ])
        let codex = QuotaSource(id: "codex", name: "Codex", kind: .subscription, state: .ready, groups: [
            QuotaGroup(id: "all", models: ["Terra"], gauges: [
                window(0, resetsAt: later(3600), limitReached: true), window(0.68, label: "每周", resetsAt: later(5 * 86400))])
        ])
        let tightest = try #require(QuotaSummary.tightest(in: [gemini, codex]))
        #expect(tightest.source == "codex")
        #expect(tightest.gauge.label == "5 小时")

        #expect(QuotaSummary.tightest(in: [gemini])?.gauge.label == "每周")
        #expect(QuotaSummary.tightest(in: []) == nil)
    }

    @Test func tightestIgnoresBalancesSpendAndSourcesWithoutFigures() {
        let balance = QuotaSource(id: "deepseek", name: "DeepSeek", kind: .balance, state: .ready, groups: [
            QuotaGroup(id: "k", models: ["DeepSeek"], gauges: [QuotaGauge(id: "b", label: "余额", kind: .balance, amount: "0.00", currency: "CNY")])
        ])
        let spend = QuotaSource(id: "gateway", name: "Gateway", kind: .usage, state: .ready, usage: [QuotaUsage(id: "glm", model: "GLM-5.4", requests: 10, period: "24 小时")])
        let signedOut = QuotaSource(id: "codex", name: "Codex", kind: .subscription, state: .unauthorized("登录已过期"), groups: [
            QuotaGroup(id: "all", models: [], gauges: [window(0)])
        ])
        let unknown = QuotaSource(id: "codex2", name: "Codex", kind: .subscription, state: .ready, groups: [
            QuotaGroup(id: "all", models: [], gauges: [window(nil)])
        ])
        #expect(QuotaSummary.tightest(in: [balance, spend, signedOut, unknown]) == nil)

        let offline = QuotaSource(id: "codex", name: "Codex", kind: .subscription, state: .offline, groups: [
            QuotaGroup(id: "all", models: [], gauges: [window(0.2)])
        ])
        #expect(QuotaSummary.tightest(in: [balance, spend, offline])?.source == "codex")
    }

    @Test func equalRemainingsPreferTheCappedWindowThenTheEarlierReset() {
        func source(_ id: String, resetsAt: Date?, limitReached: Bool) -> QuotaSource {
            QuotaSource(id: id, name: id, kind: .subscription, state: .ready,
                        groups: [QuotaGroup(id: "g", models: [], gauges: [window(0.3, resetsAt: resetsAt, limitReached: limitReached)])])
        }
        #expect(QuotaSummary.tightest(in: [source("a", resetsAt: later(100), limitReached: false), source("b", resetsAt: later(50), limitReached: true)])?.source == "b")
        #expect(QuotaSummary.tightest(in: [source("a", resetsAt: later(100), limitReached: false), source("b", resetsAt: later(50), limitReached: false)])?.source == "b")
        #expect(QuotaSummary.tightest(in: [source("a", resetsAt: nil, limitReached: false), source("b", resetsAt: later(50), limitReached: false)])?.source == "a")
    }

    @Test func onlyLaterFailuresKeepEarlierFiguresAndNameTheProblem() {
        #expect([QuotaSourceState.refreshing, .ready, .offline, .failed("x")].allSatisfy { $0.keepsData })
        #expect([QuotaSourceState.idle, .loading, .unconfigured("x"), .unauthorized("x")].allSatisfy { !$0.keepsData })
        #expect(QuotaSourceState.unconfigured("未找到 agy").problem == "未找到 agy")
        #expect(QuotaSourceState.unauthorized("登录已过期").problem == "登录已过期")
        #expect(QuotaSourceState.failed("退出码 1").problem == "退出码 1")
        #expect(QuotaSourceState.offline.problem == "网络不可用")
        #expect(QuotaSourceState.ready.problem == nil)
    }

    @Test func staleFlagFollowsEachSourcesOwnDeadlineAndSkipsLocalSpend() {
        let remote = QuotaSource(id: "codex", name: "Codex", kind: .subscription, state: .ready, updatedAt: later(-1000))
        let slow = QuotaSource(id: "agy", name: "Antigravity", kind: .subscription, state: .ready, updatedAt: later(-1000), staleAfter: 5400)
        let local = QuotaSource(id: "gateway", name: "Gateway", kind: .usage, state: .ready, updatedAt: later(-999_999))
        let never = QuotaSource(id: "x", name: "X", kind: .subscription, state: .ready)
        let now = later(0)
        #expect(remote.isStale(now: now))
        #expect(!slow.isStale(now: now))
        #expect(!local.isStale(now: now))
        #expect(!never.isStale(now: now))
        #expect(!remote.isStale(now: later(-100)))
    }

    @Test func sourcesRoundTripThroughJSONIncludingStateHints() throws {
        let source = QuotaSource(id: "codex", name: "Codex", badge: "Plus", kind: .subscription, state: .failed("无法识别的响应"), groups: [
            QuotaGroup(id: "all", models: ["GPT-6.1 Terra"], gauges: [
                window(0.68, label: "每周", resetsAt: later(86400)), QuotaGauge(id: "b", label: "余额", kind: .balance, amount: "3.05", currency: "CNY")])
        ], notices: [QuotaNotice(id: "astra", model: "GPT-6 Astra", status: "已达上限", detail: "1 小时后恢复", level: .critical)],
           footnotes: ["重置额度券 2 张"], usage: [QuotaUsage(id: "glm", model: "GLM-5.4", requests: 2658, inputTokens: 318_450_279, failures: 338, period: "24 小时")],
           updatedAt: later(0))
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(QuotaSource.self, from: encoder.encode(source))
        #expect(decoded == source)
        for state in [QuotaSourceState.idle, .loading, .refreshing, .ready, .unauthorized("重新登录"), .offline, .unconfigured("未找到")] {
            #expect(try decoder.decode(QuotaSourceState.self, from: encoder.encode(state)) == state)
        }
    }
}
