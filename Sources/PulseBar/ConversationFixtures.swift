import Foundation
import PulseCore

/// Canned conversation spend for reviewing the quota page without reading any local record.
enum ConversationFixture: String, CaseIterable, Identifiable {
    case normal, loading, empty, unavailable, partial, edge
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "正常"
        case .loading: return "统计中"
        case .empty: return "无记录"
        case .unavailable: return "无法读取"
        case .partial: return "部分来源失败"
        case .edge: return "边界"
        }
    }
}

enum ConversationFixtures {
    static let footnotes = [
        "统计自本机会话记录：Claude Code、Codex、Antigravity、dsh；不读取对话内容。",
        "输入为非缓存部分，缓存读取单列；同一会话可能使用多个模型。",
    ]
    /// How the six days before today share of a week's spend.
    private static let earlierDays: [Double] = [0.9, 1.1, 1.4, 0.7, 1.2, 1.1]

    /// The figures as the machine the demo stands for shows them: only installed applications count.
    static func make(_ fixture: ConversationFixture, period: ConversationPeriod, now: Date = Date(),
                     toolchain: Toolchain = .complete) -> ConversationReport {
        let report = full(fixture, period: period, now: now)
        let apps = toolchain.conversationApps
        guard report.state == .ready || report.state == .empty else { return report }
        guard !apps.isEmpty else {
            return ConversationReport(period: period, state: .unavailable("未检测到可读取会话记录的工具。"))
        }
        var limited = limit(report, to: apps)
        limited.footnotes = report.state == .empty ? [ConversationAggregator.footnotes(for: apps)[0]]
            : ConversationAggregator.footnotes(for: apps)
        return limited
    }

    private static func full(_ fixture: ConversationFixture, period: ConversationPeriod, now: Date) -> ConversationReport {
        switch fixture {
        case .normal:
            return report(period: period, models: normalModels(week: period == .week), sessions: period == .week ? 141 : 28,
                          now: now, todayCost: period == .week ? costOfToday(now: now) : nil)
        case .loading:
            return ConversationReport(period: period, state: .loading, footnotes: footnotes)
        case .empty:
            return ConversationReport(period: period, state: .empty, footnotes: [footnotes[0]])
        case .unavailable:
            return ConversationReport(period: period,
                                      state: .unavailable("未找到可读取的会话记录目录"),
                                      footnotes: footnotes)
        case .partial:
            return report(period: period, models: [
                row(.codex, "gpt-6.1-terra", turns: 183, input: 1_527_993, output: 89_719, cache: 38_119_296, sessions: 6),
                row(.codex, "vendor/Qwen4-Max", turns: 1415, input: 3_680_081, output: 690_867, cache: 464_840_448, sessions: 15),
                row(.dsh, "deepseek-flash", turns: 302, input: 341_177, output: 188_924, cache: 88_106_752, sessions: 2),
                row(.claudeCode, "internal-router-v9", turns: 7, input: 240_000, output: 31_000, cache: 0, sessions: 1),
            ], sessions: 24, now: now, todayCost: period == .week ? 4.2 : nil,
               problems: ["Claude Code 会话记录读取失败：权限不足", "Antigravity 会话记录读取失败：数据库忙"])
        case .edge:
            return report(period: period, models: [
                row(.claudeCode, "unknown", turns: 1, input: 12, output: 0, cache: 0, sessions: 1),
                row(.codex, "gpt-6-luna", turns: 1, input: 12, output: 0, cache: 0, sessions: 1),
            ], sessions: 2, now: now, todayCost: period == .week ? 0 : nil, sparse: true)
        }
    }

    /// The day's figures come from a real reading; a week is taken as 6.5 times a day.
    private static func normalModels(week: Bool) -> [ConversationModelUsage] {
        func scaled(_ value: Int) -> Int { week ? Int((Double(value) * 6.5).rounded()) : value }
        var models = [
            row(.claudeCode, "GLM-5.4", turns: scaled(5349), input: scaled(48_944_385),
                output: scaled(10_264_120), cache: scaled(1_327_965_824), sessions: week ? 19 : 12),
            row(.claudeCode, "deepseek-flash", turns: scaled(1011), input: scaled(11_063_271),
                output: scaled(1_556_581), cache: scaled(227_306_496), sessions: week ? 15 : 6),
            row(.codex, "gpt-6.1-terra", turns: scaled(183), input: scaled(1_527_993),
                output: scaled(89_719), cache: scaled(38_119_296), sessions: week ? 23 : 6),
            row(.antigravity, "gemini-4-neon-high", turns: scaled(265), input: scaled(3_760_911),
                output: scaled(639_225), cache: scaled(46_040_318), sessions: week ? 18 : 8),
            row(.antigravity, "gemini-4-hydrogen-medium", turns: scaled(85), input: scaled(1_882_715),
                output: scaled(72_052), cache: scaled(12_302_461), sessions: week ? 6 : 6),
            row(.dsh, "deepseek-flash", turns: scaled(302), input: scaled(341_177),
                output: scaled(188_924), cache: scaled(88_106_752), sessions: week ? 4 : 2),
        ]
        if week {
            models += [
                row(.codex, "gpt-6.2-sol", turns: 4054, input: 9_119_772, output: 2_563_621,
                    cache: 939_056_768, sessions: 77),
                row(.codex, "vendor/Qwen4-Max", turns: 1415, input: 3_680_081, output: 690_867,
                    cache: 464_840_448, sessions: 15),
            ]
        }
        return models
    }

