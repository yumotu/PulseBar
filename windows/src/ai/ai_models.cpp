#include "ai/ai_models.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <map>
#include <set>
#include <unordered_map>

#include "ai/model_pricing.h"

namespace pulsebar {
namespace ai {
namespace {

std::int64_t FloorDayStart(std::int64_t unixSec, int tzOffsetSec) {
    const std::int64_t local = unixSec + tzOffsetSec;
    const std::int64_t days = local >= 0 ? local / 86400 : (local - 86399) / 86400;
    return days * 86400 - tzOffsetSec;
}

int MedianInt(std::vector<int>& values) {
    if (values.empty()) return 0;
    std::sort(values.begin(), values.end());
    const std::size_t mid = values.size() / 2;
    if (values.size() % 2 == 1) return values[mid];
    return static_cast<int>(std::llround(
        (static_cast<double>(values[mid - 1]) + static_cast<double>(values[mid])) * 0.5));
}

// Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
void CivilFromDays(std::int64_t z, int* y, int* m, int* d) {
    z += 719468;
    const std::int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    const unsigned doe = static_cast<unsigned>(z - era * 146097);
    const unsigned yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    std::int64_t yr = static_cast<std::int64_t>(yoe) + era * 400;
    const unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const unsigned mp = (5 * doy + 2) / 153;
    const unsigned day = doy - (153 * mp + 2) / 5 + 1;
    const unsigned month = mp < 10 ? mp + 3 : mp - 9;
    if (month <= 2) yr += 1;
    if (y) *y = static_cast<int>(yr);
    if (m) *m = static_cast<int>(month);
    if (d) *d = static_cast<int>(day);
}

}  // namespace

const char* AppRawName(ConversationApp app) {
    switch (app) {
        case ConversationApp::ClaudeCode: return "claudeCode";
        case ConversationApp::Codex: return "codex";
        case ConversationApp::Antigravity: return "antigravity";
        case ConversationApp::Dsh: return "dsh";
        case ConversationApp::ClaudeDesktop: return "claudeDesktop";
        case ConversationApp::Other: default: return "other";
    }
}

const char* AppTitleUtf8(ConversationApp app) {
    switch (app) {
        case ConversationApp::ClaudeCode: return "Claude Code";
        case ConversationApp::Codex: return "Codex";
        case ConversationApp::Antigravity: return "Antigravity";
        case ConversationApp::Dsh: return "dsh";
        case ConversationApp::ClaudeDesktop: return "Claude 桌面版";
        case ConversationApp::Other: default: return "其他";
    }
}

std::vector<std::string> Toolchain::detectedNames() const {
    std::vector<std::string> names;
    if (claudeCode) names.push_back("Claude Code");
    if (codex) names.push_back("Codex");
    if (antigravity) names.push_back("Antigravity");
    if (dsh) names.push_back("dsh");
    if (ccSwitch) names.push_back("cc-switch");
    return names;
}

std::vector<std::string> Toolchain::missingNames() const {
    std::vector<std::string> names;
    if (!claudeCode) names.push_back("Claude Code");
    if (!codex) names.push_back("Codex");
    if (!antigravity) names.push_back("Antigravity");
    if (!dsh) names.push_back("dsh");
    if (!ccSwitch) names.push_back("cc-switch");
    return names;
}

std::vector<std::string> Toolchain::quotaSourceIds() const {
    std::vector<std::string> ids;
    if (antigravity) ids.push_back("antigravity");
    if (codex) ids.push_back("codex");
    if (ccSwitch) {
        ids.push_back("deepseek");
        ids.push_back("gateway");
    }
    return ids;
}

std::string Toolchain::timingNote() const {
    if (ccSwitch) return "cc-switch 转发的请求计时";
    std::vector<std::string> names;
    if (antigravity) names.push_back("Antigravity");
    if (dsh) names.push_back("dsh");
    if (codex) names.push_back("Codex");
    if (names.empty()) return "没有请求计时，只统计输出速度";
    std::string out;
    for (std::size_t i = 0; i < names.size(); ++i) {
        if (i > 0) out += "、";
        out += names[i];
    }
    return out + " 的本地记录";
}

std::int64_t StartOfPeriodUnix(ConversationPeriod period, std::int64_t nowUnix,
                               int tzOffsetSeconds) {
    const std::int64_t todayStart = FloorDayStart(nowUnix, tzOffsetSeconds);
    return period == ConversationPeriod::Today ? todayStart : (todayStart - 6 * 86400);
}

std::string FormatMonthDay(std::int64_t unixSeconds, int tzOffsetSeconds) {
    const std::int64_t local = unixSeconds + tzOffsetSeconds;
    const std::int64_t days = local >= 0 ? local / 86400 : (local - 86399) / 86400;
    int y = 0, m = 0, d = 0;
    CivilFromDays(days, &y, &m, &d);
    char buf[16] = {};
    std::snprintf(buf, sizeof(buf), "%02d-%02d", m, d);
    return buf;
}

ConversationReport AggregateConversations(const std::vector<ConversationRecord>& records,
                                          ConversationPeriod period, std::int64_t nowUnix,
                                          int tzOffsetSeconds,
                                          const std::vector<std::string>& problems,
                                          const std::vector<std::string>& footnotes) {
    const std::int64_t start = StartOfPeriodUnix(period, nowUnix, tzOffsetSeconds);
    const std::int64_t end = nowUnix;

    std::unordered_map<std::string, const ConversationRecord*> unique;
    for (const ConversationRecord& r : records) {
        if (r.atUnixSec < start || r.atUnixSec > end) continue;
        const std::string key = std::string(AppRawName(r.app)) + "|" + r.id;
        auto it = unique.find(key);
        if (it == unique.end() || r.weight() > it->second->weight()) {
            unique[key] = &r;
        }
    }

    struct Key {
        ConversationApp app;
        std::string model;
        bool operator<(const Key& o) const {
            if (app != o.app) return static_cast<int>(app) < static_cast<int>(o.app);
            return model < o.model;
        }
    };
    struct Bucket {
        int turns = 0;
        std::int64_t input = 0;
        std::int64_t output = 0;
        std::int64_t cacheRead = 0;
        std::set<std::string> sessions;
        double cost = 0.0;
        bool partial = false;
        bool unpriced = false;
    };

    std::map<Key, Bucket> buckets;
    std::set<std::string> allSessions;
    std::map<std::int64_t, double> dayCosts;

    for (const auto& entry : unique) {
        const ConversationRecord& r = *entry.second;
        Key key{r.app, r.model};
        Bucket& b = buckets[key];
        b.turns += 1;
        b.input += r.inputTokens;
        b.output += r.outputTokens;
        b.cacheRead += r.cacheReadTokens;
        b.sessions.insert(r.session);
        allSessions.insert(std::string(AppRawName(r.app)) + "|" + r.session);

        ConversationRate rate;
        if (ModelPricing::RateFor(r.model, r.atUnixSec, r.promptTokens(), &rate)) {
            const auto charge = rate.charge(r.inputTokens, r.cacheReadTokens,
                                            r.cacheWriteTokens, r.outputTokens);
            b.cost += charge.priced;
            if (charge.unpricedTokens > 0) b.partial = true;
            dayCosts[FloorDayStart(r.atUnixSec, tzOffsetSeconds)] += charge.priced;
        } else {
            b.unpriced = true;
        }
    }

    ConversationReport report;
    report.period = period;
    report.sessionCount = static_cast<int>(allSessions.size());
    report.problems = problems;
    report.footnotes = footnotes;
    report.updatedAtUnix = nowUnix;

    for (const auto& kv : buckets) {
        const Key& k = kv.first;
        const Bucket& b = kv.second;
        ConversationModelUsage row;
        row.app = k.app;
        row.model = k.model;
        row.turns = b.turns;
        row.inputTokens = b.input;
        row.outputTokens = b.output;
        row.cacheReadTokens = b.cacheRead;
        row.sessions = static_cast<int>(b.sessions.size());
        if (b.unpriced) {
            row.hasCost = false;
            row.pricing = ConversationPricing::None;
            report.unpricedModels.push_back(k.model);
        } else {
            row.hasCost = true;
            row.costUsd = b.cost;
            row.pricing = b.partial ? ConversationPricing::Partial : ConversationPricing::Full;
            if (b.partial) report.partialModels.push_back(k.model);
            report.totalCostUsd += b.cost;
        }
        report.totalInput += b.input;
        report.totalOutput += b.output;
        report.totalCacheRead += b.cacheRead;
        report.models.push_back(std::move(row));
    }

    std::sort(report.models.begin(), report.models.end(),
              [](const ConversationModelUsage& a, const ConversationModelUsage& b) {
                  if (a.app != b.app) return static_cast<int>(a.app) < static_cast<int>(b.app);
                  return (a.inputTokens + a.outputTokens) > (b.inputTokens + b.outputTokens);
              });

    const int dayCount = (period == ConversationPeriod::Today) ? 1 : 7;
    for (int i = 0; i < dayCount; ++i) {
        const std::int64_t dayStart = start + static_cast<std::int64_t>(i) * 86400;
        ConversationDayCost dc;
        dc.dayMidnightUnix = dayStart;
        dc.label = FormatMonthDay(dayStart, tzOffsetSeconds);
        const auto it = dayCosts.find(dayStart);
        dc.costUsd = it == dayCosts.end() ? 0.0 : it->second;
        report.days.push_back(std::move(dc));
    }

    report.hasCost = !report.models.empty();
    report.isPartial = !report.partialModels.empty();
    return report;
}

ConversationPace ComputePace(const std::vector<ConversationRecord>& records,
                             std::int64_t nowUnix, double windowSeconds, bool fromGateway,
                             const std::string& sourceNote) {
    ConversationPace pace;
    pace.fromGateway = fromGateway;
    pace.sourceNote = sourceNote;
    pace.updatedAtUnix = nowUnix;
    if (windowSeconds <= 0.0) windowSeconds = 600.0;
    const std::int64_t cutoff = nowUnix - static_cast<std::int64_t>(windowSeconds);

    struct Key {
        ConversationApp app;
        std::string model;
        bool operator<(const Key& o) const {
            if (app != o.app) return static_cast<int>(app) < static_cast<int>(o.app);
            return model < o.model;
        }
    };
    struct Group {
        int requests = 0;
        int timed = 0;
        std::vector<int> firstTokens;
        std::int64_t decoded = 0;
        std::int64_t decodeMs = 0;
    };

    std::map<Key, Group> groups;
    std::vector<int> allFirstTokens;
    std::int64_t totalOutput = 0;
    std::int64_t totalDecoded = 0;
    std::int64_t totalDecodeMs = 0;

    for (const ConversationRecord& r : records) {
        if (r.atUnixSec < cutoff || r.atUnixSec > nowUnix) continue;
        if (r.outputTokens <= 0 && r.inputTokens <= 0) continue;
        pace.requests += 1;
        totalOutput += r.outputTokens;
        Group& g = groups[Key{r.app, r.model}];
        g.requests += 1;
        if (r.isTimed()) {
            pace.timedRequests += 1;
            g.timed += 1;
            allFirstTokens.push_back(r.firstTokenMs);
            g.firstTokens.push_back(r.firstTokenMs);
            const int dms = r.decodeMs();
            if (dms > 0) {
                totalDecodeMs += dms;
                totalDecoded += r.outputTokens;
                g.decodeMs += dms;
                g.decoded += r.outputTokens;
            }
        }
    }

    pace.outputTokensPerMinute = static_cast<double>(totalOutput) * 60.0 / windowSeconds;
    pace.firstTokenMs = MedianInt(allFirstTokens);
    pace.tokensPerSecond =
        totalDecodeMs > 0 ? (static_cast<double>(totalDecoded) * 1000.0 / static_cast<double>(totalDecodeMs))
                          : 0.0;

    for (auto& kv : groups) {
        PaceModelSummary s;
        s.app = kv.first.app;
        s.model = kv.first.model;
        s.requests = kv.second.requests;
        s.timedRequests = kv.second.timed;
        s.firstTokenMs = MedianInt(kv.second.firstTokens);
        s.tokensPerSecond =
            kv.second.decodeMs > 0
                ? (static_cast<double>(kv.second.decoded) * 1000.0 / static_cast<double>(kv.second.decodeMs))
                : 0.0;
        pace.models.push_back(std::move(s));
    }
    std::sort(pace.models.begin(), pace.models.end(),
              [](const PaceModelSummary& a, const PaceModelSummary& b) {
                  if (a.requests != b.requests) return a.requests > b.requests;
                  if (a.app != b.app) return static_cast<int>(a.app) < static_cast<int>(b.app);
                  return a.model < b.model;
              });
    return pace;
}

std::string FormatUsd(double value, bool atLeast) {
    const std::string prefix = atLeast ? "\xE2\x89\xA5" : "";  // ≥
    if (!std::isfinite(value) || value <= 0.0) return "$0";
    const std::int64_t cents = static_cast<std::int64_t>(std::llround(value * 100.0));
    if (cents <= 0) return prefix + "<$0.01";
    char buf[64] = {};
    if (value >= 1000000.0) {
        const double m = value / 1000000.0;
        std::snprintf(buf, sizeof(buf), m < 99.95 ? "$%.1fM" : "$%.0fM", m);
        return prefix + buf;
    }
    if (value >= 10000.0) {
        const double k = value / 1000.0;
        std::snprintf(buf, sizeof(buf), k < 99.95 ? "$%.1fK" : "$%.0fK", k);
        return prefix + buf;
    }
    const std::int64_t whole = cents / 100;
    const std::int64_t frac = cents % 100;
    std::string wholeStr = std::to_string(whole);
    std::string grouped;
    for (std::size_t i = 0; i < wholeStr.size(); ++i) {
        if (i > 0 && (wholeStr.size() - i) % 3 == 0) grouped.push_back(',');
        grouped.push_back(wholeStr[i]);
    }
    std::snprintf(buf, sizeof(buf), ".%02lld", static_cast<long long>(frac));
    return prefix + "$" + grouped + buf;
}

std::string FormatTokens(std::int64_t count) {
    if (count < 0) count = 0;
    char buf[32] = {};
    if (count >= 1000000000ll) {
        std::snprintf(buf, sizeof(buf), "%.2fB", static_cast<double>(count) / 1e9);
        return buf;
    }
    if (count >= 1000000ll) {
        const double m = static_cast<double>(count) / 1e6;
        std::snprintf(buf, sizeof(buf), m < 10.0 ? "%.2fM" : "%.1fM", m);
        return buf;
    }
    if (count >= 1000ll) {
        const double k = static_cast<double>(count) / 1e3;
        std::snprintf(buf, sizeof(buf), k < 10.0 ? "%.1fK" : "%.0fK", k);
        return buf;
    }
    return std::to_string(count);
}

std::string FormatLatencyMs(int ms) {
    if (ms <= 0) return "\xE2\x80\x94";  // —
    if (ms < 1000) return std::to_string(ms) + " ms";
    const double sec = static_cast<double>(ms) / 1000.0;
    char buf[32] = {};
    if (sec < 60.0) {
        std::snprintf(buf, sizeof(buf), "%.1f s", sec);
    } else {
        std::snprintf(buf, sizeof(buf), "%d s", static_cast<int>(std::llround(sec)));
    }
    return buf;
}

std::string FormatTokPerSec(double tps) {
    if (!std::isfinite(tps) || tps <= 0.0) return "\xE2\x80\x94";
    char buf[32] = {};
    std::snprintf(buf, sizeof(buf), tps < 10.0 ? "%.1f" : "%.0f", tps);
    return buf;
}

std::string AntigravityModelName(int modelId) {
    switch (modelId) {
        case 1402: return "claude-opus-5-5-high";
        case 1404: return "claude-sonnet-5-5-medium";
        case 1525: return "gemini-4-hydrogen-high";
        case 1526: return "gemini-4-hydrogen-medium";
        case 1527: return "gemini-4-hydrogen-low";
        case 1530: return "gemini-4-hydrogen-tiered-high";
        case 1531: return "gemini-4-hydrogen-tiered-xhigh";
        case 1532: return "gemini-4-neon-high";
        case 1533: return "gemini-4-neon-medium";
        case 1535: return "gemini-4-neon-xhigh";
        default: return std::string("\xE6\xA8\xA1\xE5\x9E\x8B #") + std::to_string(modelId);
    }
}

}  // namespace ai
}  // namespace pulsebar
