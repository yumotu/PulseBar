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

}  // namespace pulsebar
