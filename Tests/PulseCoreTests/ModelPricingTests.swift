import Foundation
import Testing
@testable import PulseCore

struct ModelPricingTests {
    private func beijing(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3_600)!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func vendorPrefixesAndThinkingLevelsNameTheSameModel() {
        #expect(ModelPricing.rateCard(for: "vendor/Qwen4-Max") == ModelPricing.rateCard(for: "qwen4-max"))
        #expect(ModelPricing.rateCard(for: "dashscope/qwen4-max") == ModelPricing.rateCard(for: "Qwen4-Max"))
        #expect(ModelPricing.rateCard(for: "gemini-4-neon-high") == ModelPricing.rateCard(for: "gemini-4-neon"))
        #expect(ModelPricing.rateCard(for: "claude-sonnet-5-5-medium") == ModelPricing.rateCard(for: "claude-sonnet-5-5"))
        #expect(ModelPricing.rateCard(for: "DeepSeek-V4.1-Flash-1017") == ModelPricing.rateCard(for: "deepseek-flash"))
        #expect(ModelPricing.rateCard(for: "ccs-deepseek/deepseek-flash") == ModelPricing.rateCard(for: "deepseek-flash"))
    }

    @Test func aModelWithoutAnOfficialPriceStaysUnpriced() {
        #expect(ModelPricing.rateCard(for: "some-internal-model") == nil)
        #expect(ModelPricing.rateCard(for: "<synthetic>") == nil)
        #expect(ModelPricing.rateCard(for: "") == nil)
    }

    @Test func quotedPricesMatchTheProvidersPages() throws {
        let terra = try #require(ModelPricing.rateCard(for: "gpt-6.1-terra"))
        #expect(terra.standard == ConversationRate(input: 1.00, cachedInput: 0.05, output: 5.00))
        #expect(terra.longContext == ConversationTier(aboveTokens: 272_000,
            ConversationRate(input: 2.00, cachedInput: 0.10, output: 7.50)))
        let astra = try #require(ModelPricing.rateCard(for: "gpt-6.2-astra"))
        #expect(astra.standard == ConversationRate(input: 8.00, cachedInput: 0.40, output: 40.00))
        #expect(ModelPricing.rateCard(for: "gemini-4-neon")?.standard == ConversationRate(input: 3.00, cachedInput: 0.15, output: 15.00))
        #expect(ModelPricing.rateCard(for: "claude-sonnet-5-5")?.standard
            == ConversationRate(input: 2.00, cachedInput: 0.10, cacheWrite: 2.50, output: 10.00))
        #expect(ModelPricing.rateCard(for: "glm-5.4")?.standard == ConversationRate(input: 1.40, cachedInput: 0.26, output: 4.40))
        #expect(ModelPricing.rateCard(for: "qwen4-max")?.standard == ConversationRate(input: 1.413, output: 4.24))
    }

    @Test func aChargeAddsEveryPricedToken() throws {
        let rate = try #require(ModelPricing.rate(for: "gpt-6.1-terra"))
        let charge = rate.charge(inputTokens: 1_000_000, cachedTokens: 2_000_000, writtenTokens: 0, outputTokens: 500_000)
        #expect(abs(charge.priced - 3.6) < 1e-9)
        #expect(charge.unpricedTokens == 0)
    }

    @Test func aLongPromptUsesTheLongContextRate() {
        let standard = ModelPricing.rate(for: "gpt-6.1-terra", promptTokens: ModelPricing.longContextThreshold)
        let long = ModelPricing.rate(for: "gpt-6.1-terra", promptTokens: ModelPricing.longContextThreshold + 1)
        #expect(standard?.output == 5.00)
        #expect(long?.output == 7.50)
        #expect(ModelPricing.rate(for: "gemini-4-neon", promptTokens: 900_000)?.output == 15.00)
    }

    @Test func haikuSwitchesToItsLongPromptPriceAtHundredK() throws {
        let card = try #require(ModelPricing.rateCard(for: "claude-haiku-5-5"))
        #expect(card.standard == ConversationRate(input: 0.10, cachedInput: 0.01, cacheWrite: 0.125, output: 0.50))
        #expect(card.longContext?.aboveTokens == 100_000)
        #expect(ModelPricing.rate(for: "claude-haiku-5-5", promptTokens: 100_000)?.output == 0.50)
        let long = try #require(ModelPricing.rate(for: "claude-haiku-5-5", promptTokens: 100_001))
        #expect(long == ConversationRate(input: 0.50, cachedInput: 0.05, cacheWrite: 0.625, output: 2.50))
        // The other Claude models list one price for any prompt length.
        #expect(ModelPricing.rateCard(for: "claude-sonnet-5-5")?.longContext == nil)
    }

    @Test func deepSeekChargesHalfOutsideBeijingWeekdayPeak() {
        let peak = ModelPricing.rate(for: "deepseek-flash", at: beijing(3, 10))
        #expect(peak == ConversationRate(input: 0.30, cachedInput: 0.006, output: 1.20))
        let off = ConversationRate(input: 0.15, cachedInput: 0.003, output: 0.60)
        #expect(ModelPricing.rate(for: "deepseek-flash", at: beijing(3, 12)) == off)
        #expect(ModelPricing.rate(for: "deepseek-flash", at: beijing(3, 14)) == peak)
        #expect(ModelPricing.rate(for: "deepseek-flash", at: beijing(3, 18)) == off)
        // Saturday the 5th and Sunday the 6th are off-peak all day.
        #expect(ModelPricing.rate(for: "deepseek-flash", at: beijing(5, 10)) == off)
        #expect(ModelPricing.rate(for: "deepseek-flash", at: beijing(6, 15)) == off)
        // 02:00 UTC is the same Thursday morning in Beijing.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let sameMoment = utc.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 2))!
        #expect(ModelPricing.rate(for: "deepseek-flash", at: sameMoment) == peak)
    }

    @Test func modelsWithoutOtherRatesIgnoreTheConditions() {
        #expect(ModelPricing.rate(for: "glm-5.4", at: beijing(6, 3), promptTokens: 900_000)
            == ModelPricing.rate(for: "glm-5.4", at: beijing(3, 10)))
        #expect(ModelPricing.rate(for: "unlisted-model") == nil)
    }

    @Test func tokensWithoutAPublishedPriceAreReportedNotGuessed() throws {
        let rate = try #require(ModelPricing.rate(for: "qwen4-max"))
        let charge = rate.charge(inputTokens: 1_000_000, cachedTokens: 10_000_000, writtenTokens: 0, outputTokens: 1_000_000)
        #expect(abs(charge.priced - 5.653) < 1e-9)
        #expect(charge.unpricedTokens == 10_000_000)
    }

    @Test func aCacheWriteCostsItsOwnPriceOrTheInputPrice() throws {
        let claude = try #require(ModelPricing.rate(for: "claude-sonnet-5-5"))
        let written = claude.charge(inputTokens: 0, cachedTokens: 0, writtenTokens: 1_000_000, outputTokens: 0)
        #expect(abs(written.priced - 2.50) < 1e-9)
        let openAI = try #require(ModelPricing.rate(for: "gpt-6.1-sol"))
        let ordinary = openAI.charge(inputTokens: 0, cachedTokens: 0, writtenTokens: 1_000_000, outputTokens: 0)
        #expect(abs(ordinary.priced - 2.00) < 1e-9)
    }
}

