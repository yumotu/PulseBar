#include "dashboard.h"

#include <algorithm>
#include <shellapi.h>
#include <unordered_map>

#include "format.h"
#include "layout.h"
#include "paint.h"
#include "text.h"

namespace pulsebar {
namespace {

// Executable icons, loaded once per path. The cache is UI-thread only.
class IconCache {
public:
    ~IconCache() {
        for (auto& entry : icons_) {
            if (entry.second) DestroyIcon(entry.second);
        }
    }

    HICON Get(const std::wstring& path) {
        if (path.empty()) return nullptr;
        const auto found = icons_.find(path);
        if (found != icons_.end()) return found->second;

        HICON icon = nullptr;
        SHFILEINFOW info{};
        if (SHGetFileInfoW(path.c_str(), 0, &info, sizeof(info), SHGFI_ICON | SHGFI_LARGEICON) &&
            info.hIcon) {
            icon = info.hIcon;
        }
        if (icons_.size() > 256) return icon;
        icons_.emplace(path, icon);
        return icon;
    }

private:
    std::unordered_map<std::wstring, HICON> icons_;
};

IconCache& Icons() {
    static IconCache cache;
    return cache;
}

std::wstring CpuPercent(double percentValue) {
    if (!(percentValue >= 0.0) || percentValue != percentValue) return L"\u2014";
    wchar_t buffer[32] = {};
    swprintf_s(buffer, L"%.0f%%", percentValue);
    return buffer;
}

std::wstring Uptime(unsigned long long seconds) {
    const unsigned long long minutes = seconds / 60;
    const unsigned long long days = minutes / 1440;
    const unsigned long long hours = (minutes / 60) % 24;
    if (days > 0) return std::to_wstring(days) + L" 天 " + std::to_wstring(hours) + L" 小时";
    return std::to_wstring(hours) + L" 小时 " + std::to_wstring(minutes % 60) + L" 分钟";
}

void DrawCard(HDC dc, const Fonts& fonts, const Theme& theme, const LayoutRect& rect, double scale,
              const wchar_t* title, const std::wstring& value, const std::wstring& detail,
              COLORREF tint, const double* trend, int count, double maximum) {
    const auto px = [scale](int value) { return static_cast<int>(value * scale + 0.5); };
    const RECT box = ToRect(rect);
    FillRounded(dc, box, px(12), Blend(tint, theme.background, 0.07),
                Blend(tint, theme.background, 0.22));

    const RECT titleRect{rect.x + px(12), rect.y + px(8), rect.right() - px(12), rect.y + px(26)};
    DrawTextBlock(dc, title, titleRect, fonts.title(), Blend(tint, theme.text, 0.85),
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

    const RECT valueRect{rect.x + px(12), rect.y + px(22), rect.right() - px(12), rect.y + px(64)};
    DrawTextBlock(dc, value, valueRect, fonts.number(), theme.text,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_BOTTOM);

    const RECT detailRect{rect.x + px(12), rect.y + px(60), rect.right() - px(12), rect.y + px(80)};
    DrawTextBlock(dc, detail, detailRect, fonts.caption(), theme.muted,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER | DT_END_ELLIPSIS);

    const RECT trendRect{rect.x + px(12), rect.bottom() - px(34), rect.right() - px(12),
                         rect.bottom() - px(10)};
    DrawTrend(dc, trendRect, trend, count, maximum, Blend(tint, theme.background, 0.9));
}

void DrawHeader(HDC dc, const Fonts& fonts, const Theme& theme, const LayoutRect& rect,
                const DashboardData& data, double scale) {
    const auto px = [scale](int value) { return static_cast<int>(value * scale + 0.5); };

    const RECT titleRect{rect.x, rect.y, rect.right(), rect.y + px(26)};
    DrawTextBlock(dc, L"PulseBar", titleRect, fonts.numberSmall(), theme.text,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

    std::wstring status;
    if (data.fullscreenPaused) {
        status = L"全屏游戏运行中 · 已暂停";
    } else if (data.paused) {
        status = L"已暂停 · 保留最后一次数据";
    } else {
        status = L"实时监控 · 每 " + data.intervalLabel + L" 刷新";
    }
    const RECT statusRect{rect.x, rect.y + px(26), rect.right(), rect.y + px(46)};
    DrawTextBlock(dc, status, statusRect, fonts.caption(), theme.muted,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

    const RECT timeRect{rect.x, rect.y, rect.right(), rect.y + px(26)};
    DrawTextBlock(dc, data.sampleTime, timeRect, fonts.caption(), theme.muted,
                  DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);
}

void DrawNetwork(HDC dc, const Fonts& fonts, const Theme& theme, const LayoutRect& rect,
                 const DashboardData& data, double scale, const double* down, const double* up,
                 int count) {
    const auto px = [scale](int value) { return static_cast<int>(value * scale + 0.5); };
    const RECT box = ToRect(rect);
    FillRounded(dc, box, px(12), Blend(theme.text, theme.background, 0.04),
                Blend(theme.text, theme.background, 0.10));

    const RECT titleRect{rect.x + px(12), rect.y + px(8), rect.right() - px(12), rect.y + px(26)};
    DrawTextBlock(dc, L"网络", titleRect, fonts.title(), theme.text,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);
    DrawTextBlock(dc, data.networkInterface, titleRect, fonts.caption(), theme.muted,
                  DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

    const int half = (rect.right() - rect.x - px(24)) / 2;
    const RECT downRect{rect.x + px(12), rect.y + px(26), rect.x + px(12) + half, rect.y + px(54)};
    const RECT upRect{rect.x + px(12) + half, rect.y + px(26), rect.right() - px(12), rect.y + px(54)};
    DrawTextBlock(dc, L"\u2193 " + RateText(data.down, data.networkValid), downRect,
                  fonts.numberSmall(), theme.text, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);
    DrawTextBlock(dc, L"\u2191 " + RateText(data.up, data.networkValid), upRect,
                  fonts.numberSmall(), theme.text, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

    const RECT trendRect{rect.x + px(12), rect.bottom() - px(34), rect.right() - px(12),
                         rect.bottom() - px(10)};
    DrawTrend(dc, trendRect, down, count, 0.0, Blend(theme.text, theme.background, 0.55));
    DrawTrend(dc, trendRect, up, count, 0.0, Blend(theme.text, theme.background, 0.28));
}

void DrawMachine(HDC dc, const Fonts& fonts, const Theme& theme, const LayoutRect& rect,
                 const DashboardData& data, double scale) {
    const auto px = [scale](int value) { return static_cast<int>(value * scale + 0.5); };
    std::wstring line = data.chipName;
    if (!line.empty()) line += L"  \u00b7  ";
    line += L"已运行 " + Uptime(data.uptimeSeconds);
    if (data.batteryValid) {
        line += L"  \u00b7  电池 " + std::to_wstring(data.batteryPercent) + L"%" +
                (data.charging ? L" 充电中" : L"");
    }
    const RECT box{rect.x + px(4), rect.y, rect.right() - px(4), rect.bottom()};
    DrawTextBlock(dc, line, box, fonts.caption(), theme.muted,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER | DT_END_ELLIPSIS);
}

void DrawRanking(HDC dc, const Fonts& fonts, const Theme& theme, const LayoutRect& rect,
                 const DashboardData& data, double scale) {
    const auto px = [scale](int value) { return static_cast<int>(value * scale + 0.5); };
    const RECT box = ToRect(rect);
    FillRounded(dc, box, px(12), Blend(theme.text, theme.background, 0.035),
                Blend(theme.text, theme.background, 0.09));

    const RECT titleRect{rect.x + px(12), rect.y + px(8), rect.right() - px(12), rect.y + px(28)};
    DrawTextBlock(dc, L"应用占用", titleRect, fonts.title(), theme.text,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);
    DrawTextBlock(dc, data.sort == SortMode::Cpu ? L"按 CPU" : L"按内存", titleRect, fonts.caption(),
                  theme.muted, DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

    const int rowHeight = px(30);
    int y = rect.y + px(32);
    const int limit = rect.h / rowHeight;
    const size_t rows = std::min<size_t>(data.topProcesses.size(), static_cast<size_t>(std::max(0, limit)));

    for (size_t index = 0; index < rows; ++index) {
        const ProcessEntry& entry = data.topProcesses[index];
        const RECT row{rect.x + px(10), y, rect.right() - px(10), y + rowHeight};

        const RECT tile{row.left + px(2), y + px(5), row.left + px(2) + px(20), y + px(5) + px(20)};
        HICON icon = Icons().Get(entry.path);
        if (icon) {
            DrawIconEx(dc, tile.left, tile.top, icon, tile.right - tile.left, tile.bottom - tile.top,
                       0, nullptr, DI_NORMAL);
        } else {
            FillRounded(dc, tile, px(6), Blend(theme.text, theme.background, 0.08),
                        Blend(theme.text, theme.background, 0.08));
            std::wstring initial = entry.name.empty() ? L"?" : entry.name.substr(0, 1);
            DrawTextBlock(dc, initial, tile, fonts.caption(), theme.muted,
                          DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        }

        const RECT nameRect{row.left + px(30), row.top, row.right - px(96), row.bottom};
        DrawTextBlock(dc, entry.name, nameRect, fonts.body(), theme.text,
                      DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER | DT_END_ELLIPSIS);

        const RECT valueRect{row.right - px(96), row.top, row.right, row.bottom};
        std::wstring primary = data.sort == SortMode::Cpu
                                   ? CpuPercent(entry.cpuPercent)
                                   : WidenAscii(bytes(entry.memoryBytes));
        DrawTextBlock(dc, primary, valueRect, fonts.body(), theme.text,
                      DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);

        y += rowHeight;
    }

    if (rows == 0) {
        const RECT empty{rect.x + px(12), rect.y + px(40), rect.right() - px(12), rect.bottom()};
        DrawTextBlock(dc, L"正在读取进程数据…", empty, fonts.caption(), theme.muted,
                      DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_TOP);
    }
}

void DrawFooter(HDC dc, const Fonts& fonts, const Theme& theme, const LayoutRect& rect,
                const DashboardData& data, double scale) {
    const auto px = [scale](int value) { return static_cast<int>(value * scale + 0.5); };
    std::wstring left = L"最近两分钟趋势";
    if (data.processGroupCount > 0) {
        left += L"  \u00b7  已读取 " + std::to_wstring(data.readableProcesses) + L" 个进程";
    }
    const RECT box{rect.x + px(4), rect.y, rect.right() - px(4), rect.bottom()};
    DrawTextBlock(dc, left, box, fonts.caption(), theme.muted,
                  DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);
    DrawTextBlock(dc, L"右键托盘图标打开菜单", box, fonts.caption(), theme.muted,
                  DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER);
}

}  // namespace

void PaintDashboard(HDC dc, int width, int height, bool wide, const DashboardData& data) {
    static Fonts fonts;
    const Theme theme = CurrentTheme();
    const int dpi = GetDeviceCaps(dc, LOGPIXELSY);
    fonts.SetDpi(dpi);
    const double scale = static_cast<double>(dpi > 0 ? dpi : 96) / 96.0;

    HBRUSH background = CreateSolidBrush(theme.background);
    RECT client{0, 0, width, height};
    FillRect(dc, &client, background);
    DeleteObject(background);

    const DashboardLayout layout =
        wide ? ComputeWindowLayout(width, height, scale) : ComputePanelLayout(width, height, scale);

    std::vector<double> cpuSeries;
    std::vector<double> memorySeries;
    std::vector<double> diskSeries;
    std::vector<double> downSeries;
    std::vector<double> upSeries;
    cpuSeries.reserve(data.history.size());
    memorySeries.reserve(data.history.size());
    diskSeries.reserve(data.history.size());
    downSeries.reserve(data.history.size());
    upSeries.reserve(data.history.size());
    double peakNetwork = 1024.0;
    for (const HistoryPoint& point : data.history) {
        cpuSeries.push_back(point.cpu);
        memorySeries.push_back(point.memory);
        diskSeries.push_back(point.disk);
        downSeries.push_back(point.down);
        upSeries.push_back(point.up);
        peakNetwork = std::max({peakNetwork, point.down, point.up});
    }

    DrawHeader(dc, fonts, theme, layout.header, data, scale);

    const int count = static_cast<int>(data.history.size());
    const double* cpuData = cpuSeries.empty() ? nullptr : cpuSeries.data();
    const double* memoryData = memorySeries.empty() ? nullptr : memorySeries.data();
    const double* diskData = diskSeries.empty() ? nullptr : diskSeries.data();

    DrawCard(dc, fonts, theme, layout.cards[0], scale, L"CPU", PercentText(data.cpu, data.cpuValid),
             std::to_wstring(data.cores) + L" 个逻辑核心", Blend(RGB(0x1F, 0x82, 0xE8), theme.background, 1.0),
             cpuData, count, 1.0);

    std::wstring memoryDetail = L"正在读取内存…";
    if (data.memoryTotal > 0) {
        memoryDetail = WidenAscii(bytes(data.memoryUsed)) + L" / " +
                       WidenAscii(bytes(data.memoryTotal));
    }
    DrawCard(dc, fonts, theme, layout.cards[1], scale, L"内存", PercentText(data.memory, data.memoryValid),
             memoryDetail, Blend(RGB(0x94, 0x5C, 0xDB), theme.background, 1.0), memoryData, count, 1.0);

    DrawCard(dc, fonts, theme, layout.cards[2], scale, L"GPU", PercentText(data.gpu, data.gpuValid),
             data.gpuName.empty() ? L"驱动未提供占用数据" : data.gpuName,
             Blend(RGB(0x1F, 0xA8, 0x7A), theme.background, 1.0), nullptr, 0, 1.0);

    std::wstring diskDetail = L"正在读取磁盘…";
    if (data.diskFree > 0) diskDetail = L"可用 " + WidenAscii(bytes(data.diskFree));
    DrawCard(dc, fonts, theme, layout.cards[3], scale, L"磁盘", PercentText(data.disk, data.diskValid),
             diskDetail, Blend(RGB(0xE8, 0x8C, 0x2E), theme.background, 1.0), diskData, count, 1.0);

    DrawNetwork(dc, fonts, theme, layout.network, data, scale,
                downSeries.empty() ? nullptr : downSeries.data(),
                upSeries.empty() ? nullptr : upSeries.data(), count);

    DrawMachine(dc, fonts, theme, layout.machine, data, scale);
    DrawRanking(dc, fonts, theme, layout.ranking, data, scale);
    DrawFooter(dc, fonts, theme, layout.footer, data, scale);
}

}  // namespace pulsebar
