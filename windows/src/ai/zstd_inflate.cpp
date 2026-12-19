#include "ai/zstd_inflate.h"

#include <vector>

#include "zstd.h"

namespace pulsebar {
namespace ai {

bool ZstdInflate(const std::uint8_t* data, std::size_t size, std::string* out) {
    if (!data || size == 0 || !out) return false;
    out->clear();

    ZSTD_DCtx* dctx = ZSTD_createDCtx();
    if (!dctx) return false;

    std::vector<char> chunk(ZSTD_DStreamOutSize());
    ZSTD_inBuffer input{data, size, 0};
    constexpr std::size_t kMaxOutput = 64u * 1024u * 1024u;  // 64 MB safety cap

    bool ok = true;
    while (input.pos < input.size) {
        ZSTD_outBuffer output{chunk.data(), chunk.size(), 0};
        const std::size_t ret = ZSTD_decompressStream(dctx, &output, &input);
        if (ZSTD_isError(ret)) {
            ok = false;
            break;
        }
        if (output.pos > 0) {
            if (out->size() + output.pos > kMaxOutput) {
                ok = false;
                break;
            }
            out->append(chunk.data(), output.pos);
        }
    }

    ZSTD_freeDCtx(dctx);
    return ok && !out->empty();
}

}  // namespace ai
}  // namespace pulsebar
