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
#include <deque>
#include <mutex>
#include <string>
#include <thread>

#include "ai/ai_collector.h"
#include "ai/quota_client.h"
#include "ai_view.h"
#include "autostart.h"
#include "dashboard.h"
#include "format.h"
#include "fullscreen.h"
#include "hook.h"
#include "ime.h"
#include "messages.h"
#include "processes.h"
#include "sampler.h"
#include "settings.h"
#include "settingswindow.h"
#include "strip.h"
#include "text.h"
#include "window.h"

namespace {

using namespace pulsebar;

constexpr wchar_t kHostWindowClass[] = L"PulseBar.Host";
constexpr wchar_t kSingleInstanceMutex[] = L"Local\\PulseBar.SingleInstance";
constexpr UINT_PTR kTrayIconId = 1;
constexpr UINT_PTR kFullscreenTimer = 2;

constexpr UINT kMenuToggleStrip = 1001;
constexpr UINT kMenuPause = 1002;
constexpr UINT kMenuFullscreenPause = 1003;
constexpr UINT kMenuCapsEnabled = 1004;
constexpr UINT kMenuAutostart = 1005;
constexpr UINT kMenuOpenPanel = 1006;
constexpr UINT kMenuOpenWindow = 1007;
constexpr UINT kMenuSettings = 1008;
constexpr UINT kMenuOpenAi = 1009;
constexpr UINT kMenuImeBase = 1010;
constexpr UINT kMenuSortCpu = 1020;
constexpr UINT kMenuSortMemory = 1021;
constexpr UINT kMenuFloatingMode = 1030;
constexpr UINT kMenuFloatLock = 1031;
constexpr UINT kMenuFloatTopmost = 1032;
constexpr UINT kMenuFloatShowGpu = 1033;
constexpr UINT kMenuFloatResetPos = 1034;
constexpr UINT kMenuOpacityBase = 1040;
constexpr UINT kMenuQuit = 1099;

struct AppState {
    Sampler sampler;
    ProcessSampler processes;
    Strip strip;
    CapsHook caps;
    DashboardWindow panel;
    DashboardWindow window;
    SettingsWindow settings;
    NOTIFYICONDATAW tray{};
    HICON icon = nullptr;
    HANDLE wake = nullptr;
    std::thread worker;
    std::atomic<bool> quit{false};
    std::atomic<bool> userPaused{false};
    std::atomic<bool> fullscreenPause{false};
    bool trayAdded = false;
    UINT intervalMs = 1000;
    int cores = 0;
    std::wstring processorName;
    std::wstring gpuName;
    SortMode sortMode = SortMode::Cpu;
    Sample latest{};
    std::deque<HistoryPoint> history;
    ProcessSnapshot processSnapshot;
    std::int64_t lastProcessMs = 0;
    std::mutex latestLock;
    DashboardPage activePage = DashboardPage::System;
    ai::ConversationPeriod aiPeriod = ai::ConversationPeriod::Today;
    ai::AiSnapshot aiSnapshot;
    std::atomic<bool> aiRefreshing{false};
    std::mutex aiLock;
};

AppState g_app;
Settings g_settings;
HWND g_host = nullptr;
HANDLE g_instanceMutex = nullptr;

bool Paused() { return g_app.userPaused.load() || g_app.fullscreenPause.load(); }

Sample LatestSample() {
    std::lock_guard<std::mutex> guard(g_app.latestLock);
    return g_app.latest;
}

constexpr wchar_t kVersion[] = L"1.6.1";

Strip::Config StripConfigFromSettings(const Settings& s) {
    Strip::Config cfg;
    cfg.floatingMode = s.floatingMode;
    cfg.locked = s.floatLocked;
    cfg.topmost = s.floatTopmost;
    cfg.showGpu = s.floatShowGpu;
    cfg.opacity = s.floatOpacity;
    cfg.hasPos = s.hasFloatPos;
    cfg.x = s.floatX;
    cfg.y = s.floatY;
    return cfg;
}

std::wstring GpuAdapterName() {
    DISPLAY_DEVICEW device{};
    device.cb = sizeof(device);
    for (DWORD index = 0; EnumDisplayDevicesW(nullptr, index, &device, 0); ++index) {
        if ((device.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP) && device.DeviceString[0]) {
            return device.DeviceString;
        }
    }
    return {};
}

std::wstring ProcessorName() {
    wchar_t buffer[256] = {};
    DWORD size = sizeof(buffer);
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                     L"ProcessorNameString", RRF_RT_REG_SZ, nullptr, buffer, &size) != ERROR_SUCCESS) {
        return L"本机";
    }
    std::wstring name(buffer);
    while (!name.empty() && name.back() == L' ') name.pop_back();
    return name;
}

