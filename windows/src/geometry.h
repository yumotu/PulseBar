#pragma once

namespace pulsebar {

struct Rect {
    int left = 0;
    int top = 0;
    int right = 0;
    int bottom = 0;

    int width() const { return right - left; }
    int height() const { return bottom - top; }
    bool empty() const { return right <= left || bottom <= top; }
};

bool isHorizontalTaskbar(const Rect& taskbar);

// Anchors the strip to the left of the notification area and centres it in the
// taskbar. v0.1 supports only a horizontal, bottom taskbar; anything else (top,
// left, right, or an off-screen auto-hidden bar) returns false and the caller
// keeps the strip hidden instead of guessing a position.
bool computeStripRect(const Rect& taskbar, const Rect& tray, int wantedWidth, int stripHeight,
                      Rect* out);

// Clamps a floating widget rectangle so it stays completely inside `workArea`
// and optionally snaps edges within `snapThreshold` pixels to the nearest edge.
Rect clampFloatingRect(const Rect& candidate, const Rect& workArea, int snapThreshold = 0);

// Default resting position for the floating widget: bottom-right corner of the
// work area with `margin` pixels of breathing room.
Rect defaultFloatingRect(const Rect& workArea, int width, int height, int margin);

}  // namespace pulsebar
