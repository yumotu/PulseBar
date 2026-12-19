#include "strip.h"

#include <cwchar>

#include "format.h"
#include "geometry.h"
#include "messages.h"
#include "paint.h"
#include "text.h"

namespace pulsebar {
namespace {

constexpr UINT_PTR kRelayoutTimer = 1;
constexpr int kGripWidthDip = 12;
constexpr int kMetricWidthDip = 46;
constexpr int kNetWidthDip = 92;
constexpr int kPaddingDip = 8;
constexpr int kFloatHeightDip = 46;
constexpr int kDockHeightDip = 36;
constexpr int kFloatCornerDip = 12;
constexpr int kLabelRowDip = 15;
constexpr int kSnapThresholdDip = 12;
constexpr int kDefaultMarginDip = 18;

constexpr COLORREF kCpuTint = RGB(0x2F, 0x80, 0xED);
constexpr COLORREF kMemTint = RGB(0x8E, 0x44, 0xAD);
constexpr COLORREF kGpuTint = RGB(0x00, 0xA8, 0x96);
constexpr COLORREF kDiskTint = RGB(0xE6, 0x7E, 0x22);
constexpr COLORREF kNetUpTint = RGB(0x2E, 0xCC, 0x71);
constexpr COLORREF kNetDownTint = RGB(0x34, 0x98, 0xDB);
constexpr COLORREF kPausedTint = RGB(0xF3, 0x9C, 0x12);

}  // namespace

Strip::~Strip() { Destroy(); }

int Strip::Scale(int value) const { return MulDiv(value, static_cast<int>(dpi_), 96); }

int Strip::StripWidth() const {
    const int metrics = (config_.floatingMode && config_.showGpu) ? 4 : 3;
    const int grip = config_.floatingMode ? Scale(kGripWidthDip) : 0;
    return Scale(kPaddingDip) * 2 + grip + Scale(kMetricWidthDip) * metrics + Scale(kNetWidthDip);
}

int Strip::StripHeight() const {
    return Scale(config_.floatingMode ? kFloatHeightDip : kDockHeightDip);
}

bool Strip::Create(HINSTANCE instance, const Config& config) {
    config_ = config;

    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.style = CS_DBLCLKS;
    windowClass.lpfnWndProc = &Strip::WindowProc;
    windowClass.hInstance = instance;
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.lpszClassName = kStripWindowClass;
    if (!RegisterClassExW(&windowClass) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return false;
    }

    const DWORD exStyle = WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED |
                          (config_.topmost || !config_.floatingMode ? WS_EX_TOPMOST : 0);
    hwnd_ = CreateWindowExW(exStyle, kStripWindowClass, L"PulseBar", WS_POPUP, 0, 0, 10, 10,
                            nullptr, nullptr, instance, this);
    if (!hwnd_) return false;

    ApplyTheme();
    RebuildFonts();
    ApplyWindowStyle();
    LayoutColumns();
    Relayout();
    SetTimer(hwnd_, kRelayoutTimer, 2000, nullptr);
    return true;
}

void Strip::Destroy() {
    if (hwnd_) {
        KillTimer(hwnd_, kRelayoutTimer);
        if (dragging_) {
            ReleaseCapture();
            dragging_ = false;
        }
        DestroyWindow(hwnd_);
        hwnd_ = nullptr;
    }
    ReleaseBuffer();
    if (labelFont_) {
        DeleteObject(labelFont_);
        labelFont_ = nullptr;
    }
    if (valueFont_) {
        DeleteObject(valueFont_);
        valueFont_ = nullptr;
    }
    if (netFont_) {
        DeleteObject(netFont_);
        netFont_ = nullptr;
    }
    if (background_) {
        DeleteObject(background_);
        background_ = nullptr;
    }
    visible_ = false;
}

void Strip::Publish(const Sample& sample) {
    AcquireSRWLockExclusive(&lock_);
    latest_ = sample;
    ReleaseSRWLockExclusive(&lock_);
    if (hwnd_) PostMessageW(hwnd_, kSampleMessage, 0, 0);
}

void Strip::HideNow() {
    if (!hwnd_) return;
    ShowWindow(hwnd_, SW_HIDE);
    visible_ = false;
}

void Strip::SetVisible(bool visible) {
    wantVisible_ = visible;
    if (!hwnd_) return;
    if (visible) {
        Relayout();
    } else {
        HideNow();
    }
}

void Strip::SetPausedState(bool userPaused, bool fullscreenPaused) {
    if (userPaused_ == userPaused && fullscreenPaused_ == fullscreenPaused) return;
    userPaused_ = userPaused;
    fullscreenPaused_ = fullscreenPaused;
    if (hwnd_) InvalidateRect(hwnd_, nullptr, FALSE);
}

void Strip::ApplyConfig(const Config& config) {
    const bool modeChanged = config_.floatingMode != config.floatingMode;
    const bool sizeChanged = modeChanged || config_.showGpu != config.showGpu;
    const bool posChanged = config_.hasPos != config.hasPos || config_.x != config.x ||
                            config_.y != config.y;
    config_ = config;
    if (!hwnd_) return;

    ApplyWindowStyle();
    if (sizeChanged) {
        columnsLaidOut_ = false;
        LayoutColumns();
        Sample sample;
        AcquireSRWLockShared(&lock_);
        sample = latest_;
        ReleaseSRWLockShared(&lock_);
        Apply(sample);
    }
    if (modeChanged || sizeChanged || posChanged) {
        Relayout();
    } else {
        UpdateRegion();
        InvalidateRect(hwnd_, nullptr, FALSE);
    }
}

void Strip::ResetFloatingPosition() {
    config_.hasPos = false;
    config_.x = 0;
    config_.y = 0;
    if (!hwnd_ || !config_.floatingMode) return;
    PlaceFloating(true);
    RECT rect{};
    if (GetWindowRect(hwnd_, &rect) && onPositionChanged) {
        config_.hasPos = true;
        config_.x = rect.left;
        config_.y = rect.top;
        onPositionChanged(rect.left, rect.top);
    }
}

void Strip::RefreshTheme() {
    ApplyTheme();
    Relayout();
}

void Strip::ApplyTheme() {
    DWORD lightTheme = 1;
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER,
                      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", 0,
                      KEY_QUERY_VALUE, &key) == ERROR_SUCCESS) {
        DWORD size = sizeof(lightTheme);
        DWORD type = 0;
        RegQueryValueExW(key, L"AppsUseLightTheme", nullptr, &type,
                         reinterpret_cast<LPBYTE>(&lightTheme), &size);
        RegCloseKey(key);
    }

    lightTheme_ = lightTheme != 0;
    bgColour_ = lightTheme_ ? RGB(248, 249, 251) : RGB(28, 30, 36);
    borderColour_ = lightTheme_ ? RGB(212, 218, 226) : RGB(62, 68, 80);
    textColour_ = lightTheme_ ? RGB(28, 32, 38) : RGB(238, 241, 246);
    mutedColour_ = lightTheme_ ? RGB(106, 114, 128) : RGB(148, 156, 170);
    if (background_) DeleteObject(background_);
    background_ = CreateSolidBrush(bgColour_);
    if (hwnd_) InvalidateRect(hwnd_, nullptr, TRUE);
}