DashboardData BuildDashboardData() {
    DashboardData data;
    Sample sample;
    std::deque<HistoryPoint> history;
    ProcessSnapshot processes;
    {
        std::lock_guard<std::mutex> guard(g_app.latestLock);
        sample = g_app.latest;
        history = g_app.history;
        processes = g_app.processSnapshot;
    }

    data.cpu = sample.cpu;
    data.cpuValid = sample.cpuValid;
    data.memory = sample.mem;
    data.memoryValid = sample.memValid;
    data.memoryUsed = sample.memUsed;
    data.memoryTotal = sample.memTotal;
    data.disk = sample.disk;
    data.diskValid = sample.diskValid;
    data.diskFree = sample.diskFree;
    data.gpu = sample.gpu;
    data.gpuValid = sample.gpuValid;
    data.gpuName = g_app.gpuName;
    data.down = sample.down;
    data.up = sample.up;
    data.networkValid = sample.netValid;
    data.networkInterface = L"主网卡";
    data.paused = g_app.userPaused.load();
    data.fullscreenPaused = g_app.fullscreenPause.load();
    data.cores = g_app.cores;
    data.chipName = g_app.processorName;
    data.uptimeSeconds = sample.uptimeSeconds;
    data.batteryValid = sample.batteryValid;
    data.batteryPercent = sample.batteryPercent;
    data.charging = sample.charging;
    data.intervalLabel = std::to_wstring(g_app.intervalMs / 1000) + L" 秒";
    data.sort = g_app.sortMode;
    data.readableProcesses = processes.readableProcesses;
    data.processGroupCount = static_cast<int>(processes.entries.size());
    data.history.assign(history.begin(), history.end());

    const auto top = TopProcesses(processes.entries, g_app.sortMode, 12);
    data.topProcesses.reserve(top.size());
    for (const ProcessEntry* entry : top) data.topProcesses.push_back(*entry);

    SYSTEMTIME now{};
    GetLocalTime(&now);
    wchar_t clock[16] = {};
    swprintf_s(clock, L"%02d:%02d:%02d", now.wHour, now.wMinute, now.wSecond);
    data.sampleTime = clock;
    return data;
}

// ---------------------------------------------------------------------------
// Tray

void SetTrayTip(const std::wstring& text);

std::wstring TooltipText(const Sample& sample) {
    std::wstring text = L"PulseBar";
    if (g_app.fullscreenPause.load()) {
        text += L"  \u00b7  全屏游戏，已暂停";
    } else if (g_app.userPaused.load()) {
        text += L"  \u00b7  已暂停";
    }
    text += L"\nCPU " + PercentText(sample.cpu, sample.cpuValid);
    text += L"   MEM " + PercentText(sample.mem, sample.memValid);
    text += L"\n\u2193 " + RateText(sample.down, sample.netValid);
    text += L"   \u2191 " + RateText(sample.up, sample.netValid);
    if (g_app.caps.lowIntegrity()) {
        text += L"\nCaps Lock 增强不可用（权限受限）";
    } else if (g_settings.capsEnabled) {
        text += g_app.caps.capsOn() ? L"\nCaps Lock 大写在开" : L"\nCaps Lock 轻按切中英";
    }
    text += g_settings.floatingMode ? L"\n双击悬浮框打开面板，拖动可移动位置"
                                    : L"\n点击切换停靠条，右键打开菜单";
    return text;
}

