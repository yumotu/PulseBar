#pragma once

#include <cstdint>
#include <map>
#include <string>
#include <vector>

namespace pulsebar {
namespace ai {

class JsonValue {
public:
    enum class Type { Null, Bool, Number, String, Array, Object };

    JsonValue() = default;
    static JsonValue MakeNull() { return JsonValue{}; }
    static JsonValue MakeBool(bool v);
    static JsonValue MakeNumber(double v);
    static JsonValue MakeString(std::string v);
    static JsonValue MakeArray(std::vector<JsonValue> v);
    static JsonValue MakeObject(std::map<std::string, JsonValue> v);

    Type type() const { return type_; }
    bool isNull() const { return type_ == Type::Null; }
    bool isBool() const { return type_ == Type::Bool; }
    bool isNumber() const { return type_ == Type::Number; }
    bool isString() const { return type_ == Type::String; }
    bool isArray() const { return type_ == Type::Array; }
    bool isObject() const { return type_ == Type::Object; }

    bool asBool(bool fallback = false) const { return isBool() ? boolVal_ : fallback; }
    double asDouble(double fallback = 0.0) const { return isNumber() ? numVal_ : fallback; }
    std::int64_t asInt64(std::int64_t fallback = 0) const;
    const std::string& asString() const { return strVal_; }
    const std::vector<JsonValue>& asArray() const { return arrVal_; }
    const std::map<std::string, JsonValue>& asObject() const { return objVal_; }

    const JsonValue* get(const std::string& key) const;
    std::string getString(const std::string& key, const std::string& fallback = {}) const;
    std::int64_t getInt64(const std::string& key, std::int64_t fallback = 0) const;
    double getDouble(const std::string& key, double fallback = 0.0) const;
    bool getBool(const std::string& key, bool fallback = false) const;

private:
    Type type_ = Type::Null;
    bool boolVal_ = false;
    double numVal_ = 0.0;
    std::string strVal_;
    std::vector<JsonValue> arrVal_;
    std::map<std::string, JsonValue> objVal_;
};

// Parses a single UTF-8 JSON document. Returns true on success.
bool ParseJson(const std::string& input, JsonValue* out);
bool ParseJson(const char* data, std::size_t size, JsonValue* out);

}  // namespace ai
}  // namespace pulsebar
