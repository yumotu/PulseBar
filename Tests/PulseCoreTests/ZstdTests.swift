import Foundation
import Testing
@testable import PulseCore

struct ZstdTests {
    /// A zstd frame that stores its content without compression: magic, a header with the content
    /// size, then one last raw block whose three-byte header gives the size.
    private func rawFrame(_ text: String) -> [UInt8] {
        let content = Array(text.utf8)
        let header = UInt32(content.count) << 3 | 1
        return [0x28, 0xB5, 0x2F, 0xFD, 0x20, UInt8(content.count)]
            + [UInt8(header & 0xFF), UInt8((header >> 8) & 0xFF), UInt8((header >> 16) & 0xFF)] + content
    }

    @Test func decompressesOneFrameAndSeveralFramesInARow() throws {
        #expect(Zstd.inflate(Data(rawFrame("abc"))) == Data("abc".utf8))
        #expect(Zstd.inflate(Data(rawFrame("abc") + rawFrame("de"))) == Data("abcde".utf8))
        #expect(Zstd.inflate(Data()) == Data())
    }

    @Test func decompressesCompressedContent() throws {
        // 12,000 bytes of repeated English phrases, compressed with zstd level 3.
        let compressed = try #require(Data(base64Encoded:
            "KLUv/WTgLS0DAMIGFRWQVwckSRIhSL8/VFvVwszMfIzX9QkA0zV2vhktMh3Fcd9ho7Pjgq92BaernV2+j81RY/jY43K4QJT46XI5NX1R+9rXZ8Tggsc2V7DXuEDYFV/UAgQQBmBu58AJEK+DYHYGCcG70w=="))
        let plain = try #require(Zstd.inflate(compressed))
        #expect(plain.count == 12_000)
        #expect(String(decoding: plain.prefix(60), as: UTF8.self).hasPrefix("the quick brown fox jumps over the lazy dog pack my box"))
    }

    @Test func dataThatIsNotZstdIsRefusedButAFrameStillBeingWrittenIsKept() {
        #expect(Zstd.inflate(Data("not compressed".utf8)) == nil)
        // A second frame that is still being written adds nothing; the first one still comes out whole.
        #expect(Zstd.inflate(Data(rawFrame("abc") + [0x28, 0xB5, 0x2F, 0xFD, 0x20, 0x02])) == Data("abc".utf8))
        // A block that is still arriving yields the part of it that is there; its last line is dropped by the reader.
        #expect(Zstd.inflate(Data(Array(rawFrame("abc").dropLast(1)))) == Data("ab".utf8))
    }
}

struct DshRecordsTests {
    private func session(_ lines: [String]) -> Data {
        Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    @Test func messagesAreTimedFromTheStartOfTheirStep() throws {
        let records = DshRecords.records(in: session([
            #"{"type":"step/start","seq":1,"time":1000,"data":{"turn":1,"step":1}}"#,
            #"{"type":"assistant/message","seq":2,"time":3500,"data":{"turn":1,"step":1,"message":{"id":"m1","role":"assistant","source":{"kind":"k","model":"deepseek-flash"}},"usage":{"inputTokens":100,"outputTokens":40,"cacheReadTokens":500,"cacheWriteTokens":0,"reasoningTokens":12},"stream":[{"type":"text","time":1200,"chunk":{"text":"not read"}},{"type":"text","time0":1300}]}}"#,
            #"{"type":"step/start","seq":3,"time":5000,"data":{"turn":1,"step":2}}"#,
            #"{"type":"assistant/message","seq":4,"time":6000,"data":{"turn":1,"step":2,"message":{"source":{"model":"deepseek-flash"}},"usage":{"inputTokens":10,"outputTokens":5}}}"#,
            // A message of a step that never started is counted but not timed; an empty one is not counted.
            #"{"type":"assistant/message","seq":5,"time":7000,"data":{"turn":3,"step":1,"message":{"source":{"model":"other"}},"usage":{"inputTokens":7,"outputTokens":1}}}"#,
            #"{"type":"assistant/message","seq":6,"time":7100,"data":{"turn":3,"step":1,"message":{"source":{"model":"other"}},"usage":{"outputTokens":0}}}"#,
            #"{"type":"user/message","seq":7,"time":7200,"data":{"turn":3,"step":1,"message":{"content":"not read"}}}"#,
        ]), session: "s")
        #expect(records.map(\.id) == ["s:2", "s:4", "s:5"])
        let first = try #require(records.first)
        #expect(first.app == .dsh)
        #expect(first.model == "deepseek-flash")
        #expect(abs(first.at.timeIntervalSince1970 - 3.5) < 1e-9)
        #expect(first.inputTokens == 100)
        #expect(first.outputTokens == 40)
        #expect(first.cacheReadTokens == 500)
        #expect(first.firstTokenMs == 200)
        #expect(first.totalMs == 2_500)
        // Without the stream of the reply only the whole duration is known.
        #expect(records[1].firstTokenMs == nil)
        #expect(records[1].totalMs == 1_000)
        #expect(records[2].firstTokenMs == nil)
        #expect(records[2].totalMs == nil)
    }
}
