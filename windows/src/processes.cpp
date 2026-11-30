#include "processes.h"

#include <algorithm>
#include <cctype>
#include <cwctype>
#include <iterator>
#include <unordered_map>

#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace pulsebar {
namespace {

constexpr ULONG kSystemProcessInformation = 5;
constexpr ULONG kFirstPidLimit = 4;

// Leading, layout-stable part of SYSTEM_PROCESS_INFORMATION. Everything the
// ranking needs (name, CPU time, private working set, identity) lives here.
struct ProcessInfoPrefix {
    ULONG NextEntryOffset;
    ULONG NumberOfThreads;
    LARGE_INTEGER WorkingSetPrivateSize;
    ULONG HardFaultCount;
    ULONG NumberOfThreadsHighWatermark;
    ULONGLONG CycleTime;
    LARGE_INTEGER CreateTime;
    LARGE_INTEGER UserTime;
    LARGE_INTEGER KernelTime;
    // Layout of UNICODE_STRING; spelled out so the struct does not depend on
    // which SDK header happens to declare the typedef.
    struct {
        USHORT Length;
        USHORT MaximumLength;
        PWSTR Buffer;
    } ImageName;
    LONG BasePriority;
    HANDLE UniqueProcessId;
    HANDLE InheritedFromUniqueProcessId;
};

using NtQueryFn = LONG(NTAPI*)(ULONG, PVOID, ULONG, PULONG);

NtQueryFn LoadQuery() {
    static const NtQueryFn function = [] {
        HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
        if (!ntdll) return static_cast<NtQueryFn>(nullptr);
        return reinterpret_cast<NtQueryFn>(GetProcAddress(ntdll, "NtQuerySystemInformation"));
    }();
    return function;
}

std::wstring ResolveImagePath(std::uint32_t pid) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, static_cast<DWORD>(pid));
    if (!process) return {};
    wchar_t buffer[MAX_PATH * 2] = {};
    DWORD size = static_cast<DWORD>(std::size(buffer));
    std::wstring path;
    if (QueryFullProcessImageNameW(process, 0, buffer, &size) != FALSE) {
        path.assign(buffer, size);
    }
    CloseHandle(process);
    return path;
}