void RefreshTooltip() { SetTrayTip(TooltipText(LatestSample())); }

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

void SetTrayTip(const std::wstring& text) {
    if (!g_app.trayAdded) return;
    wcsncpy_s(g_app.tray.szTip, text.c_str(), _TRUNCATE);
    Shell_NotifyIconW(NIM_MODIFY, &g_app.tray);
}

void ApplySettings() {
    SaveSettings(g_settings);
    g_app.strip.ApplyConfig(StripConfigFromSettings(g_settings));
    g_app.caps.Apply(g_settings);
    RefreshTooltip();
}

void ToggleStrip() { g_app.strip.SetVisible(!g_app.strip.visible()); }

void TogglePause() {
    g_app.userPaused.store(!g_app.userPaused.load());
    g_app.strip.SetPausedState(g_app.userPaused.load(), g_app.fullscreenPause.load());
    RefreshTooltip();
}

void PollFullscreen() {
    const bool active = g_settings.pauseOnFullscreen && QueryFullscreen();
    if (g_app.fullscreenPause.exchange(active) != active) {
        g_app.strip.SetPausedState(g_app.userPaused.load(), active);
        RefreshTooltip();
    }
}

ai::AiSnapshot CurrentAiSnapshot() {
    std::lock_guard<std::mutex> guard(g_app.aiLock);
    return g_app.aiSnapshot;
}

void TriggerAiRefresh(bool fetchQuotas) {
    bool expected = false;
    if (!g_app.aiRefreshing.compare_exchange_strong(expected, true)) return;
    {
        std::lock_guard<std::mutex> guard(g_app.aiLock);
        g_app.aiSnapshot.loading = true;
    }
    if (g_host) PostMessageW(g_host, kRefreshMessage, 0, 0);

    std::thread([fetchQuotas]() {
        ai::AiSnapshot next = ai::CollectLocalAiSnapshot(false, fetchQuotas);
        next.loading = false;
        {
            std::lock_guard<std::mutex> guard(g_app.aiLock);
            if (!fetchQuotas && !g_app.aiSnapshot.quotas.empty()) {
                next.quotas = g_app.aiSnapshot.quotas;
            }
            g_app.aiSnapshot = std::move(next);
        }
        g_app.aiRefreshing.store(false);
        if (g_host) PostMessageW(g_host, kRefreshMessage, 0, 0);
    }).detach();
}

void HandleDashboardClick(DashboardWindow& surface, int x, int y) {
    const UINT dpi = GetDpiForWindow(surface.hwnd());
    const double scale = static_cast<double>(dpi > 0 ? dpi : 96) / 96.0;
    RECT client{};
    GetClientRect(surface.hwnd(), &client);
    const AiHitAction action =
        HitTestDashboardClick(x, y, client.right - client.left, g_app.activePage, scale);
    switch (action) {
        case AiHitAction::TabSystem:
            g_app.activePage = DashboardPage::System;
            g_app.panel.Invalidate();
            g_app.window.Invalidate();
            break;
        case AiHitAction::TabAi:
            g_app.activePage = DashboardPage::Ai;
            if (!CurrentAiSnapshot().loaded) TriggerAiRefresh(false);
            g_app.panel.Invalidate();
            g_app.window.Invalidate();
            break;
        case AiHitAction::PeriodToday:
            g_app.aiPeriod = ai::ConversationPeriod::Today;
            g_app.panel.Invalidate();
            g_app.window.Invalidate();
            break;
        case AiHitAction::PeriodWeek:
            g_app.aiPeriod = ai::ConversationPeriod::Week;
            g_app.panel.Invalidate();
            g_app.window.Invalidate();
            break;
        case AiHitAction::RefreshAi:
            TriggerAiRefresh(true);
            break;
        case AiHitAction::None:
            break;
    }
}

