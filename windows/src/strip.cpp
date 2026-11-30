#include "strip.h"

#include <cwchar>

#include "format.h"
#include "geometry.h"
#include "messages.h"
#include "text.h"

namespace pulsebar {
namespace {

constexpr UINT_PTR kRelayoutTimer = 1;
constexpr int kMetricWidthDip = 44;
constexpr int kNetWidthDip = 88;
constexpr int kPaddingDip = 6;
constexpr int kHeightDip = 36;
constexpr int kLabelRowDip = 12;

}  // namespace

Strip::~Strip() { Destroy(); }

int Strip::Scale(int value) const { return MulDiv(value, static_cast<int>(dpi_), 96); }

int Strip::StripWidth() const {
    return Scale(kPaddingDip) * 2 + Scale(kMetricWidthDip) * 3 + Scale(kNetWidthDip);
}

int Strip::StripHeight() const { return Scale(kHeightDip); }

bool Strip::Create(HINSTANCE instance) {
    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.lpfnWndProc = &Strip::WindowProc;
    windowClass.hInstance = instance;
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.lpszClassName = kStripWindowClass;
    if (!RegisterClassExW(&windowClass) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return false;
    }

    hwnd_ = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST, kStripWindowClass,
                            L"PulseBar", WS_POPUP, 0, 0, 10, 10, nullptr, nullptr, instance, this);
    if (!hwnd_) return false;

    ApplyTheme();
    RebuildFonts();
    LayoutColumns();
    Relayout();
    SetTimer(hwnd_, kRelayoutTimer, 2000, nullptr);
    return true;
}

void Strip::Destroy() {
    if (hwnd_) {
        KillTimer(hwnd_, kRelayoutTimer);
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

    // Opaque on purpose: a layered window would need per-pixel alpha that GDI
    // text cannot produce cheaply, and the taskbar colour is flat in practice.
    const bool light = lightTheme != 0;
    const COLORREF background = light ? RGB(243, 243, 243) : RGB(32, 32, 32);
    textColour_ = light ? RGB(34, 34, 34) : RGB(235, 235, 235);
    if (background_) DeleteObject(background_);
    background_ = CreateSolidBrush(background);
    if (hwnd_) InvalidateRect(hwnd_, nullptr, TRUE);
}

void Strip::RebuildFonts() {
    if (labelFont_) DeleteObject(labelFont_);
    if (valueFont_) DeleteObject(valueFont_);
    labelFont_ = CreateFontW(-Scale(10), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    valueFont_ = CreateFontW(-Scale(15), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
}

void Strip::LayoutColumns() {
    const int metric = Scale(kMetricWidthDip);
    const int net = Scale(kNetWidthDip);
    const int height = StripHeight();
    int x = Scale(kPaddingDip);

    if (columns_.size() != 4) columns_.resize(4);
    for (int i = 0; i < 3; ++i) {
        columns_[static_cast<std::size_t>(i)].rect = RECT{x, 0, x + metric, height};
        columns_[static_cast<std::size_t>(i)].bigTop = false;
        x += metric;
    }
    columns_[3].rect = RECT{x, 0, x + net, height};
    columns_[3].bigTop = true;
    columnsLaidOut_ = true;
}

void Strip::Apply(const Sample& sample) {
    if (!columnsLaidOut_) LayoutColumns();

    std::wstring next[4][2];
    next[0][0] = L"CPU";
    next[0][1] = PercentText(sample.cpu, sample.cpuValid);
    next[1][0] = L"MEM";
    next[1][1] = PercentText(sample.mem, sample.memValid);
    next[2][0] = L"SSD";
    next[2][1] = PercentText(sample.disk, sample.diskValid);
    next[3][0] = std::wstring(L"\u2191 ") + RateText(sample.down, sample.netValid);
    next[3][1] = std::wstring(L"\u2193 ") + RateText(sample.up, sample.netValid);

    for (std::size_t i = 0; i < columns_.size(); ++i) {
        Column& column = columns_[i];
        if (column.top == next[i][0] && column.bottom == next[i][1]) continue;
        column.top = next[i][0];
        column.bottom = next[i][1];
        if (column.rect.right > column.rect.left) InvalidateRect(hwnd_, &column.rect, FALSE);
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
    EnsureBuffer(target, client.right - client.left, client.bottom - client.top);
    if (!bufferDc_) return;

    FillRect(bufferDc_, &client, background_);
    SetBkMode(bufferDc_, TRANSPARENT);
    SetTextColor(bufferDc_, textColour_);

    const UINT format = DT_SINGLELINE | DT_LEFT | DT_NOPREFIX | DT_VCENTER;
    for (std::size_t i = 0; i < columns_.size(); ++i) {
        const Column& column = columns_[i];
        RECT top = column.rect;
        RECT bottom = column.rect;
        if (column.bigTop) {
            const int middle = column.rect.top + (column.rect.bottom - column.rect.top) / 2;
            top.bottom = middle;
            bottom.top = middle;
            SelectObject(bufferDc_, valueFont_);
            DrawTextW(bufferDc_, column.top.c_str(), -1, &top, format);
            DrawTextW(bufferDc_, column.bottom.c_str(), -1, &bottom, format);
        } else {
            const int labelBottom = column.rect.top + Scale(kLabelRowDip);
            top.bottom = labelBottom;
            bottom.top = labelBottom;
            SelectObject(bufferDc_, labelFont_);
            DrawTextW(bufferDc_, column.top.c_str(), -1, &top, format);
            SelectObject(bufferDc_, valueFont_);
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

void Strip::Relayout() {
    if (!hwnd_) return;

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
        // An auto-hidden taskbar slides off the monitor edge; follow the hide
        // instead of leaving a strip floating over the desktop.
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
    visible_ = true;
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
            InvalidateRect(hwnd_, nullptr, TRUE);
            return 0;
        case WM_TIMER:
            if (wParam == kRelayoutTimer) Relayout();
            return 0;
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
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
