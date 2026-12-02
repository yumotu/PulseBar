import Foundation
import PulseCore

/// Canned snapshots for reviewing the quota page without touching any account.
enum QuotaFixture: String, CaseIterable, Identifiable {
    case normal, loading, idle, empty, unauthorized, offline, failed, edge, partial
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "正常"
        case .loading: return "首次加载"
        case .idle: return "尚未读取"
        case .empty: return "空"
        case .unauthorized: return "登录过期"
        case .offline: return "离线"
        case .failed: return "读取失败"
        case .edge: return "边界"
        case .partial: return "仅 Codex"
        }
    }
}

enum QuotaFixtures {
    static func make(_ fixture: QuotaFixture, now: Date) -> [QuotaSource] {
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        switch fixture {
        case .normal:
            return [antigravity(updatedAt: ago(0.7)), codex(updatedAt: ago(0.7)), deepseek(updatedAt: ago(0.7)), gateway()]
        case .loading:
            return [bare(antigravity(), state: .loading), bare(codex(), state: .loading),
                    bare(deepseek(), state: .loading), bare(gateway(), state: .loading)]
        case .idle:
            return [bare(antigravity(), state: .idle), bare(codex(), state: .idle),
                    bare(deepseek(), state: .idle), bare(gateway(), state: .idle)]
        case .empty:
            return []
        case .unauthorized:
            let expired: QuotaSourceState = .unauthorized("登录已过期，请在 Codex 中重新登录")
            return [antigravity(updatedAt: ago(0.7)), bare(codex(), state: expired),
                    deepseek(updatedAt: ago(0.7)), gateway()]
        case .offline:
            return [antigravity(state: .offline, updatedAt: ago(9)), codex(state: .offline, updatedAt: ago(9)),
                    deepseek(state: .offline, updatedAt: ago(9)), gateway()]
        case .failed:
            let missing: QuotaSourceState = .failed("agy 命令退出码 1，未返回额度")
            let unreadable: QuotaSourceState = .failed("接口返回了无法识别的数据")
            return [bare(antigravity(), state: missing), codex(state: unreadable, updatedAt: ago(12)),
                    deepseek(updatedAt: ago(0.7)), gateway()]
        case .edge:
            return [antigravity(gemini5h: 0.12, updatedAt: ago(100)),
                    codex(fiveHour: 0.9, weekly: 0.04, resetCredits: 1, astra: "3 分钟内恢复", updatedAt: ago(3)),
                    deepseek(state: .refreshing, personal: "0.00", insufficient: true, updatedAt: ago(0.7)),
                    gateway(requests: [])]
        case .partial:
            let noCLI: QuotaSourceState = .unconfigured("未找到 agy 命令行")
            let noConfig: QuotaSourceState = .unconfigured("未找到 cc-switch 配置")
            return [codex(updatedAt: ago(0.7)), bare(antigravity(), state: noCLI),
                    bare(deepseek(), state: noConfig), bare(gateway(), state: noConfig)]
        }
    }

    /// A source as it looks before anything was read, or after a failure that never produced figures.
    private static func bare(_ source: QuotaSource, state: QuotaSourceState) -> QuotaSource {
        var bare = source
        bare.state = state
        bare.groups = []; bare.notices = []; bare.footnotes = []; bare.usage = []; bare.updatedAt = nil
        return bare
    }

    private static func antigravity(state: QuotaSourceState = .ready, gemini5h: Double = 0.5726, geminiWeekly: Double = 0.7607,
                                    third5h: Double = 1, thirdWeekly: Double = 0.5, updatedAt: Date? = nil) -> QuotaSource {
        var gemini: [QuotaGauge] = [
            QuotaGauge(id: "gemini-weekly", label: "每周", kind: .window, remaining: geminiWeekly, resetsAt: nil),
            QuotaGauge(id: "gemini-5h", label: "5 小时", kind: .window, remaining: gemini5h, resetsAt: nil),
        ]
        gemini[0].resetsAt = updatedAt?.addingTimeInterval(6 * 86400 + 52 * 60)
        gemini[1].resetsAt = updatedAt?.addingTimeInterval(2 * 3600 + 21 * 60)
        var thirdParty: [QuotaGauge] = [
            QuotaGauge(id: "3p-weekly", label: "每周", kind: .window, remaining: thirdWeekly, resetsAt: nil),
            QuotaGauge(id: "3p-5h", label: "5 小时", kind: .window, remaining: third5h, resetsAt: nil),
        ]
        thirdParty[0].resetsAt = updatedAt?.addingTimeInterval(4 * 86400 + 19 * 3600 + 48 * 60)
        let geminiModels = ["Gemini 4 Neon", "Gemini 4 Carbon", "Gemini 4 Hydrogen",
                            "Orchestrator（Neon）", "Orchestrator（Carbon）", "Orchestrator（Argon）"]
        let groups = [QuotaGroup(id: "gemini", models: geminiModels, gauges: gemini),
                      QuotaGroup(id: "3p", models: ["Claude Opus 5.5", "Claude Sonnet 5.5"], gauges: thirdParty)]
        return QuotaSource(id: "antigravity", name: "Google Antigravity", kind: .subscription, state: state,
                           groups: groups, updatedAt: updatedAt, staleAfter: 5400)
    }

