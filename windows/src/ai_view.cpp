#include "ai_view.h"

#include <algorithm>
#include <cstdio>
#include <string>

#include "ai/model_pricing.h"
#include "paint.h"

namespace pulsebar {
namespace {

constexpr COLORREF kAccentBlue = RGB(0x1F, 0x82, 0xE8);
constexpr COLORREF kAccentPurple = RGB(0x94, 0x5C, 0xDB);
constexpr COLORREF kAccentTeal = RGB(0x1F, 0xA8, 0x7A);
constexpr COLORREF kAccentAmber = RGB(0xE8, 0x8C, 0x2E);

int Px(int v, double scale) { return static_cast<int>(v * scale + 0.5); }

std::wstring W(const std::string& s) { return ai::Utf8ToWide(s); }

RECT TabRect(int width, int index, double scale) {
    // Two tabs at top-right: [系统监控] [AI 统计]
    const int tabW = Px(68, scale);
    const int tabH = Px(24, scale);
    const int gap = Px(4, scale);
    const int right = width - Px(16, scale);
    const int y = Px(10, scale);
    const int x1 = right - tabW;
    const int x0 = x1 - gap - tabW;
    const int x = (index == 0) ? x0 : x1;
    return RECT{x, y, x + tabW, y + tabH};
}

RECT AiControlRect(int width, int index, double scale) {
    // Controls on AI page sub-header: [今天] [近 7 天] [刷新]
    const int y = Px(44, scale);
    const int h = Px(24, scale);
    const int gap = Px(6, scale);
    if (index == 0) return RECT{Px(16, scale), y, Px(70, scale), y + h};
    if (index == 1) return RECT{Px(70 + 6, scale), y, Px(142, scale), y + h};
    const int rw = Px(56, scale);
    return RECT{width - Px(16, scale) - rw, y, width - Px(16, scale), y + h};
    (void)gap;
}

bool PtInRectSimple(const RECT& r, int x, int y) {
    return x >= r.left && x < r.right && y >= r.top && y < r.bottom;
}

void DrawButton(HDC dc, const RECT& rect, const wchar_t* label, bool active, const Theme& theme,
                const Fonts& fonts, double scale) {
    const COLORREF fill = active ? kAccentBlue : Blend(theme.text, theme.background, 0.06);
    const COLORREF border = active ? kAccentBlue : Blend(theme.text, theme.background, 0.16);
    const COLORREF fg = active ? RGB(255, 255, 255) : theme.text;
    FillRounded(dc, rect, Px(6, scale), fill, border);
    DrawTextBlock(dc, label, rect, fonts.caption(), fg,
                  DT_CENTER | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
}

void DrawMiniBars(HDC dc, const RECT& area, const std::vector<ai::ConversationDayCost>& days,
                  const Theme& theme, const Fonts& fonts, double scale) {
    if (days.empty()) return;
    double maxCost = 0.01;
    for (const auto& d : days) {
        if (d.costUsd > maxCost) maxCost = d.costUsd;
    }
    const int count = static_cast<int>(days.size());
    const int w = area.right - area.left;
    const int labelH = Px(14, scale);
    const int barMaxH = (area.bottom - area.top) - labelH - Px(4, scale);
    if (barMaxH <= 4 || w <= 0) return;

    const int slot = w / count;
    const int barW = std::max(Px(8, scale), slot - Px(6, scale));
    for (int i = 0; i < count; ++i) {
        const double ratio = std::max(0.0, std::min(1.0, days[i].costUsd / maxCost));
        const int bh = std::max(Px(2, scale), static_cast<int>(barMaxH * ratio + 0.5));
        const int cx = area.left + i * slot + slot / 2;
        const RECT bar{cx - barW / 2, area.bottom - labelH - bh, cx + barW / 2,
                       area.bottom - labelH};
        const COLORREF color = (i == count - 1) ? kAccentBlue : Blend(kAccentBlue, theme.background, 0.45);
        FillRounded(dc, bar, Px(3, scale), color, color);

        const RECT lbl{cx - slot / 2, area.bottom - labelH, cx + slot / 2, area.bottom};
        DrawTextBlock(dc, W(days[i].label), lbl, fonts.caption(), theme.muted,
                      DT_CENTER | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
    }
}

}  // namespace

void PaintDashboardTabs(HDC dc, int width, DashboardPage activePage) {
    static Fonts fonts;
    const Theme theme = CurrentTheme();
    const int dpi = GetDeviceCaps(dc, LOGPIXELSY);
    fonts.SetDpi(dpi);
    const double scale = static_cast<double>(dpi > 0 ? dpi : 96) / 96.0;

    DrawButton(dc, TabRect(width, 0, scale), L"系统监控", activePage == DashboardPage::System,
               theme, fonts, scale);
    DrawButton(dc, TabRect(width, 1, scale), L"AI 统计", activePage == DashboardPage::Ai,
               theme, fonts, scale);
}

AiHitAction HitTestDashboardClick(int x, int y, int width, DashboardPage activePage, double scale) {
    if (PtInRectSimple(TabRect(width, 0, scale), x, y)) return AiHitAction::TabSystem;
    if (PtInRectSimple(TabRect(width, 1, scale), x, y)) return AiHitAction::TabAi;
    if (activePage == DashboardPage::Ai) {
        if (PtInRectSimple(AiControlRect(width, 0, scale), x, y)) return AiHitAction::PeriodToday;
        if (PtInRectSimple(AiControlRect(width, 1, scale), x, y)) return AiHitAction::PeriodWeek;
        if (PtInRectSimple(AiControlRect(width, 2, scale), x, y)) return AiHitAction::RefreshAi;
    }
    return AiHitAction::None;
}

void PaintAiDashboard(HDC dc, int width, int height, bool wide, const ai::AiSnapshot& snap,
                      ai::ConversationPeriod period) {
    static Fonts fonts;
    const Theme theme = CurrentTheme();
    const int dpi = GetDeviceCaps(dc, LOGPIXELSY);
    fonts.SetDpi(dpi);
    const double scale = static_cast<double>(dpi > 0 ? dpi : 96) / 96.0;

    HBRUSH bg = CreateSolidBrush(theme.background);
    RECT client{0, 0, width, height};
    FillRect(dc, &client, bg);
    DeleteObject(bg);

    const int pad = Px(16, scale);
    const RECT titleRect{pad, Px(10, scale), width - Px(168, scale), Px(34, scale)};
    DrawTextBlock(dc, L"PulseBar \u00b7 AI 统计", titleRect, fonts.numberSmall(), theme.text,
                  DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
    PaintDashboardTabs(dc, width, DashboardPage::Ai);

    DrawButton(dc, AiControlRect(width, 0, scale), L"今天",
               period == ai::ConversationPeriod::Today, theme, fonts, scale);
    DrawButton(dc, AiControlRect(width, 1, scale), L"近 7 天",
               period == ai::ConversationPeriod::Week, theme, fonts, scale);
    DrawButton(dc, AiControlRect(width, 2, scale), snap.loading ? L"读取中" : L"刷新",
               false, theme, fonts, scale);

    const auto& report = (period == ai::ConversationPeriod::Today) ? snap.today : snap.week;

    int y = Px(78, scale);
    const int contentW = width - pad * 2;
    const int gap = Px(10, scale);

    // 1. Spend / Cost card
    const int costH = Px(wide ? 116 : 108, scale);
    const RECT costCard{pad, y, pad + contentW, y + costH};
    FillRounded(dc, costCard, Px(10, scale), Blend(kAccentBlue, theme.background, 0.06),
                Blend(kAccentBlue, theme.background, 0.22));

    const std::wstring periodLabel =
        (period == ai::ConversationPeriod::Today) ? L"今日折算费用" : L"近 7 天折算费用";
    DrawTextBlock(dc, periodLabel,
                  RECT{costCard.left + Px(12, scale), costCard.top + Px(8, scale),
                       costCard.right - Px(12, scale), costCard.top + Px(26, scale)},
                  fonts.title(), kAccentBlue, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX);

    const std::wstring costText =
        report.hasCost ? W(ai::FormatUsd(report.totalCostUsd, report.isPartial)) : L"$0";
    DrawTextBlock(dc, costText,
                  RECT{costCard.left + Px(12, scale), costCard.top + Px(26, scale),
                       costCard.left + Px(190, scale), costCard.top + Px(66, scale)},
                  fonts.number(), theme.text, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

    const std::wstring tokenSummary =
        L"输入 " + W(ai::FormatTokens(report.totalInput)) +
        L"  \u00b7  缓存 " + W(ai::FormatTokens(report.totalCacheRead)) +
        L"  \u00b7  输出 " + W(ai::FormatTokens(report.totalOutput)) +
        L"  \u00b7  " + std::to_wstring(report.sessionCount) + L" 会话";
    DrawTextBlock(dc, tokenSummary,
                  RECT{costCard.left + Px(12, scale), costCard.bottom - Px(28, scale),
                       costCard.right - Px(12, scale), costCard.bottom - Px(8, scale)},
                  fonts.caption(), theme.muted,
                  DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);

    if (report.days.size() > 1) {
        const RECT barArea{costCard.left + Px(190, scale), costCard.top + Px(12, scale),
                           costCard.right - Px(12, scale), costCard.bottom - Px(28, scale)};
        DrawMiniBars(dc, barArea, report.days, theme, fonts, scale);
    }

    y += costH + gap;

    // 2. Response speed strip (last 10 minutes)
    const int paceH = Px(58, scale);
    const RECT paceCard{pad, y, pad + contentW, y + paceH};
    FillRounded(dc, paceCard, Px(10, scale), Blend(kAccentTeal, theme.background, 0.06),
                Blend(kAccentTeal, theme.background, 0.22));
    DrawTextBlock(dc, L"响应速度（近 10 分钟）",
                  RECT{paceCard.left + Px(12, scale), paceCard.top + Px(6, scale),
                       paceCard.right - Px(12, scale), paceCard.top + Px(22, scale)},
                  fonts.caption(), kAccentTeal, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX);

    const std::wstring paceLine =
        L"输出 " + W(ai::FormatTokens(static_cast<std::int64_t>(snap.pace.outputTokensPerMinute))) +
        L" tok/min   \u00b7   TTFT " + W(ai::FormatLatencyMs(snap.pace.firstTokenMs)) +
        L"   \u00b7   解码 " + W(ai::FormatTokPerSec(snap.pace.tokensPerSecond)) +
        L" tok/s   \u00b7   " + std::to_wstring(snap.pace.requests) + L" 次请求";
    DrawTextBlock(dc, paceLine,
                  RECT{paceCard.left + Px(12, scale), paceCard.top + Px(26, scale),
                       paceCard.right - Px(12, scale), paceCard.bottom - Px(8, scale)},
                  fonts.body(), theme.text,
                  DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);

    y += paceH + gap;

    // 3. Split area (wide: models left, quotas right; narrow: stacked)
    const int bottomReserve = Px(38, scale);
    const int availH = height - y - bottomReserve;
    if (availH <= Px(60, scale)) return;

    RECT modelCard{}, quotaCard{};
    if (wide) {
        const int leftW = contentW * 60 / 100 - gap / 2;
        modelCard = RECT{pad, y, pad + leftW, y + availH};
        quotaCard = RECT{pad + leftW + gap, y, pad + contentW, y + availH};
    } else {
        const int modelH = availH * 58 / 100;
        modelCard = RECT{pad, y, pad + contentW, y + modelH};
        quotaCard = RECT{pad, y + modelH + gap, pad + contentW, y + availH};
    }

    // Model usage card
    FillRounded(dc, modelCard, Px(10, scale), Blend(theme.text, theme.background, 0.03),
                Blend(theme.text, theme.background, 0.12));
    DrawTextBlock(dc, L"对话消耗明细（按应用与模型）",
                  RECT{modelCard.left + Px(12, scale), modelCard.top + Px(8, scale),
                       modelCard.right - Px(12, scale), modelCard.top + Px(26, scale)},
                  fonts.title(), theme.text, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX);

    int ry = modelCard.top + Px(30, scale);
    const int rowH = Px(22, scale);
    if (report.models.empty()) {
        DrawTextBlock(dc, snap.loaded ? L"该周期内暂无本地对话记录" : L"正在扫描本机会话记录…",
                      RECT{modelCard.left + Px(12, scale), ry, modelCard.right - Px(12, scale),
                           ry + rowH},
                      fonts.caption(), theme.muted, DT_LEFT | DT_SINGLELINE | DT_VCENTER);
    } else {
        for (const auto& m : report.models) {
            if (ry + rowH > modelCard.bottom - Px(8, scale)) break;
            const std::wstring leftText =
                W(ai::AppTitleUtf8(m.app)) + L" \u00b7 " + W(m.model);
            const std::wstring rightText =
                W(ai::FormatTokens(m.inputTokens + m.outputTokens)) + L"  " +
                (m.hasCost ? W(ai::FormatUsd(m.costUsd, m.pricing == ai::ConversationPricing::Partial))
                           : L"未定价");
            DrawTextBlock(dc, leftText,
                          RECT{modelCard.left + Px(12, scale), ry,
                               modelCard.right - Px(120, scale), ry + rowH},
                          fonts.caption(), theme.text,
                          DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
            DrawTextBlock(dc, rightText,
                          RECT{modelCard.right - Px(120, scale), ry,
                               modelCard.right - Px(12, scale), ry + rowH},
                          fonts.caption(), kAccentPurple,
                          DT_RIGHT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
            ry += rowH;
        }
    }

    // Quota card
    FillRounded(dc, quotaCard, Px(10, scale), Blend(theme.text, theme.background, 0.03),
                Blend(theme.text, theme.background, 0.12));
    DrawTextBlock(dc, L"模型额度",
                  RECT{quotaCard.left + Px(12, scale), quotaCard.top + Px(8, scale),
                       quotaCard.right - Px(12, scale), quotaCard.top + Px(26, scale)},
                  fonts.title(), theme.text, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX);

    int qy = quotaCard.top + Px(30, scale);
    if (snap.quotas.empty()) {
        DrawTextBlock(dc, L"点击右上角「刷新」拉取在线额度",
                      RECT{quotaCard.left + Px(12, scale), qy, quotaCard.right - Px(12, scale),
                           qy + rowH},
                      fonts.caption(), theme.muted, DT_LEFT | DT_SINGLELINE | DT_VCENTER);
    } else {
        for (const auto& qs : snap.quotas) {
            if (qy + rowH > quotaCard.bottom - Px(8, scale)) break;
            std::wstring status = W(qs.name);
            if (!qs.problem.empty()) {
                status += L" \u00b7 " + W(qs.problem);
            } else if (!qs.groups.empty() && !qs.groups[0].gauges.empty()) {
                const auto& g = qs.groups[0].gauges[0];
                if (g.remaining >= 0.0) {
                    wchar_t pct[32] = {};
                    swprintf_s(pct, L" \u00b7 剩余 %.0f%%", g.remaining * 100.0);
                    status += pct;
                } else if (!g.amount.empty()) {
                    status += L" \u00b7 " + W(g.currency) + L" " + W(g.amount);
                }
            } else if (!qs.usage.empty()) {
                int reqs = 0;
                for (const auto& u : qs.usage) reqs += u.requests;
                status += L" \u00b7 " + std::to_wstring(reqs) + L" 次请求";
            }
            DrawTextBlock(dc, status,
                          RECT{quotaCard.left + Px(12, scale), qy,
                               quotaCard.right - Px(12, scale), qy + rowH},
                          fonts.caption(),
                          qs.state == "ready" ? kAccentAmber : theme.muted,
                          DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
            qy += rowH;
        }
    }

    // Footer: detected tools
    std::wstring footer = L"已检测工具：";
    const auto detected = snap.toolchain.detectedNames();
    if (detected.empty()) {
        footer += L"无";
    } else {
        for (std::size_t i = 0; i < detected.size(); ++i) {
            if (i > 0) footer += L" / ";
            footer += W(detected[i]);
        }
    }
    footer += L"   \u00b7   价格截至 " + W(ai::ModelPricing::kAsOf);
    DrawTextBlock(dc, footer,
                  RECT{pad, height - Px(28, scale), width - pad, height - Px(8, scale)},
                  fonts.caption(), theme.muted,
                  DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
}

}  // namespace pulsebar
