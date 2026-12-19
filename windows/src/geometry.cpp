#include "geometry.h"

namespace pulsebar {

bool isHorizontalTaskbar(const Rect& taskbar) {
    if (taskbar.empty()) return false;
    return taskbar.width() > taskbar.height();
}

bool computeStripRect(const Rect& taskbar, const Rect& tray, int wantedWidth, int stripHeight,
                      Rect* out) {
    if (!out) return false;
    if (!isHorizontalTaskbar(taskbar)) return false;
    if (wantedWidth <= 0 || stripHeight <= 0) return false;
    if (stripHeight > taskbar.height()) return false;

    int anchor = tray.empty() ? taskbar.right : tray.left;
    if (anchor <= taskbar.left || anchor > taskbar.right) anchor = taskbar.right;

    int left = anchor - wantedWidth;
    if (left < taskbar.left) left = taskbar.left;
    if (left + wantedWidth > taskbar.right) return false;

    const int top = taskbar.top + (taskbar.height() - stripHeight) / 2;
    *out = Rect{left, top, left + wantedWidth, top + stripHeight};
    return true;
}

Rect clampFloatingRect(const Rect& candidate, const Rect& workArea, int snapThreshold) {
    const int width = candidate.width() > 0 ? candidate.width() : 0;
    const int height = candidate.height() > 0 ? candidate.height() : 0;
    if (workArea.empty()) return candidate;

    int left = candidate.left;
    int top = candidate.top;

    if (snapThreshold > 0) {
        if (left >= workArea.left - snapThreshold && left <= workArea.left + snapThreshold) {
            left = workArea.left;
        } else if (left + width >= workArea.right - snapThreshold &&
                   left + width <= workArea.right + snapThreshold) {
            left = workArea.right - width;
        }
        if (top >= workArea.top - snapThreshold && top <= workArea.top + snapThreshold) {
            top = workArea.top;
        } else if (top + height >= workArea.bottom - snapThreshold &&
                   top + height <= workArea.bottom + snapThreshold) {
            top = workArea.bottom - height;
        }
    }

    if (left + width > workArea.right) left = workArea.right - width;
    if (left < workArea.left) left = workArea.left;
    if (top + height > workArea.bottom) top = workArea.bottom - height;
    if (top < workArea.top) top = workArea.top;

    return Rect{left, top, left + width, top + height};
}

Rect defaultFloatingRect(const Rect& workArea, int width, int height, int margin) {
    const int safeW = width > 0 ? width : 0;
    const int safeH = height > 0 ? height : 0;
    const int safeMargin = margin > 0 ? margin : 0;
    return clampFloatingRect(
        Rect{workArea.right - safeW - safeMargin, workArea.bottom - safeH - safeMargin,
             workArea.right - safeMargin, workArea.bottom - safeMargin},
        workArea, 0);
}

}  // namespace pulsebar
