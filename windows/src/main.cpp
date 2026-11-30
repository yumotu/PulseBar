#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WINVER
#define WINVER 0x0A00
#endif
#include <winsock2.h>
#include <windows.h>
#include <psapi.h>
#include <shellapi.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <string>
#include <thread>

#include "format.h"
#include "messages.h"
#include "sampler.h"
#include "strip.h"
#include "text.h"

namespace {

using namespace pulsebar;

constexpr wchar_t kHostWindowClass[] = L"PulseBar.Host";
constexpr wchar_t kSingleInstanceMutex[] = L"Local\\PulseBar.SingleInstance";
constexpr UINT_PTR kTrayIconId = 1;
constexpr UINT kMenuToggleStrip = 1001;
constexpr UINT kMenuPause = 1002;
constexpr UINT kMenuQuit = 1003;

struct AppState {
    Sampler sampler;
    Strip strip;
    NOTIFYICONDATAW tray{};
    HICON icon = nullptr;
    HANDLE wake = nullptr;
    std::thread worker;
    std::atomic<bool> quit{false};
    std::atomic<bool> paused{false};
    bool trayAdded = false;
    UINT intervalMs = 1000;
    Sample latest{};
    std::mutex latestLock;
};

AppState g_app;
HWND g_host = nullptr;
HANDLE g_instanceMutex = nullptr;

// ---------------------------------------------------------------------------
// Tray

std::wstring TooltipText(const Sample& sample) {
    std::wstring text = L"PulseBar";
    if (g_app.paused.load()) text += L"  \u00b7  已暂停";
    text += L"\nCPU " + PercentText(sample.cpu, sample.cpuValid);
    text += L"   MEM " + PercentText(sample.mem, sample.memValid);
    text += L"\n\u2193 " + RateText(sample.down, sample.netValid);
    text += L"   \u2191 " + RateText(sample.up, sample.netValid);
    text += L"\n点击切换停靠条，右键打开菜单";
    return text;
}

void SetTrayTip(const std::wstring& text) {
    if (!g_app.trayAdded) return;
    wcsncpy_s(g_app.tray.szTip, text.c_str(), _TRUNCATE);
    Shell_NotifyIconW(NIM_MODIFY, &g_app.tray);
}

HICON MakeTrayIcon(int size) {
    if (size <= 0) size = 16;

    BITMAPV5HEADER header{};
    header.bV5Size = sizeof(header);
    header.bV5Width = size;
    header.bV5Height = -size;
    header.bV5Planes = 1;
    header.bV5BitCount = 32;
    header.bV5Compression = BI_BITFIELDS;
    header.bV5RedMask = 0x00FF0000;
    header.bV5GreenMask = 0x0000FF00;
    header.bV5BlueMask = 0x000000FF;
    header.bV5AlphaMask = 0xFF000000;

    void* bits = nullptr;
    HDC screen = GetDC(nullptr);
    if (!screen) return nullptr;
    HBITMAP colour = CreateDIBSection(screen, reinterpret_cast<BITMAPINFO*>(&header),
                                      DIB_RGB_COLORS, &bits, nullptr, 0);
    HDC dc = CreateCompatibleDC(screen);
    if (!colour || !dc) {
        if (colour) DeleteObject(colour);
        if (dc) DeleteDC(dc);
        ReleaseDC(nullptr, screen);
        return nullptr;
    }

    HGDIOBJ previousBitmap = SelectObject(dc, colour);
    const auto px = [size](double value) {
        return static_cast<LONG>(value * static_cast<double>(size) / 16.0 + 0.5);
    };
    POINT points[] = {{px(2), px(8)},  {px(4), px(8)},  {px(5), px(4)},  {px(7), px(12)},
                      {px(9), px(6)},  {px(10), px(10)}, {px(12), px(8)}, {px(14), px(8)}};
    HPEN pen = CreatePen(PS_SOLID, size >= 24 ? 3 : 2, RGB(0x1F, 0x82, 0xE8));
    HGDIOBJ previousPen = SelectObject(dc, pen);
    Polyline(dc, points, static_cast<int>(sizeof(points) / sizeof(points[0])));
    SelectObject(dc, previousPen);
    DeleteObject(pen);
    SelectObject(dc, previousBitmap);

    // GDI leaves the alpha channel at zero; everything it touched becomes opaque.
    auto* pixels = static_cast<std::uint32_t*>(bits);
    for (int i = 0; i < size * size; ++i) {
        if (pixels[i] & 0x00FFFFFFu) pixels[i] |= 0xFF000000u;
    }

    HBITMAP mask = CreateBitmap(size, size, 1, 1, nullptr);
    ICONINFO info{};
    info.fIcon = TRUE;
    info.hbmColor = colour;
    info.hbmMask = mask;
    HICON icon = CreateIconIndirect(&info);
    if (mask) DeleteObject(mask);
    DeleteObject(colour);
    DeleteDC(dc);
    ReleaseDC(nullptr, screen);
    return icon;
}

void ToggleStrip() {
    g_app.strip.SetVisible(!g_app.strip.visible());
}

void TogglePause() {
    g_app.paused.store(!g_app.paused.load());
    Sample latest;
    {
        std::lock_guard<std::mutex> guard(g_app.latestLock);
        latest = g_app.latest;
    }
    SetTrayTip(TooltipText(latest));
}

void ShowTrayMenu(POINT point) {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;

    AppendMenuW(menu, MF_STRING | (g_app.strip.visible() ? MF_CHECKED : MF_UNCHECKED),
                kMenuToggleStrip, L"显示停靠条");
    AppendMenuW(menu, MF_STRING | (g_app.paused.load() ? MF_CHECKED : MF_UNCHECKED), kMenuPause,
                L"暂停采集");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kMenuQuit, L"退出 PulseBar");

