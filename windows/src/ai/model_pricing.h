#pragma once

#include <cstdint>
#include <string>

namespace pulsebar {
namespace ai {

struct ConversationRate {
    double input = 0.0;
    bool hasCachedInput = false;
    double cachedInput = 0.0;
    bool hasCacheWrite = false;
    double cacheWrite = 0.0;
    double output = 0.0;

    struct Charge {
        double priced = 0.0;
        std::int64_t unpricedTokens = 0;
    };

    Charge charge(std::int64_t inputTokens, std::int64_t cachedTokens, std::int64_t writtenTokens,
                  std::int64_t outputTokens) const;
};

struct ConversationRateCard {
    ConversationRate standard;
    bool hasLongContext = false;
    std::int64_t longContextAboveTokens = 0;
    ConversationRate longContextRate;
    bool hasOffPeak = false;
    ConversationRate offPeak;
};

// Official API list prices in USD per million tokens (as of 2026-12-03).
namespace ModelPricing {

extern const char* const kAsOf;
constexpr std::int64_t kLongContextThreshold = 272000;

bool IsPeakBeijing(std::int64_t unixSeconds);
const ConversationRateCard* RateCardFor(const std::string& model);
bool RateFor(const std::string& model, std::int64_t unixSeconds, std::int64_t promptTokens,
             ConversationRate* out);

}  // namespace ModelPricing

}  // namespace ai
}  // namespace pulsebar
