#include "ai/ai_parsers.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <map>

#include "ai/json_lite.h"
#include "ai/protobuf.h"

namespace pulsebar {
namespace ai {
namespace {

std::int64_t DaysFromCivil(int y, unsigned m, unsigned d) {
    y -= m <= 2;
    const std::int64_t era = (y >= 0 ? y : y - 399) / 400;
    const unsigned yoe = static_cast<unsigned>(y - era * 400);
    const unsigned doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + static_cast<std::int64_t>(doe) - 719468;
}

bool ParseDigits(const std::string& s, std::size_t pos, std::size_t count, int* out) {
    if (pos + count > s.size()) return false;
    int v = 0;
    for (std::size_t i = 0; i < count; ++i) {
        const char c = s[pos + i];
        if (c < '0' || c > '9') return false;
        v = v * 10 + (c - '0');
    }
    *out = v;
    return true;
}

template <typename Fn>
void ForEachLine(const std::string& content, Fn&& fn) {
    std::size_t pos = 0;
    int lineIdx = 0;
    while (pos < content.size()) {
        std::size_t end = content.find('\n', pos);
        if (end == std::string::npos) end = content.size();
        std::size_t len = end - pos;
        if (len > 0 && content[pos + len - 1] == '\r') --len;
        if (len > 0) fn(content.data() + pos, len, lineIdx);
        pos = (end == content.size()) ? end : end + 1;
        ++lineIdx;
    }
}

bool ProtoTimestampNanos(const std::vector<ProtoField>& fields, int fieldNumber,
                         std::int64_t* outNanos) {
    std::vector<ProtoField> ts;
    if (!GetProtoMessage(fields, fieldNumber, &ts)) return false;
    std::int64_t seconds = 0;
    if (!GetProtoInt(ts, 1, &seconds)) return false;
    if (seconds < 0 || seconds > (INT64_MAX / 1000000000ll) - 1) return false;
    std::int64_t nanos = 0;
    GetProtoInt(ts, 2, &nanos);
    *outNanos = seconds * 1000000000ll + nanos;
    return true;
}

int ElapsedMsFromNanos(std::int64_t start, std::int64_t end) {
    if (end < start) return 0;
    const std::int64_t ms = (end - start) / 1000000ll;
    return (ms > 0 && ms < INT32_MAX) ? static_cast<int>(ms) : 0;
}

}  // namespace

bool ParseIso8601Unix(const std::string& text, std::int64_t* outUnixSeconds) {
    if (!outUnixSeconds || text.size() < 19) return false;
    int y = 0, mon = 0, d = 0, hh = 0, mm = 0, ss = 0;
    if (!ParseDigits(text, 0, 4, &y) || text[4] != '-' || !ParseDigits(text, 5, 2, &mon) ||
        text[7] != '-' || !ParseDigits(text, 8, 2, &d) ||
        (text[10] != 'T' && text[10] != 't' && text[10] != ' ') ||
        !ParseDigits(text, 11, 2, &hh) || text[13] != ':' || !ParseDigits(text, 14, 2, &mm) ||
        text[16] != ':' || !ParseDigits(text, 17, 2, &ss)) {
        return false;
    }
    if (mon < 1 || mon > 12 || d < 1 || d > 31 || hh > 23 || mm > 59 || ss > 60) return false;

    std::size_t pos = 19;
    if (pos < text.size() && text[pos] == '.') {
        ++pos;
        while (pos < text.size() && std::isdigit(static_cast<unsigned char>(text[pos]))) ++pos;
    }

    int tzOffset = 0;
    if (pos < text.size()) {
        if (text[pos] == 'Z' || text[pos] == 'z') {
            tzOffset = 0;
        } else if (text[pos] == '+' || text[pos] == '-') {
            const int sign = text[pos] == '+' ? 1 : -1;
            int tzh = 0, tzm = 0;
            if (ParseDigits(text, pos + 1, 2, &tzh)) {
                if (pos + 5 < text.size() && text[pos + 3] == ':') {
                    ParseDigits(text, pos + 4, 2, &tzm);
                } else if (pos + 4 < text.size()) {
                    ParseDigits(text, pos + 3, 2, &tzm);
                }
                tzOffset = sign * (tzh * 3600 + tzm * 60);
            }
        }
    }

    const std::int64_t days = DaysFromCivil(y, static_cast<unsigned>(mon), static_cast<unsigned>(d));
    const std::int64_t sec = days * 86400ll + hh * 3600ll + mm * 60ll + ss - tzOffset;
    *outUnixSeconds = sec;
    return true;
}

void ParseClaudeJsonl(const std::string& content, const std::string& fallbackSession,
                      std::vector<ConversationRecord>* out) {
    if (!out) return;
    ForEachLine(content, [&](const char* data, std::size_t len, int) {
        JsonValue root;
        if (!ParseJson(data, len, &root) || !root.isObject()) return;
        if (root.getString("type") != "assistant") return;
        const JsonValue* msg = root.get("message");
        if (!msg || !msg->isObject()) return;
        const JsonValue* usage = msg->get("usage");
        if (!usage || !usage->isObject()) return;

        const std::int64_t input = usage->getInt64("input_tokens");
        const std::int64_t output = usage->getInt64("output_tokens");
        const std::int64_t cacheRead = usage->getInt64("cache_read_input_tokens");
        const std::int64_t cacheWrite = usage->getInt64("cache_creation_input_tokens");
        if (input + output + cacheRead + cacheWrite <= 0) return;

        const std::string model = msg->getString("model");
        if (model.empty() || model == "<synthetic>") return;

        std::int64_t at = 0;
        if (!ParseIso8601Unix(root.getString("timestamp"), &at)) return;

        std::string session = root.getString("sessionId");
        if (session.empty()) session = fallbackSession;
        std::string id = msg->getString("id");
        if (id.empty()) {
            id = session + "-" + std::to_string(at) + "-" + std::to_string(input) + "-" +
                 std::to_string(output) + "-" + std::to_string(cacheRead);
        }

        ConversationRecord r;
        r.app = ConversationApp::ClaudeCode;
        r.id = std::move(id);
        r.model = model;
        r.atUnixSec = at;
        r.inputTokens = input;
        r.outputTokens = output;
        r.cacheReadTokens = cacheRead;
        r.cacheWriteTokens = cacheWrite;
        r.session = std::move(session);
        out->push_back(std::move(r));
    });
}

void ParseCodexJsonl(const std::string& content, const std::string& session,
                     std::vector<ConversationRecord>* out) {
    if (!out) return;
    std::string currentModel = "unknown";
    int sequence = 0;
    ForEachLine(content, [&](const char* data, std::size_t len, int) {
        JsonValue root;
        if (!ParseJson(data, len, &root) || !root.isObject()) return;
        const JsonValue* payload = root.get("payload");
        if (!payload || !payload->isObject()) return;

        const std::string model = payload->getString("model");
        if (!model.empty()) currentModel = model;

        if (payload->getString("type") == "token_count") {
            const JsonValue* info = payload->get("info");
            if (!info || !info->isObject()) return;
            const JsonValue* last = info->get("last_token_usage");
            if (!last || !last->isObject()) return;

            const std::int64_t rawInput = last->getInt64("input_tokens");
            const std::int64_t cached = last->getInt64("cached_input_tokens");
            const std::int64_t output = last->getInt64("output_tokens");
            const std::int64_t written = last->getInt64("cache_write_input_tokens");
            const std::int64_t input = rawInput > cached ? (rawInput - cached) : 0;
            if (input + output + cached + written <= 0) return;

            std::int64_t at = 0;
            if (!ParseIso8601Unix(root.getString("timestamp"), &at)) return;

            ConversationRecord r;
            r.app = ConversationApp::Codex;
            r.id = session + ":" + std::to_string(sequence++);
            r.model = currentModel;
            r.atUnixSec = at;
            r.inputTokens = input;
            r.outputTokens = output;
            r.cacheReadTokens = cached;
            r.cacheWriteTokens = written;
            r.session = session;
            out->push_back(std::move(r));
        } else if (payload->getString("type") == "task_complete") {
            const int ttft = static_cast<int>(payload->getInt64("time_to_first_token_ms"));
            if (ttft > 0 && !out->empty() && out->back().app == ConversationApp::Codex &&
                out->back().session == session && out->back().firstTokenMs == 0) {
                out->back().firstTokenMs = ttft;
            }
        }
    });
}

void ParseDshJsonl(const std::string& content, const std::string& session,
                   std::vector<ConversationRecord>* out) {
    if (!out) return;
    using StepKey = std::pair<std::int64_t, std::int64_t>;
    std::map<StepKey, double> starts;

    ForEachLine(content, [&](const char* data, std::size_t len, int lineIdx) {
        JsonValue root;
        if (!ParseJson(data, len, &root) || !root.isObject()) return;
        const JsonValue* payload = root.get("data");
        if (!payload || !payload->isObject()) return;
        const std::string type = root.getString("type");
        const double timeMs = root.getDouble("time");

        if (type == "step/start") {
            if (timeMs > 0.0 && payload->get("turn") && payload->get("step")) {
                starts[{payload->getInt64("turn"), payload->getInt64("step")}] = timeMs;
            }
        } else if (type == "assistant/message") {
            const JsonValue* usage = payload->get("usage");
            const JsonValue* msg = payload->get("message");
            const JsonValue* source = msg ? msg->get("source") : nullptr;
            if (!usage || !source) return;
            const std::string model = source->getString("model");
            if (model.empty() || timeMs <= 0.0) return;

            const std::int64_t input = usage->getInt64("inputTokens");
            const std::int64_t output = usage->getInt64("outputTokens");
            const std::int64_t cacheRead = usage->getInt64("cacheReadTokens");
            const std::int64_t cacheWrite = usage->getInt64("cacheWriteTokens");
            if (input + output + cacheRead + cacheWrite <= 0) return;

            double startMs = 0.0;
            if (payload->get("turn") && payload->get("step")) {
                const auto it =
                    starts.find({payload->getInt64("turn"), payload->getInt64("step")});
                if (it != starts.end()) startMs = it->second;
            }

            double firstChunkMs = 0.0;
            const JsonValue* stream = payload->get("stream");
            if (stream && stream->isArray() && !stream->asArray().empty()) {
                const JsonValue& first = stream->asArray()[0];
                firstChunkMs = first.getDouble("time");
                if (firstChunkMs <= 0.0) firstChunkMs = first.getDouble("time0");
            }

            const JsonValue* seqVal = root.get("seq");
            const std::string id =
                seqVal ? (session + ":" + std::to_string(seqVal->asInt64()))
                       : (session + ":" + std::to_string(lineIdx));

            ConversationRecord r;
            r.app = ConversationApp::Dsh;
            r.id = id;
            r.model = model;
            r.atUnixSec = static_cast<std::int64_t>(timeMs / 1000.0);
            r.inputTokens = input;
            r.outputTokens = output;
            r.cacheReadTokens = cacheRead;
            r.cacheWriteTokens = cacheWrite;
            r.session = session;
            if (startMs > 0.0 && firstChunkMs >= startMs) {
                r.firstTokenMs = static_cast<int>(std::floor(firstChunkMs - startMs));
            }
            if (startMs > 0.0 && timeMs >= startMs) {
                r.totalMs = static_cast<int>(std::floor(timeMs - startMs));
            }
            out->push_back(std::move(r));
        }
    });
}

bool ParseAntigravityStepPayload(const std::uint8_t* data, std::size_t size,
                                 const std::string& session, int stepIndex,
                                 ConversationRecord* out) {
    if (!out) return false;
    std::vector<ProtoField> step;
    if (!DecodeProtobuf(data, size, &step)) return false;
    std::int64_t stepType = 0;
    if (!GetProtoInt(step, 1, &stepType) || stepType != 15) return false;

    std::vector<ProtoField> req;
    if (!GetProtoMessage(step, 5, &req)) return false;

    std::int64_t startNanos = 0;
    if (!ProtoTimestampNanos(req, 1, &startNanos) || startNanos <= 1000000000000000000ll) {
        return false;
    }

    std::vector<ProtoField> usage;
    if (!GetProtoMessage(req, 9, &usage)) return false;

    std::int64_t modelId = 0;
    if (!GetProtoInt(usage, 1, &modelId)) return false;

    std::int64_t input = 0, output = 0, cacheRead = 0;
    GetProtoInt(usage, 2, &input);
    GetProtoInt(usage, 3, &output);
    GetProtoInt(usage, 5, &cacheRead);
    if (input + output + cacheRead <= 0) return false;

    std::int64_t firstNanos = 0, endNanos = 0;
    const bool hasFirst = ProtoTimestampNanos(req, 6, &firstNanos);
    const bool hasEnd = ProtoTimestampNanos(req, 7, &endNanos);

    out->app = ConversationApp::Antigravity;
    out->id = session + ":" + std::to_string(stepIndex);
    out->model = AntigravityModelName(static_cast<int>(modelId));
    out->atUnixSec = startNanos / 1000000000ll;
    out->inputTokens = input;
    out->outputTokens = output;
    out->cacheReadTokens = cacheRead;
    out->cacheWriteTokens = 0;
    out->session = session;
    out->firstTokenMs = hasFirst ? ElapsedMsFromNanos(startNanos, firstNanos) : 0;
    out->totalMs = hasEnd ? ElapsedMsFromNanos(startNanos, endNanos) : 0;
    return true;
}

}  // namespace ai
}  // namespace pulsebar
