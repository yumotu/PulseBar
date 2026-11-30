#pragma once

#include <windows.h>

#include <string>

#include "layout.h"

namespace pulsebar {

struct Theme {
    bool light = true;
    COLORREF background = RGB(255, 255, 255);
    COLORREF text = RGB(34, 34, 34);
    COLORREF muted = RGB(112, 112, 112);
    COLORREF border = RGB(0, 0, 0);
};

Theme CurrentTheme();
COLORREF Blend(COLORREF foreground, COLORREF background, double alpha);
RECT ToRect(const LayoutRect& rect);

class Fonts {
public:
    Fonts();
    ~Fonts();
    void SetDpi(int dpi);

    HFONT title() const { return title_; }
    HFONT body() const { return body_; }
    HFONT small() const { return small_; }
    HFONT number() const { return number_; }
    HFONT numberSmall() const { return numberSmall_; }

private:
    void Rebuild();
    int dpi_ = 96;
    HFONT title_ = nullptr;
    HFONT body_ = nullptr;
    HFONT small_ = nullptr;
    HFONT number_ = nullptr;
    HFONT numberSmall_ = nullptr;
};

void FillRounded(HDC dc, const RECT& rect, int radius, COLORREF fill, COLORREF border);
void DrawTextBlock(HDC dc, const std::wstring& text, const RECT& rect, HFONT font, COLORREF color,
                   UINT format);
void DrawTrend(HDC dc, const RECT& rect, const double* values, int count, double maximum,
               COLORREF tint);

}  // namespace pulsebar
