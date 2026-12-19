#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "ai/ai_models.h"

namespace pulsebar {
namespace ai {

// Parses ISO-8601 timestamps (with optional fractional seconds and Z/±HH:MM).
bool ParseIso8601Unix(const std::string& text, std::int64_t* outUnixSeconds);

// Parses a Claude Code transcript JSONL file's contents.
void ParseClaudeJsonl(const std::string& content, const std::string& fallbackSession,
                      std::vector<ConversationRecord>* out);

// Parses a Codex session JSONL file's contents.
void ParseCodexJsonl(const std::string& content, const std::string& session,
                     std::vector<ConversationRecord>* out);

// Parses a plain (decompressed) dsh JSONL session file.
void ParseDshJsonl(const std::string& content, const std::string& session,
                   std::vector<ConversationRecord>* out);

// Parses one Antigravity step_payload protobuf blob (step type 15).
bool ParseAntigravityStepPayload(const std::uint8_t* data, std::size_t size,
                                 const std::string& session, int stepIndex,
                                 ConversationRecord* out);

}  // namespace ai
}  // namespace pulsebar
