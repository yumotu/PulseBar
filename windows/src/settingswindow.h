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

#include <functional>

#include "settings.h"

namespace pulsebar {

// Small native settings sheet: native controls, no custom drawing, so it stays
// legible under magnification, high contrast and screen readers.
class SettingsWindow {
public:
    ~SettingsWindow();

    bool Create(HINSTANCE instance, HWND owner);
    void Show();

    std::function<void(const Settings&)> onSave;

private:
    static LRESULT CALLBACK Proc(HWND window, UINT message, WPARAM wParam, LPARAM lParam);
    LRESULT Handle(UINT message, WPARAM wParam, LPARAM lParam);
    void BuildControls();
    void LoadValues();
    void SaveAndClose();

    HWND hwnd_ = nullptr;
    HWND owner_ = nullptr;
    HFONT font_ = nullptr;
    HWND capsCheck_ = nullptr;
    HWND thresholdEdit_ = nullptr;
    HWND tapCombo_ = nullptr;
    HWND holdCombo_ = nullptr;
    HWND imeCombo_ = nullptr;
    HWND fullscreenCheck_ = nullptr;
    HWND autostartCheck_ = nullptr;
    HWND floatingModeCheck_ = nullptr;
    HWND floatLockedCheck_ = nullptr;
    HWND floatTopmostCheck_ = nullptr;
    HWND floatGpuCheck_ = nullptr;
    HWND floatOpacityCombo_ = nullptr;
};

}  // namespace pulsebar
