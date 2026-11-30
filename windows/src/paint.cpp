#include "paint.h"

#include <algorithm>
#include <vector>

namespace pulsebar {
namespace {

HFONT MakeFont(int height, int weight) {
    return CreateFontW(-height, 0, 0, 0, weight, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                       OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                       DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
}

}  // namespace

Theme CurrentTheme() {
    DWORD lightTheme = 1;
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER,
                      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", 0,
                      KEY_QUERY_VALUE, &key) == ERROR_SUCCESS) {
        DWORD size = sizeof(lightTheme);
        DWORD type = 0;
        RegQueryValueExW(key, L"AppsUseLightTheme", nullptr, &type,
                         reinterpret_cast<LPBYTE>(&lightTheme), &size);
        RegCloseKey(key);
    }

    Theme theme;
    theme.light = lightTheme != 0;
    theme.background = theme.light ? RGB(255, 255, 255) : RGB(31, 31, 31);
    theme.text = theme.light ? RGB(32, 32, 32) : RGB(238, 238, 238);
    theme.muted = theme.light ? RGB(112, 112, 112) : RGB(158, 158, 158);
    theme.border = theme.light ? RGB(0, 0, 0) : RGB(255, 255, 255);
    return theme;
}

COLORREF Blend(COLORREF foreground, COLORREF background, double alpha) {
    alpha = std::clamp(alpha, 0.0, 1.0);
    const auto mix = [alpha](int fg, int bg) {
        return static_cast<int>(static_cast<double>(fg) * alpha +
                                static_cast<double>(bg) * (1.0 - alpha) + 0.5);
    };
    return RGB(mix(GetRValue(foreground), GetRValue(background)),
               mix(GetGValue(foreground), GetGValue(background)),
               mix(GetBValue(foreground), GetBValue(background)));
}

RECT ToRect(const LayoutRect& rect) {
    return RECT{rect.x, rect.y, rect.right(), rect.bottom()};
}

Fonts::Fonts() { Rebuild(); }

Fonts::~Fonts() {
    for (HFONT* font : {&title_, &body_, &caption_, &number_, &numberSmall_}) {
        if (*font) DeleteObject(*font);
    }
}

void Fonts::SetDpi(int dpi) {
    if (dpi <= 0 || dpi == dpi_) return;
    dpi_ = dpi;
    Rebuild();
}

void Fonts::Rebuild() {
    const auto px = [this](int value) {
        return static_cast<int>(static_cast<double>(value) * static_cast<double>(dpi_) / 96.0 + 0.5);
    };
    if (title_) DeleteObject(title_);
    if (body_) DeleteObject(body_);
    if (caption_) DeleteObject(caption_);
    if (number_) DeleteObject(number_);
    if (numberSmall_) DeleteObject(numberSmall_);
    title_ = MakeFont(px(14), FW_SEMIBOLD);
    body_ = MakeFont(px(12), FW_NORMAL);
    caption_ = MakeFont(px(11), FW_NORMAL);
    number_ = MakeFont(px(34), FW_SEMIBOLD);
    numberSmall_ = MakeFont(px(18), FW_SEMIBOLD);
}

void FillRounded(HDC dc, const RECT& rect, int radius, COLORREF fill, COLORREF border) {
    HBRUSH brush = CreateSolidBrush(fill);
    HPEN pen = CreatePen(PS_SOLID, 1, border);
    HGDIOBJ oldBrush = SelectObject(dc, brush);
    HGDIOBJ oldPen = SelectObject(dc, pen);
    RoundRect(dc, rect.left, rect.top, rect.right, rect.bottom, radius * 2, radius * 2);
    SelectObject(dc, oldBrush);
    SelectObject(dc, oldPen);
    DeleteObject(brush);
    DeleteObject(pen);
}

void DrawTextBlock(HDC dc, const std::wstring& text, const RECT& rect, HFONT font, COLORREF color,
                   UINT format) {
    if (!font || text.empty()) return;
    SetTextColor(dc, color);
    SetBkMode(dc, TRANSPARENT);
    HGDIOBJ previous = SelectObject(dc, font);
    RECT target = rect;
    DrawTextW(dc, text.c_str(), -1, &target, format);
    SelectObject(dc, previous);
}

void DrawTrend(HDC dc, const RECT& rect, const double* values, int count, double maximum,
               COLORREF tint) {
    if (!values || count < 2) return;
    const int width = rect.right - rect.left;
    const int height = rect.bottom - rect.top;
    if (width < 2 || height < 2) return;

    const double ceiling = maximum > 0.0 ? maximum : 1.0;
    std::vector<POINT> points;
    points.reserve(static_cast<size_t>(count));
    for (int i = 0; i < count; ++i) {
        double value = values[i];
        if (!(value >= 0.0)) value = 0.0;
        if (value > ceiling) value = ceiling;
        POINT point{};
        point.x = rect.left + MulDiv(width - 1, i, count - 1);
        point.y = rect.bottom - 1 - static_cast<LONG>(value / ceiling * (height - 1));
        points.push_back(point);
    }

    HPEN pen = CreatePen(PS_SOLID, 2, tint);
    HGDIOBJ previous = SelectObject(dc, pen);
    Polyline(dc, points.data(), static_cast<int>(points.size()));
    SelectObject(dc, previous);
    DeleteObject(pen);
}

}  // namespace pulsebar
