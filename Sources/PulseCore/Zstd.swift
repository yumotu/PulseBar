import CZstd
import Foundation

/// Decompresses zstd data. dsh writes each session as several frames one after another, so the
/// decoder is driven as a stream rather than asked for one frame of a known size.
enum Zstd {
    /// The decompressed bytes; nil when the data is not zstd. A frame that is still being written
    /// contributes what was decoded of it, as whole lines end before that point.
    static func inflate(_ data: Data) -> Data? {
        guard let stream = ZSTD_createDStream() else { return nil }
        defer { ZSTD_freeDStream(stream) }
        ZSTD_initDStream(stream)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let complete: Bool = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return true }
            var input = ZSTD_inBuffer(src: base, size: raw.count, pos: 0)
            while true {
                let written: Int = buffer.withUnsafeMutableBytes { (room: UnsafeMutableRawBufferPointer) -> Int in
                    var target = ZSTD_outBuffer(dst: room.baseAddress, size: room.count, pos: 0)
                    if ZSTD_isError(ZSTD_decompressStream(stream, &target, &input)) != 0 { return -1 }
                    return target.pos
                }
                if written < 0 { return false }
                output.append(buffer, count: written)
                // The input is used up and the decoder has nothing left to flush.
                if input.pos == input.size && written == 0 { return true }
            }
        }
        return complete ? output : nil
    }
}