    /// Keeps the rows of the installed applications and scales the totals to what is left.
    private static func limit(_ report: ConversationReport, to apps: [ConversationApp]) -> ConversationReport {
        let models = report.models.filter { apps.contains($0.app) }
        guard models.count != report.models.count else { return report }
        var limited = report
        limited.models = models
        let share = report.models.isEmpty ? 0 : Double(models.count) / Double(report.models.count)
        limited.sessionCount = Int((Double(report.sessionCount) * share).rounded())
        limited.cost = report.cost.map { cost in
            let total = models.reduce(0) { $0 + ($1.costUSD ?? 0) }
            let factor = cost.total > 0 ? total / cost.total : 0
            return ConversationCost(total: total, days: cost.days.map { ConversationDay(date: $0.date, costUSD: $0.costUSD * factor) },
                                    partialModels: models.filter { $0.pricing == .partial }.map(\.model),
                                    unpricedModels: models.filter { $0.pricing == .none }.map(\.model))
        }
        if models.isEmpty { limited.state = .empty }
        return limited
    }

    /// A recent ten-minute window that tells the same story as the fixture's day or week. Without
    /// cc-switch only Antigravity and dsh time a whole request, Codex times a turn up to its first
    /// token, and Claude Code keeps no timing at all, so its output only counts towards the speed.
    static func pace(_ fixture: ConversationFixture, now: Date = Date(),
                     toolchain: Toolchain = .complete) -> ConversationPaceState {
        let timedApps: [ConversationApp]
        switch toolchain.timing {
        case .gateway:
            return pace(fixture, now: now)
        case .local(let apps): timedApps = apps
        case .none: timedApps = []
        }
        guard let timings = timings(fixture, now: now) else {
            switch fixture {
            case .loading: return .loading
            case .unavailable: return .unavailable("会话记录读取失败，速度无法统计。")
            case .normal, .empty, .partial, .edge: return .idle
            }
        }
        let installed = Set(toolchain.conversationApps)
        return ConversationPaceRule.state(for: timings.compactMap { timing in
            guard installed.contains(timing.app) else { return nil }
            guard timedApps.contains(timing.app) else {
                return ConversationTiming(app: timing.app, model: timing.model, at: timing.at, outputTokens: timing.outputTokens)
            }
            // A turn's first token is all Codex records keep, so its decoding stays unmeasured.
            let first = timing.firstTokenMs
            return ConversationTiming(app: timing.app, model: timing.model, at: timing.at, outputTokens: timing.outputTokens,
                                      firstTokenMs: first, totalMs: timing.app == .codex ? first : timing.totalMs)
        }, now: now, source: .local(timedApps))
    }

    private static func timings(_ fixture: ConversationFixture, now: Date) -> [ConversationTiming]? {
        func timed(_ app: ConversationApp, _ model: String, output: Int, first: Int, tokensPerSecond: Double,
                   minutesAgo: Double) -> ConversationTiming {
            ConversationTiming(app: app, model: model, at: now.addingTimeInterval(-minutesAgo * 60),
                               outputTokens: output, firstTokenMs: first,
                               totalMs: first + Int((Double(output) / tokensPerSecond * 1_000).rounded()))
        }
        func untimed(_ app: ConversationApp, _ model: String, output: Int, minutesAgo: Double) -> ConversationTiming {
            ConversationTiming(app: app, model: model, at: now.addingTimeInterval(-minutesAgo * 60), outputTokens: output)
        }
        switch fixture {
        case .normal:
            var timings: [ConversationTiming] = []
            let firsts = [8_200, 9_400, 10_100, 10_800, 11_200, 11_900, 12_600, 13_400, 15_200, 18_900]
            for index in 0..<126 {
                let output = index < 50 ? 1_800 + (index % 7) * 200 : index < 96 ? 150 + (index % 5) * 50 : 9 + (index % 6) * 9
                timings.append(timed(.claudeCode, "GLM-5.4", output: output, first: firsts[index % 10] + (index / 10) * 15,
                                     tokensPerSecond: 110, minutesAgo: Double(index % 10) * 0.96 + 0.4))
            }
            for index in 0..<74 {
                timings.append(untimed(.claudeCode, "GLM-5.4", output: 10 + (index % 5) * 6,
                                       minutesAgo: Double(index % 10) * 0.97 + 0.2))
            }
            for index in 0..<6 {
                timings.append(timed(.dsh, "deepseek-flash", output: 800 + (index % 4) * 260, first: 590 + (index % 3) * 130,
                                     tokensPerSecond: 172, minutesAgo: Double(index) * 1.7 + 0.5))
                timings.append(timed(.antigravity, "gemini-4-neon-high", output: 1_200 + (index % 5) * 200,
                                     first: 1_200 + (index % 3) * 300, tokensPerSecond: 95, minutesAgo: Double(index) * 1.6 + 0.3))
            }
            return timings
        case .partial:
            var timings = (0..<14).map { untimed(.claudeCode, "GLM-5.4", output: 20 + ($0 % 5) * 9, minutesAgo: Double($0) * 0.66 + 0.3) }
            timings += [
                timed(.claudeCode, "GLM-5.4", output: 2_400, first: 13_400, tokensPerSecond: 108, minutesAgo: 1.2),
                timed(.claudeCode, "GLM-5.4", output: 190, first: 12_100, tokensPerSecond: 112, minutesAgo: 3.4),
                timed(.claudeCode, "GLM-5.4", output: 1_960, first: 13_900, tokensPerSecond: 109, minutesAgo: 6.1),
                timed(.claudeCode, "GLM-5.4", output: 3_100, first: 14_200, tokensPerSecond: 111, minutesAgo: 8.8),
            ]
            return timings
        case .edge:
            return [
                timed(.codex, "gpt-6-luna", output: 1, first: 860, tokensPerSecond: 100, minutesAgo: 2),
                ConversationTiming(app: .codex, model: "gpt-6-luna", at: now.addingTimeInterval(-5 * 60),
                                   outputTokens: 400, firstTokenMs: 2_000, totalMs: 2_000),
            ]
        case .empty, .unavailable, .loading:
            return nil
        }
    }

