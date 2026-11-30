#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace pulsebar {

enum class SortMode { Cpu = 0, Memory = 1 };

struct ProcessEntry {
    std::wstring name;          // executable base name, grouped
    std::wstring path;          // representative executable path, for the icon
    double cpuPercent = 0.0;    // 100 = one fully busy logical core
    std::uint64_t memoryBytes = 0;
    int processCount = 0;
};

struct ProcessSnapshot {
    std::vector<ProcessEntry> entries;  // already aggregated, unsorted
    int readableProcesses = 0;
    bool valid = false;
};

// One NtQuerySystemInformation call per tick for every process: no per-process
// handles, no WMI, no PDH. Delta bookkeeping is keyed by PID and create time so
// a recycled PID never inherits another process' counters.
class ProcessSampler {
public:
    ProcessSampler();
    ~ProcessSampler();
    ProcessSampler(const ProcessSampler&) = delete;
    ProcessSampler& operator=(const ProcessSampler&) = delete;

    ProcessSnapshot Tick();
    double lastCostMicros() const;

private:
    struct Impl;
    Impl* impl_;
};

std::vector<const ProcessEntry*> TopProcesses(const std::vector<ProcessEntry>& entries,
                                              SortMode mode, int limit);

}  // namespace pulsebar
