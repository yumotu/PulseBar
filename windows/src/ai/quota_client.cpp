#include "ai/quota_client.h"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winhttp.h>

#include <cstdio>
#include <string>

#include "ai/ai_collector.h"
#include "ai/json_lite.h"
#include "ai/sqlite_ro.h"

namespace pulsebar {
namespace ai {
namespace {

bool ReadTextFile(const std::wstring& path, std::string* out) {
    if (!out) return false;
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER sz{};
    if (!GetFileSizeEx(h, &sz) || sz.QuadPart <= 0 || sz.QuadPart > 4ll * 1024 * 1024) {
        CloseHandle(h);
        return false;
    }
    out->resize(static_cast<std::size_t>(sz.QuadPart));
    DWORD got = 0;
    ReadFile(h, &(*out)[0], static_cast<DWORD>(sz.QuadPart), &got, nullptr);
    CloseHandle(h);
    out->resize(got);
    return got > 0;
}

bool HttpGetJson(const wchar_t* host, const wchar_t* path, const std::wstring& authHeader,
                 int* outStatus, std::string* outBody) {
    if (outStatus) *outStatus = 0;
    if (!outBody) return false;
    outBody->clear();

    HINTERNET session = WinHttpOpen(L"PulseBar/1.6.1", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                                    WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!session) return false;
    WinHttpSetTimeouts(session, 5000, 5000, 8000, 8000);

    HINTERNET conn = WinHttpConnect(session, host, INTERNET_DEFAULT_HTTPS_PORT, 0);
    if (!conn) {
        WinHttpCloseHandle(session);
        return false;
    }

    HINTERNET req = WinHttpOpenRequest(conn, L"GET", path, nullptr, WINHTTP_NO_REFERER,
                                       WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
    if (!req) {
        WinHttpCloseHandle(conn);
        WinHttpCloseHandle(session);
        return false;
    }

    std::wstring headers = L"Accept: application/json\r\n";
    if (!authHeader.empty()) {
        headers += L"Authorization: " + authHeader + L"\r\n";
    }

    BOOL ok = WinHttpSendRequest(req, headers.c_str(), static_cast<DWORD>(headers.size()),
                                 WINHTTP_NO_REQUEST_DATA, 0, 0, 0);
    if (ok) ok = WinHttpReceiveResponse(req, nullptr);
    if (ok) {
        DWORD status = 0;
        DWORD statusSize = sizeof(status);
        WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                            WINHTTP_HEADER_NAME_BY_INDEX, &status, &statusSize,
                            WINHTTP_NO_HEADER_INDEX);
        if (outStatus) *outStatus = static_cast<int>(status);

        DWORD avail = 0;
        while (WinHttpQueryDataAvailable(req, &avail) && avail > 0) {
            if (outBody->size() > 2u * 1024u * 1024u) break;
            const std::size_t old = outBody->size();
            outBody->resize(old + avail);
            DWORD read = 0;
            if (!WinHttpReadData(req, &(*outBody)[old], avail, &read)) {
                outBody->resize(old);
                break;
            }
            outBody->resize(old + read);
        }
    }

    WinHttpCloseHandle(req);
    WinHttpCloseHandle(conn);
    WinHttpCloseHandle(session);
    return ok != FALSE;
}

bool RunProcessCapture(const std::wstring& cmdLine, DWORD timeoutMs, std::string* outStdout) {
    if (!outStdout) return false;
    outStdout->clear();

    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    HANDLE readPipe = nullptr, writePipe = nullptr;
    if (!CreatePipe(&readPipe, &writePipe, &sa, 0)) return false;
    SetHandleInformation(readPipe, HANDLE_FLAG_INHERIT, 0);

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    si.hStdOutput = writePipe;
    si.hStdError = writePipe;

    PROCESS_INFORMATION pi{};
    std::wstring mutableCmd = cmdLine;
    const BOOL created =
        CreateProcessW(nullptr, &mutableCmd[0], nullptr, nullptr, TRUE, CREATE_NO_WINDOW,
                       nullptr, nullptr, &si, &pi);
    CloseHandle(writePipe);
    if (!created) {
        CloseHandle(readPipe);
        return false;
    }

    const DWORD start = GetTickCount();
    char buf[4096];
    DWORD read = 0;
    while (true) {
        DWORD avail = 0;
        if (PeekNamedPipe(readPipe, nullptr, 0, nullptr, &avail, nullptr) && avail > 0) {
            if (ReadFile(readPipe, buf, sizeof(buf), &read, nullptr) && read > 0) {
                if (outStdout->size() < 1024u * 1024u) outStdout->append(buf, read);
                continue;
            }
        }
        const DWORD wait = WaitForSingleObject(pi.hProcess, 50);
        if (wait == WAIT_OBJECT_0) {
            while (ReadFile(readPipe, buf, sizeof(buf), &read, nullptr) && read > 0) {
                if (outStdout->size() < 1024u * 1024u) outStdout->append(buf, read);
            }
            break;
        }
        if (GetTickCount() - start > timeoutMs) {
            TerminateProcess(pi.hProcess, 1);
            break;
        }
    }

    CloseHandle(readPipe);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return !outStdout->empty();
}

QuotaSource FetchAntigravityQuota() {
    QuotaSource src;
    src.id = "antigravity";
    src.name = "Google Antigravity";
    src.kind = "subscription";

    const std::wstring exe = FindExecutableWindows(L"agy");
    if (exe.empty()) {
        src.state = "unconfigured";
        src.problem = "未找到 agy 命令";
        return src;
    }

    std::string output;
    const std::wstring cmd = L"\"" + exe + L"\" --print /usage --output-format json";
    if (!RunProcessCapture(cmd, 15000, &output)) {
        src.state = "failed";
        src.problem = "agy /usage 无输出或超时";
        return src;
    }

    JsonValue root;
    if (!ParseJson(output, &root) || !root.isObject()) {
        src.state = "failed";
        src.problem = "无法解析 agy /usage 输出";
        return src;
    }

    src.state = "ready";
    const JsonValue* groups = root.get("groups");
    if (groups && groups->isArray()) {
        for (const auto& g : groups->asArray()) {
            if (!g.isObject()) continue;
            QuotaGroup qg;
            qg.id = g.getString("name", g.getString("id", "group"));
            const JsonValue* windows = g.get("windows");
            if (windows && windows->isArray()) {
                for (const auto& w : windows->asArray()) {
                    if (!w.isObject()) continue;
                    QuotaGauge gauge;
                    gauge.label = w.getString("label", w.getString("name", "窗口"));
                    const JsonValue* rem = w.get("remaining");
                    if (rem && rem->isNumber()) gauge.remaining = rem->asDouble();
                    gauge.resetsAtText = w.getString("resetAt", w.getString("resets_at"));
                    qg.gauges.push_back(std::move(gauge));
                }
            }
            if (!qg.gauges.empty()) src.groups.push_back(std::move(qg));
        }
    }
    return src;
}

QuotaSource FetchCodexQuota() {
    QuotaSource src;
    src.id = "codex";
    src.name = "Codex";
    src.kind = "subscription";

    const std::wstring authPath = UserHomeDir() + L"\\.codex\\auth.json";
    std::string authText;
    if (!ReadTextFile(authPath, &authText)) {
        src.state = "unconfigured";
        src.problem = "未找到 ~/.codex/auth.json";
        return src;
    }

    JsonValue auth;
    if (!ParseJson(authText, &auth) || !auth.isObject()) {
        src.state = "unconfigured";
        src.problem = "Codex 登录态文件格式无效";
        return src;
    }

    std::string token;
    if (const JsonValue* tokens = auth.get("tokens")) {
        token = tokens->getString("access_token");
    }
    if (token.empty()) token = auth.getString("access_token");
    if (token.empty()) {
        src.state = "unauthorized";
        src.problem = "未找到有效 access_token，请在 Codex 重新登录";
        return src;
    }

    int status = 0;
    std::string body;
    if (!HttpGetJson(L"chatgpt.com", L"/backend-api/wham/usage",
                     L"Bearer " + Utf8ToWide(token), &status, &body)) {
        src.state = "offline";
        src.problem = "网络不可用";
        return src;
    }
    if (status == 401 || status == 403) {
        src.state = "unauthorized";
        src.problem = "登录已过期，请在 Codex 重新登录";
        return src;
    }
    if (status < 200 || status >= 300) {
        src.state = "failed";
        src.problem = "接口返回 HTTP " + std::to_string(status);
        return src;
    }

    JsonValue root;
    if (!ParseJson(body, &root) || !root.isObject()) {
        src.state = "failed";
        src.problem = "无法解析 Codex 额度响应";
        return src;
    }

    QuotaGroup qg;
    qg.id = "account";
    qg.models.push_back("账户级共享额度");

    if (const JsonValue* rateLimit = root.get("rate_limit")) {
        const auto addWin = [&](const char* key, const char* label) {
            const JsonValue* w = rateLimit->get(key);
            if (!w || !w->isObject()) return;
            QuotaGauge g;
            g.label = label;
            if (const JsonValue* used = w->get("used_percent")) {
                if (used->isNumber()) g.remaining = std::max(0.0, 1.0 - used->asDouble() / 100.0);
            }
            g.limitReached = w->getBool("limit_reached", false);
            qg.gauges.push_back(std::move(g));
        };
        addWin("primary_window", "5 小时");
        addWin("secondary_window", "每周");
    }
    src.state = "ready";
    if (!qg.gauges.empty()) src.groups.push_back(std::move(qg));
    return src;
}

std::string ReadDeepSeekKeyFromCcSwitch(const std::wstring& dbPath) {
    SqliteDb db;
    if (!db.OpenReadOnly(dbPath)) return {};
    static const char* const kQueries[] = {
        "SELECT settings_config FROM providers WHERE lower(name) LIKE '%deepseek%' LIMIT 1",
        "SELECT config FROM providers WHERE lower(name) LIKE '%deepseek%' LIMIT 1",
    };
    for (const char* q : kQueries) {
        SqliteDb::Stmt stmt;
        if (!db.Prepare(q, &stmt)) continue;
        if (stmt.Step()) {
            const std::string text = stmt.ColumnText(0);
            JsonValue cfg;
            if (ParseJson(text, &cfg) && cfg.isObject()) {
                if (const JsonValue* env = cfg.get("env")) {
                    std::string k = env->getString("ANTHROPIC_AUTH_TOKEN");
                    if (k.empty()) k = env->getString("DEEPSEEK_API_KEY");
                    if (!k.empty()) return k;
                }
                std::string k = cfg.getString("api_key");
                if (!k.empty()) return k;
            }
        }
    }
    return {};
}

QuotaSource FetchDeepSeekQuota(const std::wstring& dbPath) {
    QuotaSource src;
    src.id = "deepseek";
    src.name = "DeepSeek API";
    src.kind = "balance";

    const std::string key = ReadDeepSeekKeyFromCcSwitch(dbPath);
    if (key.empty()) {
        src.state = "unconfigured";
        src.problem = "未在 cc-switch 中找到 DeepSeek API Key";
        return src;
    }

    int status = 0;
    std::string body;
    if (!HttpGetJson(L"api.deepseek.com", L"/user/balance",
                     L"Bearer " + Utf8ToWide(key), &status, &body)) {
        src.state = "offline";
        src.problem = "网络不可用";
        return src;
    }
    if (status == 401 || status == 403) {
        src.state = "unauthorized";
        src.problem = "DeepSeek API Key 无效或已过期";
        return src;
    }
    if (status < 200 || status >= 300) {
        src.state = "failed";
        src.problem = "接口返回 HTTP " + std::to_string(status);
        return src;
    }

    JsonValue root;
    if (!ParseJson(body, &root) || !root.isObject()) {
        src.state = "failed";
        src.problem = "无法解析 DeepSeek 余额响应";
        return src;
    }

    QuotaGroup qg;
    qg.id = "balance";
    if (const JsonValue* infos = root.get("balance_infos")) {
        if (infos->isArray()) {
            for (const auto& info : infos->asArray()) {
                if (!info.isObject()) continue;
                QuotaGauge g;
                g.currency = info.getString("currency", "USD");
                g.amount = info.getString("total_balance", "0");
                g.label = g.currency + " 余额";
                qg.gauges.push_back(std::move(g));
            }
        }
    }
    src.state = "ready";
    if (!qg.gauges.empty()) src.groups.push_back(std::move(qg));
    return src;
}

QuotaSource FetchGatewayUsage24h(const std::wstring& dbPath) {
    QuotaSource src;
    src.id = "gateway";
    src.name = "cc-switch 网关（近 24h）";
    src.kind = "usage";

    SqliteDb db;
    if (!db.OpenReadOnly(dbPath)) {
        src.state = "failed";
        src.problem = "无法打开 cc-switch 数据库";
        return src;
    }

    const std::int64_t since = NowUnixSeconds() - 86400;
    SqliteDb::Stmt stmt;
    const char* sql =
        "SELECT model, COUNT(*), COALESCE(SUM(input_tokens),0), COALESCE(SUM(output_tokens),0), "
        "COALESCE(SUM(CASE WHEN status_code >= 400 THEN 1 ELSE 0 END), 0) "
        "FROM proxy_request_logs WHERE created_at >= ?1 "
        "GROUP BY model ORDER BY COUNT(*) DESC LIMIT 12";
    if (!db.Prepare(sql, &stmt)) {
        src.state = "failed";
        src.problem = "proxy_request_logs 表不可查询";
        return src;
    }
    stmt.BindInt64(1, since);
    while (stmt.Step()) {
        QuotaUsageItem item;
        item.model = stmt.ColumnText(0);
        if (item.model.empty()) continue;
        item.requests = static_cast<int>(stmt.ColumnInt64(1));
        item.inputTokens = stmt.ColumnInt64(2);
        item.outputTokens = stmt.ColumnInt64(3);
        item.failures = static_cast<int>(stmt.ColumnInt64(4));
        src.usage.push_back(std::move(item));
    }
    src.state = "ready";
    return src;
}

}  // namespace

std::vector<QuotaSource> FetchAllQuotas(const Toolchain& tc) {
    std::vector<QuotaSource> out;
    const std::wstring dbPath = UserHomeDir() + L"\\.cc-switch\\cc-switch.db";
    if (tc.antigravity) out.push_back(FetchAntigravityQuota());
    if (tc.codex) out.push_back(FetchCodexQuota());
    if (tc.ccSwitch) {
        out.push_back(FetchDeepSeekQuota(dbPath));
        out.push_back(FetchGatewayUsage24h(dbPath));
    }
    return out;
}

}  // namespace ai
}  // namespace pulsebar
