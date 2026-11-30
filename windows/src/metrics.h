#pragma once
#include <cstdint>

namespace pulsebar {

struct CpuTicks {
    std::uint64_t idle = 0;
    std::uint64_t kernel = 0;  // includes idle, as on Windows
    std::uint64_t user = 0;
};

struct CpuTotals {
    std::uint64_t busy = 0;
    std::uint64_t total = 0;
    bool valid = false;
};

// Deltas between two readings. A counter that moved backwards means the
// baseline was reset (sleep, resume, sampler restart) and yields no reading.
inline CpuTotals cpuTotals(const CpuTicks& current, const CpuTicks& previous) {
    if (current.idle < previous.idle || current.kernel < previous.kernel ||
        current.user < previous.user) {
        return {};
    }
    const std::uint64_t idle = current.idle - previous.idle;
    const std::uint64_t kernel = current.kernel - previous.kernel;
    const std::uint64_t user = current.user - previous.user;
    const std::uint64_t total = kernel + user;
    if (total == 0) return {};
    CpuTotals result;
    result.total = total;
    result.busy = total > idle ? total - idle : 0;
    result.valid = true;
    return result;
}

struct CpuUsage {
    double value = 0.0;
    bool valid = false;
};

inline CpuUsage cpuUsage(const CpuTicks& current, const CpuTicks& previous) {
    const CpuTotals totals = cpuTotals(current, previous);
    if (!totals.valid) return {};
    return {static_cast<double>(totals.busy) / static_cast<double>(totals.total), true};
}

// Mirrors MetricMath.rate in PulseCore: an elapsed time outside (0, 30) s, or a
// counter that went backwards, produces no reading instead of a spike.
inline bool ratePerSecond(std::uint64_t current, std::uint64_t previous, double elapsedSeconds,
                          double* out) {
    if (!(elapsedSeconds > 0.0 && elapsedSeconds < 30.0)) return false;
    if (current < previous) return false;
    if (out) *out = static_cast<double>(current - previous) / elapsedSeconds;
    return true;
}

}  // namespace pulsebar
