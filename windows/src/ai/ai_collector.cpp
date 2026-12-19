#include "ai/ai_collector.h"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <algorithm>
#include <chrono>
#include <ctime>
#include <fstream>
#include <sstream>

#include "ai/ai_parsers.h"
#include "ai/json_lite.h"
#include "ai/quota_client.h"
#include "ai/sqlite_ro.h"
#include "ai/zstd_inflate.h"

namespace pulsebar {
namespace ai {
namespace {

bool DirExists(const std::wstring& path) {
    const DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

bool FileExists(const std::wstring& path) {
    const DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::int64_t FileTimeToUnix(const FILETIME& ft) {
    ULARGE_INTEGER ui{};
    ui.LowPart = ft.dwLowDateTime;
    ui.HighPart = ft.dwHighDateTime;
    constexpr std::uint64_t kEpochDiff = 116444736000000000ULL;
    if (ui.QuadPart < kEpochDiff) return 0;
    return static_cast<std::int64_t>((ui.QuadPart - kEpochDiff) / 10000000ULL);
}

bool ReadFileBytes(const std::wstring& path, std::string* out) {
    if (!out) return false;
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(h, &size) || size.QuadPart < 0 || size.QuadPart > 128ll * 1024 * 1024) {
        CloseHandle(h);
        return false;
    }
    out->resize(static_cast<std::size_t>(size.QuadPart));
    DWORD readTotal = 0;
    DWORD chunk = 0;
    const auto total = static_cast<DWORD>(size.QuadPart);
    while (readTotal < total) {
        if (!ReadFile(h, &(*out)[readTotal], total - readTotal, &chunk, nullptr) || chunk == 0) {
            break;
        }
        readTotal += chunk;
    }
    CloseHandle(h);
    out->resize(readTotal);
    return readTotal > 0;
}

std::wstring FileStem(const std::wstring& path) {
    std::size_t slash = path.find_last_of(L"\\/");
    std::wstring name = (slash == std::wstring::npos) ? path : path.substr(slash + 1);
    std::size_t dot = name.rfind(L'.');
    if (dot != std::wstring::npos) name = name.substr(0, dot);
    return name;
}

std::wstring LowerWide(std::wstring s) {
    for (wchar_t& c : s) {
        if (c >= L'A' && c <= L'Z') c = static_cast<wchar_t>(c - L'A' + L'a');
    }
    return s;
}

void WalkFiles(const std::wstring& root, std::int64_t sinceUnixSec,
               std::vector<std::wstring>* out, int depth = 0) {
    if (depth > 8 || !DirExists(root)) return;
    WIN32_FIND_DATAW fd{};
    const std::wstring pattern = root + L"\\*";
    HANDLE h = FindFirstFileW(pattern.c_str(), &fd);
    if (h == INVALID_HANDLE_VALUE) return;
    do {
        const std::wstring name = fd.cFileName;
        if (name == L"." || name == L"..") continue;
        const std::wstring full = root + L"\\" + name;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
            WalkFiles(full, sinceUnixSec, out, depth + 1);
        } else {
            const std::int64_t mtime = FileTimeToUnix(fd.ftLastWriteTime);
            // Allow 1-day slack for timezone/append differences.
            if (sinceUnixSec <= 0 || mtime >= sinceUnixSec - 86400) {
                out->push_back(full);
            }
        }
    } while (FindNextFileW(h, &fd));
    FindClose(h);
}

ConversationApp AppFromGatewaySource(const std::string& src) {
    if (src == "agy_session" || src == "antigravity") return ConversationApp::Antigravity;
    if (src == "dsh_session" || src == "dsh") return ConversationApp::Dsh;
    if (src == "codex" || src == "codex_session") return ConversationApp::Codex;
    if (src == "claude" || src == "claude_code") return ConversationApp::ClaudeCode;
    return ConversationApp::Other;
}

void ReadAntigravityDb(const std::wstring& dbPath, const std::string& session,
                       std::vector<ConversationRecord>* out) {
    SqliteDb db;
    if (!db.OpenReadOnly(dbPath)) return;

    // Antigravity stores step records in `steps(idx, step_payload)` or similar.
    static const char* const kQueries[] = {
        "SELECT idx, step_payload FROM steps WHERE step_payload IS NOT NULL",
        "SELECT step_index, step_payload FROM steps WHERE step_payload IS NOT NULL",
        "SELECT rowid, step_payload FROM steps WHERE step_payload IS NOT NULL",
    };

    SqliteDb::Stmt stmt;
    bool prepared = false;
    for (const char* q : kQueries) {
        if (db.Prepare(q, &stmt)) {
            prepared = true;
            break;
        }
    }
    if (!prepared) return;

    while (stmt.Step()) {
        const int idx = static_cast<int>(stmt.ColumnInt64(0));
        const auto blob = stmt.ColumnBlob(1);
        if (blob.empty()) continue;
        ConversationRecord r;
        if (ParseAntigravityStepPayload(blob.data(), blob.size(), session, idx, &r)) {
            out->push_back(std::move(r));
        }
    }
}

void ReadGatewaySessionRecords(const std::wstring& dbPath, std::int64_t sinceUnixSec,
                               std::vector<ConversationRecord>* out,
                               std::vector<std::string>* problems) {
    SqliteDb db;
    if (!db.OpenReadOnly(dbPath)) {
        if (problems) problems->push_back("cc-switch 数据库无法只读打开");
        return;
    }

    SqliteDb::Stmt stmt;
    const char* sql =
        "SELECT request_id, app_type, model, input_tokens, output_tokens, "
        "cache_read_tokens, cache_creation_tokens, created_at, first_token_ms, latency_ms, "
        "session_id "
        "FROM proxy_request_logs "
        "WHERE created_at >= ?1 AND app_type IN ('agy_session','dsh_session')";
    if (!db.Prepare(sql, &stmt)) {
        // Fallback schema without optional columns.
        sql =
            "SELECT request_id, app_type, model, input_tokens, output_tokens, "
            "cache_read_tokens, cache_creation_tokens, created_at, first_token_ms, latency_ms "
            "FROM proxy_request_logs "
            "WHERE created_at >= ?1 AND app_type IN ('agy_session','dsh_session')";
        if (!db.Prepare(sql, &stmt)) return;
    }
    stmt.BindInt64(1, sinceUnixSec);
    int seq = 0;
    while (stmt.Step()) {
        const std::string reqId = stmt.ColumnText(0);
        const std::string appType = stmt.ColumnText(1);
        const std::string model = stmt.ColumnText(2);
        if (model.empty()) continue;
        const std::int64_t inTok = stmt.ColumnInt64(3);
        const std::int64_t outTok = stmt.ColumnInt64(4);
        const std::int64_t cacheRead = stmt.ColumnInt64(5);
        const std::int64_t cacheWrite = stmt.ColumnInt64(6);
        if (inTok + outTok + cacheRead + cacheWrite <= 0) continue;

        std::int64_t createdAt = stmt.ColumnInt64(7);
        if (createdAt > 100000000000ll) createdAt /= 1000;  // ms -> s

        ConversationRecord r;
        r.app = AppFromGatewaySource(appType);
        r.id = reqId.empty() ? ("gw:" + std::to_string(seq++)) : reqId;
        r.model = model;
        r.atUnixSec = createdAt;
        r.inputTokens = inTok;
        r.outputTokens = outTok;
        r.cacheReadTokens = cacheRead;
        r.cacheWriteTokens = cacheWrite;
        r.firstTokenMs = static_cast<int>(stmt.ColumnInt64(8));
        r.totalMs = static_cast<int>(stmt.ColumnInt64(9));
        std::string sess = stmt.ColumnText(10);
        r.session = sess.empty() ? r.id : sess;
        out->push_back(std::move(r));
    }
}

void ReadGatewayPaceRecords(const std::wstring& dbPath, std::int64_t sinceUnixSec,
                            std::vector<ConversationRecord>* out) {
    SqliteDb db;
    if (!db.OpenReadOnly(dbPath)) return;

    SqliteDb::Stmt stmt;
    const char* sql =
        "SELECT request_id, app_type, model, input_tokens, output_tokens, created_at, "
        "first_token_ms, latency_ms, status_code "
        "FROM proxy_request_logs "
        "WHERE created_at >= ?1";
    if (!db.Prepare(sql, &stmt)) return;
    stmt.BindInt64(1, sinceUnixSec);
    int seq = 0;
    while (stmt.Step()) {
        const std::int64_t status = stmt.ColumnInt64(8);
        if (status >= 400) continue;
        const std::string appType = stmt.ColumnText(1);
        // Mirror macOS: skip codex session rows to avoid duplicating codex proxy rows.
        if (appType == "codex_session") continue;
        const std::string model = stmt.ColumnText(2);
        if (model.empty()) continue;
        const std::int64_t inTok = stmt.ColumnInt64(3);
        const std::int64_t outTok = stmt.ColumnInt64(4);
        if (inTok + outTok <= 0) continue;

        std::int64_t createdAt = stmt.ColumnInt64(5);
        if (createdAt > 100000000000ll) createdAt /= 1000;

        ConversationRecord r;
        r.app = AppFromGatewaySource(appType);
        r.id = stmt.ColumnText(0);
        if (r.id.empty()) r.id = "pace:" + std::to_string(seq++);
        r.model = model;
        r.atUnixSec = createdAt;
        r.inputTokens = inTok;
        r.outputTokens = outTok;
        r.firstTokenMs = static_cast<int>(stmt.ColumnInt64(6));
        r.totalMs = static_cast<int>(stmt.ColumnInt64(7));
        out->push_back(std::move(r));
    }
}

}  // namespace

std::wstring Utf8ToWide(const std::string& utf8) {
    if (utf8.empty()) return {};
    const int needed = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                                           nullptr, 0);
    if (needed <= 0) return {};
    std::wstring out(static_cast<std::size_t>(needed), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), &out[0], needed);
    return out;
}

