#include "format.h"

#include <cmath>
#include <cstdio>

namespace {

std::string amount(double value, bool compact, bool perSecond) {
    static const char* const kFull[] = {"B", "KB", "MB", "GB", "TB"};
    static const char* const kCompact[] = {"B", "K", "M", "G", "T"};
    const char* const* units = compact ? kCompact : kFull;
    double scaled = value;
    int index = 0;
    while (scaled >= 1024.0 && index < 4) {
        scaled /= 1024.0;
        ++index;
    }
    // Same rounding rule as the macOS build: one decimal below ten units.
    const int digits = (index > 0 && scaled < 10.0) ? 1 : 0;
    char buffer[64];
    std::snprintf(buffer, sizeof buffer, "%.*f", digits, scaled);
    std::string out(buffer);
    if (!compact) out += ' ';
    out += units[index];
    if (perSecond) out += "/s";
    return out;
}

}  // namespace

namespace pulsebar {

std::string percent(double fraction, bool valid) {
    if (!valid || !std::isfinite(fraction)) return {};
    const double clamped = fraction < 0.0 ? 0.0 : (fraction > 1.0 ? 1.0 : fraction);
    char buffer[32];
    std::snprintf(buffer, sizeof buffer, "%.0f%%", clamped * 100.0);
    return buffer;
}

std::string bytes(std::uint64_t value) { return amount(static_cast<double>(value), false, false); }

std::string rate(double bytesPerSecond, bool compact, bool valid) {
    if (!valid || !std::isfinite(bytesPerSecond) || bytesPerSecond < 0.0) return {};
    return amount(bytesPerSecond, compact, true);
}

std::string uptimeCn(double seconds) {
    if (!std::isfinite(seconds) || seconds < 0.0) seconds = 0.0;
    const long long minutes = static_cast<long long>(seconds) / 60;
    const long long days = minutes / 1440;
    const long long hours = (minutes / 60) % 24;
    char buffer[96];
    if (days > 0) {
        std::snprintf(buffer, sizeof buffer, "%lld 天 %lld 小时", days, hours);
    } else {
        std::snprintf(buffer, sizeof buffer, "%lld 小时 %lld 分钟", hours, minutes % 60);
    }
    return buffer;
}

}  // namespace pulsebar
