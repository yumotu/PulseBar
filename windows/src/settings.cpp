#include "settings.h"

#include <cstddef>

namespace pulsebar {
namespace {

constexpr wchar_t kKeyPath[] = L"Software\\PulseBar";

DWORD ReadDword(const wchar_t* name, DWORD fallback) {
    DWORD value = fallback;
    DWORD size = sizeof(value);
    const LONG status = RegGetValueW(HKEY_CURRENT_USER, kKeyPath, name, RRF_RT_REG_DWORD, nullptr,
                                     &value, &size);
    return status == ERROR_SUCCESS ? value : fallback;
}

void WriteDword(const wchar_t* name, DWORD value) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kKeyPath, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
        return;
    }
    RegSetValueExW(key, name, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&value), sizeof(value));
    RegCloseKey(key);
}

DWORD Clamp(DWORD value, DWORD low, DWORD high, DWORD fallback) {
    if (value < low || value > high) return fallback;
    return value;
}

}  // namespace

Settings LoadSettings() {
    Settings settings;
    settings.capsEnabled = ReadDword(L"CapsEnabled", 1) != 0;
    settings.holdThresholdMs = static_cast<int>(Clamp(ReadDword(L"HoldThresholdMs", 300), 120, 900, 300));
    settings.tap = static_cast<TapAction>(Clamp(ReadDword(L"TapAction", 0), 0, 1, 0));
    settings.hold = static_cast<HoldAction>(Clamp(ReadDword(L"HoldAction", 0), 0, 1, 0));
    settings.tapTurnsOffCaps = ReadDword(L"TapTurnsOffCaps", 1) != 0;
    settings.ime = static_cast<ImeMethod>(Clamp(ReadDword(L"ImeMethod", 0), 0, 5, 0));
    settings.pauseOnFullscreen = ReadDword(L"PauseOnFullscreen", 1) != 0;
    return settings;
}

void SaveSettings(const Settings& settings) {
    WriteDword(L"CapsEnabled", settings.capsEnabled ? 1u : 0u);
    WriteDword(L"HoldThresholdMs", static_cast<DWORD>(settings.holdThresholdMs));
    WriteDword(L"TapAction", static_cast<DWORD>(settings.tap));
    WriteDword(L"HoldAction", static_cast<DWORD>(settings.hold));
    WriteDword(L"TapTurnsOffCaps", settings.tapTurnsOffCaps ? 1u : 0u);
    WriteDword(L"ImeMethod", static_cast<DWORD>(settings.ime));
    WriteDword(L"PauseOnFullscreen", settings.pauseOnFullscreen ? 1u : 0u);
}

const wchar_t* ImeMethodName(ImeMethod method) {
    switch (method) {
        case ImeMethod::Shift:
            return L"Shift";
        case ImeMethod::CtrlTap:
            return L"Ctrl";
        case ImeMethod::CtrlSpace:
            return L"Ctrl+空格";
        case ImeMethod::WinSpace:
            return L"Win+空格";
        case ImeMethod::Layout:
            return L"键盘布局";
        case ImeMethod::Auto:
        default:
            return L"自动";
    }
}

}  // namespace pulsebar
