#include "ai/protobuf.h"

#include <cstring>

namespace pulsebar {
namespace ai {
namespace {

bool ReadVarint(const std::uint8_t* data, std::size_t size, std::size_t* offset,
                std::uint64_t* out) {
    std::uint64_t value = 0;
    unsigned shift = 0;
    while (*offset < size) {
        const std::uint8_t byte = data[(*offset)++];
        value |= static_cast<std::uint64_t>(byte & 0x7F) << shift;
        if ((byte & 0x80) == 0) {
            *out = value;
            return true;
        }
        shift += 7;
        if (shift >= 64) return false;
    }
    return false;
}

}  // namespace

bool DecodeProtobuf(const std::uint8_t* data, std::size_t size, std::vector<ProtoField>* out) {
    if (!out) return false;
    out->clear();
    std::size_t offset = 0;
    while (offset < size) {
        std::uint64_t tag = 0;
        if (!ReadVarint(data, size, &offset, &tag)) return false;
        const int number = static_cast<int>(tag >> 3);
        if (number <= 0) return false;
        ProtoField field;
        field.number = number;
        switch (tag & 7u) {
            case 0:
                field.type = ProtoWireType::Varint;
                if (!ReadVarint(data, size, &offset, &field.intVal)) return false;
                break;
            case 1:
                field.type = ProtoWireType::Fixed64;
                if (offset + 8 > size) return false;
                std::memcpy(&field.intVal, data + offset, 8);
                offset += 8;
                break;
            case 2: {
                field.type = ProtoWireType::Bytes;
                std::uint64_t len = 0;
                if (!ReadVarint(data, size, &offset, &len)) return false;
                if (len > size - offset) return false;
                field.bytesVal.assign(data + offset, data + offset + static_cast<std::size_t>(len));
                offset += static_cast<std::size_t>(len);
                break;
            }
            case 5: {
                field.type = ProtoWireType::Fixed32;
                if (offset + 4 > size) return false;
                std::uint32_t v32 = 0;
                std::memcpy(&v32, data + offset, 4);
                field.intVal = v32;
                offset += 4;
                break;
            }
            default:
                return false;
        }
        out->push_back(std::move(field));
    }
    return true;
}

const ProtoField* FindProtoField(const std::vector<ProtoField>& fields, int number) {
    for (const ProtoField& f : fields) {
        if (f.number == number) return &f;
    }
    return nullptr;
}

bool GetProtoInt(const std::vector<ProtoField>& fields, int number, std::int64_t* out) {
    const ProtoField* f = FindProtoField(fields, number);
    return f ? f->asInt(out) : false;
}

bool GetProtoMessage(const std::vector<ProtoField>& fields, int number,
                     std::vector<ProtoField>* out) {
    const ProtoField* f = FindProtoField(fields, number);
    if (!f || f->type != ProtoWireType::Bytes) return false;
    return DecodeProtobuf(f->bytesVal.data(), f->bytesVal.size(), out);
}

}  // namespace ai
}  // namespace pulsebar