std::string WideToUtf8(const std::wstring& wide) {
    if (wide.empty()) return {};
    const int needed = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                                           nullptr, 0, nullptr, nullptr);
    if (needed <= 0) return {};
    std::string out(static_cast<std::size_t>(needed), '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), &out[0], needed,
                        nullptr, nullptr);
    return out;
}

std::wstring UserHomeDir() {
    wchar_t buf[MAX_PATH] = {};
    const DWORD n = GetEnvironmentVariableW(L"USERPROFILE", buf, MAX_PATH);
    if (n > 0 && n < MAX_PATH) return std::wstring(buf, n);
    return {};
}

std::wstring FindExecutableWindows(const std::wstring& baseName) {
    static const wchar_t* const kExts[] = {L".exe", L".cmd", L".bat", L""};
    const std::wstring home = UserHomeDir();
    if (!home.empty()) {
        for (const wchar_t* ext : kExts) {
            const std::wstring candidate = home + L"\\.local\\bin\\" + baseName + ext;
            if (FileExists(candidate)) return candidate;
        }
    }
    DWORD needed = GetEnvironmentVariableW(L"PATH", nullptr, 0);
    if (needed == 0) return {};
    std::wstring pathEnv(needed, L'\0');
    GetEnvironmentVariableW(L"PATH", &pathEnv[0], needed);
    std::size_t pos = 0;
    while (pos < pathEnv.size()) {
        std::size_t end = pathEnv.find(L';', pos);
        if (end == std::wstring::npos) end = pathEnv.size();
        std::wstring dir = pathEnv.substr(pos, end - pos);
        while (!dir.empty() && (dir.back() == L'\0' || dir.back() == L'\\' || dir.back() == L'/')) {
            dir.pop_back();
        }
        if (!dir.empty()) {
            for (const wchar_t* ext : kExts) {
                const std::wstring candidate = dir + L"\\" + baseName + ext;
                if (FileExists(candidate)) return candidate;
            }
        }
        pos = (end == pathEnv.size()) ? end : end + 1;
    }
    return {};
}

