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

#include <cstdint>
#include <string>
#include <vector>

#include "processes.h"

namespace pulsebar {

struct HistoryPoint {
    double cpu = 0.0;
    double memory = 0.0;
    double disk = 0.0;
    double down = 0.0;
    double up = 0.0;
};

struct DashboardData {
    double cpu = 0.0;
    bool cpuValid = true;
    double memory = 0.0;
    bool memoryValid = true;
    double disk = 0.0;
    bool diskValid = true;
    double gpu = 0.0;
    bool gpuValid = false;
    std::wstring gpuName;
    std::uint64_t memoryUsed = 0;
    std::uint64_t memoryTotal = 0;
    std::uint64_t diskFree = 0;
    double down = 0.0;
    double up = 0.0;
    bool networkValid = false;
    std::wstring networkInterface;
    std::wstring sampleTime;
    std::wstring intervalLabel;
    bool paused = false;
    bool fullscreenPaused = false;
    int cores = 0;
    std::wstring chipName;
    std::uint64_t uptimeSeconds = 0;
    bool batteryValid = false;
    int batteryPercent = 0;
    bool charging = false;
    std::vector<HistoryPoint> history;
    std::vector<ProcessEntry> topProcesses;
    SortMode sort = SortMode::Cpu;
    int readableProcesses = 0;
    int processGroupCount = 0;
};

// Draws the panel (compact, single column) or the main window (two columns).
// Both surfaces share this renderer so the numbers and the visual language can
// never drift apart.
void PaintDashboard(HDC dc, int width, int height, bool wide, const DashboardData& data);

}  // namespace pulsebar
