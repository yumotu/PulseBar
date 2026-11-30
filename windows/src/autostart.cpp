#include "autostart.h"

#include <string>

#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace pulsebar {
namespace {

constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kApprovedKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run";
constexpr wchar_t kValueName[] = L"PulseBar";

std::wstring ExecutablePath() {
    wchar_t path[MAX_PATH] = {};
    const DWORD length = GetModuleFileNameW(nullptr, path, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) return {};
    return path;
}

}  // namespace

bool AutostartEnabled() {
    wchar_t buffer[512] = {};
    DWORD size = sizeof(buffer);
    const LONG status = RegGetValueW(HKEY_CURRENT_USER, kRunKey, kValueName, RRF_RT_REG_SZ, nullptr,
                                     buffer, &size);
    return status == ERROR_SUCCESS && buffer[0] != 0;
}

void SetAutostart(bool enabled) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key,
                        nullptr) == ERROR_SUCCESS) {
        if (enabled) {
            const std::wstring executable = ExecutablePath();
            if (!executable.empty()) {
                const std::wstring command = L"\"" + executable + L"\" --tray";
                RegSetValueExW(key, kValueName, 0, REG_SZ,
                               reinterpret_cast<const BYTE*>(command.c_str()),
                               static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
            }
        } else {
            RegDeleteValueW(key, kValueName);
        }
        RegCloseKey(key);
    }

    if (!enabled) {
        // Task Manager keeps its own enable/disable record; drop it so the two
        // places do not disagree after the user turns autostart off.
        HKEY approved = nullptr;
        if (RegOpenKeyExW(HKEY_CURRENT_USER, kApprovedKey, 0, KEY_SET_VALUE, &approved) ==
            ERROR_SUCCESS) {
            RegDeleteValueW(approved, kValueName);
            RegCloseKey(approved);
        }
    }
}

}  // namespace pulsebar