int LocalUtcOffsetSeconds() {
    TIME_ZONE_INFORMATION tzi{};
    const DWORD mode = GetTimeZoneInformation(&tzi);
    LONG biasMinutes = tzi.Bias;
    if (mode == TIME_ZONE_ID_DAYLIGHT) {
        biasMinutes += tzi.DaylightBias;
    } else if (mode == TIME_ZONE_ID_STANDARD) {
        biasMinutes += tzi.StandardBias;
    }
    // Windows Bias = UTC - Local, so Local - UTC = -Bias.
    return static_cast<int>(-biasMinutes * 60);
}

std::int64_t NowUnixSeconds() {
    using namespace std::chrono;
    return duration_cast<seconds>(system_clock::now().time_since_epoch()).count();
}

Toolchain DetectLocalToolchain(bool ignoreGateway) {
    const std::wstring home = UserHomeDir();
    Toolchain tc;
    if (home.empty()) return tc;
    tc.claudeCode = DirExists(home + L"\\.claude");
    tc.codex = DirExists(home + L"\\.codex");
    tc.antigravity = DirExists(home + L"\\.gemini\\antigravity") ||
                     !FindExecutableWindows(L"agy").empty();
    tc.dsh = DirExists(home + L"\\.dsh");
    tc.ccSwitch = !ignoreGateway && FileExists(home + L"\\.cc-switch\\cc-switch.db");
    return tc;
}

