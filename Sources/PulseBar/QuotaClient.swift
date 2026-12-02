import Foundation
import PulseCore
import SQLite3

/// Reads allowances using only credentials that already exist on this machine. Nothing is written
/// back, and tokens are held in memory only for the request that needs them.
struct QuotaClient {
    private struct HTTPError: Error { let status: Int }

    private let home = FileManager.default.homeDirectoryForCurrentUser

    var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Caches")
        return base.appendingPathComponent("local.pulsebar.monitor", isDirectory: true)
    }

    // MARK: - Codex

    func codex() -> QuotaSource {
        let now = Date()
        let authURL = home.appendingPathComponent(".codex/auth.json")
        guard let data = try? Data(contentsOf: authURL),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String else {
            return QuotaCatalog.placeholder("codex", state: .unconfigured("未找到 Codex 登录，先启动一次 Codex"))
        }
        if let expiry = Self.jwtExpiry(token), expiry <= now {
            return QuotaCatalog.placeholder("codex", state: .unauthorized("登录已过期，请在 Codex 中重新登录"))
        }
        var headers = ["Authorization": "Bearer \(token)"]
        if let account = tokens["account_id"] as? String { headers["chatgpt-account-id"] = account }
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return QuotaCatalog.placeholder("codex", state: .failed("接口地址无效"))
        }
        do {
            let payload = try get(url, headers: headers)
            return try QuotaParsing.codex(from: payload, models: codexModels(), now: now)
        } catch let error as HTTPError {
            if error.status == 401 {
                return QuotaCatalog.placeholder("codex", state: .unauthorized("登录已过期，请在 Codex 中重新登录"))
            }
            return QuotaCatalog.placeholder("codex", state: .failed("接口返回 HTTP \(error.status)"))
        } catch is URLError {
            return QuotaCatalog.placeholder("codex", state: .offline)
        } catch {
            return QuotaCatalog.placeholder("codex", state: .failed("接口返回了无法识别的数据"))
        }
    }

    private func codexModels() -> [CodexModelName] {
        let url = home.appendingPathComponent(".codex/models_cache.json")
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { model in
            guard let slug = model["slug"] as? String, model["visibility"] as? String == "list" else { return nil }
            return CodexModelName(slug: slug, displayName: model["display_name"] as? String ?? slug)
        }
    }

    // MARK: - Antigravity

    func antigravity() -> QuotaSource {
        let now = Date()
        guard let executable = Self.findExecutable("agy") else {
            return QuotaCatalog.placeholder("antigravity", state: .unconfigured("未找到 agy 命令行"))
        }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        // Without --log-file every query leaves a new log behind in the CLI's own directory.
        process.arguments = ["--log-file", cacheDirectory.appendingPathComponent("agy-usage.log").path,
                             "--print", "/usage", "--output-format", "json"]
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "GEMINI_API_KEY")
        environment.removeValue(forKey: "GOOGLE_GEMINI_BASE_URL")
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return QuotaCatalog.placeholder("antigravity", state: .failed("无法启动 agy"))
        }
        if finished.wait(timeout: .now() + 30) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            return QuotaCatalog.placeholder("antigravity", state: .failed("agy 查询超时"))
        }
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        _ = stderr.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            return QuotaCatalog.placeholder("antigravity", state: .failed("agy 退出码 \(process.terminationStatus)"))
        }
        do {
            return try QuotaParsing.antigravity(from: output, now: now)
        } catch {
            return QuotaCatalog.placeholder("antigravity", state: .failed("agy 返回了无法识别的数据"))
        }
    }

    // MARK: - DeepSeek balances

    func deepSeek() -> QuotaSource {
        let now = Date()
        guard let database = openDatabase() else {
            return QuotaCatalog.placeholder("deepseek", state: .unconfigured("未找到 cc-switch 配置"))
        }
        defer { sqlite3_close(database) }
        let keys = deepSeekKeys(database)
        guard !keys.isEmpty else {
            return QuotaCatalog.placeholder("deepseek", state: .unconfigured("未配置 DeepSeek 官方 key"))
        }
        var groups: [QuotaGroup] = []
        var notices: [QuotaNotice] = []
        var failures = 0
        var lastError: Error?
        for (index, entry) in keys.enumerated() {
            do {
                let data = try get(URL(string: "https://api.deepseek.com/user/balance")!,
                                   headers: ["Authorization": "Bearer \(entry.value)"])
                let (group, notice) = try QuotaParsing.deepSeek(label: entry.label, data: data, index: index)
                groups.append(group)
                if let notice { notices.append(notice) }
            } catch {
                failures += 1
                lastError = error
            }
        }
        guard !groups.isEmpty else {
            if lastError is URLError { return QuotaCatalog.placeholder("deepseek", state: .offline) }
            if let http = lastError as? HTTPError {
                return QuotaCatalog.placeholder("deepseek", state: .failed("余额接口返回 HTTP \(http.status)"))
            }
            return QuotaCatalog.placeholder("deepseek", state: .failed("余额接口返回了无法识别的数据"))
        }
        if failures > 0 {
            notices.append(QuotaNotice(id: "deepseek-failures", model: "DeepSeek key",
                                       status: "\(failures) 个 key 查询失败", level: .warning))
        }
        return QuotaSource(id: "deepseek", name: "DeepSeek", badge: "官方 API", kind: .balance, state: .ready,
                           groups: groups, notices: notices, updatedAt: now)
    }

    private func deepSeekKeys(_ database: OpaquePointer) -> [(label: String, value: String)] {
        var names: [String: [String]] = [:]
        var order: [String] = []
        let sql = "SELECT name, settings_config FROM providers WHERE app_type IN ('claude', 'claude-desktop', 'codex')"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            let name = column(statement, 0)
            let config = Self.providerConfig(column(statement, 1))
            guard let config, config.baseURL?.lowercased().contains("api.deepseek.com") == true,
                  let token = config.token else { continue }
            if names[token] == nil { order.append(token) }
            names[token, default: []].append(name)
        }
        return order.map { token in
            let label = (names[token] ?? []).first { $0 != "default" } ?? "DeepSeek"
            return (label, token)
        }
    }

    // MARK: - Spend recorded for providers that expose no allowance

    func gatewayUsage() -> QuotaSource {
        let now = Date()
        guard let database = openDatabase() else {
            return QuotaCatalog.placeholder("gateway", state: .unconfigured("未找到 cc-switch 配置"))
        }
        defer { sqlite3_close(database) }
        let providers = loadProviders(database)
        var rows: [QuotaParsing.GatewayRow] = []
        let sql = """
        SELECT l.provider_id, l.app_type, l.model, COUNT(*),
               COALESCE(SUM(l.input_tokens + l.cache_read_tokens + l.cache_creation_tokens), 0),
               COALESCE(SUM(l.output_tokens), 0),
               COALESCE(SUM(CASE WHEN l.status_code >= 400 THEN 1 ELSE 0 END), 0)
        FROM proxy_request_logs l
        WHERE l.data_source = 'proxy' AND l.created_at >= CAST(strftime('%s','now') AS INTEGER) - 86400
        GROUP BY 1, 2, 3
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            return QuotaCatalog.placeholder("gateway", state: .failed("无法读取 cc-switch 使用记录"))
        }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            let providerID = column(statement, 0)
            let appType = column(statement, 1)
            let model = column(statement, 2)
            let provider = providers["\(appType)|\(providerID)"]
            let coverage = QuotaParsing.coverage(appType: appType, category: provider?.category,
                                                 baseURL: provider?.baseURL, model: model)
            guard coverage == .none else { continue }
            rows.append(QuotaParsing.GatewayRow(model: model,
                                                requests: Int(sqlite3_column_int64(statement, 3)),
                                                inputTokens: Int(sqlite3_column_int64(statement, 4)),
                                                outputTokens: Int(sqlite3_column_int64(statement, 5)),
                                                failures: Int(sqlite3_column_int64(statement, 6))))
        }
        return QuotaParsing.gatewayUsage(rows: rows, now: now)
    }

    private struct ProviderRow { let category: String?; let baseURL: String? }

    private func loadProviders(_ database: OpaquePointer) -> [String: ProviderRow] {
        var result: [String: ProviderRow] = [:]
        let sql = "SELECT id, app_type, category, settings_config FROM providers"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = column(statement, 0)
            let appType = column(statement, 1)
            let category = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : column(statement, 2)
            result["\(appType)|\(id)"] = ProviderRow(category: category,
                                                     baseURL: Self.providerConfig(column(statement, 3))?.baseURL)
        }
        return result
    }

    // MARK: - Plumbing

    func fetch(_ id: String) -> QuotaSource {
        switch id {
        case "codex": return codex()
        case "antigravity": return antigravity()
        case "deepseek": return deepSeek()
        default: return gatewayUsage()
        }
    }

    private func openDatabase() -> OpaquePointer? {
        let url = home.appendingPathComponent(".cc-switch/cc-switch.db")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return nil
        }
        sqlite3_busy_timeout(database, 5000)
        return database
    }

    private func column(_ statement: OpaquePointer?, _ index: Int32) -> String {
        guard let text = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: text)
    }

    private struct ProviderConfig {
        var baseURL: String?
        var token: String?
    }

    private static func providerConfig(_ json: String) -> ProviderConfig? {
        guard let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let environment = root["env"] as? [String: Any] ?? [:]
        let auth = root["auth"] as? [String: Any] ?? [:]
        var baseURL = environment["ANTHROPIC_BASE_URL"] as? String
        if let config = root["config"] as? String, let found = tomlBaseURL(config) { baseURL = found }
        let token = (environment["ANTHROPIC_AUTH_TOKEN"] as? String)
            ?? (environment["ANTHROPIC_API_KEY"] as? String)
            ?? (auth["OPENAI_API_KEY"] as? String)
        return ProviderConfig(baseURL: baseURL, token: token)
    }

    private static func tomlBaseURL(_ config: String) -> String? {
        guard let range = config.range(of: "base_url") else { return nil }
        let rest = config[range.upperBound...]
        guard let start = rest.firstIndex(of: "\""), let end = rest[rest.index(after: start)...].firstIndex(of: "\"") else { return nil }
        return String(rest[rest.index(after: start)..<end])
    }

    private func get(_ url: URL, headers: [String: String]) throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                box.result = .failure(error)
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                box.result = .failure(HTTPError(status: http.statusCode))
            } else {
                box.result = .success(data ?? Data())
            }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return try box.result.get()
    }

    private final class ResultBox: @unchecked Sendable {
        var result: Result<Data, Error> = .failure(URLError(.unknown))
    }

    private static func findExecutable(_ name: String) -> String? {
        let candidates = [NSString(string: "~/.local/bin/\(name)").expandingTildeInPath,
                          "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) { return path }
        for directory in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
            let path = String(directory) + "/" + name
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    private static func jwtExpiry(_ token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let expiry = root["exp"] as? Double else { return nil }
        return Date(timeIntervalSince1970: expiry)
    }
}
