#pragma once

#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WINVER
#define WINVER 0x0A00
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <thread>

#include "settings.h"
#include "taphold.h"

namespace pulsebar {

// WH_KEYBOARD_LL hook owning the Caps Lock tap/hold behaviour.
//
// The hook callback only judges the gesture and returns; every action (injecting
// Shift, toggling caps) runs on a separate thread, because calling SendInput
// from inside a low-level hook can deadlock and always costs the user latency.
class CapsHook {
public:
    CapsHook();
    ~CapsHook();

    bool Start();
    void Stop();
    void Apply(const Settings& settings);

    bool running() const { return running_.load(); }
    bool capsOn() const { return capsOn_.load(); }
    bool lowIntegrity() const { return lowIntegrity_; }

private:
    enum class Action { Tap, Hold };

    static LRESULT CALLBACK HookProc(int code, WPARAM wParam, LPARAM lParam);
    static void CALLBACK HoldTimerProc(HWND window, UINT message, UINT_PTR id, DWORD ticks);

    void ThreadMain();
    bool Handle(WPARAM wParam, const KBDLLHOOKSTRUCT& info);
    void Enqueue(Action action);
    void ActionLoop();
    void Fire(Action action);
    void FlipCaps();

    std::atomic<HHOOK> hook_{nullptr};
    std::atomic<DWORD> threadId_{0};
    HANDLE ready_ = nullptr;

    std::thread thread_;
    std::thread actions_;
    std::mutex actionMutex_;
    std::condition_variable actionCv_;
    std::deque<Action> queue_;
    bool stopping_ = false;

    std::mutex settingsMutex_;
    Settings settings_;
    TapHoldMachine machine_;

    std::atomic<bool> capsOn_{false};
    std::atomic<bool> running_{false};
    bool lowIntegrity_ = false;
};

}  // namespace pulsebar
