#pragma once

#include <cstdint>
#include <memory>
#include <vector>

namespace pulsebar {

struct GpuProbe;
struct CpuProbe;

struct CpuCoreTicks {
    std::uint64_t idle = 0;
    std::uint64_t kernel = 0;
    std::uint64_t user = 0;
};

struct Sample {
    bool cpuValid = false;
    double cpu = 0.0;
    bool memValid = false;
    double mem = 0.0;
    std::uint64_t memUsed = 0;
    std::uint64_t memTotal = 0;
    bool netValid = false;
    double down = 0.0;
    double up = 0.0;
    bool diskValid = false;
    double disk = 0.0;
    std::uint64_t diskFree = 0;
    std::uint64_t diskTotal = 0;
    bool gpuValid = false;
    double gpu = 0.0;
    bool batteryValid = false;
    int batteryPercent = 0;
    bool onAC = false;
    bool charging = false;
    std::uint64_t uptimeSeconds = 0;
};

// One reading per tick, from a single system call per subsystem. No WMI, no PDH,
// no per-process enumeration: the cost target is well under one millisecond.
class Sampler {
public:
    Sampler();
    ~Sampler();
    Sampler(const Sampler&) = delete;
    Sampler& operator=(const Sampler&) = delete;

    void ResetBaselines();
    Sample Tick();
    double lastCostMicros() const { return lastCostMicros_; }

private:
    bool ReadCpu();
    double NowSeconds() const;

    std::vector<CpuCoreTicks> previous_;
    std::vector<CpuCoreTicks> current_;
    // Words, not bytes: keeps the NtQuerySystemInformation buffer 8-byte aligned.
    std::vector<std::uint64_t> cpuBuffer_;

    std::int64_t qpcFrequency_ = 1;
    double previousNetTime_ = 0.0;
    std::uint64_t previousIn_ = 0;
    std::uint64_t previousOut_ = 0;
    std::uint32_t previousInterface_ = 0;
    bool haveCpuBaseline_ = false;
    bool haveNetBaseline_ = false;

    wchar_t systemDrive_[4] = L"C:\\";
    double lastCostMicros_ = 0.0;
    std::unique_ptr<GpuProbe> gpu_;
    std::unique_ptr<CpuProbe> cpuProbe_;
    double lastGpuMs_ = 0.0;
    bool gpuValid_ = false;
    double gpuValue_ = 0.0;
};

}  // namespace pulsebar
