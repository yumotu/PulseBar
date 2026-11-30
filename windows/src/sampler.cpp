#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WINVER
#define WINVER 0x0A00
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>  // MIB_IF_TABLE2 / GetIfTable2 / FreeMibTable

#include "sampler.h"

#include <algorithm>

#include "metrics.h"

namespace {

constexpr ULONG kSystemProcessorPerformanceInformation = 8;

struct SystemProcessorPerformanceInformation {
    LARGE_INTEGER IdleTime;
    LARGE_INTEGER KernelTime;
    LARGE_INTEGER UserTime;
    LARGE_INTEGER DpcTime;
    LARGE_INTEGER InterruptTime;
    ULONG InterruptCount;
};

using NtQuerySystemInformationFn = LONG(NTAPI*)(ULONG, PVOID, ULONG, PULONG);

NtQuerySystemInformationFn LoadNtQuery() {
    static const NtQuerySystemInformationFn function = [] {
        HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
        if (!ntdll) return static_cast<NtQuerySystemInformationFn>(nullptr);
        return reinterpret_cast<NtQuerySystemInformationFn>(
            GetProcAddress(ntdll, "NtQuerySystemInformation"));
    }();
    return function;
}

}  // namespace

namespace pulsebar {

Sampler::Sampler() {
    LARGE_INTEGER frequency{};
    if (QueryPerformanceFrequency(&frequency) && frequency.QuadPart > 0) {
        qpcFrequency_ = frequency.QuadPart;
    }
    wchar_t windowsDirectory[MAX_PATH] = {};
    if (GetWindowsDirectoryW(windowsDirectory, MAX_PATH) >= 3 && windowsDirectory[1] == L':') {
        systemDrive_[0] = windowsDirectory[0];
        systemDrive_[1] = L':';
        systemDrive_[2] = L'\\';
        systemDrive_[3] = 0;
    }
}

Sampler::~Sampler() = default;

double Sampler::NowSeconds() const {
    LARGE_INTEGER counter{};
    QueryPerformanceCounter(&counter);
    return static_cast<double>(counter.QuadPart) / static_cast<double>(qpcFrequency_);
}

void Sampler::ResetBaselines() {
    previous_.clear();
    current_.clear();
    haveCpuBaseline_ = false;
    haveNetBaseline_ = false;
    previousIn_ = 0;
    previousOut_ = 0;
    previousNetTime_ = 0.0;
    previousInterface_ = 0;
}

bool Sampler::ReadCpu() {
    const NtQuerySystemInformationFn query = LoadNtQuery();
    if (!query) return false;

    const DWORD cores = GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);
    if (cores == 0) return false;

    const size_t requiredBytes =
        static_cast<size_t>(cores) * sizeof(SystemProcessorPerformanceInformation);
    const size_t requiredWords = (requiredBytes + sizeof(std::uint64_t) - 1) / sizeof(std::uint64_t);
    if (cpuBuffer_.size() < requiredWords) cpuBuffer_.resize(requiredWords);

    ULONG needed = 0;
    size_t capacityBytes = cpuBuffer_.size() * sizeof(std::uint64_t);
    LONG status = query(kSystemProcessorPerformanceInformation, cpuBuffer_.data(),
                        static_cast<ULONG>(capacityBytes), &needed);
    if (status < 0 && needed > capacityBytes) {
        // The processor set grew since the last call; retry once with the size
        // the kernel reported.
        cpuBuffer_.resize((static_cast<size_t>(needed) + sizeof(std::uint64_t) - 1) /
                          sizeof(std::uint64_t));
        capacityBytes = cpuBuffer_.size() * sizeof(std::uint64_t);
        status = query(kSystemProcessorPerformanceInformation, cpuBuffer_.data(),
                       static_cast<ULONG>(capacityBytes), &needed);
    }
    if (status < 0) return false;

    const auto* records =
        reinterpret_cast<const SystemProcessorPerformanceInformation*>(cpuBuffer_.data());
    const size_t count =
        std::min<size_t>(static_cast<size_t>(cores), capacityBytes / sizeof(*records));
    current_.resize(count);
    for (size_t i = 0; i < count; ++i) {
        current_[i].idle = static_cast<std::uint64_t>(records[i].IdleTime.QuadPart);
        current_[i].kernel = static_cast<std::uint64_t>(records[i].KernelTime.QuadPart);
        current_[i].user = static_cast<std::uint64_t>(records[i].UserTime.QuadPart);
    }
    return count > 0;
}

