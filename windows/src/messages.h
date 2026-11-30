#pragma once
#include <windows.h>

// Window messages shared between the app entry point and the strip window.
namespace pulsebar {
constexpr UINT kSampleMessage = WM_APP + 1;  // a new sample was published
constexpr UINT kShowMessage = WM_APP + 2;    // another instance asked us to show
constexpr UINT kTrayMessage = WM_APP + 3;    // tray icon callback
}  // namespace pulsebar
