#pragma once

#include <string>

#include "format.h"

// Wide-string helpers for the Windows shell. Numbers are ASCII, so widening is a
// byte copy; Chinese literals go through Utf8ToWide once per change, not per frame.
namespace pulsebar {

inline std::wstring WidenAscii(const std::string& value) {
    std::wstring out;
    out.reserve(value.size());
    for (char character : value) {
        out.push_back(static_cast<wchar_t>(static_cast<unsigned char>(character)));
    }
    return out;
}

inline constexpr wchar_t kDash[] = L"\u2014";

inline std::wstring PercentText(double fraction, bool valid) {
    const std::string text = percent(fraction, valid);
    return text.empty() ? std::wstring(kDash) : WidenAscii(text);
}

inline std::wstring RateText(double bytesPerSecond, bool valid) {
    const std::string text = rate(bytesPerSecond, true, valid);
    return text.empty() ? std::wstring(kDash) : WidenAscii(text);
}

#ifdef _WIN32
inline std::wstring Utf8ToWide(const std::string& value) {
    if (value.empty()) return {};
    const int length = MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, nullptr, 0);
    if (length <= 1) return {};
    std::wstring out(static_cast<std::size_t>(length - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, out.data(), length);
    return out;
}
#endif

}  // namespace pulsebar
