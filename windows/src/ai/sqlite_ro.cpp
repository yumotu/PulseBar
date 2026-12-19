#include "ai/sqlite_ro.h"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <cstring>

namespace pulsebar {
namespace ai {
namespace {

constexpr int kSqliteOk = 0;
constexpr int kSqliteRow = 100;
constexpr int kSqliteOpenReadOnly = 0x00000001;
constexpr int kSqliteOpenUri = 0x00000040;

using OpenV2Fn = int(WINAPI*)(const char*, void**, int, const char*);
using CloseFn = int(WINAPI*)(void*);
using PrepareV2Fn = int(WINAPI*)(void*, const char*, int, void**, const char**);
using FinalizeFn = int(WINAPI*)(void*);
using StepFn = int(WINAPI*)(void*);
using BindInt64Fn = int(WINAPI*)(void*, int, std::int64_t);
using ColumnTypeFn = int(WINAPI*)(void*, int);
using ColumnInt64Fn = std::int64_t(WINAPI*)(void*, int);
using ColumnTextFn = const unsigned char*(WINAPI*)(void*, int);
using ColumnBlobFn = const void*(WINAPI*)(void*, int);
using ColumnBytesFn = int(WINAPI*)(void*, int);

struct SqliteApi {
    HMODULE module = nullptr;
    OpenV2Fn openV2 = nullptr;
    CloseFn close = nullptr;
    PrepareV2Fn prepareV2 = nullptr;
    FinalizeFn finalize = nullptr;
    StepFn step = nullptr;
    BindInt64Fn bindInt64 = nullptr;
    ColumnTypeFn columnType = nullptr;
    ColumnInt64Fn columnInt64 = nullptr;
    ColumnTextFn columnText = nullptr;
    ColumnBlobFn columnBlob = nullptr;
    ColumnBytesFn columnBytes = nullptr;
    bool loaded = false;

    bool Ensure() {
        if (loaded) return module != nullptr;
        loaded = true;
        module = LoadLibraryW(L"winsqlite3.dll");
        if (!module) return false;
        openV2 = reinterpret_cast<OpenV2Fn>(GetProcAddress(module, "sqlite3_open_v2"));
        close = reinterpret_cast<CloseFn>(GetProcAddress(module, "sqlite3_close"));
        prepareV2 = reinterpret_cast<PrepareV2Fn>(GetProcAddress(module, "sqlite3_prepare_v2"));
        finalize = reinterpret_cast<FinalizeFn>(GetProcAddress(module, "sqlite3_finalize"));
        step = reinterpret_cast<StepFn>(GetProcAddress(module, "sqlite3_step"));
        bindInt64 = reinterpret_cast<BindInt64Fn>(GetProcAddress(module, "sqlite3_bind_int64"));
        columnType = reinterpret_cast<ColumnTypeFn>(GetProcAddress(module, "sqlite3_column_type"));
        columnInt64 =
            reinterpret_cast<ColumnInt64Fn>(GetProcAddress(module, "sqlite3_column_int64"));
        columnText = reinterpret_cast<ColumnTextFn>(GetProcAddress(module, "sqlite3_column_text"));
        columnBlob = reinterpret_cast<ColumnBlobFn>(GetProcAddress(module, "sqlite3_column_blob"));
        columnBytes =
            reinterpret_cast<ColumnBytesFn>(GetProcAddress(module, "sqlite3_column_bytes"));
        if (!openV2 || !close || !prepareV2 || !finalize || !step || !columnInt64 || !columnText ||
            !columnBlob || !columnBytes || !columnType) {
            FreeLibrary(module);
            module = nullptr;
            return false;
        }
        return true;
    }
};

SqliteApi& Api() {
    static SqliteApi api;
    return api;
}

std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return {};
    const int needed = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()),
                                           nullptr, 0, nullptr, nullptr);
    if (needed <= 0) return {};
    std::string out(static_cast<std::size_t>(needed), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), &out[0], needed,
                        nullptr, nullptr);
    return out;
}

}  // namespace

SqliteDb::~SqliteDb() { Close(); }

bool SqliteDb::OpenReadOnly(const std::wstring& path) {
    Close();
    if (!Api().Ensure()) return false;
    const std::string utf8 = WideToUtf8(path);
    if (utf8.empty()) return false;
    void* handle = nullptr;
    const int rc = Api().openV2(utf8.c_str(), &handle, kSqliteOpenReadOnly, nullptr);
    if (rc != kSqliteOk) {
        if (handle) Api().close(handle);
        // Retry with immutable URI flag if WAL/SHM is locked or read-only directory.
        std::string uri = "file:";
        for (char c : utf8) {
            if (c == '\\') {
                uri.push_back('/');
            } else if (c == ' ') {
                uri += "%20";
            } else if (c == '#') {
                uri += "%23";
            } else if (c == '?') {
                uri += "%3F";
            } else {
                uri.push_back(c);
            }
        }
        uri += "?mode=ro&immutable=1";
        handle = nullptr;
        const int rc2 = Api().openV2(uri.c_str(), &handle,
                                     kSqliteOpenReadOnly | kSqliteOpenUri, nullptr);
        if (rc2 != kSqliteOk) {
            if (handle) Api().close(handle);
            return false;
        }
    }
    db_ = handle;
    return true;
}

void SqliteDb::Close() {
    if (db_ && Api().close) {
        Api().close(db_);
    }
    db_ = nullptr;
}

bool SqliteDb::Prepare(const char* sql, Stmt* out) const {
    if (!db_ || !sql || !out || !Api().prepareV2) return false;
    if (out->raw && Api().finalize) {
        Api().finalize(out->raw);
        out->raw = nullptr;
    }
    void* stmt = nullptr;
    if (Api().prepareV2(db_, sql, -1, &stmt, nullptr) != kSqliteOk || !stmt) {
        return false;
    }
    out->raw = stmt;
    out->owner = this;
    return true;
}

SqliteDb::Stmt::~Stmt() {
    if (raw && Api().finalize) {
        Api().finalize(raw);
    }
    raw = nullptr;
}

bool SqliteDb::Stmt::Step() {
    return raw && Api().step && Api().step(raw) == kSqliteRow;
}

bool SqliteDb::Stmt::BindInt64(int idx, std::int64_t val) {
    return raw && Api().bindInt64 && Api().bindInt64(raw, idx, val) == kSqliteOk;
}

bool SqliteDb::Stmt::ColumnIsNull(int col) const {
    if (!raw || !Api().columnType) return true;
    return Api().columnType(raw, col) == 5;  // SQLITE_NULL
}

std::int64_t SqliteDb::Stmt::ColumnInt64(int col) const {
    return (raw && Api().columnInt64) ? Api().columnInt64(raw, col) : 0;
}

std::string SqliteDb::Stmt::ColumnText(int col) const {
    if (!raw || !Api().columnText || !Api().columnBytes) return {};
    const unsigned char* text = Api().columnText(raw, col);
    if (!text) return {};
    const int len = Api().columnBytes(raw, col);
    return len > 0 ? std::string(reinterpret_cast<const char*>(text), static_cast<std::size_t>(len))
                   : std::string{};
}

std::vector<std::uint8_t> SqliteDb::Stmt::ColumnBlob(int col) const {
    if (!raw || !Api().columnBlob || !Api().columnBytes) return {};
    const void* blob = Api().columnBlob(raw, col);
    const int len = Api().columnBytes(raw, col);
    if (!blob || len <= 0) return {};
    const auto* bytes = static_cast<const std::uint8_t*>(blob);
    return std::vector<std::uint8_t>(bytes, bytes + len);
}

}  // namespace ai
}  // namespace pulsebar
