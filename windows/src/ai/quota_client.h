#pragma once

#include <vector>

#include "ai/ai_models.h"

namespace pulsebar {
namespace ai {

// Fetches model quotas for every installed source (read-only):
// - Antigravity: `agy --print /usage --output-format json`
// - Codex: GET https://chatgpt.com/backend-api/wham/usage (~/.codex/auth.json)
// - DeepSeek: GET https://api.deepseek.com/user/balance (key from cc-switch.db)
// - Gateway: 24h model usage from cc-switch.db `proxy_request_logs`
std::vector<QuotaSource> FetchAllQuotas(const Toolchain& tc);

}  // namespace ai
}  // namespace pulsebar
