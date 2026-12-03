import Foundation
import PulseCore
import SQLite3

/// Reads conversation spend from the session records the local tools already keep. Files are parsed
/// once and cached by modification time and size; only cc-switch rows are queried on every load.
struct ConversationClient {
    private struct FileRecords: Codable {
        var modified: Double
        var size: Int
        var records: [ConversationRecord]
    }

    private struct Cache: Codable {
        var version: Int
        var claude: [String: FileRecords]
        var codex: [String: FileRecords]
    }

    // Records gained a cache-write figure; an index written before that is parsed again.
    private static let cacheVersion = 2

    private let home: URL
    private let cacheURL: URL
    private let calendar: Calendar
    private var databaseURL: URL { home.appendingPathComponent(".cc-switch/cc-switch.db") }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         cacheURL: URL? = nil, calendar: Calendar = .current) {
        self.home = home
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Caches")
        self.cacheURL = cacheURL ?? base.appendingPathComponent("local.pulsebar.monitor", isDirectory: true)
            .appendingPathComponent("conversation-index.json")
        self.calendar = calendar
    }

    func fetch(period: ConversationPeriod, now: Date = Date()) -> ConversationReport {
        // Always index the whole week window so switching periods does not re-read unchanged files.
        let weekStart = ConversationAggregator.start(of: .week, now: now, calendar: calendar)
        let cache = loadCache()
        var problems: [String] = []
        var records: [ConversationRecord] = []
        var claudeFiles: [String: FileRecords] = [:]
        var codexFiles: [String: FileRecords] = [:]

        let claudeRoot = home.appendingPathComponent(".claude/projects", isDirectory: true)
        let claudeExists = FileManager.default.fileExists(atPath: claudeRoot.path)
        if claudeExists {
            var failures = 0
            for url in files(under: claudeRoot, since: weekStart) {
                if let cached = cache.claude[url.path], matches(cached, url) {
                    claudeFiles[url.path] = cached
                } else if let entry = parseClaude(url, since: weekStart) {
                    claudeFiles[url.path] = entry
                } else {
                    failures += 1
                }
            }
            if failures > 0 { problems.append("\(failures) 个 Claude Code 会话文件读取失败") }
            records.append(contentsOf: claudeFiles.values.flatMap(\.records))
        }

        let codexRoot = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        let codexExists = FileManager.default.fileExists(atPath: codexRoot.path)
        if codexExists {
            var failures = 0
            for url in files(under: codexRoot, since: weekStart) {
                if let cached = cache.codex[url.path], matches(cached, url) {
                    codexFiles[url.path] = cached
                } else if let entry = parseCodex(url, session: url.deletingPathExtension().lastPathComponent,
                                                 since: weekStart) {
                    codexFiles[url.path] = entry
                } else {
                    failures += 1
                }
            }
            if failures > 0 { problems.append("\(failures) 个 Codex 会话文件读取失败") }
            records.append(contentsOf: codexFiles.values.flatMap(\.records))
        }

        let databaseExists = FileManager.default.fileExists(atPath: databaseURL.path)
        if databaseExists {
            let outcome = gatewayRecords(databaseURL: databaseURL, since: weekStart, now: now)
            records.append(contentsOf: outcome.records)
            if let problem = outcome.problem { problems.append(problem) }
        }

        saveCache(Cache(version: Self.cacheVersion, claude: claudeFiles, codex: codexFiles))

        guard claudeExists || codexExists || databaseExists else {
            return ConversationReport(period: period, state: .unavailable("未找到可读取的会话记录目录"),
                                      updatedAt: now, footnotes: ConversationAggregator.defaultFootnotes)
        }
        return ConversationAggregator.report(from: records, period: period, now: now, calendar: calendar,
                                             problems: problems)
    }

    // MARK: - Claude Code transcripts

    private func parseClaude(_ url: URL, since: Date) -> FileRecords? {
        guard let identity = identity(of: url),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let fallbackSession = url.deletingPathExtension().lastPathComponent
        var records: [ConversationRecord] = []
        var index: [String: Int] = [:]
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let record = ConversationParsing.claudeRecord(object, fallbackSession: fallbackSession),
                  record.at >= since else { continue }
            if let existing = index[record.id] {
                // Streaming snapshots repeat a message id; keep the largest usage seen.
                if record.weight > records[existing].weight { records[existing] = record }
            } else {
                index[record.id] = records.count
                records.append(record)
            }
        }
        return FileRecords(modified: identity.modified, size: identity.size, records: records)
    }

    // MARK: - Codex rollouts

    private func parseCodex(_ url: URL, session: String, since: Date) -> FileRecords? {
        guard let identity = identity(of: url),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var records: [ConversationRecord] = []
        var model = ""
        var sequence = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            if let seen = ConversationParsing.codexModel(object) { model = seen }
            sequence += 1
            guard let record = ConversationParsing.codexRecord(object, model: model, session: session,
                                                               sequence: sequence),
                  record.at >= since else { continue }
            records.append(record)
        }
        return FileRecords(modified: identity.modified, size: identity.size, records: records)
    }

    // MARK: - Gateway session rows

    /// Antigravity and dsh only reach cc-switch through their session logs; the proxy rows for the
    /// other tools are deliberately left out because those tools' own records already count them.
    private func gatewayRecords(databaseURL: URL, since: Date, now: Date) -> (records: [ConversationRecord], problem: String?) {
        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return ([], "cc-switch 会话记录读取失败")
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 5_000)
        let sql = """
        SELECT request_id, data_source, model, session_id, input_tokens, cache_read_tokens, output_tokens, created_at,
               cache_creation_tokens
        FROM proxy_request_logs
        WHERE data_source IN ('agy_session', 'dsh_session') AND created_at >= ? AND created_at <= ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            return ([], "cc-switch 会话记录读取失败")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970))
        sqlite3_bind_int64(statement, 2, Int64(now.timeIntervalSince1970))
        var records: [ConversationRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let app = app(source: text(statement, 1))
            let session = text(statement, 3)
            records.append(ConversationRecord(app: app, id: text(statement, 0), model: text(statement, 2),
                                              at: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 7))),
                                              inputTokens: Int(sqlite3_column_int64(statement, 4)),
                                              outputTokens: Int(sqlite3_column_int64(statement, 6)),
                                              cacheReadTokens: Int(sqlite3_column_int64(statement, 5)),
                                              cacheWriteTokens: Int(sqlite3_column_int64(statement, 8)),
                                              session: session))
        }
        return (records, nil)
    }

    // MARK: - Gateway timing

    /// How quickly the models answered in the ten minutes before `now`, from the gateway's own
    /// timing. Only a gateway that streams a request times it, so a tool that bypasses cc-switch
    /// leaves nothing here.
    func pace(now: Date = Date()) -> ConversationPaceState {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else {
            return .unavailable("未找到 cc-switch 的请求记录，速度无法统计。")
        }
        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return .unavailable("cc-switch 的请求记录读取失败，速度无法统计。")
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 5_000)
        // The session rows of Codex repeat its proxy rows, so only one of each pair is read.
        let sql = """
        SELECT app_type, data_source, model, output_tokens, first_token_ms, latency_ms, created_at
        FROM proxy_request_logs
        WHERE status_code = 200 AND created_at >= ? AND created_at <= ?
          AND (data_source = 'proxy' OR data_source IN ('agy_session', 'dsh_session'))
          AND (input_tokens > 0 OR cache_read_tokens > 0 OR output_tokens > 0)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            return .unavailable("cc-switch 的请求记录读取失败，速度无法统计。")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(now.addingTimeInterval(-ConversationPace.windowSeconds).timeIntervalSince1970))
        sqlite3_bind_int64(statement, 2, Int64(now.timeIntervalSince1970))
        var timings: [ConversationTiming] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let first = Int(sqlite3_column_int64(statement, 4))
            let total = Int(sqlite3_column_int64(statement, 5))
            let timed = first > 0 && total > 0
            timings.append(ConversationTiming(
                app: app(source: text(statement, 1), type: text(statement, 0)), model: text(statement, 2),
                at: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 6))),
                outputTokens: Int(sqlite3_column_int64(statement, 3)),
                firstTokenMs: timed ? first : nil, totalMs: timed ? total : nil))
        }
        return ConversationPaceRule.state(for: timings, now: now)
    }

    /// The application a gateway row belongs to. Antigravity and dsh only reach it through their
    /// session logs, so the row's source names them.
    private func app(source: String, type: String = "") -> ConversationApp {
        switch source {
        case "agy_session": return .antigravity
        case "dsh_session": return .dsh
        default: break
        }
        switch type {
        case "claude": return .claudeCode
        case "codex": return .codex
        case "claude-desktop": return .claudeDesktop
        default: return .other
        }
    }

    // MARK: - Cache and files

    private func files(under root: URL, since: Date) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified >= since else { continue }
            result.append(url)
        }
        return result
    }

    private func identity(of url: URL) -> (modified: Double, size: Int)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return (modified.timeIntervalSince1970, (attributes[.size] as? NSNumber)?.intValue ?? 0)
    }

    private func matches(_ entry: FileRecords, _ url: URL) -> Bool {
        guard let identity = identity(of: url) else { return false }
        return entry.modified == identity.modified && entry.size == identity.size
    }

    private func loadCache() -> Cache {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              cache.version == Self.cacheVersion else {
            return Cache(version: Self.cacheVersion, claude: [:], codex: [:])
        }
        return cache
    }

    private func saveCache(_ cache: Cache) {
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    private func text(_ statement: OpaquePointer?, _ index: Int32) -> String {
        guard let value = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: value)
    }
}
