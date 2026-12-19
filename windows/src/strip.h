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

#include <functional>
#include <string>
#include <vector>

#include "sampler.h"

namespace pulsebar {

constexpr wchar_t kStripWindowClass[] = L"PulseBar.Strip";

// Displays live system metrics either as a draggable rounded floating card
// (v1.6.1 default) or docked next to the taskbar notification area.
class Strip {
public:
    struct Config {
        bool floatingMode = true;
        bool locked = false;
        bool topmost = true;
        bool showGpu = true;
        int opacity = 95;  // 50..100
        bool hasPos = false;
        int x = 0;
        int y = 0;
    };

    Strip() = default;
    ~Strip();

    bool Create(HINSTANCE instance, const Config& config);
    void Destroy();

    HWND hwnd() const { return hwnd_; }
    bool visible() const { return visible_; }
    bool floatingMode() const { return config_.floatingMode; }

    void SetVisible(bool visible);
    void ApplyConfig(const Config& config);
    void SetPausedState(bool userPaused, bool fullscreenPaused);
    void ResetFloatingPosition();
    void Relayout();
    void RefreshTheme();

    // Thread safe: stores the reading and wakes the UI thread.
    void Publish(const Sample& sample);

    std::function<void(const Sample&)> onSample;
    std::function<void(POINT)> onContextMenu;
    std::function<void()> onOpenPanel;
    std::function<void(int, int)> onPositionChanged;

private:
    struct Column {
        std::wstring top;
        std::wstring bottom;
        RECT rect{};
        COLORREF accent = RGB(0x2F, 0x80, 0xED);
        bool bigTop = false;
    };

    static LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wParam, lParam lParam);
    LRESULT HandleMessage(UINT message, WPARAM wParam, lParam lParam);

    void Apply(const Sample& sample);
    void HideNow();
    void LayoutColumns();
    void RebuildFonts();
    void ApplyTheme();
    void ApplyWindowStyle();
    void UpdateRegion();
    void EnsureBuffer(HDC reference, int width, int height);
    void ReleaseBuffer();
    void Paint(HDC target, const RECT& invalid);
    void PlaceFloating(bool reset);
    void PlaceDocked();
    RECT MonitorWorkAreaForPoint(POINT pt) const;

    int Scale(int value) const;
    int StripWidth() const;
    int StripHeight() const;

    HWND hwnd_ = nullptr;
    UINT dpi_ = 96;
    Config config_{};
    bool visible_ = false;
    bool wantVisible_ = true;
    bool columnsLaidOut_ = false;
    bool userPaused_ = false;
    bool fullscreenPaused_ = false;

    bool dragging_ = false;
    POINT dragStartCursor_{};
    POINT dragStartWindow_{};
    int lastRegionW_ = 0;
    int lastRegionH_ = 0;
    bool lastRegionRounded_ = false;

    HFONT labelFont_ = nullptr;
    HFONT valueFont_ = nullptr;
    HFONT netFont_ = nullptr;
    HBRUSH background_ = nullptr;
    COLORREF bgColour_ = RGB(245, 245, 247);
    COLORREF borderColour_ = RGB(210, 214, 220);
    COLORREF textColour_ = RGB(34, 34, 34);
    COLORREF mutedColour_ = RGB(110, 114, 122);
    bool lightTheme_ = true;

    HDC bufferDc_ = nullptr;
    HBITMAP bufferBitmap_ = nullptr;
    HGDIOBJ bufferOldBitmap_ = nullptr;
    int bufferWidth_ = 0;
    int bufferHeight_ = 0;

    std::vector<Column> columns_;
    SRWLOCK lock_ = SRWLOCK_INIT;
    Sample latest_{};
};

}  // namespace pulsebar
