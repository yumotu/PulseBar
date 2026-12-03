import Foundation
import Testing
@testable import PulseCore

struct ConversationPaceTests {
    private let start = Date(timeIntervalSince1970: 1_793_900_000)

    private func timing(_ model: String, app: ConversationApp = .claudeCode, minutesAgo: Double = 0,
                        output: Int, first: Int?, total: Int?) -> ConversationTiming {
        ConversationTiming(app: app, model: model, at: start.addingTimeInterval(-minutesAgo * 60),
                           outputTokens: output, firstTokenMs: first, totalMs: total)
    }

    @Test func anEmptyWindowIsIdleAndAnythingElseIsMeasured() {
        #expect(ConversationPaceRule.state(for: []) == .idle)
        let state = ConversationPaceRule.state(for: [timing("GLM-5.4", output: 10, first: 900, total: 2_000)])
        guard case .ready(let pace) = state else {
            Issue.record("expected a measured pace")
            return
        }
        #expect(pace.requests == 1)
    }

    @Test func speedCountsEveryReplyOverTheWholeWindow() {
        let pace = ConversationPaceRule.measure([
            timing("GLM-5.4", output: 9_000, first: 1_000, total: 90_000),
            timing("GLM-5.4", output: 3_000, first: nil, total: nil),
        ])
        #expect(pace.requests == 2)
        #expect(pace.timedRequests == 1)
        #expect(abs(pace.outputTokensPerMinute - 1_200) < 1e-9)
        #expect(ConversationFormat.tokensPerMinute(pace.outputTokensPerMinute) == "1.2K")
        #expect(ConversationFormat.tokensPerMinute(0) == "0")
        #expect(ConversationFormat.tokensPerMinute(184.4) == "184")
    }

    @Test func timeToFirstTokenIsTheMedianOfTheTimedRequests() {
        let odd = ConversationPaceRule.measure([
            timing("GLM-5.4", output: 100, first: 3_000, total: 4_000),
            timing("GLM-5.4", output: 100, first: 800, total: 2_000),
            timing("GLM-5.4", output: 100, first: 1_500, total: 3_000),
            timing("GLM-5.4", output: 100, first: nil, total: nil),
        ])
        #expect(odd.firstTokenMs == 1_500)
        let even = ConversationPaceRule.measure([
            timing("GLM-5.4", output: 100, first: 800, total: 2_000),
            timing("GLM-5.4", output: 100, first: 1_100, total: 2_000),
        ])
        #expect(even.firstTokenMs == 950)
        #expect(ConversationFormat.latency(ms: 950) == "950 ms")
        #expect(ConversationFormat.latency(ms: 1_210) == "1.2 s")
        #expect(ConversationFormat.latency(ms: 11_267) == "11.3 s")
        #expect(ConversationFormat.latency(ms: 34_640) == "34.6 s")
        #expect(ConversationFormat.latency(ms: 72_600) == "73 s")
        #expect(ConversationFormat.latency(ms: nil) == "—")
    }

    @Test func decodingWeighsRepliesByTheirLengthAndSkipsWhatCannotBeMeasured() {
        // 9,000 tokens in 90 s, 1,000 tokens in 10 s and a short 100 tokens in 0.5 s: 100.5 tok/s, so a
        // brief fast reply barely moves the figure. A one-token reply and a reply that arrived in one
        // piece say nothing about decoding.
        let pace = ConversationPaceRule.measure([
            timing("GLM-5.4", output: 9_000, first: 1_000, total: 91_000),
            timing("GLM-5.4", output: 1_000, first: 1_000, total: 11_000),
            timing("GLM-5.4", output: 100, first: 1_000, total: 1_500),
            timing("GLM-5.4", output: 1, first: 500, total: 600),
            timing("GLM-5.4", output: 400, first: 2_000, total: 2_000),
        ])
        #expect(pace.timedRequests == 5)
        #expect(abs((pace.tokensPerSecond ?? 0) - 10_100 / 100.5) < 1e-9)
        #expect(ConversationFormat.tokensPerSecond(pace.tokensPerSecond) == "100")
        #expect(ConversationFormat.tokensPerSecond(7.44) == "7.4")
        #expect(ConversationFormat.tokensPerSecond(nil) == "—")
        #expect(pace.firstTokenMs == 1_000)
    }

    @Test func aWindowWithoutAnyTimingHasNoLatencyOrDecodingFigure() {
        let pace = ConversationPaceRule.measure([timing("GLM-5.4", output: 50, first: nil, total: nil)])
        #expect(pace.requests == 1)
        #expect(pace.timedRequests == 0)
        #expect(pace.firstTokenMs == nil)
        #expect(pace.tokensPerSecond == nil)
        #expect(pace.models.first?.tokensPerSecond == nil)
    }

    @Test func modelsAreListedBusiestFirstWithTheirOwnFigures() {
        let pace = ConversationPaceRule.measure([
            timing("gemini-4-neon-high", app: .antigravity, output: 2_000, first: 900, total: 30_000),
            timing("GLM-5.4", output: 4_000, first: 1_100, total: 50_000),
            timing("GLM-5.4", output: 2_000, first: 1_500, total: 25_000),
            timing("deepseek-flash", app: .dsh, output: 1_000, first: 700, total: 27_000),
        ])
        // Ties keep the app order, so Antigravity comes before dsh.
        #expect(pace.models.map(\.model) == ["GLM-5.4", "gemini-4-neon-high", "deepseek-flash"])
        let glm = pace.models[0]
        #expect(glm.requests == 2)
        #expect(glm.timedRequests == 2)
        #expect(glm.firstTokenMs == 1_300)
        // 6,000 tokens in (48.9 + 23.5) seconds.
        #expect(abs((glm.tokensPerSecond ?? 0) - 82.872_9) < 1e-3)
        #expect(pace.models[1].app == .antigravity)
    }
}
