#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "ai/ai_models.h"

namespace pulsebar {
namespace ai {

struct AiSnapshot {
    Toolchain toolchain;
    ConversationReport today;
    ConversationReport week;
    ConversationPace pace;
    std::vector<QuotaSource> quotas;
    bool loaded = false;
    bool loading = false;
    std::int64_t updatedAtUnix = 0;
};

// Detects installed AI tools on the local Windows machine.
Toolchain DetectLocalToolchain(bool ignoreGateway = false);

// Returns current local timezone offset from UTC in seconds (e.g. +28800 for UTC+8).
int LocalUtcOffsetSeconds();

// Returns current UTC Unix timestamp in seconds.
std::int64_t NowUnixSeconds();

// Collects conversation records from local tools (and cc-switch if present & not ignored).
std::vector<ConversationRecord> CollectConversationRecords(const Toolchain& tc,
                                                           std::int64_t sinceUnixSec,
                                                           std::vector<std::string>* problems);

// Collects recent 10-minute timing records (from cc-switch gateway if available, else local).
std::vector<ConversationRecord> CollectPaceRecords(const Toolchain& tc,
                                                   std::int64_t nowUnixSec,
                                                   double windowSeconds,
                                                   bool* outFromGateway);

// Collects full conversation reports (today + week) and 10-minute response pace.
AiSnapshot CollectLocalAiSnapshot(bool ignoreGateway = false, bool fetchRemoteQuotas = false);

// Helper to find executable in %USERPROFILE%\.local\bin or %PATH% (Windows .exe/.cmd/.bat).
std::wstring FindExecutableWindows(const std::wstring& baseName);

// Helper to read user home directory (%USERPROFILE%).
std::wstring UserHomeDir();

// UTF-8 / UTF-16 conversions.
std::wstring Utf8ToWide(const std::string& utf8);
std::string WideToUtf8(const std::wstring& wide);

}  // namespace ai
}  // namespace pulsebar