void ShowTrayMenu(POINT point) {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;

    AppendMenuW(menu, MF_STRING, kMenuOpenPanel, L"打开面板");
    AppendMenuW(menu, MF_STRING, kMenuOpenAi, L"AI 统计与额度");
    AppendMenuW(menu, MF_STRING, kMenuOpenWindow, L"打开主窗口");
    AppendMenuW(menu, MF_STRING, kMenuSettings, L"设置…");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING | (g_app.strip.visible() ? MF_CHECKED : MF_UNCHECKED),
                kMenuToggleStrip, g_settings.floatingMode ? L"显示悬浮框" : L"显示停靠条");

    HMENU floatMenu = CreatePopupMenu();
    AppendMenuW(floatMenu,
                MF_STRING | (g_settings.floatingMode ? MF_CHECKED : MF_UNCHECKED),
                kMenuFloatingMode, L"悬浮框模式（可拖动）");
    AppendMenuW(floatMenu,
                MF_STRING | (g_settings.floatLocked ? MF_CHECKED : MF_UNCHECKED) |
                    (g_settings.floatingMode ? MF_ENABLED : MF_GRAYED),
                kMenuFloatLock, L"锁定位置");
    AppendMenuW(floatMenu,
                MF_STRING | (g_settings.floatTopmost ? MF_CHECKED : MF_UNCHECKED) |
                    (g_settings.floatingMode ? MF_ENABLED : MF_GRAYED),
                kMenuFloatTopmost, L"始终置顶");
    AppendMenuW(floatMenu,
                MF_STRING | (g_settings.floatShowGpu ? MF_CHECKED : MF_UNCHECKED) |
                    (g_settings.floatingMode ? MF_ENABLED : MF_GRAYED),
                kMenuFloatShowGpu, L"显示 GPU");
    HMENU opacityMenu = CreatePopupMenu();
    static constexpr int kOpacityValues[4] = {70, 85, 95, 100};
    for (int i = 0; i < 4; ++i) {
        std::wstring label = std::to_wstring(kOpacityValues[i]) + L"%";
        AppendMenuW(opacityMenu, MF_STRING, kMenuOpacityBase + static_cast<UINT>(i),
                    label.c_str());
    }
    int activeOpacityIdx = 2;
    if (g_settings.floatOpacity <= 75) {
        activeOpacityIdx = 0;
    } else if (g_settings.floatOpacity <= 90) {
        activeOpacityIdx = 1;
    } else if (g_settings.floatOpacity >= 98) {
        activeOpacityIdx = 3;
    }
    CheckMenuRadioItem(opacityMenu, kMenuOpacityBase, kMenuOpacityBase + 3,
                       kMenuOpacityBase + static_cast<UINT>(activeOpacityIdx), MF_BYCOMMAND);
    AppendMenuW(floatMenu,
                MF_POPUP | (g_settings.floatingMode ? MF_ENABLED : MF_GRAYED),
                reinterpret_cast<UINT_PTR>(opacityMenu), L"不透明度");
    AppendMenuW(floatMenu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(floatMenu,
                MF_STRING | (g_settings.floatingMode ? MF_ENABLED : MF_GRAYED),
                kMenuFloatResetPos, L"重置位置到右下角");
    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(floatMenu), L"悬浮框选项");

    AppendMenuW(menu, MF_STRING | (g_app.userPaused.load() ? MF_CHECKED : MF_UNCHECKED),
                kMenuPause, L"暂停采集");
    AppendMenuW(menu, MF_STRING | (g_settings.pauseOnFullscreen ? MF_CHECKED : MF_UNCHECKED),
                kMenuFullscreenPause, L"全屏游戏时暂停");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

    AppendMenuW(
        menu,
        MF_STRING | (g_settings.capsEnabled ? MF_CHECKED : MF_UNCHECKED) |
            (g_app.caps.lowIntegrity() ? MF_GRAYED : MF_ENABLED),
        kMenuCapsEnabled, L"Caps Lock 点按切中英");

    HMENU ime = CreatePopupMenu();
    for (int i = 0; i <= 5; ++i) {
        AppendMenuW(ime, MF_STRING, kMenuImeBase + static_cast<UINT>(i),
                    ImeMethodName(static_cast<ImeMethod>(i)));
    }
    CheckMenuRadioItem(ime, kMenuImeBase, kMenuImeBase + 5,
                       kMenuImeBase + static_cast<UINT>(g_settings.ime), MF_BYCOMMAND);
    AppendMenuW(menu,
                MF_POPUP | (g_settings.capsEnabled ? MF_ENABLED : MF_GRAYED),
                reinterpret_cast<UINT_PTR>(ime), L"中英文切换方式");

    HMENU sort = CreatePopupMenu();
    AppendMenuW(sort, MF_STRING, kMenuSortCpu, L"按 CPU");
    AppendMenuW(sort, MF_STRING, kMenuSortMemory, L"按内存");
    CheckMenuRadioItem(sort, kMenuSortCpu, kMenuSortMemory,
                       kMenuSortCpu + static_cast<UINT>(g_app.sortMode), MF_BYCOMMAND);
    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(sort), L"排行方式");

    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING | (AutostartEnabled() ? MF_CHECKED : MF_UNCHECKED),
                kMenuAutostart, L"开机自动启动");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kMenuQuit, L"退出 PulseBar");

    HWND owner = g_host ? g_host : g_app.strip.hwnd();
    SetForegroundWindow(owner);
    const UINT command = TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, point.x, point.y, 0, owner, nullptr);
    DestroyMenu(menu);
    PostMessageW(owner, WM_NULL, 0, 0);

    switch (command) {
        case kMenuOpenPanel:
            g_app.panel.ShowPanelAboveTaskbar();
            break;
        case kMenuOpenAi:
            g_app.activePage = DashboardPage::Ai;
            if (!CurrentAiSnapshot().loaded) TriggerAiRefresh(true);
            g_app.window.ShowCentered();
            break;
        case kMenuOpenWindow:
            g_app.window.ShowCentered();
            break;
        case kMenuSettings:
            g_app.settings.Show();
            break;
        case kMenuAutostart:
            SetAutostart(!AutostartEnabled());
            break;
        case kMenuSortCpu:
            g_app.sortMode = SortMode::Cpu;
            break;
        case kMenuSortMemory:
            g_app.sortMode = SortMode::Memory;
            break;
        case kMenuToggleStrip:
            ToggleStrip();
            break;
        case kMenuFloatingMode:
            g_settings.floatingMode = !g_settings.floatingMode;
            ApplySettings();
            break;
        case kMenuFloatLock:
            g_settings.floatLocked = !g_settings.floatLocked;
            ApplySettings();
            break;
        case kMenuFloatTopmost:
            g_settings.floatTopmost = !g_settings.floatTopmost;
            ApplySettings();
            break;
        case kMenuFloatShowGpu:
            g_settings.floatShowGpu = !g_settings.floatShowGpu;
            ApplySettings();
            break;
        case kMenuFloatResetPos:
            g_settings.hasFloatPos = false;
            g_app.strip.ResetFloatingPosition();
            SaveSettings(g_settings);
            break;
        case kMenuPause:
            TogglePause();
            break;
        case kMenuFullscreenPause:
            g_settings.pauseOnFullscreen = !g_settings.pauseOnFullscreen;
            if (!g_settings.pauseOnFullscreen) g_app.fullscreenPause.store(false);
            g_app.strip.SetPausedState(g_app.userPaused.load(), g_app.fullscreenPause.load());
            ApplySettings();
            break;
        case kMenuCapsEnabled:
            g_settings.capsEnabled = !g_settings.capsEnabled;
            ApplySettings();
            break;
        case kMenuQuit:
            g_app.quit.store(true);
            if (g_app.wake) SetEvent(g_app.wake);
            PostQuitMessage(0);
            break;
        default:
            if (command >= kMenuImeBase && command < kMenuImeBase + 6) {
                g_settings.ime = static_cast<ImeMethod>(command - kMenuImeBase);
                ApplySettings();
            } else if (command >= kMenuOpacityBase && command < kMenuOpacityBase + 4) {
                static constexpr int kOpacityValues[4] = {70, 85, 95, 100};
                g_settings.floatOpacity = kOpacityValues[command - kMenuOpacityBase];
                ApplySettings();
            }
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
                g_app.panel.ShowPanelAboveTaskbar();
            }
            return 0;
        }
        case WM_TIMER:
            if (wParam == kFullscreenTimer) PollFullscreen();
            return 0;
        case kRefreshMessage:
            g_app.panel.Invalidate();
            g_app.window.Invalidate();
            return 0;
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
        if (Paused()) {
            WaitForSingleObject(g_app.wake, 200);
            continue;
        }
        const Sample sample = g_app.sampler.Tick();

        const std::int64_t nowMs = static_cast<std::int64_t>(GetTickCount64());
        ProcessSnapshot processes;
        bool sampledProcesses = false;
        if (nowMs - g_app.lastProcessMs >= 2000) {
            g_app.lastProcessMs = nowMs;
            processes = g_app.processes.Tick();
            sampledProcesses = true;
        }

        {
            std::lock_guard<std::mutex> guard(g_app.latestLock);
            g_app.latest = sample;
            HistoryPoint point;
            point.cpu = sample.cpuValid ? sample.cpu : 0.0;
            point.memory = sample.memValid ? sample.mem : 0.0;
            point.disk = sample.diskValid ? sample.disk : 0.0;
            point.down = sample.netValid ? sample.down : 0.0;
            point.up = sample.netValid ? sample.up : 0.0;
            g_app.history.push_back(point);
            while (g_app.history.size() > 120) g_app.history.pop_front();
            if (sampledProcesses) g_app.processSnapshot = std::move(processes);
        }

        g_app.strip.Publish(sample);
        if (g_host) PostMessageW(g_host, kRefreshMessage, 0, 0);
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

