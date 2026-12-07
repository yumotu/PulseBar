import Foundation
import PulseCore
import SQLite3

/// Where an application's conversation records are read. cc-switch's log is used wherever it keeps
/// one; without it the application's own records stand in, as far as they hold the same figures.
struct ConversationSources {
    enum Location {
        /// The application is not installed, or nothing on this Mac can read its records.
        case nowhere
        /// cc-switch's log of the requests it forwarded.
        case gateway
        /// The files the application writes itself.
        case ownRecords
    }

    var claudeCode: Bool
    var codex: Bool
    var antigravity: Location
    var dsh: Location

    init(toolchain: Toolchain) {
        claudeCode = toolchain.claudeCode
        codex = toolchain.codex
        antigravity = !toolchain.antigravity ? .nowhere : toolchain.ccSwitch ? .gateway : .ownRecords
        dsh = !toolchain.dsh ? .nowhere : toolchain.ccSwitch ? .gateway : .ownRecords
    }

    /// The applications whose spend is counted, in the order the page lists them.
    var countedApps: [ConversationApp] {
        var apps: [ConversationApp] = []
        if claudeCode { apps.append(.claudeCode) }
        if codex { apps.append(.codex) }
        if antigravity != .nowhere { apps.append(.antigravity) }
        if dsh != .nowhere { apps.append(.dsh) }
        return apps
    }

    /// Whether a row of the gateway's log belongs to an application that is counted.
    func counts(_ app: ConversationApp) -> Bool {
        switch app {
        case .claudeCode: return claudeCode
        case .codex: return codex
        case .antigravity: return antigravity != .nowhere
        case .dsh: return dsh != .nowhere
        // The desktop application and unknown applications only leave a trace in the gateway's log.
        case .claudeDesktop, .other: return true
        }
    }
}

/// Reads conversation spend from the session records the local tools already keep. Files are parsed
/// once and cached by modification time and size; only cc-switch rows are queried on every load.
struct ConversationClient {
    private struct FileRecords: Codable {
        var modified: Double
        var size: Int
        var records: [ConversationRecord]
        /// Finished turns with the time their first token took; only Codex rollouts keep them.
        var turns: [ConversationTiming] = []
    }

    /// The parsed records of the files that changed inside a window, by application.
    private struct Index: Codable {
        var version: Int
        var claude: [String: FileRecords] = [:]
        var codex: [String: FileRecords] = [:]
        var antigravity: [String: FileRecords] = [:]
        var dsh: [String: FileRecords] = [:]
    }

    // Records gained a timing and Codex files their turns; an index written before that is parsed again.
    private static let cacheVersion = 3