    private static let codexModels = ["GPT-6.2-Sol", "GPT-6.2-Astra", "GPT-6.1 Terra", "GPT-6.1-Sol", "GPT-6-Sol",
                                      "GPT-6-Luna", "GPT-6-Astra", "GPT-5.6-Sol", "GPT-5.6-Terra", "GPT-5.6-Luna"]

    private static func codex(state: QuotaSourceState = .ready, fiveHour: Double = 0, weekly: Double = 0.68, resetCredits: Int? = 2,
                              astra: String? = "1 小时 44 分后恢复 · 使用重置券可立即恢复", updatedAt: Date? = nil) -> QuotaSource {
        let fiveHourGauge = QuotaGauge(id: "codex-5h", label: "5 小时", kind: .window, remaining: fiveHour,
                                       resetsAt: updatedAt?.addingTimeInterval(1 * 3600 + 44 * 60), limitReached: fiveHour == 0)
        let weeklyGauge = QuotaGauge(id: "codex-weekly", label: "每周", kind: .window, remaining: weekly,
                                     resetsAt: updatedAt?.addingTimeInterval(5 * 86400 + 7 * 3600 + 35 * 60))
        let groups = [QuotaGroup(id: "all", models: codexModels, gauges: [fiveHourGauge, weeklyGauge])]
        let notices: [QuotaNotice] = astra.map { detail in
            [QuotaNotice(id: "gpt-6-astra", model: "GPT-6-Astra", status: "已达上限", detail: detail, level: .critical)]
        } ?? []
        return QuotaSource(id: "codex", name: "Codex", badge: "ChatGPT Plus", kind: .subscription, state: state,
                           groups: groups, notices: notices, footnotes: resetCredits.map { ["重置额度券 \($0) 张"] } ?? [],
                           updatedAt: updatedAt)
    }

    private static func deepseek(state: QuotaSourceState = .ready, personal: String = "33.15", insufficient: Bool = false,
                                 updatedAt: Date? = nil) -> QuotaSource {
        let company = QuotaGauge(id: "deepseek-balance", label: "余额", kind: .balance, amount: "217.05", currency: "CNY")
        let own = QuotaGauge(id: "personal-balance", label: "余额", kind: .balance, amount: personal, currency: "CNY")
        let groups = [QuotaGroup(id: "deepseek", models: ["DeepSeek"], gauges: [company]),
                      QuotaGroup(id: "personal", models: ["个人 DeepSeek API"], gauges: [own])]
        let notices: [QuotaNotice] = insufficient ? [
            QuotaNotice(id: "personal", model: "个人 DeepSeek API", status: "余额不足", detail: "请前往 DeepSeek 平台充值", level: .critical),
        ] : []
        return QuotaSource(id: "deepseek", name: "DeepSeek", badge: "官方 API", kind: .balance, state: state,
                           groups: groups, notices: notices, updatedAt: updatedAt)
    }

    private static func gateway(state: QuotaSourceState = .ready, requests: [QuotaUsage]? = nil) -> QuotaSource {
        let glm = QuotaUsage(id: "glm-5.4", model: "GLM-5.4", requests: 2653, inputTokens: 318_292_818,
                             outputTokens: 2_198_114, failures: 338, period: "近 24 小时")
        let qwen = QuotaUsage(id: "qwen4-max", model: "Qwen4-Max", requests: 1868, inputTokens: 1_196_291_106,
                              outputTokens: 1_063_676, failures: 16, period: "近 24 小时")
        let flash = QuotaUsage(id: "deepseek-v4.1-flash", model: "DeepSeek-V4.1-Flash-1017", requests: 325,
                               inputTokens: 98_050_000, outputTokens: 202_000, period: "近 24 小时")
        return QuotaSource(id: "gateway", name: "公司聚合网关", badge: "无额度接口", kind: .usage, state: state,
                           usage: requests ?? [glm, qwen, flash])
    }
}
