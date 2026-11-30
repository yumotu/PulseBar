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

#include "settings.h"

namespace pulsebar {

// Every injected key carries this signature so our own hook lets it through
// instead of swallowing the switch it just performed.
constexpr ULONG_PTR kInjectionTag = 0x4D414343;  // 'MACC'

bool IsLowIntegrityProcess();
bool CapsLockOn();
bool ToggleCapsLock();

int PinyinSwitchKey();  // 0 = Shift, 1 = Ctrl, 2 = none, -1 = unreadable
int KeyboardLayoutCount();
ImeMethod ResolveImeMethod(ImeMethod requested);

// Returns true when a switch was attempted and the injection succeeded.
bool SwitchInputMethod(ImeMethod method);

}  // namespace pulsebar