    HWND owner = g_host ? g_host : g_app.strip.hwnd();
    SetForegroundWindow(owner);
    const UINT command = TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, point.x, point.y, 0, owner, nullptr);
    DestroyMenu(menu);
    PostMessageW(owner, WM_NULL, 0, 0);

    switch (command) {
        case kMenuToggleStrip:
            ToggleStrip();
            break;
        case kMenuPause:
            TogglePause();
            break;
        case kMenuQuit:
            g_app.quit.store(true);
            if (g_app.wake) SetEvent(g_app.wake);
            PostQuitMessage(0);
            break;
        default:
            break;
    }
}

LRESULT CALLBACK HostProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    (void)wParam;
    switch (message) {
        case kTrayMessage: {
            // NOTIFYICON_VERSION_4 packs the event into the low word.
            const UINT event = LOWORD(static_cast<DWORD>(lParam));
            if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU) {
                POINT point{};
                GetCursorPos(&point);
                ShowTrayMenu(point);
            } else if (event == WM_LBUTTONUP) {
                ToggleStrip();
            }
            return 0;
        }
        case WM_CLOSE:
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            PostQuitMessage(0);
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

bool CreateHostWindow(HINSTANCE instance) {
    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.lpfnWndProc = &HostProc;
    windowClass.hInstance = instance;
    windowClass.lpszClassName = kHostWindowClass;
    if (!RegisterClassExW(&windowClass) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return false;
    }
    g_host = CreateWindowExW(0, kHostWindowClass, L"PulseBar", WS_OVERLAPPED, 0, 0, 0, 0, nullptr,
                             nullptr, instance, nullptr);
    return g_host != nullptr;
}

bool AddTrayIcon() {
    g_app.icon = MakeTrayIcon(GetSystemMetrics(SM_CXSMICON));
    if (!g_app.icon) return false;

    NOTIFYICONDATAW& tray = g_app.tray;
    tray.cbSize = sizeof(tray);
    tray.hWnd = g_host;
    tray.uID = kTrayIconId;
    tray.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
    tray.uCallbackMessage = kTrayMessage;
    tray.hIcon = g_app.icon;
    wcscpy_s(tray.szTip, L"PulseBar");
    if (!Shell_NotifyIconW(NIM_ADD, &tray)) return false;

    tray.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &tray);
    g_app.trayAdded = true;
    return true;
}

// ---------------------------------------------------------------------------
// Sampling thread

void WorkerLoop() {
    while (!g_app.quit.load()) {
        if (g_app.paused.load()) {
            WaitForSingleObject(g_app.wake, 200);
            continue;
        }
        const Sample sample = g_app.sampler.Tick();
        {
            std::lock_guard<std::mutex> guard(g_app.latestLock);
            g_app.latest = sample;
        }
        g_app.strip.Publish(sample);
        WaitForSingleObject(g_app.wake, g_app.intervalMs);
    }
}

// ---------------------------------------------------------------------------
// Command line

void EnsureConsole() {
    if (!AttachConsole(ATTACH_PARENT_PROCESS)) AllocConsole();
    FILE* stream = nullptr;
    freopen_s(&stream, "CONOUT$", "w", stdout);
    freopen_s(&stream, "CONOUT$", "w", stderr);
}

int RunBenchmark(int iterations) {
    EnsureConsole();
    Sampler sampler;
    sampler.Tick();

    double totalMicros = 0.0;
    double worstMicros = 0.0;
    for (int i = 0; i < iterations; ++i) {
        sampler.Tick();
        const double cost = sampler.lastCostMicros();
        totalMicros += cost;
        if (cost > worstMicros) worstMicros = cost;
    }

    PROCESS_MEMORY_COUNTERS_EX memory{};
    memory.cb = sizeof(memory);
    GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory),
                         sizeof(memory));

    std::printf("samples      %d\n", iterations);
    std::printf("sample avg   %.1f us\n", totalMicros / static_cast<double>(iterations));
    std::printf("sample max   %.1f us\n", worstMicros);
    std::printf("working set  %.1f MB\n",
                static_cast<double>(memory.WorkingSetSize) / (1024.0 * 1024.0));
    std::printf("private      %.1f MB\n",
                static_cast<double>(memory.PrivateUsage) / (1024.0 * 1024.0));
    std::printf("gdi objects  %lu\n",
                static_cast<unsigned long>(GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS)));
    return 0;
}

