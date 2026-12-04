import Foundation
import Testing
@testable import PulseCore

struct ProtobufTests {
    private func varint(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = value
        repeat {
            bytes.append(UInt8(rest & 0x7F) | (rest >= 0x80 ? 0x80 : 0))
            rest >>= 7
        } while rest > 0
        return bytes
    }

    private func field(_ number: Int, varint value: UInt64) -> [UInt8] {
        header(number, wire: 0) + self.varint(value)
    }

    private func header(_ number: Int, wire: UInt64) -> [UInt8] { varint(UInt64(number) << 3 | wire) }

    private func field(_ number: Int, bytes: [UInt8]) -> [UInt8] {
        header(number, wire: 2) + varint(UInt64(bytes.count)) + bytes
    }

    @Test func readsEveryWireTypeInOrder() {
        let seconds: UInt64 = 1_793_900_000
        let measure: Float = 0.123456789
        let bytes = field(1, varint: 300) + field(2, varint: seconds) + header(3, wire: 5)
            + withUnsafeBytes(of: measure.bitPattern) { Array($0) }
            + field(4, bytes: Array("gemini-4-neon-high".utf8))
        let fields = Protobuf.fields(in: Data(bytes))
        #expect(fields?.map(\.number) == [1, 2, 3, 4])
        #expect(Protobuf.int(1, in: fields!) == 300)
        #expect(Protobuf.int(2, in: fields!) == Int(seconds))
        #expect(fields?[2].float == Double(measure) && fields?[2].value == .fixed32(measure.bitPattern))
        #expect(fields?[3].number == 4)
        #expect(fields?.last?.text == "gemini-4-neon-high")
    }

    @Test func readsFixedNumbersAndNestedMessages() {
        let inner = field(1, varint: 7) + field(2, varint: 9)
        let outer = field(5, bytes: inner) + header(6, wire: 1) + withUnsafeBytes(of: 2.5) { Array($0) }
            + header(7, wire: 5) + withUnsafeBytes(of: Float(0.5)) { Array($0) }
        let fields = Protobuf.fields(in: Data(outer))
        #expect(Protobuf.message(5, in: fields!)?.map(\.number) == [1, 2])
        #expect(Protobuf.int(9, in: fields!) == nil)
        #expect(fields?[1].double == 2.5)
        #expect(fields?[2].float == 0.5)
    }

    @Test func aTruncatedOrMalformedMessageIsNotRead() {
        let whole = field(1, varint: 5) + field(2, bytes: [1, 2, 3])
        #expect(Protobuf.fields(in: Data(whole))?.count == 2)
        #expect(Protobuf.fields(in: Data(whole.dropLast())) == nil)
        #expect(Protobuf.fields(in: Data(header(1, wire: 3))) == nil)
        #expect(Protobuf.fields(in: Data(header(1, wire: 6))) == nil)
        #expect(Protobuf.fields(in: Data([0])) == nil)
        #expect(Protobuf.fields(in: Data()) == [])
        // Text is not forced out of bytes that are not UTF-8.
        #expect(Protobuf.fields(in: Data(field(3, bytes: [0xFF, 0xFE])))?.first?.text == nil)
    }

    @Test func aNegativeInt64IsStoredAsATenByteVarint() {
        let fields = Protobuf.fields(in: Data(field(2, varint: UInt64(bitPattern: Int64(-3)))))
        #expect(fields?.first?.signed == -3)
        #expect(fields?.first?.int == nil)
    }
}
