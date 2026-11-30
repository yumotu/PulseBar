#pragma once
#include <cstdint>

namespace pulsebar {

enum class Gesture { None, Tap, Hold };

// Tap / hold judgement, deliberately free of any Win32 call so the same rules
// can be tested on every platform. Ported from MacCaps' TapHoldMachine:
//   down -> up before the threshold        => Tap
//   down -> threshold reached while held   => Hold (fires immediately)
//   down -> up after the threshold         => Hold (late timer)
class TapHoldMachine {
public:
    void SetThreshold(int milliseconds) { thresholdMs_ = milliseconds > 0 ? milliseconds : 300; }
    int threshold() const { return thresholdMs_; }
    bool isDown() const { return down_; }
    bool holdFired() const { return holdFired_; }

    // Returns false for an auto-repeat (the key is already down).
    bool OnDown(std::int64_t nowMs) {
        if (down_) return false;
        down_ = true;
        holdFired_ = false;
        downAtMs_ = nowMs;
        return true;
    }

    // Called while the key is held; returns true when the hold action fires now.
    bool OnTick(std::int64_t nowMs) {
        if (!down_ || holdFired_) return false;
        if (nowMs - downAtMs_ < thresholdMs_) return false;
        holdFired_ = true;
        return true;
    }

    Gesture OnUp(std::int64_t nowMs) {
        if (!down_) return Gesture::None;
        down_ = false;
        if (holdFired_) {
            holdFired_ = false;
            return Gesture::None;  // the hold already fired while the key was down
        }
        return (nowMs - downAtMs_ < thresholdMs_) ? Gesture::Tap : Gesture::Hold;
    }

    void Reset() {
        down_ = false;
        holdFired_ = false;
        downAtMs_ = 0;
    }

private:
    int thresholdMs_ = 300;
    bool down_ = false;
    bool holdFired_ = false;
    std::int64_t downAtMs_ = 0;
};

}  // namespace pulsebar
