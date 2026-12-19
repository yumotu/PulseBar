#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace pulsebar {
namespace ai {

// Minimal read-only SQLite wrapper backed by Windows built-in winsqlite3.dll.
// Zero third-party binary dependency; supports WAL databases in read-only mode.
class SqliteDb {
public:
    SqliteDb() = default;
    ~SqliteDb();

    SqliteDb(const SqliteDb&) = delete;
    SqliteDb& operator=(const SqliteDb&) = delete;

    bool OpenReadOnly(const std::wstring& path);
    void Close();
    bool isOpen() const { return db_ != nullptr; }

    struct Stmt {
        void* raw = nullptr;
        const SqliteDb* owner = nullptr;
        Stmt() = default;
        ~Stmt();
        Stmt(const Stmt&) = delete;
        Stmt& operator=(const Stmt&) = delete;

        bool Step();
        bool BindInt64(int idx, std::int64_t val);
        std::int64_t ColumnInt64(int col) const;
        std::string ColumnText(int col) const;
        std::vector<std::uint8_t> ColumnBlob(int col) const;
        bool ColumnIsNull(int col) const;
    };

    bool Prepare(const char* sql, Stmt* out) const;

private:
    void* db_ = nullptr;
};

}  // namespace ai
}  // namespace pulsebar