int RunVersion() {
    EnsureConsole();
    std::printf("PulseBar for Windows %ls\n", kVersion);
    return 0;
}

int RunImeInfo() {
    EnsureConsole();
    const int pinyin = PinyinSwitchKey();
    const int layouts = KeyboardLayoutCount();
    const ImeMethod resolved = ResolveImeMethod(g_settings.ime);
    std::printf("pinyin switch key  %d (0=Shift 1=Ctrl 2=None -1=unreadable)\n", pinyin);
    std::printf("keyboard layouts   %d\n", layouts);
    std::printf("configured method  %ls\n", ImeMethodName(g_settings.ime));
    std::printf("resolved method    %ls\n", ImeMethodName(resolved));
    std::printf("low integrity      %s\n", IsLowIntegrityProcess() ? "yes" : "no");
    std::printf("caps lock on       %s\n", CapsLockOn() ? "yes" : "no");
    return 0;
}

int RunDetect() {
    EnsureConsole();
    const ai::Toolchain tc = ai::DetectLocalToolchain(false);
    std::printf("{\n  \"detected\": [");
    const auto names = tc.detectedNames();
    for (std::size_t i = 0; i < names.size(); ++i) {
        if (i > 0) std::printf(", ");
        std::printf("\"%s\"", names[i].c_str());
    }
    std::printf("],\n  \"quota_sources\": [");
    const auto qs = tc.quotaSourceIds();
    for (std::size_t i = 0; i < qs.size(); ++i) {
        if (i > 0) std::printf(", ");
        std::printf("\"%s\"", qs[i].c_str());
    }
    std::printf("],\n  \"timing_note\": \"%s\"\n}\n", tc.timingNote().c_str());
    return 0;
}