struct ConversationCostFormatTests {
    @Test func costKeepsCentsUntilItGoesCompact() {
        #expect(ConversationFormat.cost(0) == "$0")
        #expect(ConversationFormat.cost(-1) == "$0")
        #expect(ConversationFormat.cost(.nan) == "$0")
        #expect(ConversationFormat.cost(0.004) == "<$0.01")
        #expect(ConversationFormat.cost(0.005) == "$0.01")
        #expect(ConversationFormat.cost(0.42) == "$0.42")
        #expect(ConversationFormat.cost(458.954) == "$458.95")
        #expect(ConversationFormat.cost(1_234.567) == "$1,234.57")
        #expect(ConversationFormat.cost(10_000) == "$10.0K")
        #expect(ConversationFormat.cost(12_345) == "$12.3K")
        #expect(ConversationFormat.cost(99_961) == "$100K")
        #expect(ConversationFormat.cost(123_456) == "$123K")
        #expect(ConversationFormat.cost(1_234_567) == "$1.2M")
        #expect(ConversationFormat.cost(123_456_789) == "$123M")
    }

    @Test func aTotalWithUnpricedTokensIsMarkedAsAFloor() {
        #expect(ConversationFormat.cost(5.2, atLeast: true) == "≥$5.20")
        #expect(ConversationFormat.cost(0.004, atLeast: true) == "≥<$0.01")
    }

    @Test func notesNameEveryModelThatIsNotFullyPriced() {
        let cost = ConversationCost(total: 9.5, days: [], partialModels: ["Qwen4-Max"], unpricedModels: ["m9", "x1"],
                                    asOf: "2026-12-03")
        #expect(cost.notes == [
            "按各厂商官方 API 美元标价折算（价格截至 2026-12-03）；订阅或网关内的实际用量不按此计费。",
            "Qwen4-Max 的部分 token 没有公开的官方价格，未计入。",
            "m9、x1 没有官方 API 价格，未计入。",
        ])
        #expect(cost.isPartial)
        #expect(ConversationCost(total: 1, days: [], partialModels: [], unpricedModels: [], asOf: "x").notes.count == 1)
    }
}
