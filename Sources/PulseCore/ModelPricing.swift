import Foundation

/// One official list price in USD per million tokens, standard service tier.
public struct ConversationRate: Sendable, Codable, Equatable {
    public var input: Double
    /// Nil when the provider does not publish a price for cached input.
    public var cachedInput: Double?
    /// Nil when writing to the cache costs the same as ordinary input.
    public var cacheWrite: Double?
    public var output: Double

    public init(input: Double, cachedInput: Double? = nil, cacheWrite: Double? = nil, output: Double) {
        self.input = input; self.cachedInput = cachedInput; self.cacheWrite = cacheWrite; self.output = output
    }

    public struct Charge: Sendable, Equatable {
        /// The part of the request that has a published price.
        public var priced: Double
        /// Tokens left out because the provider publishes no price for them.
        public var unpricedTokens: Int
    }

    public func charge(inputTokens: Int, cachedTokens: Int, writtenTokens: Int, outputTokens: Int) -> Charge {
        var priced = (Double(inputTokens) * input + Double(writtenTokens) * (cacheWrite ?? input)
                      + Double(outputTokens) * output) / 1_000_000
        var unpriced = 0
        if let cachedInput {
            priced += Double(cachedTokens) * cachedInput / 1_000_000
        } else {
            unpriced += cachedTokens
        }
        return Charge(priced: priced, unpricedTokens: unpriced)
    }
}

/// The prices of one model: the standard rate plus the conditions that switch to another.
public struct ConversationRateCard: Sendable, Equatable {
    public var standard: ConversationRate
    /// The rate for a request longer than `aboveTokens` input tokens.
    public var longContext: ConversationTier?
    /// DeepSeek halves its prices outside weekday peak hours in Beijing time.
    public var offPeak: ConversationRate?

    public init(_ standard: ConversationRate, longContext: ConversationTier? = nil, offPeak: ConversationRate? = nil) {
        self.standard = standard; self.longContext = longContext; self.offPeak = offPeak
    }
}

/// A rate that applies once a request's input grows past a number of tokens: OpenAI switches at
/// 272K, Claude Haiku 5.5 at 100K.
public struct ConversationTier: Sendable, Equatable {
    public var aboveTokens: Int
    public var rate: ConversationRate

    public init(aboveTokens: Int, _ rate: ConversationRate) {
        self.aboveTokens = aboveTokens; self.rate = rate
    }
}

/// Official API list prices in USD per million tokens. Models missing from the table have no
/// price here rather than an estimated one.
public enum ModelPricing {
    /// When the prices below were read from the providers' pricing pages (sources in README).
    public static let asOf = "2026-12-03"
    public static let longContextThreshold = 272_000

    public static func rateCard(for model: String) -> ConversationRateCard? {
        var name = model.lowercased()
        if let card = table[name] { return card }
        // Vendor prefixes such as vendor/ or dashscope/ name the same model.
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        if let card = table[name] { return card }
        // Antigravity appends the thinking level, which does not change the list price.
        for suffix in ["-minimal", "-low", "-medium", "-high", "-xhigh", "-max"] where name.hasSuffix(suffix) {
            if let card = table[String(name.dropLast(suffix.count))] { return card }
        }
        return nil
    }

    public static func rate(for model: String, at date: Date = Date(), promptTokens: Int = 0) -> ConversationRate? {
        guard let card = rateCard(for: model) else { return nil }
        if let tier = card.longContext, promptTokens > tier.aboveTokens { return tier.rate }
        if let offPeak = card.offPeak, !isPeak(date) { return offPeak }
        return card.standard
    }

