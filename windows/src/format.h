#pragma once
#include <cstdint>
#include <string>

// Numeric formatting shared with the macOS build (Sources/PulseCore/Metrics.swift,
// MetricFormat). An empty string means "no valid reading" — the UI picks the
// placeholder so the core stays free of glyph decisions.
namespace pulsebar {

std::string percent(double fraction, bool valid);
std::string bytes(std::uint64_t value);
std::string rate(double bytesPerSecond, bool compact, bool valid);
std::string uptimeCn(double seconds);

}  // namespace pulsebar
