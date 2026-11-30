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

    // "small" is a macro in rpcndr.h, hence "caption".
    HFONT title() const { return title_; }
    HFONT body() const { return body_; }
    HFONT caption() const { return caption_; }
    HFONT number() const { return number_; }
    HFONT numberSmall() const { return numberSmall_; }

private:
    void Rebuild();
    int dpi_ = 96;
    HFONT title_ = nullptr;
    HFONT body_ = nullptr;
    HFONT caption_ = nullptr;
    HFONT number_ = nullptr;
    HFONT numberSmall_ = nullptr;
};

void FillRounded(HDC dc, const RECT& rect, int radius, COLORREF fill, COLORREF border);
void DrawTextBlock(HDC dc, const std::wstring& text, const RECT& rect, HFONT font, COLORREF color,
                   UINT format);
void DrawTrend(HDC dc, const RECT& rect, const double* values, int count, double maximum,
               COLORREF tint);

}  // namespace pulsebar
