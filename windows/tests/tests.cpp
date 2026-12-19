#include <cmath>
#include <cstdio>
#include <string>

#include "ai/ai_models.h"
#include "ai/ai_parsers.h"
#include "ai/json_lite.h"
#include "ai/model_pricing.h"
#include "ai/protobuf.h"
#include "format.h"
#include "geometry.h"
#include "layout.h"
#include "metrics.h"
#include "taphold.h"

using namespace pulsebar;

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(cond)                                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        if (!(cond)) {                                                           \
            std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);          \
            ++g_failures;                                                        \
        }                                                                        \
    } while (0)

#define CHECK_STR(actual, expected)                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        const std::string actual_ = (actual);                                    \
        const std::string expected_ = (expected);                                \
        if (actual_ != expected_) {                                              \
            std::printf("FAIL %s:%d  got \"%s\" want \"%s\"\n", __FILE__,      \
                        __LINE__, actual_.c_str(), expected_.c_str());           \
            ++g_failures;                                                        \
        }                                                                        \
    } while (0)

static void formatTests() {
    CHECK_STR(percent(0.234, true), "23%");
    CHECK_STR(percent(0.0, true), "0%");
    CHECK_STR(percent(1.0, true), "100%");
    CHECK_STR(percent(1.7, true), "100%");
    CHECK_STR(percent(-2.0, true), "0%");
    CHECK_STR(percent(0.5, false), "");
    CHECK_STR(percent(std::nan(""), true), "");

    CHECK_STR(bytes(0), "0 B");
    CHECK_STR(bytes(1023), "1023 B");
    CHECK_STR(bytes(1024), "1.0 KB");
    CHECK_STR(bytes(1536), "1.5 KB");
    CHECK_STR(bytes(10ull * 1024 * 1024), "10 MB");
    CHECK_STR(bytes(3221225472ull), "3.0 GB");

    CHECK_STR(rate(1536.0, false, true), "1.5 KB/s");
    CHECK_STR(rate(1500000.0, true, true), "1.4M/s");
    CHECK_STR(rate(-1.0, false, true), "");
    CHECK_STR(rate(0.0, false, false), "");

    CHECK_STR(uptimeCn(0), "0 小时 0 分钟");
    CHECK_STR(uptimeCn(3661), "1 小时 1 分钟");
    CHECK_STR(uptimeCn(90000), "1 天 1 小时");
}

static void metricsTests() {
    CpuTicks previous{100, 200, 300};
    CpuTicks current{160, 260, 340};  // idle +60, kernel +60, user +40 -> 40 / 100
    const CpuUsage usage = cpuUsage(current, previous);
    CHECK(usage.valid);
    CHECK(std::fabs(usage.value - 0.4) < 1e-9);

    CHECK(!cpuUsage(previous, current).valid);
    CHECK(!cpuUsage(previous, previous).valid);

    const CpuTotals totals = cpuTotals(current, previous);
    CHECK(totals.valid);
    CHECK(totals.busy == 40);
    CHECK(totals.total == 100);

    double perSecond = 0.0;
    CHECK(ratePerSecond(2048, 1024, 1.0, &perSecond));
    CHECK(std::fabs(perSecond - 1024.0) < 1e-9);
    CHECK(!ratePerSecond(1024, 2048, 1.0, &perSecond));
    CHECK(!ratePerSecond(2048, 1024, 0.0, &perSecond));
    CHECK(!ratePerSecond(2048, 1024, 31.0, &perSecond));
    // Equal counters are a valid "no traffic" reading, not an error.
    CHECK(ratePerSecond(4, 4, 1.0, &perSecond));
    CHECK(perSecond == 0.0);
}

