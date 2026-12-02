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

    static func make(_ fixture: ConversationFixture, period: ConversationPeriod, now: Date = Date()) -> ConversationReport {
        let today = period == .today
        switch fixture {
        case .normal:
            let week = !today
            var models: [ConversationModelUsage] = [
                ConversationModelUsage(app: .claudeCode, model: "GLM-5.4",
                                       turns: week ? 6501 : 5349,
                                       inputTokens: week ? 59_947_555 : 48_944_385,
                                       outputTokens: week ? 13_547_636 : 10_264_120,
                                       cacheReadTokens: week ? 1_472_263_488 : 1_327_965_824,
                                       sessions: week ? 16 : 12),
                ConversationModelUsage(app: .claudeCode, model: "deepseek-flash",
                                       turns: week ? 1029 : 1011,
                                       inputTokens: week ? 11_275_359 : 11_063_271,
                                       outputTokens: 1_556_581,
                                       cacheReadTokens: 227_306_496,
                                       sessions: week ? 15 : 6),
                ConversationModelUsage(app: .codex, model: "gpt-6.1-terra",
                                       turns: week ? 950 : 183,
                                       inputTokens: week ? 4_054_571 : 1_527_993,
                                       outputTokens: week ? 324_098 : 89_719,
                                       cacheReadTokens: week ? 148_953_344 : 38_119_296,
                                       sessions: week ? 23 : 6),
                ConversationModelUsage(app: .antigravity, model: "gemini-4-neon-high",
                                       turns: week ? 918 : 265,
                                       inputTokens: week ? 12_938_122 : 3_760_911,
                                       outputTokens: week ? 2_201_884 : 639_225,
                                       cacheReadTokens: week ? 158_603_441 : 46_040_318,
                                       sessions: week ? 18 : 8),
                ConversationModelUsage(app: .antigravity, model: "gemini-4-hydrogen-medium",
                                       turns: week ? 294 : 85,
                                       inputTokens: week ? 6_514_928 : 1_882_715,
                                       outputTokens: week ? 249_771 : 72_052,
                                       cacheReadTokens: week ? 42_612_003 : 12_302_461,
                                       sessions: week ? 6 : 6),
                ConversationModelUsage(app: .dsh, model: "deepseek-flash",
                                       turns: week ? 911 : 302,
                                       inputTokens: week ? 1_034_882 : 341_177,
                                       outputTokens: week ? 571_339 : 188_924,
                                       cacheReadTokens: week ? 262_734_110 : 88_106_752,
                                       sessions: week ? 4 : 2),
            ]
            if week {
                models.append(ConversationModelUsage(app: .codex, model: "gpt-6.2-sol", turns: 4054,
                                                     inputTokens: 9_119_772, outputTokens: 2_563_621,
                                                     cacheReadTokens: 939_056_768, sessions: 77))
            }
            return ConversationReport(
                period: period, state: .ready,
                models: models,
                sessionCount: week ? 141 : 28,
                updatedAt: now,
                footnotes: footnotes)
        case .loading:
            return ConversationReport(period: period, state: .loading, footnotes: footnotes)
        case .empty:
            return ConversationReport(period: period, state: .empty, footnotes: [footnotes[0]])
        case .unavailable:
            return ConversationReport(period: period,
                                      state: .unavailable("未找到可读取的会话记录目录"),
                                      footnotes: footnotes)
        case .partial:
            return ConversationReport(
                period: period, state: .ready,
                models: [
                    ConversationModelUsage(app: .codex, model: "gpt-6.1-terra", turns: 183,
                                           inputTokens: 1_527_993, outputTokens: 89_719,
                                           cacheReadTokens: 38_119_296, sessions: 6),
                    ConversationModelUsage(app: .dsh, model: "deepseek-flash", turns: 302,
                                           inputTokens: 341_177, outputTokens: 188_924,
                                           cacheReadTokens: 88_106_752, sessions: 2),
                ],
                sessionCount: 8,
                updatedAt: now,
                problems: ["Claude Code 会话记录读取失败：权限不足", "Antigravity 会话记录读取失败：数据库忙"],
                footnotes: footnotes)
        case .edge:
            return ConversationReport(
                period: period, state: .ready,
                models: [
                    ConversationModelUsage(app: .claudeCode, model: "unknown", turns: 1,
                                           inputTokens: 12, outputTokens: 0, cacheReadTokens: 0, sessions: 1),
                    ConversationModelUsage(app: .codex, model: "gpt-6.2-astra", turns: 48,
                                           inputTokens: 3, outputTokens: 21_577,
                                           cacheReadTokens: 4_077_184, sessions: 5),
                ],
                sessionCount: 2,
                updatedAt: now,
                footnotes: footnotes)
        }
    }
}