Sample Sampler::Tick() {
    LARGE_INTEGER start{};
    QueryPerformanceCounter(&start);

    const double now = NowSeconds();
    Sample sample;

    // --- CPU -------------------------------------------------------------
    if (ReadCpu()) {
        if (haveCpuBaseline_ && previous_.size() == current_.size()) {
            std::uint64_t busy = 0;
            std::uint64_t total = 0;
            bool valid = true;
            for (size_t i = 0; i < current_.size(); ++i) {
                const CpuTicks current{current_[i].idle, current_[i].kernel, current_[i].user};
                const CpuTicks previous{previous_[i].idle, previous_[i].kernel, previous_[i].user};
                const CpuTotals delta = cpuTotals(current, previous);
                if (!delta.valid) {
                    valid = false;
                    break;
                }
                busy += delta.busy;
                total += delta.total;
            }
            if (valid && total > 0) {
                sample.cpu = static_cast<double>(busy) / static_cast<double>(total);
                sample.cpuValid = true;
            }
        }
        previous_ = current_;
        haveCpuBaseline_ = true;
    }

    // --- memory ----------------------------------------------------------
    MEMORYSTATUSEX memory{};
    memory.dwLength = sizeof(memory);
    if (GlobalMemoryStatusEx(&memory) && memory.ullTotalPhys > 0) {
        sample.memTotal = memory.ullTotalPhys;
        sample.memUsed = memory.ullTotalPhys - memory.ullAvailPhys;
        sample.mem = static_cast<double>(sample.memUsed) / static_cast<double>(memory.ullTotalPhys);
        sample.memValid = true;
    }

    // --- network ---------------------------------------------------------
    // Route lookup picks the interface that actually carries the default
    // traffic, so VPN and physical adapters are not double counted.
    SOCKADDR_IN destination{};
    destination.sin_family = AF_INET;
    destination.sin_addr.s_addr = htonl(0x08080808u);
    DWORD interfaceIndex = 0;
    if (GetBestInterfaceEx(reinterpret_cast<sockaddr*>(&destination), &interfaceIndex) == NO_ERROR) {
        PMIB_IF_TABLE2 table = nullptr;
        if (GetIfTable2(&table) == NO_ERROR && table) {
            for (ULONG i = 0; i < table->NumEntries; ++i) {
                const MIB_IF_ROW2& row = table->Table[i];
                if (row.InterfaceIndex != interfaceIndex) continue;
                if (row.Type == IF_TYPE_SOFTWARE_LOOPBACK) break;
                if (row.OperStatus != IfOperStatusUp && row.OperStatus != IfOperStatusDormant) break;
                // A different interface carries different counters; the first
                // reading after a switch is a dash, exactly like macOS.
                if (previousInterface_ != row.InterfaceIndex) {
                    previousInterface_ = row.InterfaceIndex;
                    haveNetBaseline_ = false;
                }
                if (haveNetBaseline_ && previousNetTime_ > 0.0) {
                    double down = 0.0;
                    double up = 0.0;
                    if (ratePerSecond(row.InOctets, previousIn_, now - previousNetTime_, &down) &&
                        ratePerSecond(row.OutOctets, previousOut_, now - previousNetTime_, &up)) {
                        sample.down = down;
                        sample.up = up;
                        sample.netValid = true;
                    }
                }
                previousIn_ = row.InOctets;
                previousOut_ = row.OutOctets;
                previousNetTime_ = now;
                haveNetBaseline_ = true;
                break;
            }
            FreeMibTable(table);
        }
    }

    // --- disk ------------------------------------------------------------
    ULARGE_INTEGER available{};
    ULARGE_INTEGER total{};
    ULARGE_INTEGER freeTotal{};
    if (GetDiskFreeSpaceExW(systemDrive_, &available, &total, &freeTotal) && total.QuadPart > 0) {
        sample.diskTotal = total.QuadPart;
        sample.diskFree = available.QuadPart;
        sample.disk = 1.0 - static_cast<double>(available.QuadPart) / static_cast<double>(total.QuadPart);
        sample.diskValid = true;
    }

    // --- battery / uptime ------------------------------------------------
    SYSTEM_POWER_STATUS power{};
    if (GetSystemPowerStatus(&power) && power.BatteryFlag != 128 && power.BatteryFlag != 255 &&
        power.BatteryLifePercent <= 100) {
        sample.batteryValid = true;
        sample.batteryPercent = static_cast<int>(power.BatteryLifePercent);
        sample.onAC = power.ACLineStatus == 1;
        sample.charging = (power.BatteryFlag & 8) != 0;
    }
    sample.uptimeSeconds = static_cast<std::uint64_t>(GetTickCount64() / 1000ULL);

    LARGE_INTEGER end{};
    QueryPerformanceCounter(&end);
    lastCostMicros_ = static_cast<double>(end.QuadPart - start.QuadPart) * 1000000.0 /
                      static_cast<double>(qpcFrequency_);
    return sample;
}

}  // namespace pulsebar
