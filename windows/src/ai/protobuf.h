#pragma once

#include <cstdint>
#include <vector>

namespace pulsebar {
namespace ai {

enum class ProtoWireType { Varint = 0, Fixed64 = 1, Bytes = 2, Fixed32 = 5 };

struct ProtoField {
    int number = 0;
    ProtoWireType type = ProtoWireType::Varint;
    std::uint64_t intVal = 0;
    std::vector<std::uint8_t> bytesVal;

    bool asInt(std::int64_t* out) const {
        if (type != ProtoWireType::Varint || !out) return false;
        *out = static_cast<std::int64_t>(intVal);
        return true;
    }
};

// Decodes wire-format protobuf fields without a schema. Returns false on
// truncated or malformed input.
bool DecodeProtobuf(const std::uint8_t* data, std::size_t size, std::vector<ProtoField>* out);

const ProtoField* FindProtoField(const std::vector<ProtoField>& fields, int number);
bool GetProtoInt(const std::vector<ProtoField>& fields, int number, std::int64_t* out);
bool GetProtoMessage(const std::vector<ProtoField>& fields, int number,
                     std::vector<ProtoField>* out);

}  // namespace ai
}  // namespace pulsebar
