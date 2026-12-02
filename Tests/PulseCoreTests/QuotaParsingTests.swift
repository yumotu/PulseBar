import Foundation
import Testing
@testable import PulseCore

struct QuotaParsingTests {
    private let now = Date(timeIntervalSince1970: 1_796_190_000)

    private let codexPayload = """
    {"plan_type":"plus","rate_limit":{"allowed":false,"limit_reached":true,
     "primary_window":{"used_percent":100,"limit_window_seconds":18000,"reset_after_seconds":7613,"reset_at":1796191506},
     "secondary_window":{"used_percent":32,"limit_window_seconds":604800,"reset_after_seconds":547113,"reset_at":1796731005}},
     "additional_rate_limits":null,
     "model_usage":{"gpt-6-astra":{"available":false,"available_at":"2026-12-02T06:05:06.236677Z","credits_would_enable":true}},
     "credits":{"has_credits":false,"unlimited":false,"overage_limit_reached":false,"balance":"0","approx_local_messages":[0,0],"approx_cloud_messages":[0,0]},
     "rate_limit_reset_credits":{"available_count":2,"applicable_available_count":2}}
    """

    private let antigravityPayload = """
    {"status":"SUCCESS","command":{"data":{"description":"Within each group, models share a weekly limit and a 5-hour limit.",
     "groups":[
      {"name":"Gemini Models","description":"Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen, Orchestrator (Neon), Orchestrator (Carbon), Orchestrator (Argon)",
       "buckets":[
        {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.6212141513824463,"reset_time":"2026-12-08T06:13:24Z"},
        {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.044520266354084015,"reset_time":"2026-12-02T06:42:47Z"}]},
      {"name":"Claude and GPT models","description":"Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
       "buckets":[
        {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.5,"reset_time":"2026-12-07T08:09:00Z"},
        {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
    """

    @Test func codexReadsBothWindowsTheCapNoticeAndTheResetCredits() throws {
        let models = [CodexModelName(slug: "gpt-6.1-terra", displayName: "GPT-6.1 Terra"),
                      CodexModelName(slug: "gpt-6-astra", displayName: "GPT-6-Astra")]
        let source = try QuotaParsing.codex(from: Data(codexPayload.utf8), models: models, now: now)

        #expect(source.id == "codex")
        #expect(source.badge == "ChatGPT Plus")
        #expect(source.state == .ready)
        #expect(source.groups.count == 1)
        #expect(source.groups[0].models == ["GPT-6.1 Terra", "GPT-6-Astra"])

        let gauges = source.groups[0].gauges
        #expect(gauges.map(\.label) == ["5 小时", "每周"])
        #expect(gauges[0].remaining == 0)
        #expect(gauges[0].limitReached)
        #expect(gauges[0].level == .critical)
        #expect(gauges[0].resetsAt == Date(timeIntervalSince1970: 1_796_191_506))
        #expect(gauges[1].remaining.map { abs($0 - 0.68) < 0.0001 } == true)
        #expect(!gauges[1].limitReached)
        #expect(gauges[1].level == .healthy)

        #expect(source.notices.count == 1)
        #expect(source.notices[0].model == "GPT-6-Astra")
        #expect(source.notices[0].status == "已达上限")
        #expect(source.notices[0].detail?.contains("恢复") == true)
        #expect(source.notices[0].detail?.contains("重置券") == true)
        #expect(source.footnotes == ["重置额度券 2 张"])
    }

    @Test func codexDropsTheNoticeOnceTheModelIsAvailableAgain() throws {
        let payload = """
        {"plan_type":"pro","rate_limit":{"limit_reached":false,
         "primary_window":{"used_percent":12,"limit_window_seconds":18000,"reset_at":1796191506},
         "secondary_window":{"used_percent":50,"limit_window_seconds":604800,"reset_at":1796731005}},
         "model_usage":{"gpt-6-astra":{"available":true,"available_at":null,"credits_would_enable":false}},
         "rate_limit_reset_credits":{"available_count":0}}
        """
        let source = try QuotaParsing.codex(from: Data(payload.utf8), models: [], now: now)
        #expect(source.badge == "ChatGPT Pro")
        #expect(source.notices.isEmpty)
        #expect(source.footnotes.isEmpty)
        #expect(source.groups[0].gauges[0].remaining.map { abs($0 - 0.88) < 0.0001 } == true)
    }

