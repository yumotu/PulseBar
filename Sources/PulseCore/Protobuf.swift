import Foundation

/// Reads the fields of a protobuf message without a schema. Some local records only exist as
/// such blobs, and the few numbers they are read for do not justify a generated decoder.
public enum Protobuf {
    public enum Value: Equatable {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes(Data)
        case fixed32(UInt32)
    }

    public struct Field: Equatable {
        public let number: Int
        public let value: Value

        public var int: Int? {
            guard case .varint(let value) = value, value <= UInt64(Int.max) else { return nil }
            return Int(value)
        }

        /// A signed integer stored the way protobuf stores int32 and int64: ten bytes at worst.
        public var signed: Int64? {
            guard case .varint(let value) = value else { return nil }
            return Int64(bitPattern: value)
        }

        public var double: Double? {
            guard case .fixed64(let value) = value else { return nil }
            return Double(bitPattern: value)
        }

        public var float: Double? {
            guard case .fixed32(let value) = value else { return nil }
            return Double(Float(bitPattern: value))
        }

        /// The bytes read as UTF-8 text.
        public var text: String? {
            guard case .bytes(let data) = value else { return nil }
            return String(data: data, encoding: .utf8)
        }

        /// The bytes read as another message, when they end exactly where the message ends.
        public var message: [Field]? {
            guard case .bytes(let data) = value else { return nil }
            return Protobuf.fields(in: data)
        }
    }

    /// The fields of one message in wire order; nil when the bytes are not a whole message.
    public static func fields(in data: Data) -> [Field]? {
        var result: [Field] = []
        var offset = 0
        let bytes = data.startIndex
        func read(_ count: Int) -> Data? {
            guard count >= 0, offset + count <= data.count else { return nil }
            defer { offset += count }
            return data.subdata(in: bytes + offset..<(bytes + offset + count))
        }
        func varint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while offset < data.count {
                let byte = data[data.startIndex + offset]
                offset += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
                guard shift < 64 else { return nil }
            }
            return nil
        }
        while offset < data.count {
            guard let tag = varint() else { return nil }
            let number = Int(tag >> 3)
            guard number > 0 else { return nil }
            let value: Value?
            switch tag & 7 {
            case 0: value = varint().map(Value.varint)
            case 1: value = read(8).map { Value.fixed64($0.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }) }
            case 2:
                guard let length = varint() else { return nil }
                value = read(Int(length)).map(Value.bytes)
            case 5: value = read(4).map { Value.fixed32($0.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) }
            default: return nil
            }
            guard let value else { return nil }
            result.append(Field(number: number, value: value))
        }
        return result
    }

    /// The first field with this number, as another message.
    public static func message(_ number: Int, in fields: [Field]) -> [Field]? {
        fields.first { $0.number == number }?.message
    }

    /// The first integer stored in this field.
    public static func int(_ number: Int, in fields: [Field]) -> Int? {
        fields.first { $0.number == number }?.int
    }
}
