#include "window.h"

namespace pulsebar {
namespace {

constexpr wchar_t kPanelClass[] = L"PulseBar.Panel";
constexpr wchar_t kWindowClass[] = L"PulseBar.Window";

}  // namespace

DashboardWindow::~DashboardWindow() { Destroy(); }

bool DashboardWindow::Create(HINSTANCE instance, bool wide, const std::wstring& title) {
    wide_ = wide;
    const wchar_t* className = wide ? kWindowClass : kPanelClass;

    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.lpfnWndProc = &DashboardWindow::Proc;
    windowClass.hInstance = instance;
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.lpszClassName = className;
    if (!RegisterClassExW(&windowClass) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return false;
    }

    if (wide) {
        RECT frame{0, 0, 1024, 680};
        AdjustWindowRectEx(&frame, WS_OVERLAPPEDWINDOW, FALSE, 0);
        hwnd_ = CreateWindowExW(0, className, title.c_str(), WS_OVERLAPPEDWINDOW, CW_USEDEFAULT,
                                CW_USEDEFAULT, frame.right - frame.left, frame.bottom - frame.top,
                                nullptr, nullptr, instance, this);
        if (hwnd_) SetWindowLongPtrW(hwnd_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    } else {
        hwnd_ = CreateWindowExW(WS_EX_TOOLWINDOW, className, title.c_str(), WS_POPUP, 0, 0, 424, 700,
                                nullptr, nullptr, instance, this);
        if (hwnd_) SetWindowLongPtrW(hwnd_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    }
    return hwnd_ != nullptr;
}

void DashboardWindow::Destroy() {
    if (hwnd_) {
        HWND window = hwnd_;
        hwnd_ = nullptr;
        DestroyWindow(window);
    }
    ReleaseBuffer();
}

void DashboardWindow::ShowPanelAboveTaskbar() {
    if (!hwnd_) return;
    const int width = 424;
    const int height = 700;

    RECT taskbar{0, 0, 0, 0};
    RECT tray{0, 0, 0, 0};
    if (HWND bar = FindWindowW(L"Shell_TrayWnd", nullptr)) {
        GetWindowRect(bar, &taskbar);
        if (HWND trayWindow = FindWindowExW(bar, nullptr, L"TrayNotifyWnd", nullptr)) {
            GetWindowRect(trayWindow, &tray);
        }
    }

    const int anchorRight = tray.right > tray.left ? tray.left : taskbar.right;
    int left = anchorRight - width;
    int top = taskbar.top - height - 8;

    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    RECT work{0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
    if (GetMonitorInfoW(MonitorFromWindow(hwnd_, MONITOR_DEFAULTTONEAREST), &monitor)) {
        work = monitor.rcWork;
    }
    if (left < work.left) left = work.left;
    if (top < work.top) top = work.top;

    SetWindowPos(hwnd_, HWND_TOPMOST, left, top, width, height, SWP_SHOWWINDOW);
    ShowWindow(hwnd_, SW_SHOW);
    SetForegroundWindow(hwnd_);
}

void DashboardWindow::ShowCentered() {
    if (!hwnd_) return;
    if (!IsWindowVisible(hwnd_)) {
        RECT frame{};
        GetWindowRect(hwnd_, &frame);
        const int width = frame.right - frame.left;
        const int height = frame.bottom - frame.top;
        RECT work{};
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
        const int left = work.left + ((work.right - work.left) - width) / 2;
        const int top = work.top + ((work.bottom - work.top) - height) / 2;
        SetWindowPos(hwnd_, nullptr, left, top, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    }
    ShowWindow(hwnd_, SW_SHOW);
    SetForegroundWindow(hwnd_);
    Invalidate();
}

void DashboardWindow::Hide() {
    if (hwnd_) ShowWindow(hwnd_, SW_HIDE);
}

void DashboardWindow::Invalidate() {
    if (hwnd_ && IsWindowVisible(hwnd_)) InvalidateRect(hwnd_, nullptr, FALSE);
}

void DashboardWindow::ReleaseBuffer() {
    if (bufferDc_) {
        if (bufferOld_) SelectObject(bufferDc_, bufferOld_);
        DeleteDC(bufferDc_);
        bufferDc_ = nullptr;
    }
    if (bufferBitmap_) {
        DeleteObject(bufferBitmap_);
        bufferBitmap_ = nullptr;
    }
    bufferOld_ = nullptr;
    bufferWidth_ = 0;
    bufferHeight_ = 0;
}

void DashboardWindow::PaintTo(HDC dc) {
    RECT client{};
    GetClientRect(hwnd_, &client);
    const int width = client.right - client.left;
    const int height = client.bottom - client.top;
    if (width <= 0 || height <= 0) return;

    if (!bufferDc_ || bufferWidth_ != width || bufferHeight_ != height) {
        ReleaseBuffer();
        bufferDc_ = CreateCompatibleDC(dc);
        if (!bufferDc_) return;
        bufferBitmap_ = CreateCompatibleBitmap(dc, width, height);
        if (!bufferBitmap_) {
            ReleaseBuffer();
            return;
        }
        bufferOld_ = SelectObject(bufferDc_, bufferBitmap_);
        bufferWidth_ = width;
        bufferHeight_ = height;
    }

    if (paint) paint(bufferDc_, width, height);
    BitBlt(dc, 0, 0, width, height, bufferDc_, 0, 0, SRCCOPY);
}

LRESULT CALLBACK DashboardWindow::Proc(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
    if (message == WM_NCCREATE) {
        auto* create = reinterpret_cast<CREATESTRUCTW*>(lParam);
        auto* self = static_cast<DashboardWindow*>(create->lpCreateParams);
        SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self) self->hwnd_ = window;
    }
    auto* self = reinterpret_cast<DashboardWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self) return self->Handle(message, wParam, lParam);
    return DefWindowProcW(window, message, wParam, lParam);
}

LRESULT DashboardWindow::Handle(UINT message, WPARAM wParam, LPARAM lParam) {
    switch (message) {
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT: {
            PAINTSTRUCT paintStruct{};
            HDC dc = BeginPaint(hwnd_, &paintStruct);
            PaintTo(dc);
            EndPaint(hwnd_, &paintStruct);
            return 0;
        }
        case WM_SIZE:
            ReleaseBuffer();
            InvalidateRect(hwnd_, nullptr, FALSE);
            return 0;
        case WM_DPICHANGED: {
            const RECT* suggested = reinterpret_cast<const RECT*>(lParam);
            if (suggested) {
                SetWindowPos(hwnd_, nullptr, suggested->left, suggested->top,
                             suggested->right - suggested->left, suggested->bottom - suggested->top,
                             SWP_NOZORDER | SWP_NOACTIVATE);
            }
            ReleaseBuffer();
            InvalidateRect(hwnd_, nullptr, FALSE);
            return 0;
        }
        case WM_ACTIVATE:
            if (!wide_ && LOWORD(wParam) == WA_INACTIVE) Hide();
            return 0;
        case WM_KEYDOWN:
            if (wParam == VK_ESCAPE && !wide_) Hide();
            return 0;
        case WM_CLOSE:
            Hide();
            if (wide_ && onClose) onClose();
            return 0;
        case WM_GETMINMAXINFO: {
            auto* info = reinterpret_cast<MINMAXINFO*>(lParam);
            if (info && wide_) {
                info->ptMinTrackSize.x = 760;
                info->ptMinTrackSize.y = 540;
            }
            return 0;
        }
        default:
            break;
    }
    return DefWindowProcW(hwnd_, message, wParam, lParam);
}

}  // namespace pulsebar