    private let home: URL
    private let cacheURL: URL
    private let calendar: Calendar
    private var databaseURL: URL { home.appendingPathComponent(".cc-switch/cc-switch.db") }
    /// Where the store keeps the figures of its last reading, to show them before the first one of a run.
    var savedReportsURL: URL { cacheURL.deletingLastPathComponent().appendingPathComponent("conversation-reports.json") }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         cacheURL: URL? = nil, calendar: Calendar = .current) {
        self.home = home
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Caches")
        self.cacheURL = cacheURL ?? base.appendingPathComponent("local.pulsebar.monitor", isDirectory: true)
            .appendingPathComponent("conversation-index.json")
        self.calendar = calendar
    }

    /// Everything one reading of the session records found. A report is cut from it for either
    /// period, so switching periods needs no second reading.
    struct Reading {
        var records: [ConversationRecord]
        var problems: [String]
        var footnotes: [String]
        /// False when no installed tool leaves records that can be counted.
        var counted: Bool
        var now: Date
        var calendar: Calendar

        func report(for period: ConversationPeriod) -> ConversationReport {
            guard counted else {
                return ConversationReport(period: period, state: .unavailable("未检测到可读取会话记录的工具。"), updatedAt: now)
            }
            return ConversationAggregator.report(from: records, period: period, now: now, calendar: calendar,
                                                 problems: problems, footnotes: footnotes)
        }
    }

    /// Reads the records of the installed tools, parsing again only the files that changed since
    /// the last reading.
    func read(toolchain: Toolchain, now: Date = Date()) -> Reading {
        let sources = ConversationSources(toolchain: toolchain)
        let counted = sources.countedApps
        guard !counted.isEmpty else {
            return Reading(records: [], problems: [], footnotes: [], counted: false, now: now, calendar: calendar)
        }
        // The whole week is indexed so that both periods come out of one reading.
        let weekStart = ConversationAggregator.start(of: .week, now: now, calendar: calendar)
        var problems: [String] = []
        let index = loadIndex(since: weekStart, base: loadCache(), sources: sources, problems: &problems)
        var records = index.claude.values.flatMap(\.records) + index.codex.values.flatMap(\.records)
            + index.antigravity.values.flatMap(\.records) + index.dsh.values.flatMap(\.records)
        if sources.antigravity == .gateway || sources.dsh == .gateway {
            let outcome = gatewayRecords(since: weekStart, now: now)
            records += outcome.records.filter { sources.counts($0.app) }
            if let problem = outcome.problem { problems.append(problem) }
        }
        saveCache(pruned(index, since: weekStart))
        return Reading(records: records, problems: problems, footnotes: ConversationAggregator.footnotes(for: counted),
                       counted: true, now: now, calendar: calendar)
    }

    /// The spend of one period, as a single reading reports it.
    func fetch(period: ConversationPeriod, now: Date = Date(), toolchain: Toolchain) -> ConversationReport {
        read(toolchain: toolchain, now: now).report(for: period)
    }

    /// Leaves out the files that have aged out of the window, so the cache does not grow without end.
    private func pruned(_ index: Index, since: Date) -> Index {
        func current(_ entries: [String: FileRecords]) -> [String: FileRecords] {
            entries.filter { identity(of: URL(fileURLWithPath: $0.key))?.modified ?? 0 >= since.timeIntervalSince1970 }
        }
        var index = index
        index.claude = current(index.claude)
        index.codex = current(index.codex)
        index.antigravity = current(index.antigravity)
        index.dsh = current(index.dsh)
        return index
    }

    // MARK: - Index

    /// The records of every file modified since `since`. `base` keeps the entries of the files
    /// outside the window as they are, so a short window does not parse the whole week again.
    private func loadIndex(since: Date, base: Index?, sources: ConversationSources,
                           problems: inout [String]) -> Index {
        var index = Index(version: Self.cacheVersion)
        if sources.claudeCode {
            let (entries, failures) = indexed(base?.claude ?? [:], under: home.appendingPathComponent(".claude/projects", isDirectory: true),
                                              suffix: "jsonl", since: since) { parseClaude($0, since: since) }
            index.claude = entries
            if failures > 0 { problems.append("\(failures) 个 Claude Code 会话文件读取失败") }
        }
        if sources.codex {
            let (entries, failures) = indexed(base?.codex ?? [:], under: home.appendingPathComponent(".codex/sessions", isDirectory: true),
                                              suffix: "jsonl", since: since) { url in
                parseCodex(url, session: url.deletingPathExtension().lastPathComponent, since: since)
            }
            index.codex = entries
            if failures > 0 { problems.append("\(failures) 个 Codex 会话文件读取失败") }
        }
        if sources.antigravity == .ownRecords {
            let (entries, failures) = indexed(base?.antigravity ?? [:],
                                              under: home.appendingPathComponent(".gemini/antigravity/conversations", isDirectory: true),
                                              suffix: "db", since: since) { parseAntigravity($0, since: since) }
            // A record keeps the name its model number had when it was parsed.
            index.antigravity = entries.mapValues { entry in
                var entry = entry
                entry.records = AntigravityRecords.naming(entry.records)
                return entry
            }
            if failures > 0 { problems.append("\(failures) 个 Antigravity 会话库读取失败") }
        }
        if sources.dsh == .ownRecords {
            let (entries, failures) = indexed(base?.dsh ?? [:], under: home.appendingPathComponent(".dsh/sessions", isDirectory: true),
                                              suffix: "zstd", since: since) { parseDsh($0, since: since) }
            index.dsh = entries
            if failures > 0 { problems.append("\(failures) 个 dsh 会话文件读取失败") }
        }
        return index
    }

    /// Reuses the cached entry of a file that did not change and parses the others.
    private func indexed(_ cached: [String: FileRecords], under root: URL, suffix: String, since: Date,
                         _ parse: (URL) -> FileRecords?) -> (entries: [String: FileRecords], failures: Int) {
        var entries = cached
        var failures = 0
        for url in files(under: root, since: since, suffix: suffix) {
            if let entry = cached[url.path], matches(entry, url) { continue }
            if let entry = parse(url) {
                entries[url.path] = entry
            } else {
                entries.removeValue(forKey: url.path)
                failures += 1
            }
        }
        return (entries, failures)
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
        var turns: [ConversationTiming] = []
        var model = ""
        var sequence = 0
        var turnOutput = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            if let seen = ConversationParsing.codexModel(object) { model = seen }
            sequence += 1
            guard let record = ConversationParsing.codexRecord(object, model: model, session: session, sequence: sequence) else {
                // A turn is timed up to its first token, so it is kept when it ends.
                if let end = ConversationParsing.codexTurnEnd(object) {
                    if let turn = Self.turn(output: turnOutput, model: model, at: end.at, firstTokenMs: end.firstTokenMs),
                       end.at >= since {
                        turns.append(turn)
                    }
                    turnOutput = 0
                } else if ConversationParsing.codexTurnAborted(object) {
                    turnOutput = 0
                }
                continue
            }
            turnOutput += record.outputTokens
            guard record.at >= since else { continue }
            records.append(record)
        }
        return FileRecords(modified: identity.modified, size: identity.size, records: records, turns: turns)
    }

    /// A finished turn counts as one request whose whole duration lies before its first token, which
    /// leaves the decoding that follows unmeasured.
    private static func turn(output: Int, model: String, at: Date, firstTokenMs: Int?) -> ConversationTiming? {
        guard output > 0 else { return nil }
        return ConversationTiming(app: .codex, model: model.isEmpty ? "unknown" : model, at: at,
                                  outputTokens: output, firstTokenMs: firstTokenMs, totalMs: firstTokenMs)
    }

    // MARK: - Antigravity conversation databases

    private func parseAntigravity(_ url: URL, since: Date) -> FileRecords? {
        guard let identity = identity(of: url) else { return nil }
        let session = url.deletingPathExtension().lastPathComponent
        var records: [ConversationRecord] = []
        let complete = readAntigravity(url, sql: "SELECT idx, step_payload FROM steps WHERE step_type = \(AntigravityRecords.requestStepType)") { statement in
            guard let bytes = sqlite3_column_blob(statement, 1) else { return }
            let payload = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))
            guard let request = AntigravityRecords.request(index: Int(sqlite3_column_int64(statement, 0)), stepPayload: payload),
                  request.startedAt >= since else { return }
            records.append(ConversationRecord(
                app: .antigravity, id: "\(session):\(request.index)", model: AntigravityRecords.modelName(request.modelID),
                at: request.startedAt, inputTokens: request.inputTokens, outputTokens: request.outputTokens,
                cacheReadTokens: request.cacheReadTokens, session: session,
                firstTokenMs: request.firstTokenMs, totalMs: request.totalMs))
        }
        guard complete else { return nil }
        return FileRecords(modified: identity.modified, size: identity.size, records: records)
    }

    // MARK: - dsh sessions

    /// A session is one file of compressed JSON lines inside the folder that names it, which is
    /// also how a gateway names the session.
    private func parseDsh(_ url: URL, since: Date) -> FileRecords? {
        guard let identity = identity(of: url) else { return nil }
        guard url.deletingPathExtension().pathExtension == "jsonl" else {
            return FileRecords(modified: identity.modified, size: identity.size, records: [])
        }
        guard let compressed = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let session = url.deletingLastPathComponent().lastPathComponent
        guard let records = DshRecords.records(inCompressed: compressed, session: session) else { return nil }
        return FileRecords(modified: identity.modified, size: identity.size, records: records.filter { $0.at >= since })
    }

    // MARK: - Gateway session rows

    /// Antigravity and dsh only reach cc-switch through their session logs; the proxy rows for the
    /// other tools are deliberately left out because those tools' own records already count them.
    private func gatewayRecords(since: Date, now: Date) -> (records: [ConversationRecord], problem: String?) {
        var rows: [ConversationRecord] = []
        let sql = """
        SELECT request_id, data_source, model, session_id, input_tokens, cache_read_tokens, output_tokens, created_at,
               cache_creation_tokens, first_token_ms, latency_ms
        FROM proxy_request_logs
        WHERE data_source IN ('agy_session', 'dsh_session') AND created_at >= ? AND created_at <= ?
        """
        let read = readDatabase(databaseURL, sql: sql, bind: { statement in
            sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970))
            sqlite3_bind_int64(statement, 2, Int64(now.timeIntervalSince1970))
        }) { statement in
            rows.append(ConversationRecord(app: Self.app(source: text(statement, 1)), id: text(statement, 0),
                                           model: text(statement, 2),
                                           at: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 7))),
                                           inputTokens: Int(sqlite3_column_int64(statement, 4)),
                                           outputTokens: Int(sqlite3_column_int64(statement, 6)),
                                           cacheReadTokens: Int(sqlite3_column_int64(statement, 5)),
                                           cacheWriteTokens: Int(sqlite3_column_int64(statement, 8)),
                                           session: text(statement, 3),
                                           firstTokenMs: Self.timing(sqlite3_column_int64(statement, 9)),
                                           totalMs: Self.timing(sqlite3_column_int64(statement, 10))))
        }
        return read ? (rows, nil) : ([], "cc-switch 会话记录读取失败")
    }

    // MARK: - Check against the gateway

    /// How the records read from an application's own files compare with the rows the gateway
    /// logged for the same requests, over the last week.
    struct RecordCheck {
        var local = 0
        /// Found by conversation and second, with the same model and tokens.
        var paired = 0
        /// Paired requests whose timing is missing on one side or further apart than the gateway's own clock explains.
        var timingOff = 0
        var largestTimingGapMs = 0
        /// Found by conversation and second, with another model or other tokens.
        var differing = 0
        var onlyLocal = 0
        var onlyGateway = 0
    }

    /// The gateway times a request with a clock of its own, so timings this close still agree.
    static let timingToleranceMs = 10

    func localRecordsCheck(now: Date = Date()) -> [(app: ConversationApp, check: RecordCheck)] {
        let chain = Toolchain.detect(ignoringGateway: true)
        let since = ConversationAggregator.start(of: .week, now: now, calendar: calendar)
        var problems: [String] = []
        let index = loadIndex(since: since, base: nil, sources: ConversationSources(toolchain: chain), problems: &problems)
        let gateway = gatewayRecords(since: since, now: now).records
        func check(_ app: ConversationApp, _ files: [String: FileRecords]) -> RecordCheck {
            var check = RecordCheck()
            var rows: [String: [ConversationRecord]] = [:]
            for record in gateway where record.app == app { rows[Self.pairing(record), default: []].append(record) }
            for record in files.values.flatMap(\.records) {
                check.local += 1
                let key = Self.pairing(record)
                let candidates = rows[key] ?? []
                guard let match = candidates.first(where: {
                    $0.model == record.model && $0.inputTokens == record.inputTokens
                        && $0.outputTokens == record.outputTokens && $0.cacheReadTokens == record.cacheReadTokens
                }) else {
                    if candidates.isEmpty { check.onlyLocal += 1 } else { check.differing += 1 }
                    continue
                }
                rows[key]?.removeAll { $0 == match }
                check.paired += 1
                // A timing one side lacks counts as being further apart than any clock explains.
                let gap = Self.timingGap(match, record) ?? Self.timingToleranceMs + 1
                if gap > Self.timingToleranceMs {
                    check.timingOff += 1
                    check.largestTimingGapMs = max(check.largestTimingGapMs, gap)
                }
            }
            check.onlyGateway = rows.values.reduce(0) { $0 + $1.count }
            return check
        }
        return [(.antigravity, check(.antigravity, index.antigravity)), (.dsh, check(.dsh, index.dsh))]
    }

    private static func pairing(_ record: ConversationRecord) -> String {
        "\(record.session)|\(Int(record.at.timeIntervalSince1970))"
    }

    /// How far apart two records put the moments of a request; nil when only one of them timed it.
    private static func timingGap(_ left: ConversationRecord, _ right: ConversationRecord) -> Int? {
        switch (left.firstTokenMs, right.firstTokenMs, left.totalMs, right.totalMs) {
        case (nil, nil, nil, nil): return 0
        case (let first?, let ownFirst?, let total?, let ownTotal?):
            return max(abs(first - ownFirst), abs(total - ownTotal))
        default: return nil
        }
    }

    private static func timing(_ value: Int64) -> Int? { value > 0 ? Int(value) : nil }

    // MARK: - Timing

    /// How quickly the models answered in the ten minutes before `now`. With cc-switch installed
    /// the gateway timed every request it forwarded; otherwise only the applications that time
    /// their own requests contribute a timing and the rest count towards the output speed alone.
    func pace(now: Date = Date(), toolchain: Toolchain) -> ConversationPaceState {
        let sources = ConversationSources(toolchain: toolchain)
        guard toolchain.ccSwitch else { return localPace(now: now, sources: sources, source: toolchain.timingSource) }
        guard FileManager.default.fileExists(atPath: databaseURL.path) else {
            return .unavailable("未找到 cc-switch 的请求记录，速度无法统计。")
        }
        // The session rows of Codex repeat its proxy rows, so only one of each pair is read.
        let sql = """
        SELECT app_type, data_source, model, output_tokens, first_token_ms, latency_ms, created_at
        FROM proxy_request_logs
        WHERE status_code = 200 AND created_at >= ? AND created_at <= ?
          AND (data_source = 'proxy' OR data_source IN ('agy_session', 'dsh_session'))
          AND (input_tokens > 0 OR cache_read_tokens > 0 OR output_tokens > 0)
        """
        var timings: [ConversationTiming] = []
        let read = readDatabase(databaseURL, sql: sql, bind: { statement in
            sqlite3_bind_int64(statement, 1, Int64(now.addingTimeInterval(-ConversationPace.windowSeconds).timeIntervalSince1970))
            sqlite3_bind_int64(statement, 2, Int64(now.timeIntervalSince1970))
        }) { statement in
            let app = Self.app(source: text(statement, 1), type: text(statement, 0))
            guard sources.counts(app) else { return }
            let first = Int(sqlite3_column_int64(statement, 4))
            let total = Int(sqlite3_column_int64(statement, 5))
            let timed = first > 0 && total > 0
            timings.append(ConversationTiming(
                app: app, model: text(statement, 2),
                at: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 6))),
                outputTokens: Int(sqlite3_column_int64(statement, 3)),
                firstTokenMs: timed ? first : nil, totalMs: timed ? total : nil))
        }
        guard read else { return .unavailable("cc-switch 的请求记录读取失败，速度无法统计。") }
        return ConversationPaceRule.state(for: timings, now: now)
    }

    /// The window as the applications' own records tell it: Antigravity times each request, Codex
    /// only a turn up to its first token, and Claude Code's records carry no timing at all.
    private func localPace(now: Date, sources: ConversationSources, source: ConversationTimingSource) -> ConversationPaceState {
        let since = now.addingTimeInterval(-ConversationPace.windowSeconds)
        var problems: [String] = []
        let index = loadIndex(since: since, base: loadCache(), sources: sources, problems: &problems)
        var timings: [ConversationTiming] = []
        func inside(_ at: Date) -> Bool { at >= since && at <= now }
        for record in index.claude.values.flatMap(\.records) where inside(record.at) { timings.append(record.timing) }
        if sources.dsh == .ownRecords {
            for record in index.dsh.values.flatMap(\.records) where inside(record.at) { timings.append(record.timing) }
        }
        if sources.codex {
            for turn in index.codex.values.flatMap(\.turns) where inside(turn.at) { timings.append(turn) }
        }
        saveCache(index)
        return ConversationPaceRule.state(for: timings, now: now, source: source)
    }

    /// The application a gateway row belongs to. Antigravity and dsh only reach it through their
    /// session logs, so the row's source names them.
    private static func app(source: String, type: String = "") -> ConversationApp {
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

    // MARK: - SQLite

    /// Runs one statement and says whether it ran to the end.
    private func scan(_ path: String, flags: Int32, sql: String, bind: (OpaquePointer) -> Void,
                      row: (OpaquePointer) -> Void) -> Bool {
        var database: OpaquePointer?
        guard sqlite3_open_v2(path, &database, flags, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return false
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 5_000)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        bind(statement!)
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement!)
            case SQLITE_DONE: return true
            default: return false
            }
        }
    }

    /// A database in the common journal mode is read where it lies.
    private func readDatabase(_ url: URL, sql: String, bind: (OpaquePointer) -> Void = { _ in },
                              row: (OpaquePointer) -> Void) -> Bool {
        scan(url.path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, sql: sql, bind: bind, row: row)
    }

    /// Antigravity keeps its databases in WAL mode, which a read-only connection cannot open. While
    /// no journal is waiting the database is read where it lies, as if it never changed; while a
    /// journal exists a temporary copy of it and of its journal is read instead.
    private func readAntigravity(_ url: URL, sql: String, row: (OpaquePointer) -> Void) -> Bool {
        if !FileManager.default.fileExists(atPath: url.path + "-wal"),
           scan("file:" + url.path + "?mode=ro&immutable=1",
                flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI,
                sql: sql, bind: { _ in }, row: row) {
            return true
        }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("local.pulsebar.monitor-read", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? manager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
        defer { try? manager.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        for suffix in ["", "-wal", "-shm"] where manager.fileExists(atPath: url.path + suffix) {
            guard (try? manager.copyItem(atPath: url.path + suffix, toPath: copy.path + suffix)) != nil else { return false }
        }
        // SQLite writes a journal of its own beside the copy, so the copy is opened writable.
        return scan(copy.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, sql: sql, bind: { _ in }, row: row)
    }

    // MARK: - Cache and files

    private func files(under root: URL, since: Date, suffix: String) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == suffix {
            if let identity = identity(of: url), identity.modified >= since.timeIntervalSince1970 { result.append(url) }
        }
        return result
    }

    /// When a file last changed and how large it is. The write-ahead log SQLite keeps beside a
    /// database counts as part of it: the newest rows wait there until they are merged into the file.
    private func identity(of url: URL) -> (modified: Double, size: Int)? {
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        var stamp = modified.timeIntervalSince1970
        var size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        if let log = try? manager.attributesOfItem(atPath: url.path + "-wal"),
           let written = log[.modificationDate] as? Date {
            stamp = max(stamp, written.timeIntervalSince1970)
            size += (log[.size] as? NSNumber)?.intValue ?? 0
        }
        return (stamp, size)
    }

    private func matches(_ entry: FileRecords, _ url: URL) -> Bool {
        guard let identity = identity(of: url) else { return false }
        return entry.modified == identity.modified && entry.size == identity.size
    }

    private func loadCache() -> Index? {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(Index.self, from: data),
              cache.version == Self.cacheVersion else { return nil }
        return cache
    }

    private func saveCache(_ cache: Index) {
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
