#include "fullscreen.h"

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

// Declared locally and loaded dynamically: the symbol lives in shell32 but has
// moved between SDK headers, and a missing declaration must not break the build.
enum QueryState : int {
    kNotPresent = 1,
    kBusy = 2,
    kD3DFullScreen = 3,
    kPresentationMode = 4,
    kAcceptsNotifications = 5,
    kQuietTime = 6,
    kApp = 7,
};

using ShQueryUserNotificationStateFn = HRESULT(WINAPI*)(int*);

ShQueryUserNotificationStateFn LoadQuery() {
    static const ShQueryUserNotificationStateFn function = [] {
        HMODULE shell = GetModuleHandleW(L"shell32.dll");
        if (!shell) shell = LoadLibraryW(L"shell32.dll");
        if (!shell) return static_cast<ShQueryUserNotificationStateFn>(nullptr);
        return reinterpret_cast<ShQueryUserNotificationStateFn>(
            GetProcAddress(shell, "SHQueryUserNotificationState"));
    }();
    return function;
}

}  // namespace

bool QueryFullscreen() {
    const ShQueryUserNotificationStateFn query = LoadQuery();
    if (!query) return false;

    int state = 0;
    if (FAILED(query(&state))) return false;
    return state == kD3DFullScreen || state == kPresentationMode;
}

}  // namespace pulsebar
