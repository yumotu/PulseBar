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

namespace pulsebar {

// Hosts the shared dashboard renderer in two shapes:
//   panel  - borderless tool window parked above the taskbar, hides on focus loss
//   window - normal resizable window, stays until closed
class DashboardWindow {
public:
    ~DashboardWindow();

    bool Create(HINSTANCE instance, bool wide, const std::wstring& title);
    void Destroy();

    void ShowPanelAboveTaskbar();
    void ShowCentered();
    void Hide();

    bool visible() const { return hwnd_ != nullptr && IsWindowVisible(hwnd_); }
    HWND hwnd() const { return hwnd_; }
    void Invalidate();

    std::function<void(HDC, int, int)> paint;
    std::function<void(int, int)> onClick;
    std::function<void()> onClose;

private:
    static LRESULT CALLBACK Proc(HWND window, UINT message, WPARAM wParam, LPARAM lParam);
    LRESULT Handle(UINT message, WPARAM wParam, LPARAM lParam);
    void SavePlacement();
    bool RestorePlacement(RECT* rect) const;
    void PaintTo(HDC dc);
    void ReleaseBuffer();

    HWND hwnd_ = nullptr;
    bool wide_ = false;
    HDC bufferDc_ = nullptr;
    HBITMAP bufferBitmap_ = nullptr;
    HGDIOBJ bufferOld_ = nullptr;
    int bufferWidth_ = 0;
    int bufferHeight_ = 0;
};

}  // namespace pulsebar
