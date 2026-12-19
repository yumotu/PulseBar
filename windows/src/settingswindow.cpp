#include "settingswindow.h"

#include <cstdlib>
#include <string>

#include "autostart.h"
#include "settings.h"

namespace pulsebar {
namespace {

constexpr wchar_t kClassName[] = L"PulseBar.Settings";
constexpr int kIdSave = 2001;
constexpr int kIdCancel = 2002;
constexpr int kWidth = 470;
constexpr int kHeight = 520;

HWND MakeControl(HWND parent, const wchar_t* type, const wchar_t* text, DWORD style, int x, int y,
                 int width, int height, int id) {
    return CreateWindowExW(0, type, text, WS_CHILD | WS_VISIBLE | style, x, y, width, height, parent,
                           reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),
                           reinterpret_cast<HINSTANCE>(GetWindowLongPtrW(parent, GWLP_HINSTANCE)),
                           nullptr);
}

}  // namespace

SettingsWindow::~SettingsWindow() {
    if (font_) DeleteObject(font_);
}

bool SettingsWindow::Create(HINSTANCE instance, HWND owner) {
    owner_ = owner;
    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.lpfnWndProc = &SettingsWindow::Proc;
    windowClass.hInstance = instance;
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.lpszClassName = kClassName;
    windowClass.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    if (!RegisterClassExW(&windowClass) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return false;
    }

    RECT frame{0, 0, kWidth, kHeight};
    AdjustWindowRectEx(&frame, WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU, FALSE, 0);
    hwnd_ = CreateWindowExW(WS_EX_TOOLWINDOW, kClassName, L"PulseBar 设置",
                            WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU, CW_USEDEFAULT, CW_USEDEFAULT,
                            frame.right - frame.left, frame.bottom - frame.top, owner, nullptr,
                            instance, this);
    if (!hwnd_) return false;
    SetWindowLongPtrW(hwnd_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    BuildControls();
    return true;
}

void SettingsWindow::BuildControls() {
    font_ = static_cast<HFONT>(GetStockObject(DEFAULT_GUI_FONT));
    capsCheck_ = MakeControl(hwnd_, L"BUTTON", L"启用 Caps Lock 增强（点按切中英文，长按切大写）",
                             BS_AUTOCHECKBOX, 16, 16, kWidth - 32, 22, 3001);
    MakeControl(hwnd_, L"STATIC", L"长按阈值（120–900 毫秒）", SS_LEFT, 16, 52, 220, 20, 0);
    thresholdEdit_ = MakeControl(hwnd_, L"EDIT", L"300", ES_NUMBER | WS_BORDER, 250, 50, 80, 24,
                                 3002);
    MakeControl(hwnd_, L"STATIC", L"毫秒", SS_LEFT, 338, 52, 60, 20, 0);

    MakeControl(hwnd_, L"STATIC", L"点按动作", SS_LEFT, 16, 92, 120, 20, 0);
    tapCombo_ = MakeControl(hwnd_, L"COMBOBOX", L"", CBS_DROPDOWNLIST | WS_VSCROLL, 150, 88, 260,
                            200, 3003);
    MakeControl(hwnd_, L"STATIC", L"长按动作", SS_LEFT, 16, 126, 120, 20, 0);
    holdCombo_ = MakeControl(hwnd_, L"COMBOBOX", L"", CBS_DROPDOWNLIST | WS_VSCROLL, 150, 122, 260,
                             200, 3004);
    MakeControl(hwnd_, L"STATIC", L"中英文切换方式", SS_LEFT, 16, 160, 130, 20, 0);
    imeCombo_ = MakeControl(hwnd_, L"COMBOBOX", L"", CBS_DROPDOWNLIST | WS_VSCROLL, 150, 156, 260,
                            220, 3005);

    SendMessageW(tapCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"切换中英文"));
    SendMessageW(tapCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"开关大写锁定"));
    SendMessageW(holdCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"开关大写锁定"));
    SendMessageW(holdCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"切换中英文"));
    for (int i = 0; i <= 5; ++i) {
        SendMessageW(imeCombo_, CB_ADDSTRING, 0,
                     reinterpret_cast<LPARAM>(ImeMethodName(static_cast<ImeMethod>(i))));
    }

    MakeControl(hwnd_, L"STATIC", L"监控", SS_LEFT, 16, 206, 120, 20, 0);
    fullscreenCheck_ = MakeControl(hwnd_, L"BUTTON", L"全屏游戏或演示模式时暂停采集", BS_AUTOCHECKBOX,
                                   16, 230, kWidth - 32, 22, 3006);
    autostartCheck_ = MakeControl(hwnd_, L"BUTTON", L"开机自动启动（写入当前用户启动项）",
                                  BS_AUTOCHECKBOX, 16, 258, kWidth - 32, 22, 3007);

    MakeControl(hwnd_, L"STATIC", L"悬浮框", SS_LEFT, 16, 294, 120, 20, 0);
    floatingModeCheck_ = MakeControl(hwnd_, L"BUTTON", L"使用可拖动悬浮框（关闭则停靠任务栏）",
                                     BS_AUTOCHECKBOX, 16, 318, kWidth - 32, 22, 3008);
    floatLockedCheck_ = MakeControl(hwnd_, L"BUTTON", L"锁定悬浮框位置（防止误拖动）",
                                    BS_AUTOCHECKBOX, 16, 344, kWidth - 32, 22, 3009);
    floatTopmostCheck_ = MakeControl(hwnd_, L"BUTTON", L"悬浮框始终置顶",
                                     BS_AUTOCHECKBOX, 16, 370, 200, 22, 3010);
    floatGpuCheck_ = MakeControl(hwnd_, L"BUTTON", L"悬浮框显示 GPU",
                                 BS_AUTOCHECKBOX, 220, 370, 200, 22, 3011);
    MakeControl(hwnd_, L"STATIC", L"悬浮框不透明度", SS_LEFT, 16, 404, 130, 20, 0);
    floatOpacityCombo_ = MakeControl(hwnd_, L"COMBOBOX", L"", CBS_DROPDOWNLIST | WS_VSCROLL,
                                     150, 400, 120, 160, 3012);
    SendMessageW(floatOpacityCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"70%"));
    SendMessageW(floatOpacityCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"85%"));
    SendMessageW(floatOpacityCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"95%"));
    SendMessageW(floatOpacityCombo_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"100%"));

    MakeControl(hwnd_, L"BUTTON", L"保存", BS_DEFPUSHBUTTON, kWidth - 200, 456, 84, 28, kIdSave);
    MakeControl(hwnd_, L"BUTTON", L"取消", BS_PUSHBUTTON, kWidth - 104, 456, 84, 28, kIdCancel);

    for (HWND control : {capsCheck_, thresholdEdit_, tapCombo_, holdCombo_, imeCombo_,
                         fullscreenCheck_, autostartCheck_, floatingModeCheck_,
                         floatLockedCheck_, floatTopmostCheck_, floatGpuCheck_,
                         floatOpacityCombo_}) {
        SendMessageW(control, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
    }
    EnumChildWindows(
        hwnd_,
        [](HWND child, LPARAM font) -> BOOL {
            SendMessageW(child, WM_SETFONT, static_cast<WPARAM>(font), TRUE);
            return TRUE;
        },
        reinterpret_cast<LPARAM>(font_));

    LoadValues();
}

