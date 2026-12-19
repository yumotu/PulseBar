#pragma once

#include <cstdint>
#include <string>

namespace pulsebar {
namespace ai {

// Decompresses a Zstandard frame sequence (supports unknown content size)
// using the repository's bundled CZstd decompression sources.
bool ZstdInflate(const std::uint8_t* data, std::size_t size, std::string* out);

}  // namespace ai
}  // namespace pulsebar