int RunConversationDiagnose(ai::ConversationPeriod period, bool localRecords) {
    EnsureConsole();
    const ai::AiSnapshot snap = ai::CollectLocalAiSnapshot(localRecords, false);
    const auto& r = (period == ai::ConversationPeriod::Today) ? snap.today : snap.week;
    std::printf("{\"period\":\"%s\",\"sessions\":%d,\"input\":%lld,\"cache_read\":%lld,"
                "\"output\":%lld,\"cost_usd\":%.6f,\"models\":[",
                period == ai::ConversationPeriod::Today ? "today" : "week", r.sessionCount,
                static_cast<long long>(r.totalInput), static_cast<long long>(r.totalCacheRead),
                static_cast<long long>(r.totalOutput), r.totalCostUsd);
    for (std::size_t i = 0; i < r.models.size(); ++i) {
        const auto& m = r.models[i];
        if (i > 0) std::printf(",");
        std::printf("{\"app\":\"%s\",\"model\":\"%s\",\"turns\":%d,\"input\":%lld,"
                    "\"cache_read\":%lld,\"output\":%lld,\"cost_usd\":%.6f}",
                    ai::AppRawName(m.app), m.model.c_str(), m.turns,
                    static_cast<long long>(m.inputTokens),
                    static_cast<long long>(m.cacheReadTokens),
                    static_cast<long long>(m.outputTokens), m.costUsd);
    }
    std::printf("]}\n");
    return 0;
}