std::wstring Lowercase(std::wstring value) {
    std::transform(value.begin(), value.end(), value.begin(),
                   [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
    return value;
}

}  // namespace

struct ProcessSampler::Impl {
    // 64-bit words keep the NtQuerySystemInformation buffer 8-byte aligned.
    std::vector<std::uint64_t> buffer;
    struct Previous {
        std::uint64_t createTime = 0;
        std::uint64_t cpuTicks = 0;
    };
    std::unordered_map<std::uint32_t, Previous> previous;
    // name -> executable path (empty string means "tried, unavailable").
    std::unordered_map<std::wstring, std::wstring> paths;
    std::int64_t previousMs = 0;
    double lastCostMicros = 0.0;
};

ProcessSampler::ProcessSampler() : impl_(new Impl()) {}

ProcessSampler::~ProcessSampler() { delete impl_; }

ProcessSnapshot ProcessSampler::Tick() {
    ProcessSnapshot snapshot;
    const NtQueryFn query = LoadQuery();
    if (!query) return snapshot;

    LARGE_INTEGER start{};
    LARGE_INTEGER frequency{};
    QueryPerformanceCounter(&start);
    QueryPerformanceFrequency(&frequency);

    ULONG needed = 0;
    if (impl_->buffer.size() < 32u * 1024u) impl_->buffer.resize(32u * 1024u);

    size_t capacityBytes = impl_->buffer.size() * sizeof(std::uint64_t);
    LONG status = query(kSystemProcessInformation, impl_->buffer.data(),
                        static_cast<ULONG>(capacityBytes), &needed);
    if (status < 0 && needed > capacityBytes) {
        impl_->buffer.resize((static_cast<size_t>(needed) + 64u * 1024u) / sizeof(std::uint64_t));
        capacityBytes = impl_->buffer.size() * sizeof(std::uint64_t);
        status = query(kSystemProcessInformation, impl_->buffer.data(),
                       static_cast<ULONG>(capacityBytes), &needed);
    }
    if (status < 0) return snapshot;

    const std::int64_t nowMs = static_cast<std::int64_t>(GetTickCount64());
    const double elapsedSeconds =
        impl_->previousMs > 0 ? static_cast<double>(nowMs - impl_->previousMs) / 1000.0 : 0.0;
    const bool baselineValid = elapsedSeconds > 0.0 && elapsedSeconds < 30.0;

    struct Aggregate {
        std::wstring name;
        std::wstring path;
        double cpu = 0.0;
        std::uint64_t memory = 0;
        int count = 0;
    };
    std::unordered_map<std::wstring, Aggregate> groups;
    std::unordered_map<std::uint32_t, Impl::Previous> next;

    const auto* base = reinterpret_cast<const unsigned char*>(impl_->buffer.data());
    ULONG offset = 0;
    for (;;) {
        const auto* entry = reinterpret_cast<const ProcessInfoPrefix*>(base + offset);
        const auto pid = static_cast<std::uint32_t>(
            reinterpret_cast<std::uintptr_t>(entry->UniqueProcessId));

        std::wstring name;
        if (entry->ImageName.Buffer && entry->ImageName.Length > 0) {
            name.assign(entry->ImageName.Buffer, entry->ImageName.Length / sizeof(wchar_t));
        }
        if (name.empty()) name = L"System";
        if (pid > kFirstPidLimit && name != L"Idle") {
            ++snapshot.readableProcesses;
            const std::uint64_t cpuTicks =
                static_cast<std::uint64_t>(entry->UserTime.QuadPart + entry->KernelTime.QuadPart);
            const std::uint64_t createTime = static_cast<std::uint64_t>(entry->CreateTime.QuadPart);

            next[pid] = Impl::Previous{createTime, cpuTicks};

            const std::wstring key = Lowercase(name);
            auto pathIt = impl_->paths.find(key);
            if (pathIt == impl_->paths.end()) {
                if (impl_->paths.size() > 512) impl_->paths.clear();
                pathIt = impl_->paths.emplace(key, ResolveImagePath(pid)).first;
            }

            Aggregate& aggregate = groups[key];
            if (aggregate.name.empty()) aggregate.name = name;
            if (aggregate.path.empty() && !pathIt->second.empty()) aggregate.path = pathIt->second;
            aggregate.count += 1;
            aggregate.memory += static_cast<std::uint64_t>(entry->WorkingSetPrivateSize.QuadPart);

            const auto found = impl_->previous.find(pid);
            if (baselineValid && found != impl_->previous.end() &&
                found->second.createTime == createTime && cpuTicks >= found->second.cpuTicks) {
                const double seconds = static_cast<double>(cpuTicks - found->second.cpuTicks) / 1e7;
                aggregate.cpu += seconds / elapsedSeconds * 100.0;
            }
        }

        if (entry->NextEntryOffset == 0) break;
        offset += entry->NextEntryOffset;
        if (offset >= capacityBytes) break;
    }

    impl_->previous.swap(next);
    impl_->previousMs = nowMs;
    snapshot.valid = true;
    snapshot.entries.reserve(groups.size());
    for (auto& pair : groups) {
        ProcessEntry entry;
        entry.name = pair.second.name;
        entry.path = pair.second.path;
        entry.cpuPercent = pair.second.cpu;
        entry.memoryBytes = pair.second.memory;
        entry.processCount = pair.second.count;
        snapshot.entries.push_back(std::move(entry));
    }

    LARGE_INTEGER end{};
    QueryPerformanceCounter(&end);
    impl_->lastCostMicros =
        frequency.QuadPart > 0
            ? static_cast<double>(end.QuadPart - start.QuadPart) * 1000000.0 /
                  static_cast<double>(frequency.QuadPart)
            : 0.0;
    return snapshot;
}

double ProcessSampler::lastCostMicros() const { return impl_->lastCostMicros; }

std::vector<const ProcessEntry*> TopProcesses(const std::vector<ProcessEntry>& entries,
                                              SortMode mode, int limit) {
    std::vector<const ProcessEntry*> sorted;
    sorted.reserve(entries.size());
    for (const ProcessEntry& entry : entries) sorted.push_back(&entry);

    std::sort(sorted.begin(), sorted.end(), [mode](const ProcessEntry* left, const ProcessEntry* right) {
        if (mode == SortMode::Memory) {
            if (left->memoryBytes != right->memoryBytes) return left->memoryBytes > right->memoryBytes;
        } else {
            if (left->cpuPercent != right->cpuPercent) return left->cpuPercent > right->cpuPercent;
        }
        return left->name < right->name;
    });

    if (limit >= 0 && static_cast<int>(sorted.size()) > limit) sorted.resize(limit);
    return sorted;
}

}  // namespace pulsebar