int RunSnapshot() {
    EnsureConsole();
    Sampler sampler;
    sampler.Tick();
    Sleep(1000);
    const Sample sample = sampler.Tick();

    const auto quote = [](const std::string& text) -> std::string {
        return text.empty() ? std::string("null") : "\"" + text + "\"";
    };
    const std::string cpu = quote(percent(sample.cpu, sample.cpuValid));
    const std::string memory = quote(percent(sample.mem, sample.memValid));
    const std::string disk = quote(percent(sample.disk, sample.diskValid));
    const std::string down = quote(rate(sample.down, false, sample.netValid));
    const std::string up = quote(rate(sample.up, false, sample.netValid));

    std::printf(
        "{\"cpu\":%s,\"memory\":%s,\"disk\":%s,\"net_down\":%s,\"net_up\":%s,"
        "\"mem_total\":%llu,\"uptime\":%llu}\n",
        cpu.c_str(), memory.c_str(), disk.c_str(), down.c_str(), up.c_str(),
        static_cast<unsigned long long>(sample.memTotal),
        static_cast<unsigned long long>(sample.uptimeSeconds));
    return 0;
}

void EnablePerMonitorDpi() {
    using SetDpiAwarenessContextFn = BOOL(WINAPI*)(HANDLE);
    const auto configure = reinterpret_cast<SetDpiAwarenessContextFn>(
        GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetProcessDpiAwarenessContext"));
    // PER_MONITOR_AWARE_V2 is (DPI_AWARENESS_CONTEXT)-4.
    if (configure && configure(reinterpret_cast<HANDLE>(static_cast<INT_PTR>(-4)))) return;
    SetProcessDPIAware();
}

}  // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR commandLine, int show) {
    (void)previous;
    (void)commandLine;
    (void)show;

    int argumentCount = 0;
    LPWSTR* arguments = CommandLineToArgvW(GetCommandLineW(), &argumentCount);
    bool benchmark = false;
    bool snapshot = false;
    int iterations = 30;
    for (int i = 1; arguments && i < argumentCount; ++i) {
        const std::wstring argument = arguments[i];
        if (argument == L"--benchmark") {
            benchmark = true;
            if (i + 1 < argumentCount) {
                const int requested = _wtoi(arguments[i + 1]);
                if (requested > 0 && requested <= 1000) iterations = requested;
            }
        } else if (argument == L"--snapshot") {
            snapshot = true;
        } else if (argument == L"--interval" && i + 1 < argumentCount) {
            const int requested = _wtoi(arguments[i + 1]);
            if (requested >= 500 && requested <= 5000) {
                g_app.intervalMs = static_cast<UINT>(requested);
            }
        }
    }
    if (arguments) LocalFree(arguments);

    if (benchmark) return RunBenchmark(iterations);
    if (snapshot) return RunSnapshot();

    EnablePerMonitorDpi();

    g_instanceMutex = CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
    if (g_instanceMutex && GetLastError() == ERROR_ALREADY_EXISTS) {
        if (HWND existing = FindWindowW(kStripWindowClass, nullptr)) {
            PostMessageW(existing, kShowMessage, 0, 0);
        }
        return 0;
    }

    if (!CreateHostWindow(instance)) return 1;
    if (!g_app.strip.Create(instance)) {
        MessageBoxW(nullptr, L"停靠条窗口创建失败。", L"PulseBar", MB_ICONERROR);
        return 1;
    }
    g_app.strip.onSample = [](const Sample& sample) { SetTrayTip(TooltipText(sample)); };
    g_app.strip.onContextMenu = [](POINT point) { ShowTrayMenu(point); };

    if (!AddTrayIcon()) {
        MessageBoxW(nullptr, L"托盘图标创建失败。", L"PulseBar", MB_ICONERROR);
    }

    g_app.wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!g_app.wake) return 1;
    g_app.worker = std::thread(WorkerLoop);

    MSG message{};
    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }

    g_app.quit.store(true);
    SetEvent(g_app.wake);
    if (g_app.worker.joinable()) g_app.worker.join();

    if (g_app.trayAdded) Shell_NotifyIconW(NIM_DELETE, &g_app.tray);
    if (g_app.icon) DestroyIcon(g_app.icon);
    g_app.strip.Destroy();
    if (g_host) DestroyWindow(g_host);
    if (g_app.wake) CloseHandle(g_app.wake);
    if (g_instanceMutex) CloseHandle(g_instanceMutex);
    return 0;
}