    @Test func antigravityKeepsGroupOrderNamesTheModelsAndIgnoresTheZeroEpoch() throws {
        let source = try QuotaParsing.antigravity(from: Data(antigravityPayload.utf8), now: now)
        #expect(source.groups.count == 2)
        #expect(source.groups.map(\.id) == ["gemini", "3p"])
        #expect(source.groups[0].models == ["Gemini 4 Neon", "Gemini 4 Carbon", "Gemini 4 Hydrogen",
                                            "Orchestrator (Neon)", "Orchestrator (Carbon)", "Orchestrator (Argon)"])
        #expect(source.groups[1].models == ["Claude Opus 5.5", "Claude Sonnet 5.5"])

        let gemini = source.groups[0].gauges
        #expect(gemini.map(\.label) == ["每周", "5 小时"])
        #expect(gemini[0].remaining.map { abs($0 - 0.6212) < 0.001 } == true)
        #expect(gemini[1].remaining.map { abs($0 - 0.0445) < 0.001 } == true)
        #expect(gemini[1].level == .critical)

        let third = source.groups[1].gauges
        #expect(third[1].remaining == 1)
        #expect(third[1].resetsAt == nil)   // 1970 is the tool's placeholder for "nothing to reset"
        #expect(third[1].level == .healthy)
        #expect(source.staleAfter == 5400)
    }

    @Test func deepSeekBalanceTurnedUnavailableBecomesACriticalNotice() throws {
        let payload = """
        {"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"0.00","granted_balance":"0.00","topped_up_balance":"0.00"}]}
        """
        let (group, notice) = try QuotaParsing.deepSeek(label: "个人 DeepSeek API", data: Data(payload.utf8), index: 1)
        #expect(group.models == ["个人 DeepSeek API"])
        #expect(group.gauges[0].kind == .balance)
        #expect(group.gauges[0].amount == "0.00")
        #expect(group.gauges[0].currency == "CNY")
        #expect(QuotaFormat.balance(group.gauges[0]) == "¥0.00")
        #expect(notice?.status == "余额不足")
        #expect(notice?.level == .critical)

        let available = """
        {"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"204.68"}]}
        """
        let (_, none) = try QuotaParsing.deepSeek(label: "DeepSeek", data: Data(available.utf8), index: 0)
        #expect(none == nil)
    }

    @Test func gatewaySpendMergesSpellingsPrefersACasedNameAndCapsTheList() throws {
        var rows: [QuotaParsing.GatewayRow] = [
            .init(model: "dashscope/qwen4-max", requests: 731, inputTokens: 468_963_718, outputTokens: 456_781, failures: 0),
            .init(model: "qwen4-max", requests: 17, inputTokens: 0, outputTokens: 0, failures: 15),
            .init(model: "Qwen4-Max", requests: 2, inputTokens: 11_678, outputTokens: 36, failures: 0),
            .init(model: "GLM-5.4", requests: 3747, inputTokens: 522_711_342, outputTokens: 2_955_953, failures: 454),
            .init(model: "DeepSeek-V4.1-Flash-1017", requests: 18, inputTokens: 955_774, outputTokens: 13_007, failures: 15),
        ]
        for index in 0..<6 {
            rows.append(.init(model: "extra-\(index)", requests: 10 - index, inputTokens: 1, outputTokens: 1, failures: 0))
        }
        let source = QuotaParsing.gatewayUsage(rows: rows, now: now)

        #expect(source.name == "其他提供方")
        #expect(source.kind == .usage)
        #expect(source.usage.count == 6)
        #expect(source.usage.first?.model == "GLM-5.4")
        #expect(source.usage.first?.requests == 3747)
        #expect(source.usage.first?.failures == 454)
        let qwen = try #require(source.usage.first { $0.id == "gateway-qwen4-max" })
        #expect(qwen.model == "Qwen4-Max")
        #expect(qwen.requests == 750)
        #expect(qwen.failures == 15)
        #expect(qwen.inputTokens == 468_975_396)
        #expect(source.footnotes.contains { $0.contains("另有 3 个模型未显示") })
        #expect(source.footnotes.contains { $0.contains("没有额度接口") || $0.contains("不提供额度接口") })
    }

    @Test func coverageSendsSpendToTheCardThatAlreadyCountsIt() {
        func coverage(_ app: String, _ category: String?, _ base: String?, _ model: String) -> QuotaCoverage {
            QuotaParsing.coverage(appType: app, category: category, baseURL: base, model: model)
        }
        #expect(coverage("agy", nil, nil, "gemini-4-neon-high") == .antigravity)
        #expect(coverage("codex", "official", nil, "gpt-6.1-terra") == .codex)
        #expect(coverage("codex", nil, nil, "gpt-6.2-sol") == .codex)
        #expect(coverage("claude", "cn_official", "https://api.deepseek.com/anthropic", "deepseek-flash") == .deepSeek)
        #expect(coverage("claude", nil, "http://gateway.example.com:8080/v1", "GLM-5.4") == .none)
        #expect(coverage("codex", nil, "http://gateway.example.com:8080/v1", "dashscope/qwen4-max") == .none)
        #expect(coverage("dsh", nil, "http://gateway.example.com:8080/v1", "deepseek-flash") == .none)
    }

    @Test func windowLabelsCoverTheShapesTheProvidersUse() {
        #expect(QuotaParsing.windowLabel(18000) == "5 小时")
        #expect(QuotaParsing.windowLabel(86400) == "每日")
        #expect(QuotaParsing.windowLabel(604800) == "每周")
        #expect(QuotaParsing.windowLabel(3600) == "1 小时")
        #expect(QuotaParsing.windowLabel(172800) == "2 天")
        #expect(QuotaParsing.planBadge("plus") == "ChatGPT Plus")
        #expect(QuotaParsing.planBadge("pro") == "ChatGPT Pro")
        #expect(QuotaParsing.planBadge(nil) == nil)
        #expect(QuotaParsing.bucketLabel("5h") == "5 小时")
        #expect(QuotaParsing.bucketLabel("weekly") == "每周")
        #expect(QuotaParsing.bucketID("gemini-weekly") == "gemini")
        #expect(QuotaParsing.bucketID("gemini-5h") == "gemini")
    }

    @Test func malformedPayloadsFailInsteadOfInventingAllowance() {
        #expect(throws: (any Error).self) {
            try QuotaParsing.codex(from: Data("{\"plan_type\":\"plus\"}".utf8), models: [], now: now)
        }
        #expect(throws: (any Error).self) {
            try QuotaParsing.antigravity(from: Data("{\"status\":\"FAILURE\"}".utf8), now: now)
        }
        #expect(throws: (any Error).self) {
            try QuotaParsing.deepSeek(label: "x", data: Data("not json".utf8), index: 0)
        }
    }
}