static void geometryTests() {
    const Rect taskbar{0, 1032, 1920, 1080};   // 48 px tall, bottom
    const Rect tray{1700, 1032, 1920, 1080};
    Rect out;

    CHECK(isHorizontalTaskbar(taskbar));
    CHECK(!isHorizontalTaskbar(Rect{0, 0, 48, 1080}));
    CHECK(!isHorizontalTaskbar(Rect{}));

    CHECK(computeStripRect(taskbar, tray, 320, 32, &out));
    CHECK(out.left == 1380);
    CHECK(out.top == 1040);
    CHECK(out.width() == 320);
    CHECK(out.height() == 32);

    // Clamped to the taskbar when the notification area is too close to the edge.
    CHECK(computeStripRect(taskbar, Rect{200, 1032, 420, 1080}, 320, 32, &out));
    CHECK(out.left == 0);

    // Wider than the taskbar: refuse instead of drawing a clipped strip.
    CHECK(!computeStripRect(taskbar, tray, 2000, 32, &out));

    // Missing tray merges into the right edge.
    CHECK(computeStripRect(taskbar, Rect{}, 320, 32, &out));
    CHECK(out.left == 1600);

    // A vertical taskbar is unsupported in v0.1.
    CHECK(!computeStripRect(Rect{0, 0, 48, 1080}, Rect{0, 900, 48, 1080}, 320, 32, &out));

    // A strip taller than the taskbar is a configuration error.
    CHECK(!computeStripRect(taskbar, tray, 320, 64, &out));

    // Floating widget clamping and edge snapping.
    const Rect work{0, 0, 1920, 1032};
    const Rect def = defaultFloatingRect(work, 290, 46, 18);
    CHECK(def.right == 1902);
    CHECK(def.bottom == 1014);
    CHECK(def.width() == 290);
    CHECK(def.height() == 46);

    // Off-screen candidate clamps cleanly back inside the work area.
    const Rect offLeft = clampFloatingRect(Rect{-40, -20, 250, 26}, work, 0);
    CHECK(offLeft.left == 0);
    CHECK(offLeft.top == 0);
    CHECK(offLeft.width() == 290);
    CHECK(offLeft.height() == 46);

    const Rect offRight = clampFloatingRect(Rect{1800, 1020, 2090, 1066}, work, 0);
    CHECK(offRight.right == 1920);
    CHECK(offRight.bottom == 1032);

    // Near-edge candidate snaps to the edge when snapThreshold > 0.
    const Rect nearEdge = clampFloatingRect(Rect{8, 10, 298, 56}, work, 12);
    CHECK(nearEdge.left == 0);
    CHECK(nearEdge.top == 0);

    const Rect farFromEdge = clampFloatingRect(Rect{40, 40, 330, 86}, work, 12);
    CHECK(farFromEdge.left == 40);
    CHECK(farFromEdge.top == 40);
}

static void tapHoldTests() {
    TapHoldMachine machine;
    machine.SetThreshold(300);

    // Tap: released before the threshold.
    CHECK(machine.OnDown(1000));
    CHECK(!machine.OnDown(1050));  // auto-repeat while held
    CHECK(machine.OnUp(1200) == Gesture::Tap);

    // Hold: the timer fires while the key is still down, and the release is a no-op.
    CHECK(machine.OnDown(2000));
    CHECK(!machine.OnTick(2100));
    CHECK(machine.OnTick(2300));
    CHECK(!machine.OnTick(2400));  // fires once
    CHECK(machine.OnUp(2500) == Gesture::None);

    // Late timer: released after the threshold without a tick still counts as hold.
    CHECK(machine.OnDown(3000));
    CHECK(machine.OnUp(3400) == Gesture::Hold);

    // A release with no matching press is ignored.
    TapHoldMachine idle;
    CHECK(idle.OnUp(100) == Gesture::None);

    // Threshold changes take effect on the next press.
    machine.SetThreshold(120);
    CHECK(machine.OnDown(4000));
    CHECK(machine.OnUp(4130) == Gesture::Hold);
    machine.Reset();
    CHECK(!machine.isDown());
    CHECK(!machine.holdFired());
}

static void layoutTests() {
    const DashboardLayout panel = ComputePanelLayout(424, 700, 1.0);
    CHECK(panel.cards[0].x == 16);
    CHECK(panel.cards[0].w > 0 && panel.cards[0].h >= 104);
    CHECK(panel.cards[0].right() < panel.cards[1].x);
    CHECK(panel.cards[2].y > panel.cards[0].y);
    CHECK(panel.network.y >= panel.cards[2].bottom());
    CHECK(panel.ranking.y >= panel.network.bottom());
    CHECK(panel.ranking.bottom() <= panel.machine.y);
    CHECK(panel.machine.bottom() <= panel.footer.y);
    CHECK(panel.footer.bottom() <= 700);

    const DashboardLayout window = ComputeWindowLayout(1024, 680, 1.0);
    CHECK(window.ranking.x > window.cards[1].right());
    CHECK(window.ranking.h > 200);
    CHECK(window.ranking.bottom() <= window.footer.y);
    CHECK(window.cards[0].h >= 104);
    CHECK(window.network.h > 0);

    // Narrow window: nothing collapses to a negative size.
    const DashboardLayout narrow = ComputeWindowLayout(760, 540, 1.0);
    CHECK(narrow.cards[0].w > 0);
    CHECK(narrow.ranking.w >= 0);
    CHECK(narrow.ranking.h >= 0);

    // High DPI scales paddings and card sizes together.
    const DashboardLayout scaled = ComputePanelLayout(636, 1050, 1.5);
    CHECK(scaled.cards[0].x == 24);
    CHECK(scaled.cards[0].w > panel.cards[0].w);

    // Every panel rect stays inside the surface.
    for (const LayoutRect& rect :
         {panel.header, panel.cards[0], panel.cards[1], panel.cards[2], panel.cards[3],
          panel.network, panel.ranking, panel.machine, panel.footer}) {
        CHECK(!rect.empty());
        CHECK(rect.x >= 0 && rect.y >= 0);
        CHECK(rect.right() <= 424 && rect.bottom() <= 700);
    }
}

