#pragma once

namespace pulsebar {

// True when Windows reports a Direct3D fullscreen app or presentation mode.
// Uses SHQueryUserNotificationState, which is what games and media players set.
bool QueryFullscreen();

}  // namespace pulsebar
