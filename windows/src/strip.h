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

// A borderless, non-activating window parked in the taskbar next to the
// notification area. It owns no timer of its own beyond a slow re-layout poll,
// and repaints only the columns whose text actually changed.
class Strip {
public:
    Strip() = default;
    ~Strip();

    bool Create(HINSTANCE instance);
    void Destroy();

    HWND hwnd() const { return hwnd_; }
    bool visible() const { return visible_; }

    void SetVisible(bool visible);
    void Relayout();
    void RefreshTheme();

    // Thread safe: stores the reading and wakes the UI thread.
    void Publish(const Sample& sample);

    std::function<void(const Sample&)> onSample;
    std::function<void(POINT)> onContextMenu;

private:
    struct Column {
        std::wstring top;
        std::wstring bottom;
        RECT rect{};
        bool bigTop = false;
    };

    static LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam);
    LRESULT HandleMessage(UINT message, WPARAM wParam, LPARAM lParam);

    void Apply(const Sample& sample);
    void HideNow();
    void LayoutColumns();
    void RebuildFonts();
    void ApplyTheme();
    void EnsureBuffer(HDC reference, int width, int height);
    void ReleaseBuffer();
    void Paint(HDC target, const RECT& invalid);

    int Scale(int value) const;
    int StripWidth() const;
    int StripHeight() const;

    HWND hwnd_ = nullptr;
    UINT dpi_ = 96;
    bool visible_ = false;
    bool wantVisible_ = true;
    bool columnsLaidOut_ = false;

    HFONT labelFont_ = nullptr;
    HFONT valueFont_ = nullptr;
    HBRUSH background_ = nullptr;
    COLORREF textColour_ = RGB(0, 0, 0);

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