void SettingsWindow::LoadValues() {
    const Settings settings = LoadSettings();
    SendMessageW(capsCheck_, BM_SETCHECK, settings.capsEnabled ? BST_CHECKED : BST_UNCHECKED, 0);
    SetWindowTextW(thresholdEdit_, std::to_wstring(settings.holdThresholdMs).c_str());
    SendMessageW(tapCombo_, CB_SETCURSEL, static_cast<WPARAM>(settings.tap), 0);
    SendMessageW(holdCombo_, CB_SETCURSEL, static_cast<WPARAM>(settings.hold), 0);
    SendMessageW(imeCombo_, CB_SETCURSEL, static_cast<WPARAM>(settings.ime), 0);
    SendMessageW(fullscreenCheck_, BM_SETCHECK,
                 settings.pauseOnFullscreen ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(autostartCheck_, BM_SETCHECK, AutostartEnabled() ? BST_CHECKED : BST_UNCHECKED, 0);

    SendMessageW(floatingModeCheck_, BM_SETCHECK,
                 settings.floatingMode ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(floatLockedCheck_, BM_SETCHECK,
                 settings.floatLocked ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(floatTopmostCheck_, BM_SETCHECK,
                 settings.floatTopmost ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(floatGpuCheck_, BM_SETCHECK,
                 settings.floatShowGpu ? BST_CHECKED : BST_UNCHECKED, 0);
    int opIndex = 2;  // 95%
    if (settings.floatOpacity <= 75) {
        opIndex = 0;
    } else if (settings.floatOpacity <= 90) {
        opIndex = 1;
    } else if (settings.floatOpacity >= 98) {
        opIndex = 3;
    }
    SendMessageW(floatOpacityCombo_, CB_SETCURSEL, static_cast<WPARAM>(opIndex), 0);
}

void SettingsWindow::SaveAndClose() {
    Settings settings = LoadSettings();
    settings.capsEnabled = SendMessageW(capsCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;

    wchar_t buffer[16] = {};
    GetWindowTextW(thresholdEdit_, buffer, 16);
    int threshold = _wtoi(buffer);
    if (threshold < 120) threshold = 120;
    if (threshold > 900) threshold = 900;
    settings.holdThresholdMs = threshold;

    settings.tap = static_cast<TapAction>(SendMessageW(tapCombo_, CB_GETCURSEL, 0, 0));
    settings.hold = static_cast<HoldAction>(SendMessageW(holdCombo_, CB_GETCURSEL, 0, 0));
    settings.ime = static_cast<ImeMethod>(SendMessageW(imeCombo_, CB_GETCURSEL, 0, 0));
    settings.pauseOnFullscreen =
        SendMessageW(fullscreenCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;

    settings.floatingMode =
        SendMessageW(floatingModeCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    settings.floatLocked =
        SendMessageW(floatLockedCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    settings.floatTopmost =
        SendMessageW(floatTopmostCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    settings.floatShowGpu =
        SendMessageW(floatGpuCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    static constexpr int kOpacityValues[4] = {70, 85, 95, 100};
    const int opSel = static_cast<int>(SendMessageW(floatOpacityCombo_, CB_GETCURSEL, 0, 0));
    if (opSel >= 0 && opSel < 4) settings.floatOpacity = kOpacityValues[opSel];

    const bool autostart = SendMessageW(autostartCheck_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    SetAutostart(autostart);

    if (onSave) onSave(settings);
    ShowWindow(hwnd_, SW_HIDE);
}

void SettingsWindow::Show() {
    if (!hwnd_) return;
    LoadValues();
    ShowWindow(hwnd_, SW_SHOW);
    SetForegroundWindow(hwnd_);
}

LRESULT CALLBACK SettingsWindow::Proc(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
    if (message == WM_NCCREATE) {
        auto* create = reinterpret_cast<CREATESTRUCTW*>(lParam);
        auto* self = static_cast<SettingsWindow*>(create->lpCreateParams);
        SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self) self->hwnd_ = window;
    }
    auto* self = reinterpret_cast<SettingsWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self) return self->Handle(message, wParam, lParam);
    return DefWindowProcW(window, message, wParam, lParam);
}

LRESULT SettingsWindow::Handle(UINT message, WPARAM wParam, LPARAM lParam) {
    (void)lParam;
    switch (message) {
        case WM_COMMAND: {
            const int id = LOWORD(wParam);
            if (id == kIdSave) {
                SaveAndClose();
                return 0;
            }
            if (id == kIdCancel) {
                ShowWindow(hwnd_, SW_HIDE);
                return 0;
            }
            return 0;
        }
        case WM_CLOSE:
            ShowWindow(hwnd_, SW_HIDE);
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd_, message, wParam, lParam);
}

}  // namespace pulsebar
