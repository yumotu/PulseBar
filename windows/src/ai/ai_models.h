#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace pulsebar {
namespace ai {

enum class ConversationApp {
    ClaudeCode = 0,
    Codex = 1,
    Antigravity = 2,
    Dsh = 3,
    ClaudeDesktop = 4,
    Other = 5,
};

const char* AppRawName(ConversationApp app);
const char* AppTitleUtf8(ConversationApp app);

enum class ConversationPeriod { Today = 0, Week = 1 };

enum class ConversationPricing { Full = 0, Partial = 1, None = 2 };

struct ConversationRecord {
    ConversationApp app = ConversationApp::Other;
    std::string id;
    std::string model;
    std::int64_t atUnixSec = 0;
    std::int64_t inputTokens = 0;
    std::int64_t outputTokens = 0;
    std::int64_t cacheReadTokens = 0;
    std::int64_t cacheWriteTokens = 0;
    std::string session;
    int firstTokenMs = 0;  // 0 = absent
    int totalMs = 0;       // 0 = absent

    std::int64_t promptTokens() const { return inputTokens + cacheReadTokens + cacheWriteTokens; }
    std::int64_t weight() const { return inputTokens + outputTokens + cacheReadTokens; }
    bool isTimed() const { return firstTokenMs > 0 && totalMs > 0; }
    int decodeMs() const {
        if (!isTimed() || outputTokens <= 1) return 0;
        const int spent = totalMs - firstTokenMs;
        return spent > 0 ? spent : 0;
    }
};

struct ConversationModelUsage {
    ConversationApp app = ConversationApp::Other;
    std::string model;
    int turns = 0;
    std::int64_t inputTokens = 0;
    std::int64_t outputTokens = 0;
    std::int64_t cacheReadTokens = 0;
    int sessions = 0;
    bool hasCost = false;
    double costUsd = 0.0;
    ConversationPricing pricing = ConversationPricing::None;
};

struct ConversationDayCost {
    std::int64_t dayMidnightUnix = 0;
    std::string label;  // MM-DD
    double costUsd = 0.0;
};

struct ConversationReport {
    ConversationPeriod period = ConversationPeriod::Today;
    std::vector<ConversationModelUsage> models;
    int sessionCount = 0;
    std::int64_t totalInput = 0;
    std::int64_t totalOutput = 0;
    std::int64_t totalCacheRead = 0;
    bool hasCost = false;
    double totalCostUsd = 0.0;
    bool isPartial = false;
    std::vector<ConversationDayCost> days;
    std::vector<std::string> partialModels;
    std::vector<std::string> unpricedModels;
    std::vector<std::string> problems;
    std::vector<std::string> footnotes;
    std::int64_t updatedAtUnix = 0;
};

struct PaceModelSummary {
    ConversationApp app = ConversationApp::Other;
    std::string model;
    int requests = 0;
    int timedRequests = 0;
    int firstTokenMs = 0;          // 0 = none
    double tokensPerSecond = 0.0;  // 0 = none
};

struct ConversationPace {
    int requests = 0;
    int timedRequests = 0;
    double outputTokensPerMinute = 0.0;
    int firstTokenMs = 0;          // 0 = none
    double tokensPerSecond = 0.0;  // 0 = none
    std::vector<PaceModelSummary> models;
    bool fromGateway = false;
    std::string sourceNote;
    std::int64_t updatedAtUnix = 0;
};

struct Toolchain {
    bool claudeCode = false;
    bool codex = false;
    bool antigravity = false;
    bool dsh = false;
    bool ccSwitch = false;

    std::vector<std::string> detectedNames() const;
    std::vector<std::string> missingNames() const;
    std::vector<std::string> quotaSourceIds() const;
    std::string timingNote() const;
};

struct QuotaGauge {
    std::string label;
    double remaining = -1.0;  // 0..1, <0 = unknown
    std::string amount;
    std::string currency;
    std::string resetsAtText;
    bool limitReached = false;
};

struct QuotaGroup {
    std::string id;
    std::vector<std::string> models;
    std::vector<QuotaGauge> gauges;
};

struct QuotaUsageItem {
    std::string model;
    int requests = 0;
    std::int64_t inputTokens = 0;
    std::int64_t outputTokens = 0;
    int failures = 0;
};

struct QuotaSource {
    std::string id;
    std::string name;
    std::string kind;   // subscription | balance | usage
    std::string state;  // idle | loading | ready | unconfigured | unauthorized | offline | failed
    std::string problem;
    std::vector<QuotaGroup> groups;
    std::vector<QuotaUsageItem> usage;
};

// Aggregates deduplicated records into Today / Week report with local tzOffsetSeconds.
std::int64_t StartOfPeriodUnix(ConversationPeriod period, std::int64_t nowUnix,
                               int tzOffsetSeconds);

ConversationReport AggregateConversations(const std::vector<ConversationRecord>& records,
                                          ConversationPeriod period, std::int64_t nowUnix,
                                          int tzOffsetSeconds,
                                          const std::vector<std::string>& problems = {},
                                          const std::vector<std::string>& footnotes = {});

ConversationPace ComputePace(const std::vector<ConversationRecord>& records,
                             std::int64_t nowUnix, double windowSeconds = 600.0,
                             bool fromGateway = false, const std::string& sourceNote = {});

// Formatting helpers (UTF-8)
std::string FormatUsd(double value, bool atLeast = false);
std::string FormatTokens(std::int64_t count);
std::string FormatLatencyMs(int ms);
std::string FormatTokPerSec(double tps);
std::string FormatMonthDay(std::int64_t unixSeconds, int tzOffsetSeconds);

// Antigravity model number lookup table
std::string AntigravityModelName(int modelId);

}  // namespace ai
}  // namespace pulsebar
