#include "ai/json_lite.h"

#include <cmath>
#include <cstdlib>

namespace pulsebar {
namespace ai {
namespace {

constexpr int kMaxDepth = 64;

void AppendUtf8(std::string& out, std::uint32_t cp) {
    if (cp <= 0x7F) {
        out.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FF) {
        out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
        out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0x10FFFF) {
        out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

class Parser {
public:
    Parser(const char* data, std::size_t size) : data_(data), size_(size) {}

    bool Parse(JsonValue* out) {
        SkipWs();
        if (!ParseValue(out, 0)) return false;
        SkipWs();
        return pos_ == size_;
    }

private:
    void SkipWs() {
        while (pos_ < size_) {
            const char c = data_[pos_];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                ++pos_;
            } else {
                break;
            }
        }
    }

    bool Match(const char* literal) {
        std::size_t i = 0;
        while (literal[i] != '\0') {
            if (pos_ + i >= size_ || data_[pos_ + i] != literal[i]) return false;
            ++i;
        }
        pos_ += i;
        return true;
    }

    bool ParseHex4(std::uint32_t* out) {
        if (pos_ + 4 > size_) return false;
        std::uint32_t val = 0;
        for (int i = 0; i < 4; ++i) {
            const char c = data_[pos_ + i];
            val <<= 4;
            if (c >= '0' && c <= '9') {
                val |= static_cast<std::uint32_t>(c - '0');
            } else if (c >= 'a' && c <= 'f') {
                val |= static_cast<std::uint32_t>(c - 'a' + 10);
            } else if (c >= 'A' && c <= 'F') {
                val |= static_cast<std::uint32_t>(c - 'A' + 10);
            } else {
                return false;
            }
        }
        pos_ += 4;
        *out = val;
        return true;
    }

    bool ParseString(std::string* out) {
        if (pos_ >= size_ || data_[pos_] != '"') return false;
        ++pos_;
        out->clear();
        while (pos_ < size_) {
            const unsigned char ch = static_cast<unsigned char>(data_[pos_++]);
            if (ch == '"') return true;
            if (ch < 0x20) return false;
            if (ch == '\\') {
                if (pos_ >= size_) return false;
                const char esc = data_[pos_++];
                switch (esc) {
                    case '"': out->push_back('"'); break;
                    case '\\': out->push_back('\\'); break;
                    case '/': out->push_back('/'); break;
                    case 'b': out->push_back('\b'); break;
                    case 'f': out->push_back('\f'); break;
                    case 'n': out->push_back('\n'); break;
                    case 'r': out->push_back('\r'); break;
                    case 't': out->push_back('\t'); break;
                    case 'u': {
                        std::uint32_t cp = 0;
                        if (!ParseHex4(&cp)) return false;
                        if (cp >= 0xD800 && cp <= 0xDBFF) {
                            if (pos_ + 2 <= size_ && data_[pos_] == '\\' && data_[pos_ + 1] == 'u') {
                                pos_ += 2;
                                std::uint32_t low = 0;
                                if (!ParseHex4(&low)) return false;
                                if (low >= 0xDC00 && low <= 0xDFFF) {
                                    cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                                }
                            }
                        }
                        AppendUtf8(*out, cp);
                        break;
                    }
                    default: return false;
                }
            } else {
                out->push_back(static_cast<char>(ch));
            }
        }
        return false;
    }

    bool ParseNumber(double* out) {
        const std::size_t start = pos_;
        if (pos_ < size_ && data_[pos_] == '-') ++pos_;
        if (pos_ >= size_) return false;
        if (data_[pos_] == '0') {
            ++pos_;
        } else if (data_[pos_] >= '1' && data_[pos_] <= '9') {
            while (pos_ < size_ && data_[pos_] >= '0' && data_[pos_] <= '9') ++pos_;
        } else {
            return false;
        }
        if (pos_ < size_ && data_[pos_] == '.') {
            ++pos_;
            if (pos_ >= size_ || data_[pos_] < '0' || data_[pos_] > '9') return false;
            while (pos_ < size_ && data_[pos_] >= '0' && data_[pos_] <= '9') ++pos_;
        }
        if (pos_ < size_ && (data_[pos_] == 'e' || data_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < size_ && (data_[pos_] == '+' || data_[pos_] == '-')) ++pos_;
            if (pos_ >= size_ || data_[pos_] < '0' || data_[pos_] > '9') return false;
            while (pos_ < size_ && data_[pos_] >= '0' && data_[pos_] <= '9') ++pos_;
        }
        std::string tmp(data_ + start, pos_ - start);
        char* endPtr = nullptr;
        const double val = std::strtod(tmp.c_str(), &endPtr);
        if (!endPtr || endPtr != tmp.c_str() + tmp.size()) return false;
        *out = val;
        return true;
    }

    bool ParseArray(JsonValue* out, int depth) {
        if (depth >= kMaxDepth) return false;
        ++pos_;  // '['
        SkipWs();
        std::vector<JsonValue> arr;
        if (pos_ < size_ && data_[pos_] == ']') {
            ++pos_;
            *out = JsonValue::MakeArray(std::move(arr));
            return true;
        }
        while (pos_ < size_) {
            JsonValue elem;
            if (!ParseValue(&elem, depth + 1)) return false;
            arr.push_back(std::move(elem));
            SkipWs();
            if (pos_ >= size_) return false;
            if (data_[pos_] == ']') {
                ++pos_;
                *out = JsonValue::MakeArray(std::move(arr));
                return true;
            }
            if (data_[pos_] != ',') return false;
            ++pos_;
            SkipWs();
        }
        return false;
    }

    bool ParseObject(JsonValue* out, int depth) {
        if (depth >= kMaxDepth) return false;
        ++pos_;  // '{'
        SkipWs();
        std::map<std::string, JsonValue> obj;
        if (pos_ < size_ && data_[pos_] == '}') {
            ++pos_;
            *out = JsonValue::MakeObject(std::move(obj));
            return true;
        }
        while (pos_ < size_) {
            std::string key;
            if (!ParseString(&key)) return false;
            SkipWs();
            if (pos_ >= size_ || data_[pos_] != ':') return false;
            ++pos_;
            SkipWs();
            JsonValue val;
            if (!ParseValue(&val, depth + 1)) return false;
            obj[std::move(key)] = std::move(val);
            SkipWs();
            if (pos_ >= size_) return false;
            if (data_[pos_] == '}') {
                ++pos_;
                *out = JsonValue::MakeObject(std::move(obj));
                return true;
            }
            if (data_[pos_] != ',') return false;
            ++pos_;
            SkipWs();
        }
        return false;
    }

    bool ParseValue(JsonValue* out, int depth) {
        if (pos_ >= size_) return false;
        const char c = data_[pos_];
        if (c == 'n') {
            if (!Match("null")) return false;
            *out = JsonValue::MakeNull();
            return true;
        }
        if (c == 't') {
            if (!Match("true")) return false;
            *out = JsonValue::MakeBool(true);
            return true;
        }
        if (c == 'f') {
            if (!Match("false")) return false;
            *out = JsonValue::MakeBool(false);
            return true;
        }
        if (c == '"') {
            std::string s;
            if (!ParseString(&s)) return false;
            *out = JsonValue::MakeString(std::move(s));
            return true;
        }
        if (c == '[') return ParseArray(out, depth);
        if (c == '{') return ParseObject(out, depth);
        if (c == '-' || (c >= '0' && c <= '9')) {
            double n = 0.0;
            if (!ParseNumber(&n)) return false;
            *out = JsonValue::MakeNumber(n);
            return true;
        }
        return false;
    }

    const char* data_;
    std::size_t size_;
    std::size_t pos_ = 0;
};

}  // namespace

JsonValue JsonValue::MakeBool(bool v) {
    JsonValue j;
    j.type_ = Type::Bool;
    j.boolVal_ = v;
    return j;
}

JsonValue JsonValue::MakeNumber(double v) {
    JsonValue j;
    j.type_ = Type::Number;
    j.numVal_ = v;
    return j;
}

JsonValue JsonValue::MakeString(std::string v) {
    JsonValue j;
    j.type_ = Type::String;
    j.strVal_ = std::move(v);
    return j;
}

JsonValue JsonValue::MakeArray(std::vector<JsonValue> v) {
    JsonValue j;
    j.type_ = Type::Array;
    j.arrVal_ = std::move(v);
    return j;
}

JsonValue JsonValue::MakeObject(std::map<std::string, JsonValue> v) {
    JsonValue j;
    j.type_ = Type::Object;
    j.objVal_ = std::move(v);
    return j;
}

std::int64_t JsonValue::asInt64(std::int64_t fallback) const {
    if (!isNumber() || !std::isfinite(numVal_)) return fallback;
    return static_cast<std::int64_t>(numVal_);
}

const JsonValue* JsonValue::get(const std::string& key) const {
    if (!isObject()) return nullptr;
    const auto it = objVal_.find(key);
    return it == objVal_.end() ? nullptr : &it->second;
}

std::string JsonValue::getString(const std::string& key, const std::string& fallback) const {
    const JsonValue* v = get(key);
    return (v && v->isString()) ? v->asString() : fallback;
}

std::int64_t JsonValue::getInt64(const std::string& key, std::int64_t fallback) const {
    const JsonValue* v = get(key);
    return (v && v->isNumber()) ? v->asInt64(fallback) : fallback;
}

double JsonValue::getDouble(const std::string& key, double fallback) const {
    const JsonValue* v = get(key);
    return (v && v->isNumber()) ? v->asDouble(fallback) : fallback;
}

bool JsonValue::getBool(const std::string& key, bool fallback) const {
    const JsonValue* v = get(key);
    return (v && v->isBool()) ? v->asBool(fallback) : fallback;
}

bool ParseJson(const std::string& input, JsonValue* out) {
    return ParseJson(input.data(), input.size(), out);
}

bool ParseJson(const char* data, std::size_t size, JsonValue* out) {
    if (!out) return false;
    Parser p(data, size);
    return p.Parse(out);
}

}  // namespace ai
}  // namespace pulsebar
