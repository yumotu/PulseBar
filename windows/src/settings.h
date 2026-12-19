#pragma once

#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WINVER
#define WINVER 0x0A00
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace pulsebar {

enum class TapAction { SwitchIme = 0, ToggleCaps = 1 };
enum class HoldAction { ToggleCaps = 0, SwitchIme = 1 };
enum class ImeMethod { Auto = 0, Shift = 1, CtrlTap = 2, CtrlSpace = 3, WinSpace = 4, Layout = 5 };

struct Settings {
    bool capsEnabled = true;
    int holdThresholdMs = 300;
    TapAction tap = TapAction::SwitchIme;
    HoldAction hold = HoldAction::ToggleCaps;
    bool tapTurnsOffCaps = true;
    ImeMethod ime = ImeMethod::Auto;
    bool pauseOnFullscreen = true;

    // v1.6.1 floating widget options
    bool floatingMode = true;
    bool floatLocked = false;
    bool floatTopmost = true;
    bool floatShowGpu = true;
    int floatOpacity = 95;  // 50..100
    bool hasFloatPos = false;
    int floatX = 0;
    int floatY = 0;
};

Settings LoadSettings();
void SaveSettings(const Settings& settings);

const wchar_t* ImeMethodName(ImeMethod method);

}  // namespace pulsebar