void Strip::ApplyWindowStyle() {
    if (!hwnd_) return;
    const int opacity = config_.floatingMode
                            ? (config_.opacity < 50 ? 50 : (config_.opacity > 100 ? 100 : config_.opacity))
                            : 100;
    const BYTE alpha = static_cast<BYTE>((opacity * 255 + 50) / 100);
    SetLayeredWindowAttributes(hwnd_, 0, alpha, LWA_ALPHA);

    const bool topmost = config_.floatingMode ? config_.topmost : true;
    SetWindowPos(hwnd_, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void Strip::UpdateRegion() {
    if (!hwnd_) return;
    RECT client{};
    GetClientRect(hwnd_, &client);
    const int w = client.right - client.left;
    const int h = client.bottom - client.top;
    if (w <= 0 || h <= 0) return;

    const bool rounded = config_.floatingMode;
    if (w == lastRegionW_ && h == lastRegionH_ && rounded == lastRegionRounded_) return;

    lastRegionW_ = w;
    lastRegionH_ = h;
    lastRegionRounded_ = rounded;
    if (rounded) {
        const int r = Scale(kFloatCornerDip) * 2;
        HRGN region = CreateRoundRectRgn(0, 0, w + 1, h + 1, r, r);
        SetWindowRgn(hwnd_, region, TRUE);
    } else {
        SetWindowRgn(hwnd_, nullptr, TRUE);
    }
}

void Strip::RebuildFonts() {
    if (labelFont_) DeleteObject(labelFont_);
    if (valueFont_) DeleteObject(valueFont_);
    if (netFont_) DeleteObject(netFont_);
    labelFont_ = CreateFontW(-Scale(10), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    valueFont_ = CreateFontW(-Scale(15), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    netFont_ = CreateFontW(-Scale(12), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                           OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                           DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
}

void Strip::LayoutColumns() {
    const bool showGpu = config_.floatingMode && config_.showGpu;
    const std::size_t metricCount = showGpu ? 4 : 3;
    const std::size_t total = metricCount + 1;

    const int metric = Scale(kMetricWidthDip);
    const int net = Scale(kNetWidthDip);
    const int height = StripHeight();
    int x = Scale(kPaddingDip) + (config_.floatingMode ? Scale(kGripWidthDip) : 0);

    columns_.resize(total);
    const COLORREF accents[4] = {kCpuTint, kMemTint, kGpuTint, kDiskTint};
    for (std::size_t i = 0; i < metricCount; ++i) {
        columns_[i].rect = RECT{x, 0, x + metric, height};
        columns_[i].bigTop = false;
        if (!showGpu && i == 2) {
            columns_[i].accent = kDiskTint;
        } else {
            columns_[i].accent = accents[i];
        }
        x += metric;
    }
    columns_[metricCount].rect = RECT{x, 0, x + net, height};
    columns_[metricCount].bigTop = true;
    columns_[metricCount].accent = kNetUpTint;
    columnsLaidOut_ = true;
}

void Strip::Apply(const Sample& sample) {
    if (!columnsLaidOut_) LayoutColumns();

    const bool showGpu = config_.floatingMode && config_.showGpu;
    const std::size_t total = showGpu ? 5 : 4;
    if (columns_.size() != total) LayoutColumns();

    std::wstring topText[5];
    std::wstring bottomText[5];
    int idx = 0;

    topText[idx] = L"CPU";
    bottomText[idx] = PercentText(sample.cpu, sample.cpuValid);
    ++idx;

    topText[idx] = L"MEM";
    bottomText[idx] = PercentText(sample.mem, sample.memValid);
    ++idx;

    if (showGpu) {
        topText[idx] = L"GPU";
        bottomText[idx] = PercentText(sample.gpu, sample.gpuValid);
        ++idx;
    }

    topText[idx] = L"SSD";
    bottomText[idx] = PercentText(sample.disk, sample.diskValid);
    ++idx;

    // Upload (↑) uses sample.up, download (↓) uses sample.down.
    topText[idx] = std::wstring(L"\u2191 ") + RateText(sample.up, sample.netValid);
    bottomText[idx] = std::wstring(L"\u2193 ") + RateText(sample.down, sample.netValid);

    for (std::size_t i = 0; i < columns_.size(); ++i) {
        Column& column = columns_[i];
        if (column.top == topText[i] && column.bottom == bottomText[i]) continue;
        column.top = topText[i];
        column.bottom = bottomText[i];
        if (hwnd_ && column.rect.right > column.rect.left) {
            InvalidateRect(hwnd_, &column.rect, FALSE);
        }
    }
}

void Strip::EnsureBuffer(HDC reference, int width, int height) {
    if (bufferDc_ && bufferWidth_ == width && bufferHeight_ == height) return;
    ReleaseBuffer();
    if (width <= 0 || height <= 0) return;

    bufferDc_ = CreateCompatibleDC(reference);
    if (!bufferDc_) return;
    bufferBitmap_ = CreateCompatibleBitmap(reference, width, height);
    if (!bufferBitmap_) {
        DeleteDC(bufferDc_);
        bufferDc_ = nullptr;
        return;
    }
    bufferOldBitmap_ = SelectObject(bufferDc_, bufferBitmap_);
    bufferWidth_ = width;
    bufferHeight_ = height;
}

void Strip::ReleaseBuffer() {
    if (bufferDc_) {
        if (bufferOldBitmap_) SelectObject(bufferDc_, bufferOldBitmap_);
        DeleteDC(bufferDc_);
        bufferDc_ = nullptr;
    }
    if (bufferBitmap_) {
        DeleteObject(bufferBitmap_);
        bufferBitmap_ = nullptr;
    }
    bufferOldBitmap_ = nullptr;
    bufferWidth_ = 0;
    bufferHeight_ = 0;
}

void Strip::Paint(HDC target, const RECT& invalid) {
    RECT client{};
    GetClientRect(hwnd_, &client);
    const int cw = client.right - client.left;
    const int ch = client.bottom - client.top;
    EnsureBuffer(target, cw, ch);
    if (!bufferDc_) return;

    if (config_.floatingMode) {
        FillRect(bufferDc_, &client, background_);
        FillRounded(bufferDc_, RECT{0, 0, cw, ch}, Scale(kFloatCornerDip), bgColour_, borderColour_);

        // Subtle drag handle dots on the left (amber dot when paused).
        const int gripX = Scale(kPaddingDip) + Scale(2);
        const int dotSize = Scale(3) < 2 ? 2 : Scale(3);
        const bool paused = userPaused_ || fullscreenPaused_;
        const COLORREF dotColour =
            paused ? kPausedTint : (config_.locked ? Blend(mutedColour_, bgColour_, 0.35) : mutedColour_);
        HBRUSH dotBrush = CreateSolidBrush(dotColour);
        HGDIOBJ oldBrush = SelectObject(bufferDc_, dotBrush);
        HPEN nullPen = static_cast<HPEN>(GetStockObject(NULL_PEN));
        HGDIOBJ oldPen = SelectObject(bufferDc_, nullPen);
        const int midY = ch / 2;
        const int offsets[3] = {-Scale(6), 0, Scale(6)};
        for (int dy : offsets) {
            Ellipse(bufferDc_, gripX, midY + dy - dotSize / 2, gripX + dotSize,
                    midY + dy + (dotSize + 1) / 2);
        }
        SelectObject(bufferDc_, oldPen);
        SelectObject(bufferDc_, oldBrush);
        DeleteObject(dotBrush);
    } else {
        FillRect(bufferDc_, &client, background_);
    }

    SetBkMode(bufferDc_, TRANSPARENT);
    const UINT format = DT_SINGLELINE | DT_LEFT | DT_NOPREFIX | DT_VCENTER;
    const int topPad = config_.floatingMode ? Scale(5) : 0;
    const int bottomPad = config_.floatingMode ? Scale(4) : 0;

    for (std::size_t i = 0; i < columns_.size(); ++i) {
        const Column& column = columns_[i];
        RECT top = column.rect;
        RECT bottom = column.rect;
        top.top += topPad;
        bottom.bottom -= bottomPad;

        if (column.bigTop) {
            const int middle = top.top + (bottom.bottom - top.top) / 2;
            top.bottom = middle;
            bottom.top = middle;
            SelectObject(bufferDc_, config_.floatingMode ? netFont_ : valueFont_);
            SetTextColor(bufferDc_, config_.floatingMode ? Blend(kNetUpTint, textColour_, 0.7) : textColour_);
            DrawTextW(bufferDc_, column.top.c_str(), -1, &top, format);
            SetTextColor(bufferDc_, config_.floatingMode ? Blend(kNetDownTint, textColour_, 0.7) : textColour_);
            DrawTextW(bufferDc_, column.bottom.c_str(), -1, &bottom, format);
        } else {
            const int labelBottom = top.top + Scale(kLabelRowDip);
            top.bottom = labelBottom;
            bottom.top = labelBottom;

            if (config_.floatingMode) {
                const int badgeSize = Scale(5) < 4 ? 4 : Scale(5);
                const int by = top.top + ((top.bottom - top.top) - badgeSize) / 2;
                HBRUSH badge = CreateSolidBrush(column.accent);
                HGDIOBJ oldBrush = SelectObject(bufferDc_, badge);
                HPEN nullPen = static_cast<HPEN>(GetStockObject(NULL_PEN));
                HGDIOBJ oldPen = SelectObject(bufferDc_, nullPen);
                Ellipse(bufferDc_, top.left, by, top.left + badgeSize, by + badgeSize);
                SelectObject(bufferDc_, oldPen);
                SelectObject(bufferDc_, oldBrush);
                DeleteObject(badge);
                top.left += badgeSize + Scale(4);
            }

            SelectObject(bufferDc_, labelFont_);
            SetTextColor(bufferDc_, config_.floatingMode ? mutedColour_ : textColour_);
            DrawTextW(bufferDc_, column.top.c_str(), -1, &top, format);
            SelectObject(bufferDc_, valueFont_);
            SetTextColor(bufferDc_, textColour_);
            DrawTextW(bufferDc_, column.bottom.c_str(), -1, &bottom, format);
        }
    }

    const int width = invalid.right - invalid.left;
    const int height = invalid.bottom - invalid.top;
    if (width > 0 && height > 0) {
        BitBlt(target, invalid.left, invalid.top, width, height, bufferDc_, invalid.left,
               invalid.top, SRCCOPY);
    }
}

RECT Strip::MonitorWorkAreaForPoint(POINT pt) const {
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    HMONITOR monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    if (monitor && GetMonitorInfoW(monitor, &info)) return info.rcWork;
    RECT fallback{0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
    return fallback;
}

void Strip::PlaceFloating(bool reset) {
    const POINT anchorPoint =
        (!reset && config_.hasPos) ? POINT{config_.x, config_.y} : POINT{0, 0};
    const RECT work = MonitorWorkAreaForPoint(anchorPoint);
    const Rect workRect{work.left, work.top, work.right, work.bottom};

    const UINT monitorDpi = GetDpiForWindow(hwnd_);
    if (monitorDpi != 0 && monitorDpi != dpi_) {
        dpi_ = monitorDpi;
        RebuildFonts();
        columnsLaidOut_ = false;
    }

    LayoutColumns();
    const int w = StripWidth();
    const int h = StripHeight();

    Rect target{};
    if (!reset && config_.hasPos) {
        target = clampFloatingRect(Rect{config_.x, config_.y, config_.x + w, config_.y + h},
                                   workRect, 0);
    } else {
        target = defaultFloatingRect(workRect, w, h, Scale(kDefaultMarginDip));
    }

    if (!wantVisible_) {
        HideNow();
        return;
    }

    HWND insertAfter = config_.topmost ? HWND_TOPMOST : HWND_NOTOPMOST;
    SetWindowPos(hwnd_, insertAfter, target.left, target.top, target.width(), target.height(),
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
    UpdateRegion();
    InvalidateRect(hwnd_, nullptr, FALSE);
    visible_ = true;
}

void Strip::PlaceDocked() {
    HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
    if (!taskbar || !IsWindowVisible(taskbar)) {
        HideNow();
        return;
    }

    RECT taskbarRect{};
    if (!GetWindowRect(taskbar, &taskbarRect)) {
        HideNow();
        return;
    }

    MONITORINFO monitorInfo{};
    monitorInfo.cbSize = sizeof(monitorInfo);
    if (GetMonitorInfoW(MonitorFromWindow(taskbar, MONITOR_DEFAULTTONEAREST), &monitorInfo)) {
        if (taskbarRect.top >= monitorInfo.rcMonitor.bottom ||
            taskbarRect.bottom <= monitorInfo.rcMonitor.top) {
            HideNow();
            return;
        }
    }

    const UINT dpi = GetDpiForWindow(taskbar);
    if (dpi != 0 && dpi != dpi_) {
        dpi_ = dpi;
        RebuildFonts();
        columnsLaidOut_ = false;
    }

    RECT trayRect{};
    if (HWND tray = FindWindowExW(taskbar, nullptr, L"TrayNotifyWnd", nullptr)) {
        GetWindowRect(tray, &trayRect);
    }

    LayoutColumns();

    const Rect taskbarBounds{taskbarRect.left, taskbarRect.top, taskbarRect.right, taskbarRect.bottom};
    const Rect trayBounds{trayRect.left, trayRect.top, trayRect.right, trayRect.bottom};
    Rect target{};
    if (!computeStripRect(taskbarBounds, trayBounds, StripWidth(), StripHeight(), &target)) {
        HideNow();
        return;
    }
    if (!wantVisible_) {
        HideNow();
        return;
    }

    SetWindowPos(hwnd_, HWND_TOPMOST, target.left, target.top, target.width(), target.height(),
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
    UpdateRegion();
    visible_ = true;
}

void Strip::Relayout() {
    if (!hwnd_) return;
    if (config_.floatingMode) {
        if (!dragging_) PlaceFloating(false);
    } else {
        PlaceDocked();
    }
}

LRESULT CALLBACK Strip::WindowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    Strip* self = reinterpret_cast<Strip*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
        auto* create = reinterpret_cast<CREATESTRUCTW*>(lParam);
        self = static_cast<Strip*>(create->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self) self->hwnd_ = hwnd;
    }
    if (self) return self->HandleMessage(message, wParam, lParam);
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

LRESULT Strip::HandleMessage(UINT message, WPARAM wParam, LPARAM lParam) {
    switch (message) {
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT: {
            PAINTSTRUCT paint{};
            HDC dc = BeginPaint(hwnd_, &paint);
            Paint(dc, paint.rcPaint);
            EndPaint(hwnd_, &paint);
            return 0;
        }
        case WM_SIZE:
            columnsLaidOut_ = false;
            LayoutColumns();
            UpdateRegion();
            InvalidateRect(hwnd_, nullptr, TRUE);
            return 0;
        case WM_TIMER:
            if (wParam == kRelayoutTimer) Relayout();
            return 0;
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        case WM_SETCURSOR:
            if (LOWORD(lParam) == HTCLIENT && config_.floatingMode && !config_.locked) {
                SetCursor(LoadCursorW(nullptr, IDC_SIZEALL));
                return TRUE;
            }
            break;
        case WM_LBUTTONDOWN:
            if (config_.floatingMode && !config_.locked) {
                GetCursorPos(&dragStartCursor_);
                RECT rect{};
                GetWindowRect(hwnd_, &rect);
                dragStartWindow_.x = rect.left;
                dragStartWindow_.y = rect.top;
                dragging_ = true;
                SetCapture(hwnd_);
            }
            return 0;
        case WM_MOUSEMOVE:
            if (dragging_) {
                POINT cursor{};
                GetCursorPos(&cursor);
                const int nextX = dragStartWindow_.x + (cursor.x - dragStartCursor_.x);
                const int nextY = dragStartWindow_.y + (cursor.y - dragStartCursor_.y);
                SetWindowPos(hwnd_, nullptr, nextX, nextY, 0, 0,
                             SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            }
            return 0;
        case WM_LBUTTONUP:
            if (dragging_) {
                ReleaseCapture();
                dragging_ = false;
                RECT rect{};
                GetWindowRect(hwnd_, &rect);
                POINT cursor{};
                GetCursorPos(&cursor);
                const RECT work = MonitorWorkAreaForPoint(cursor);
                const Rect snapped = clampFloatingRect(
                    Rect{rect.left, rect.top, rect.right, rect.bottom},
                    Rect{work.left, work.top, work.right, work.bottom},
                    Scale(kSnapThresholdDip));
                SetWindowPos(hwnd_, nullptr, snapped.left, snapped.top, 0, 0,
                             SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
                config_.hasPos = true;
                config_.x = snapped.left;
                config_.y = snapped.top;
                if (onPositionChanged) onPositionChanged(snapped.left, snapped.top);
            }
            return 0;
        case WM_CAPTURECHANGED:
            dragging_ = false;
            return 0;
        case WM_LBUTTONDBLCLK:
            if (onOpenPanel) onOpenPanel();
            return 0;
        case WM_DPICHANGED: {
            const UINT dpi = HIWORD(wParam);
            if (dpi != 0 && dpi != dpi_) {
                dpi_ = dpi;
                RebuildFonts();
                columnsLaidOut_ = false;
                Relayout();
            }
            return 0;
        }
        case WM_SETTINGCHANGE:
            if (lParam && wcscmp(reinterpret_cast<LPCWSTR>(lParam), L"ImmersiveColorSet") == 0) {
                RefreshTheme();
            }
            return 0;
        case kSampleMessage: {
            Sample sample;
            AcquireSRWLockShared(&lock_);
            sample = latest_;
            ReleaseSRWLockShared(&lock_);
            Apply(sample);
            if (onSample) onSample(sample);
            return 0;
        }
        case kShowMessage:
            wantVisible_ = true;
            Relayout();
            return 0;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
            if (onContextMenu) {
                POINT point{};
                GetCursorPos(&point);
                onContextMenu(point);
            }
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd_, message, wParam, lParam);
}

}  // namespace pulsebar