std::vector<ConversationRecord> CollectConversationRecords(const Toolchain& tc,
                                                           std::int64_t sinceUnixSec,
                                                           std::vector<std::string>* problems) {
    std::vector<ConversationRecord> all;
    const std::wstring home = UserHomeDir();
    if (home.empty()) return all;

    // 1. Claude Code
    if (tc.claudeCode) {
        std::vector<std::wstring> files;
        WalkFiles(home + L"\\.claude\\projects", sinceUnixSec, &files);
        for (const std::wstring& path : files) {
            const std::wstring lower = LowerWide(path);
            if (lower.size() < 6 || lower.substr(lower.size() - 6) != L".jsonl") continue;
            std::string content;
            if (ReadFileBytes(path, &content)) {
                ParseClaudeJsonl(content, WideToUtf8(FileStem(path)), &all);
            }
        }
    }

    // 2. Codex
    if (tc.codex) {
        std::vector<std::wstring> files;
        WalkFiles(home + L"\\.codex\\sessions", sinceUnixSec, &files);
        for (const std::wstring& path : files) {
            const std::wstring lower = LowerWide(path);
            if (lower.size() < 6 || lower.substr(lower.size() - 6) != L".jsonl") continue;
            std::string content;
            if (ReadFileBytes(path, &content)) {
                ParseCodexJsonl(content, WideToUtf8(FileStem(path)), &all);
            }
        }
    }

    // 3. Antigravity & dsh: from cc-switch when present, else from each tool's local files.
    if (tc.ccSwitch) {
        ReadGatewaySessionRecords(home + L"\\.cc-switch\\cc-switch.db", sinceUnixSec, &all,
                                  problems);
    } else {
        if (tc.antigravity) {
            std::vector<std::wstring> files;
            WalkFiles(home + L"\\.gemini\\antigravity\\conversations", sinceUnixSec, &files);
            for (const std::wstring& path : files) {
                const std::wstring lower = LowerWide(path);
                if (lower.size() < 3 || lower.substr(lower.size() - 3) != L".db") continue;
                ReadAntigravityDb(path, WideToUtf8(FileStem(path)), &all);
            }
        }
        if (tc.dsh) {
            std::vector<std::wstring> files;
            WalkFiles(home + L"\\.dsh\\sessions", sinceUnixSec, &files);
            for (const std::wstring& path : files) {
                const std::wstring lower = LowerWide(path);
                std::string raw;
                if (!ReadFileBytes(path, &raw)) continue;
                const std::string session = WideToUtf8(FileStem(path));
                if (lower.size() >= 4 && lower.substr(lower.size() - 4) == L".zst") {
                    std::string plain;
                    if (ZstdInflate(reinterpret_cast<const std::uint8_t*>(raw.data()), raw.size(),
                                    &plain)) {
                        ParseDshJsonl(plain, session, &all);
                    }
                } else if (lower.size() >= 6 && lower.substr(lower.size() - 6) == L".jsonl") {
                    ParseDshJsonl(raw, session, &all);
                }
            }
        }
    }

    return all;
}

std::vector<ConversationRecord> CollectPaceRecords(const Toolchain& tc,
                                                   std::int64_t nowUnixSec,
                                                   double windowSeconds,
                                                   bool* outFromGateway) {
    const std::int64_t since = nowUnixSec - static_cast<std::int64_t>(windowSeconds);
    const std::wstring home = UserHomeDir();
    if (tc.ccSwitch && !home.empty()) {
        if (outFromGateway) *outFromGateway = true;
        std::vector<ConversationRecord> gw;
        ReadGatewayPaceRecords(home + L"\\.cc-switch\\cc-switch.db", since, &gw);
        return gw;
    }
    if (outFromGateway) *outFromGateway = false;
    return CollectConversationRecords(tc, since, nullptr);
}

AiSnapshot CollectLocalAiSnapshot(bool ignoreGateway, bool fetchRemoteQuotas) {
    AiSnapshot snap;
    const std::int64_t now = NowUnixSeconds();
    const int tz = LocalUtcOffsetSeconds();
    snap.toolchain = DetectLocalToolchain(ignoreGateway);
    snap.updatedAtUnix = now;

    std::vector<std::string> problems;
    const std::int64_t weekStart = StartOfPeriodUnix(ConversationPeriod::Week, now, tz);
    const auto records = CollectConversationRecords(snap.toolchain, weekStart, &problems);

    std::vector<std::string> footnotes;
    {
        std::string names;
        const auto detected = snap.toolchain.detectedNames();
        for (std::size_t i = 0; i < detected.size(); ++i) {
            if (detected[i] == "cc-switch") continue;
            if (!names.empty()) names += "\xE3\x80\x81";  // 、
            names += detected[i];
        }
        if (names.empty()) names = "无";
        footnotes.push_back("统计自本机会话记录：" + names + "；不读取对话内容。");
        footnotes.push_back("输入为非缓存部分，缓存读取单列；同一会话可能使用多个模型。");
    }

    snap.today = AggregateConversations(records, ConversationPeriod::Today, now, tz, problems,
                                        footnotes);
    snap.week = AggregateConversations(records, ConversationPeriod::Week, now, tz, problems,
                                       footnotes);

    bool fromGateway = false;
    const auto paceRecords = CollectPaceRecords(snap.toolchain, now, 600.0, &fromGateway);
    snap.pace = ComputePace(paceRecords, now, 600.0, fromGateway, snap.toolchain.timingNote());

    if (fetchRemoteQuotas) {
        snap.quotas = FetchAllQuotas(snap.toolchain);
    }
    snap.loaded = true;
    return snap;
}

}  // namespace ai
}  // namespace pulsebar
