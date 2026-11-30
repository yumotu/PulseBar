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

}  // namespace pulsebar
