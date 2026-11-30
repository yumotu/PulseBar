#pragma once

namespace pulsebar {

struct LayoutRect {
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;

    int right() const { return x + w; }
    int bottom() const { return y + h; }
    bool empty() const { return w <= 0 || h <= 0; }
    bool contains(int px, int py) const {
        return px >= x && px < x + w && py >= y && py < y + h;
    }
};

// Geometry for the two dashboard surfaces. Pure integer math, no Win32, so the
// same rules can be asserted on any platform.
//   panel:  424 x ~700, single column, ranking occupies the lower half
//   window: 1024 x 680, two columns, ranking is a fixed right rail
struct DashboardLayout {
    LayoutRect header;
    LayoutRect cards[4];
    LayoutRect network;
    LayoutRect machine;
    LayoutRect ranking;
    LayoutRect footer;
};

// scale = dpi / 96; paddings, gaps and card minimums scale with it.
DashboardLayout ComputePanelLayout(int width, int height, double scale = 1.0);
DashboardLayout ComputeWindowLayout(int width, int height, double scale = 1.0);

}  // namespace pulsebar