    /// The window as the gateway timed it.
    private static func pace(_ fixture: ConversationFixture, now: Date) -> ConversationPaceState {
        switch fixture {
        case .normal, .partial, .edge:
            guard let timings = timings(fixture, now: now) else { return .idle }
            return .ready(ConversationPaceRule.measure(timings, now: now))
        case .empty:
            return .idle
        case .unavailable:
            return .unavailable("未找到 cc-switch 的请求记录，速度无法统计。")
        case .loading:
            return .loading
        }
    }

    /// Prices a row with the standard official rate, so mock figures follow the real table.
    private static func row(_ app: ConversationApp, _ model: String, turns: Int?, input: Int,
                            output: Int, cache: Int, sessions: Int) -> ConversationModelUsage {
        let usage = ConversationModelUsage(app: app, model: model, turns: turns, inputTokens: input,
                                           outputTokens: output, cacheReadTokens: cache, sessions: sessions)
        guard let rate = ModelPricing.rateCard(for: model)?.standard else { return usage }
        let charge = rate.charge(inputTokens: input, cachedTokens: cache, writtenTokens: 0, outputTokens: output)
        return ConversationModelUsage(app: app, model: model, turns: turns, inputTokens: input,
                                      outputTokens: output, cacheReadTokens: cache, sessions: sessions,
                                      costUSD: charge.priced, pricing: charge.unpricedTokens > 0 ? .partial : .full)
    }

    private static func costOfToday(now: Date) -> Double {
        normalModels(week: false).reduce(0) { $0 + ($1.costUSD ?? 0) }
    }

    /// Assembles a ready report with its cost summary. `todayCost` keeps the week's last day equal
    /// to the today view; `sparse` leaves most days of a week empty.
    private static func report(period: ConversationPeriod, models: [ConversationModelUsage], sessions: Int,
                               now: Date, todayCost: Double? = nil, sparse: Bool = false,
                               problems: [String] = [], notes: [String] = footnotes) -> ConversationReport {
        let total = models.reduce(0) { $0 + ($1.costUSD ?? 0) }
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: now)
        var days: [ConversationDay] = []
        if period == .today {
            days = [ConversationDay(date: midnight, costUSD: total)]
        } else {
            let todayFigure = min(total, todayCost ?? 0)
            let earlier = total - todayFigure
            let weight = earlierDays.reduce(0, +)
            for (index, share) in earlierDays.enumerated() {
                let date = calendar.date(byAdding: .day, value: index - earlierDays.count, to: midnight) ?? midnight
                // A sparse week keeps only its first day, so zero days can be reviewed.
                let cost = sparse ? (index == 0 ? earlier : 0) : earlier * share / weight
                days.append(ConversationDay(date: date, costUSD: cost))
            }
            days.append(ConversationDay(date: midnight, costUSD: todayFigure))
        }
        let cost = ConversationCost(total: total, days: days,
                                    partialModels: models.filter { $0.pricing == .partial }.map(\.model),
                                    unpricedModels: models.filter { $0.pricing == .none }.map(\.model))
        return ConversationReport(period: period, state: .ready, models: models, sessionCount: sessions,
                                  updatedAt: now, problems: problems, footnotes: notes, cost: cost)
    }
}
