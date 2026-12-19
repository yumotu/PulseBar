#include "ai/model_pricing.h"

#include <algorithm>
#include <cctype>
#include <ctime>
#include <unordered_map>

namespace pulsebar {
namespace ai {

ConversationRate::Charge ConversationRate::charge(std::int64_t inputTokens,
                                                  std::int64_t cachedTokens,
                                                  std::int64_t writtenTokens,
                                                  std::int64_t outputTokens) const {
    const double writeRate = hasCacheWrite ? cacheWrite : input;
    double priced = (static_cast<double>(inputTokens) * input +
                     static_cast<double>(writtenTokens) * writeRate +
                     static_cast<double>(outputTokens) * output) /
                    1000000.0;
    std::int64_t unpriced = 0;
    if (hasCachedInput) {
        priced += static_cast<double>(cachedTokens) * cachedInput / 1000000.0;
    } else {
        unpriced += cachedTokens;
    }
    return Charge{priced, unpriced};
}

namespace ModelPricing {

const char* const kAsOf = "2026-12-03";

namespace {

ConversationRate MakeRate(double input, bool hasCached, double cached, bool hasWrite, double write,
                          double output) {
    ConversationRate r;
    r.input = input;
    r.hasCachedInput = hasCached;
    r.cachedInput = cached;
    r.hasCacheWrite = hasWrite;
    r.cacheWrite = write;
    r.output = output;
    return r;
}

ConversationRateCard Gemini(double input, double cached, double output) {
    ConversationRateCard c;
    c.standard = MakeRate(input, true, cached, false, 0.0, output);
    return c;
}

ConversationRateCard OpenAI(double input, double cached, double output, double longIn,
                            double longCached, double longOut) {
    ConversationRateCard c;
    c.standard = MakeRate(input, true, cached, false, 0.0, output);
    c.hasLongContext = true;
    c.longContextAboveTokens = 272000;
    c.longContextRate = MakeRate(longIn, true, longCached, false, 0.0, longOut);
    return c;
}

ConversationRateCard Claude(double input, double cached, double output, bool hasLong = false,
                            double longIn = 0.0, double longOut = 0.0) {
    ConversationRateCard c;
    c.standard = MakeRate(input, true, cached, true, input * 1.25, output);
    if (hasLong) {
        c.hasLongContext = true;
        c.longContextAboveTokens = 100000;
        c.longContextRate =
            MakeRate(longIn, true, longIn * 0.1, true, longIn * 1.25, longOut);
    }
    return c;
}

ConversationRateCard DeepSeekCard(double in, double cached, double out) {
    ConversationRateCard c;
    c.standard = MakeRate(in, true, cached, false, 0.0, out);
    c.hasOffPeak = true;
    c.offPeak = MakeRate(in * 0.5, true, cached * 0.5, false, 0.0, out * 0.5);
    return c;
}

ConversationRateCard Simple(double in, bool hasCached, double cached, double out) {
    ConversationRateCard c;
    c.standard = MakeRate(in, hasCached, cached, false, 0.0, out);
    return c;
}

const std::unordered_map<std::string, ConversationRateCard>& Table() {
    static const std::unordered_map<std::string, ConversationRateCard> table = {
        // OpenAI
        {"gpt-6.1-terra", OpenAI(1.00, 0.05, 5.00, 2.00, 0.10, 7.50)},
        {"gpt-6.1-sol", OpenAI(2.00, 0.10, 10.00, 4.00, 0.20, 15.00)},
        {"gpt-6.2-sol", OpenAI(2.00, 0.10, 10.00, 4.00, 0.20, 15.00)},
        {"gpt-6.2-astra", OpenAI(8.00, 0.40, 40.00, 16.00, 0.80, 60.00)},
        {"gpt-6-astra", OpenAI(10.00, 1.00, 50.00, 20.00, 2.00, 75.00)},
        {"gpt-6-sol", OpenAI(2.00, 0.20, 10.00, 4.00, 0.40, 15.00)},
        {"gpt-6-luna", OpenAI(0.10, 0.01, 0.50, 0.20, 0.02, 0.75)},
        // Google Gemini
        {"gemini-4-neon", Gemini(3.00, 0.15, 15.00)},
        {"gemini-4-carbon", Gemini(4.00, 0.20, 20.00)},
        {"gemini-4-hydrogen", Gemini(1.50, 0.075, 7.50)},
        {"gemini-4-argon", Gemini(4.00, 0.20, 20.00)},
        // Anthropic
        {"claude-opus-5-5", Claude(4.00, 0.20, 20.00)},
        {"claude-opus-5", Claude(5.00, 0.50, 25.00)},
        {"claude-sonnet-5-5", Claude(2.00, 0.10, 10.00)},
        {"claude-sonnet-5", Claude(2.00, 0.20, 10.00)},
        {"claude-haiku-5-5", Claude(0.10, 0.01, 0.50, true, 0.50, 2.50)},
        // DeepSeek
        {"deepseek-flash", DeepSeekCard(0.30, 0.006, 1.20)},
        {"deepseek-v4.1-flash", DeepSeekCard(0.30, 0.006, 1.20)},
        {"deepseek-v4.1-flash-1017", DeepSeekCard(0.30, 0.006, 1.20)},
        {"deepseek-v4-flash", DeepSeekCard(0.30, 0.006, 1.20)},
        {"deepseek-v4-pro", DeepSeekCard(1.32, 0.044, 3.96)},
        {"deepseek-v4-pro-0813", DeepSeekCard(1.32, 0.044, 3.96)},
        // Zhipu
        {"glm-5.4", Simple(1.40, true, 0.26, 4.40)},
        {"glm-5.3", Simple(1.40, true, 0.26, 4.40)},
        // Alibaba Cloud Model Studio (cached input unpriced publicly)
        {"qwen4-max", Simple(1.413, false, 0.0, 4.24)},
        {"qwen3.8-flash", Simple(0.113, false, 0.0, 0.382)},
    };
    return table;
}

std::string Lowercase(const std::string& s) {
    std::string out = s;
    std::transform(out.begin(), out.end(), out.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return out;
}

bool EndsWith(const std::string& s, const char* suffix) {
    const std::string suf(suffix);
    if (s.size() < suf.size()) return false;
    return s.compare(s.size() - suf.size(), suf.size(), suf) == 0;
}

}  // namespace

bool IsPeakBeijing(std::int64_t unixSeconds) {
    // Shift UTC by +8 hours so gmtime yields Beijing time with zero TZ dependency.
    const std::int64_t bj = unixSeconds + 8 * 3600;
    const std::int64_t days = bj >= 0 ? bj / 86400 : (bj - 86399) / 86400;
    const int secOfDay = static_cast<int>(bj - days * 86400);
    // 1970-01-01 was Thursday (4); Sunday=0..Saturday=6.
    const int weekday = static_cast<int>(((days + 4) % 7 + 7) % 7);
    if (weekday < 1 || weekday > 5) return false;
    const int hour = secOfDay / 3600;
    return (hour >= 9 && hour < 12) || (hour >= 14 && hour < 18);
}

const ConversationRateCard* RateCardFor(const std::string& model) {
    const auto& table = Table();
    std::string name = Lowercase(model);
    auto it = table.find(name);
    if (it != table.end()) return &it->second;

    const std::size_t slash = name.rfind('/');
    if (slash != std::string::npos) {
        name = name.substr(slash + 1);
        it = table.find(name);
        if (it != table.end()) return &it->second;
    }

    static const char* const kSuffixes[] = {"-minimal", "-low", "-medium", "-high", "-xhigh",
                                            "-max"};
    for (const char* suffix : kSuffixes) {
        if (EndsWith(name, suffix)) {
            const std::size_t len = std::string(suffix).size();
            const std::string trimmed = name.substr(0, name.size() - len);
            it = table.find(trimmed);
            if (it != table.end()) return &it->second;
        }
    }
    return nullptr;
}

bool RateFor(const std::string& model, std::int64_t unixSeconds, std::int64_t promptTokens,
             ConversationRate* out) {
    const ConversationRateCard* card = RateCardFor(model);
    if (!card || !out) return false;
    if (card->hasLongContext && promptTokens > card->longContextAboveTokens) {
        *out = card->longContextRate;
        return true;
    }
    if (card->hasOffPeak && !IsPeakBeijing(unixSeconds)) {
        *out = card->offPeak;
        return true;
    }
    *out = card->standard;
    return true;
}

}  // namespace ModelPricing
}  // namespace ai
}  // namespace pulsebar