    /// DeepSeek's peak hours: weekdays 09:00-12:00 and 14:00-18:00 Beijing time. Public holidays
    /// are not known here, so they count as peak.
    public static func isPeak(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3_600)!
        let parts = calendar.dateComponents([.weekday, .hour], from: date)
        guard let weekday = parts.weekday, (2...6).contains(weekday), let hour = parts.hour else { return false }
        return (9..<12).contains(hour) || (14..<18).contains(hour)
    }

    private static func gemini(_ input: Double, _ cached: Double, _ output: Double) -> ConversationRateCard {
        ConversationRateCard(ConversationRate(input: input, cachedInput: cached, output: output))
    }

    private static func claude(_ input: Double, _ cached: Double, _ output: Double,
                               aboveHundredK: ConversationRate? = nil) -> ConversationRateCard {
        // Anthropic charges 1.25x the input price for a five-minute cache write.
        let tier = aboveHundredK.map { ConversationTier(aboveTokens: 100_000,
            ConversationRate(input: $0.input, cachedInput: $0.input * 0.1, cacheWrite: $0.input * 1.25, output: $0.output)) }
        return ConversationRateCard(ConversationRate(input: input, cachedInput: cached, cacheWrite: input * 1.25, output: output),
                                    longContext: tier)
    }

    private static let deepSeekFlash = ConversationRateCard(
        ConversationRate(input: 0.30, cachedInput: 0.006, output: 1.20),
        offPeak: ConversationRate(input: 0.15, cachedInput: 0.003, output: 0.60))
    private static let deepSeekPro = ConversationRateCard(
        ConversationRate(input: 1.32, cachedInput: 0.044, output: 3.96),
        offPeak: ConversationRate(input: 0.66, cachedInput: 0.022, output: 1.98))

    private static let table: [String: ConversationRateCard] = [
        // OpenAI: short context, and above 272K input tokens.
        "gpt-6.1-terra": ConversationRateCard(
            ConversationRate(input: 1.00, cachedInput: 0.05, output: 5.00),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 2.00, cachedInput: 0.10, output: 7.50))),
        "gpt-6.1-sol": ConversationRateCard(
            ConversationRate(input: 2.00, cachedInput: 0.10, output: 10.00),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 4.00, cachedInput: 0.20, output: 15.00))),
        "gpt-6.2-sol": ConversationRateCard(
            ConversationRate(input: 2.00, cachedInput: 0.10, output: 10.00),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 4.00, cachedInput: 0.20, output: 15.00))),
        "gpt-6.2-astra": ConversationRateCard(
            ConversationRate(input: 8.00, cachedInput: 0.40, output: 40.00),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 16.00, cachedInput: 0.80, output: 60.00))),
        "gpt-6-astra": ConversationRateCard(
            ConversationRate(input: 10.00, cachedInput: 1.00, output: 50.00),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 20.00, cachedInput: 2.00, output: 75.00))),
        "gpt-6-sol": ConversationRateCard(
            ConversationRate(input: 2.00, cachedInput: 0.20, output: 10.00),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 4.00, cachedInput: 0.40, output: 15.00))),
        "gpt-6-luna": ConversationRateCard(
            ConversationRate(input: 0.10, cachedInput: 0.01, output: 0.50),
            longContext: ConversationTier(aboveTokens: 272_000, ConversationRate(input: 0.20, cachedInput: 0.02, output: 0.75))),
        // Google Gemini, standard tier; thinking is billed as output.
        "gemini-4-neon": gemini(3.00, 0.15, 15.00),
        "gemini-4-carbon": gemini(4.00, 0.20, 20.00),
        "gemini-4-hydrogen": gemini(1.50, 0.075, 7.50),
        "gemini-4-argon": gemini(4.00, 0.20, 20.00),
        // Anthropic
        "claude-opus-5-5": claude(4.00, 0.20, 20.00),
        "claude-opus-5": claude(5.00, 0.50, 25.00),
        "claude-sonnet-5-5": claude(2.00, 0.10, 10.00),
        "claude-sonnet-5": claude(2.00, 0.20, 10.00),
        // Haiku 5.5 lists a second price for prompts above 100K tokens.
        "claude-haiku-5-5": claude(0.10, 0.01, 0.50, aboveHundredK: ConversationRate(input: 0.50, output: 2.50)),
        // DeepSeek's USD list; flash also answers to its version and legacy names.
        "deepseek-flash": deepSeekFlash,
        "deepseek-v4.1-flash": deepSeekFlash,
        "deepseek-v4.1-flash-1017": deepSeekFlash,
        "deepseek-v4-flash": deepSeekFlash,
        "deepseek-v4-pro": deepSeekPro,
        "deepseek-v4-pro-0813": deepSeekPro,
        // Zhipu's international list.
        "glm-5.4": ConversationRateCard(ConversationRate(input: 1.40, cachedInput: 0.26, output: 4.40)),
        "glm-5.3": ConversationRateCard(ConversationRate(input: 1.40, cachedInput: 0.26, output: 4.40)),
        // Alibaba Cloud Model Studio, Beijing region as listed in USD. Its documentation says
        // the cached-input prices of these two models differ from the generic ratios and are
        // only shown in the console, so cached tokens stay unpriced.
        "qwen4-max": ConversationRateCard(ConversationRate(input: 1.413, output: 4.24)),
        "qwen3.8-flash": ConversationRateCard(ConversationRate(input: 0.113, output: 0.382)),
    ]
}
