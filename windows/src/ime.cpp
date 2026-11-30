#include "ime.h"

#include <cstdlib>
#include <cwchar>
#include <vector>

namespace pulsebar {
namespace {

constexpr wchar_t kPinyinPath[] = L"Software\\Microsoft\\InputMethod\\Settings\\CHS";
constexpr wchar_t kPinyinValue[] = L"English Switch Key";

constexpr WORD kLShift = 0xA0;
constexpr WORD kLCtrl = 0xA2;
constexpr WORD kLWin = 0x5B;
constexpr WORD kSpace = 0x20;
constexpr WORD kCapital = 0x14;

void SendKey(WORD virtualKey, bool up) {
    INPUT input{};
    input.type = INPUT_KEYBOARD;
    input.ki.wVk = virtualKey;
    input.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
    input.ki.dwExtraInfo = kInjectionTag;
    SendInput(1, &input, sizeof(INPUT));
}

void Tap(WORD virtualKey, DWORD holdMs) {
    SendKey(virtualKey, false);
    Sleep(holdMs);
    SendKey(virtualKey, true);
}

// Swaps the keyboard layout of the foreground window. No hotkey involved, so it
// works even when the IME has its switch key set to "none".
bool SwitchByLayout() {
    HWND foreground = GetForegroundWindow();
    if (!foreground) return false;

    DWORD processId = 0;
    const DWORD threadId = GetWindowThreadProcessId(foreground, &processId);
    const HKL current = GetKeyboardLayout(threadId);

    HKL layouts[16] = {};
    const int count = GetKeyboardLayoutList(16, layouts);
    if (count <= 1) return false;

    HKL next = nullptr;
    for (int i = 0; i < count; ++i) {
        if (layouts[i] != current) {
            next = layouts[i];
            break;
        }
    }
    if (!next) return false;

    return PostMessageW(foreground, WM_INPUTLANGCHANGEREQUEST, 0,
                        reinterpret_cast<LPARAM>(next)) != FALSE;
}

}  // namespace

bool IsLowIntegrityProcess() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return false;

    DWORD size = 0;
    GetTokenInformation(token, TokenIntegrityLevel, nullptr, 0, &size);
    bool low = false;
    if (size > 0) {
        std::vector<unsigned char> buffer(size);
        if (GetTokenInformation(token, TokenIntegrityLevel, buffer.data(), size, &size)) {
            auto* label = reinterpret_cast<TOKEN_MANDATORY_LABEL*>(buffer.data());
            if (label->Label.Sid) {
                const DWORD count = *GetSidSubAuthorityCount(label->Label.Sid);
                if (count > 0) {
                    const DWORD* rid = GetSidSubAuthority(label->Label.Sid, count - 1);
                    if (rid) low = *rid < SECURITY_MANDATORY_MEDIUM_RID;
                }
            }
        }
    }
    CloseHandle(token);
    return low;
}

bool CapsLockOn() { return (GetKeyState(VK_CAPITAL) & 0x0001) != 0; }

bool ToggleCapsLock() {
    INPUT inputs[2] = {};
    inputs[0].type = INPUT_KEYBOARD;
    inputs[0].ki.wVk = kCapital;
    inputs[0].ki.dwExtraInfo = kInjectionTag;
    inputs[1].type = INPUT_KEYBOARD;
    inputs[1].ki.wVk = kCapital;
    inputs[1].ki.dwFlags = KEYEVENTF_KEYUP;
    inputs[1].ki.dwExtraInfo = kInjectionTag;

    if (SendInput(2, inputs, sizeof(INPUT)) == 2) return true;

    // Some environments drop SendInput while still honouring the legacy call.
    keybd_event(static_cast<BYTE>(kCapital), 0x3A, 0, 0);
    keybd_event(static_cast<BYTE>(kCapital), 0x3A, KEYEVENTF_KEYUP, 0);
    return false;
}

int PinyinSwitchKey() {
    wchar_t text[32] = {};
    DWORD textSize = sizeof(text);
    if (RegGetValueW(HKEY_CURRENT_USER, kPinyinPath, kPinyinValue, RRF_RT_REG_SZ, nullptr, text,
                     &textSize) == ERROR_SUCCESS) {
        wchar_t* end = nullptr;
        const long value = wcstol(text, &end, 10);
        if (end != text) return static_cast<int>(value);
        return -1;
    }

    DWORD number = 0;
    DWORD numberSize = sizeof(number);
    if (RegGetValueW(HKEY_CURRENT_USER, kPinyinPath, kPinyinValue, RRF_RT_REG_DWORD, nullptr,
                     &number, &numberSize) == ERROR_SUCCESS) {
        return static_cast<int>(number);
    }
    return -1;
}

int KeyboardLayoutCount() {
    HKL layouts[16] = {};
    const int count = GetKeyboardLayoutList(16, layouts);
    return count > 0 ? count : 1;
}

ImeMethod ResolveImeMethod(ImeMethod requested) {
    if (requested != ImeMethod::Auto) return requested;

    switch (PinyinSwitchKey()) {
        case 0:
            return ImeMethod::Shift;
        case 1:
            return ImeMethod::CtrlTap;
        case 2:
            // "None" means no single key switches the IME; swapping the layout is
            // the only method that does not depend on a hotkey.
            return KeyboardLayoutCount() > 1 ? ImeMethod::Layout : ImeMethod::CtrlSpace;
        default:
            return ImeMethod::Shift;
    }
}

bool SwitchInputMethod(ImeMethod method) {
    switch (ResolveImeMethod(method)) {
        case ImeMethod::CtrlTap:
            Tap(kLCtrl, 16);
            return true;

        case ImeMethod::CtrlSpace:
            SendKey(kLCtrl, false);
            Sleep(10);
            SendKey(kSpace, false);
            Sleep(10);
            SendKey(kSpace, true);
            Sleep(10);
            SendKey(kLCtrl, true);
            return true;

        case ImeMethod::WinSpace:
            SendKey(kLWin, false);
            Sleep(10);
            SendKey(kSpace, false);
            Sleep(10);
            SendKey(kSpace, true);
            Sleep(10);
            SendKey(kLWin, true);
            return true;

        case ImeMethod::Layout:
            return SwitchByLayout();

        case ImeMethod::Shift:
        case ImeMethod::Auto:
        default:
            Tap(kLShift, 14);
            return true;
    }
}

}  // namespace pulsebar