int RunPaceDiagnose(bool localRecords) {
    EnsureConsole();
    const ai::AiSnapshot snap = ai::CollectLocalAiSnapshot(localRecords, false);
    const auto& p = snap.pace;
    std::printf("{\"requests\":%d,\"timed\":%d,\"output_per_min\":%.1f,"
                "\"ttft_ms\":%d,\"decode_tps\":%.2f,\"from_gateway\":%s}\n",
                p.requests, p.timedRequests, p.outputTokensPerMinute, p.firstTokenMs,
                p.tokensPerSecond, p.fromGateway ? "true" : "false");
    return 0;
}

int RunQuotaDiagnose() {
    EnsureConsole();
    const ai::Toolchain tc = ai::DetectLocalToolchain(false);
    const auto quotas = ai::FetchAllQuotas(tc);
    std::printf("{\"sources\":[");
    for (std::size_t i = 0; i < quotas.size(); ++i) {
        const auto& q = quotas[i];
        if (i > 0) std::printf(",");
        std::printf("{\"id\":\"%s\",\"state\":\"%s\",\"problem\":\"%s\",\"groups\":%zu,\"usage\":%zu}",
                    q.id.c_str(), q.state.c_str(), q.problem.c_str(), q.groups.size(),
                    q.usage.size());
    }
    std::printf("]}\n");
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

    g_settings = LoadSettings();

    int argumentCount = 0;
    LPWSTR* arguments = CommandLineToArgvW(GetCommandLineW(), &argumentCount);
    bool benchmark = false;
    bool snapshot = false;
    bool imeInfo = false;
    bool detect = false;
    bool convDiag = false;
    bool paceDiag = false;
    bool quotaDiag = false;
    bool localRecords = false;
    ai::ConversationPeriod diagPeriod = ai::ConversationPeriod::Today;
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
        } else if (argument == L"--ime-info") {
            imeInfo = true;
        } else if (argument == L"--detect") {
            detect = true;
        } else if (argument == L"--conversation-diagnose") {
            convDiag = true;
        } else if (argument == L"--pace-diagnose") {
            paceDiag = true;
        } else if (argument == L"--quota-diagnose") {
            quotaDiag = true;
        } else if (argument == L"--local-records") {
            localRecords = true;
        } else if (argument == L"--period" && i + 1 < argumentCount) {
            const std::wstring p = arguments[i + 1];
            if (p == L"week") diagPeriod = ai::ConversationPeriod::Week;
        } else if (argument == L"--version") {
            return RunVersion();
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
    if (imeInfo) return RunImeInfo();
    if (detect) return RunDetect();
    if (convDiag) return RunConversationDiagnose(diagPeriod, localRecords);
    if (paceDiag) return RunPaceDiagnose(localRecords);
    if (quotaDiag) return RunQuotaDiagnose();

    EnablePerMonitorDpi();

    g_instanceMutex = CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
    if (g_instanceMutex && GetLastError() == ERROR_ALREADY_EXISTS) {
        if (HWND existing = FindWindowW(kStripWindowClass, nullptr)) {
            PostMessageW(existing, kShowMessage, 0, 0);
        }
        return 0;
    }

    if (!CreateHostWindow(instance)) return 1;
    if (!g_app.strip.Create(instance, StripConfigFromSettings(g_settings))) {
        MessageBoxW(nullptr, L"悬浮框窗口创建失败。", L"PulseBar", MB_ICONERROR);
        return 1;
    }
    g_app.strip.onSample = [](const Sample& sample) { SetTrayTip(TooltipText(sample)); };
    g_app.strip.onContextMenu = [](POINT point) { ShowTrayMenu(point); };
    g_app.strip.onOpenPanel = []() { g_app.panel.ShowPanelAboveTaskbar(); };
    g_app.strip.onPositionChanged = [](int x, int y) {
        g_settings.hasFloatPos = true;
        g_settings.floatX = x;
        g_settings.floatY = y;
        SaveSettings(g_settings);
    };

    g_app.cores = static_cast<int>(GetActiveProcessorCount(ALL_PROCESSOR_GROUPS));
    g_app.processorName = ProcessorName();
    g_app.gpuName = GpuAdapterName();

    g_app.panel.Create(instance, false, L"PulseBar");
    g_app.panel.paint = [](HDC dc, int width, int height) {
        if (g_app.activePage == DashboardPage::Ai) {
            PaintAiDashboard(dc, width, height, false, CurrentAiSnapshot(), g_app.aiPeriod);
        } else {
            PaintDashboard(dc, width, height, false, BuildDashboardData());
            PaintDashboardTabs(dc, width, DashboardPage::System);
        }
    };
    g_app.panel.onClick = [](int x, int y) { HandleDashboardClick(g_app.panel, x, y); };
    g_app.window.Create(instance, true, L"PulseBar");
    g_app.window.paint = [](HDC dc, int width, int height) {
        if (g_app.activePage == DashboardPage::Ai) {
            PaintAiDashboard(dc, width, height, true, CurrentAiSnapshot(), g_app.aiPeriod);
        } else {
            PaintDashboard(dc, width, height, true, BuildDashboardData());
            PaintDashboardTabs(dc, width, DashboardPage::System);
        }
    };
    g_app.window.onClick = [](int x, int y) { HandleDashboardClick(g_app.window, x, y); };
    g_app.settings.Create(instance, g_host);
    g_app.settings.onSave = [](const Settings& settings) {
        g_settings = settings;
        ApplySettings();
        PollFullscreen();
    };

    if (!AddTrayIcon()) {
        MessageBoxW(nullptr, L"托盘图标创建失败。", L"PulseBar", MB_ICONERROR);
    }

    g_app.caps.Apply(g_settings);
    if (!g_app.caps.Start() && g_app.caps.lowIntegrity()) {
        MessageBoxW(nullptr,
                    L"当前以受限权限运行，Caps Lock 增强已停用（注入的按键会被系统丢弃）。",
                    L"PulseBar", MB_ICONINFORMATION);
    }

    SetTimer(g_host, kFullscreenTimer, 2000, nullptr);
    PollFullscreen();
    RefreshTooltip();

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

    if (g_host) KillTimer(g_host, kFullscreenTimer);
    g_app.caps.Stop();

    if (g_app.trayAdded) Shell_NotifyIconW(NIM_DELETE, &g_app.tray);
    if (g_app.icon) DestroyIcon(g_app.icon);
    g_app.panel.Destroy();
    g_app.window.Destroy();
    g_app.strip.Destroy();
    if (g_host) DestroyWindow(g_host);
    if (g_app.wake) CloseHandle(g_app.wake);
    if (g_instanceMutex) CloseHandle(g_instanceMutex);
    return 0;
}