static void aiCoreTests() {
    // 1. JSON parser
    ai::JsonValue j;
    CHECK(ai::ParseJson("{\"a\":1,\"b\":\"hi\\n\",\"c\":[true,null,3.5]}", &j));
    CHECK(j.isObject());
    CHECK(j.getInt64("a") == 1);
    CHECK_STR(j.getString("b"), "hi\n");
    CHECK(j.get("c") && j.get("c")->isArray() && j.get("c")->asArray().size() == 3);

    // 2. Protobuf decoder (field 1 varint = 15)
    const std::uint8_t pb[] = {0x08, 0x0F};
    std::vector<ai::ProtoField> fields;
    CHECK(ai::DecodeProtobuf(pb, sizeof(pb), &fields));
    std::int64_t val = 0;
    CHECK(ai::GetProtoInt(fields, 1, &val) && val == 15);

    // 3. Pricing rules
    ai::ConversationRate rate;
    CHECK(ai::ModelPricing::RateFor("vendor/claude-opus-5-5-high", 1764734400, 1000, &rate));
    CHECK(std::fabs(rate.input - 4.0) < 1e-9);
    CHECK(std::fabs(rate.cacheWrite - 5.0) < 1e-9);  // 1.25x

    // Long context tier for Claude Haiku 5.5 (> 100K)
    CHECK(ai::ModelPricing::RateFor("claude-haiku-5-5", 1764734400, 120000, &rate));
    CHECK(std::fabs(rate.input - 0.50) < 1e-9);

    // DeepSeek peak (Wed 2026-12-02 10:00 BJT = 02:00 UTC) vs off-peak (20:00 BJT = 12:00 UTC)
    std::int64_t peakUtc = 0, offPeakUtc = 0;
    CHECK(ai::ParseIso8601Unix("2026-12-02T02:00:00Z", &peakUtc));
    CHECK(ai::ParseIso8601Unix("2026-12-02T12:00:00Z", &offPeakUtc));
    CHECK(ai::ModelPricing::IsPeakBeijing(peakUtc));
    CHECK(!ai::ModelPricing::IsPeakBeijing(offPeakUtc));
    CHECK(ai::ModelPricing::RateFor("deepseek-flash", peakUtc, 100, &rate));
    CHECK(std::fabs(rate.input - 0.30) < 1e-9);
    CHECK(ai::ModelPricing::RateFor("deepseek-flash", offPeakUtc, 100, &rate));
    CHECK(std::fabs(rate.input - 0.15) < 1e-9);

    // Qwen partial pricing (cached input unpriced)
    CHECK(ai::ModelPricing::RateFor("qwen4-max", peakUtc, 100, &rate));
    const auto qCharge = rate.charge(1000000, 500000, 0, 0);
    CHECK(qCharge.unpricedTokens == 500000);
    CHECK(std::fabs(qCharge.priced - 1.413) < 1e-6);

    // 4. Parsers + dedupe + aggregation
    const std::string claudeLine =
        "{\"type\":\"assistant\",\"timestamp\":\"2026-12-02T02:00:00Z\","
        "\"sessionId\":\"s1\",\"message\":{\"id\":\"m1\",\"model\":\"claude-opus-5-5\","
        "\"usage\":{\"input_tokens\":1000,\"output_tokens\":200,\"cache_read_input_tokens\":500}}}\n"
        "{\"type\":\"assistant\",\"timestamp\":\"2026-12-02T02:00:01Z\","
        "\"sessionId\":\"s1\",\"message\":{\"id\":\"m1\",\"model\":\"claude-opus-5-5\","
        "\"usage\":{\"input_tokens\":1000,\"output_tokens\":400,\"cache_read_input_tokens\":500}}}\n";
    std::vector<ai::ConversationRecord> recs;
    ai::ParseClaudeJsonl(claudeLine, "fallback", &recs);
    const auto rep =
        ai::AggregateConversations(recs, ai::ConversationPeriod::Today, peakUtc + 60, 8 * 3600);
    CHECK(rep.sessionCount == 1);
    CHECK(rep.totalOutput == 400);  // deduped keeping fullest streaming snapshot
    CHECK(rep.totalInput == 1000);

    // 5. Formatters
    CHECK_STR(ai::FormatUsd(12.345), "$12.35");
    CHECK_STR(ai::FormatUsd(0.001), "<$0.01");
    CHECK_STR(ai::FormatUsd(0.0), "$0");
    CHECK_STR(ai::FormatTokens(1500), "1.5K");
    CHECK_STR(ai::FormatLatencyMs(860), "860 ms");
    CHECK_STR(ai::FormatLatencyMs(1250), "1.2 s");
    CHECK_STR(ai::FormatTokPerSec(88.4), "88");
    CHECK_STR(ai::AntigravityModelName(1532), "gemini-4-neon-high");
}

int main() {
    formatTests();
    metricsTests();
    geometryTests();
    layoutTests();
    tapHoldTests();
    aiCoreTests();
    if (g_failures == 0) {
        std::printf("ok  %d checks\n", g_checks);
        return 0;
    }
    std::printf("FAILED  %d of %d checks\n", g_failures, g_checks);
    return 1;
}
