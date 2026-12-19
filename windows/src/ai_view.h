#pragma once

#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WINVER
#define WINVER 0x0A00
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include "ai/ai_collector.h"

namespace pulsebar {

enum class DashboardPage { System = 0, Ai = 1 };

enum class AiHitAction {
    None = 0,
    TabSystem,
    TabAi,
    PeriodToday,
    PeriodWeek,
    RefreshAi,
};

// Draws the tab strip at the top-right of the dashboard header.
void PaintDashboardTabs(HDC dc, int width, DashboardPage activePage);

// Draws the full AI Statistics & Model Quotas page.
void PaintAiDashboard(HDC dc, int width, int height, bool wide, const ai::AiSnapshot& snap,
                      ai::ConversationPeriod period);

// Hit-tests clicks on the tab strip and AI controls (today/week/refresh).
AiHitAction HitTestDashboardClick(int x, int y, int width, DashboardPage activePage, double scale);

}  // namespace pulsebar
