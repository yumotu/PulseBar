#include "hook.h"

#include "ime.h"

namespace pulsebar {
namespace {

constexpr UINT_PTR kHoldTimerId = 0x5042;
CapsHook* g_hook = nullptr;

}  // namespace

CapsHook::CapsHook() {
    g_hook = this;
    lowIntegrity_ = IsLowIntegrityProcess();
}

CapsHook::~CapsHook() {
    Stop();
    if (g_hook == this) g_hook = nullptr;
}

bool CapsHook::Start() {
    if (running_.load()) return true;
    // A low-integrity process cannot inject keys: Windows drops them silently.
    // Swallowing Caps Lock in that state would turn it into a dead key, so the
    // hook is not installed at all.
    if (lowIntegrity_) return false;

    capsOn_.store(CapsLockOn());

    ready_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!ready_) return false;

    {
        std::lock_guard<std::mutex> lock(actionMutex_);
        stopping_ = false;
        queue_.clear();
    }

    thread_ = std::thread(&CapsHook::ThreadMain, this);
    const DWORD readyStatus = WaitForSingleObject(ready_, 3000);
    CloseHandle(ready_);
    ready_ = nullptr;

    if (readyStatus != WAIT_OBJECT_0 || hook_.load() == nullptr) {
        if (thread_.joinable()) thread_.join();
        return false;
    }

    actions_ = std::thread(&CapsHook::ActionLoop, this);
    running_.store(true);
    return true;
}

void CapsHook::Stop() {
    if (!thread_.joinable()) return;

    running_.store(false);
    const DWORD threadId = threadId_.load();
    if (threadId != 0) PostThreadMessageW(threadId, WM_QUIT, 0, 0);
    if (thread_.joinable()) thread_.join();

    {
        std::lock_guard<std::mutex> lock(actionMutex_);
        stopping_ = true;
    }
    actionCv_.notify_all();
    if (actions_.joinable()) actions_.join();

    hook_.store(nullptr);
    threadId_.store(0);
}

void CapsHook::Apply(const Settings& settings) {
    std::lock_guard<std::mutex> lock(settingsMutex_);
    settings_ = settings;
}

void CapsHook::ThreadMain() {
    threadId_.store(GetCurrentThreadId());

    // Force the thread message queue into existence so timer callbacks and
    // PostThreadMessage(WM_QUIT) have somewhere to land.
    MSG message{};
    PeekMessageW(&message, nullptr, 0, 0, PM_NOREMOVE);

    hook_.store(SetWindowsHookExW(WH_KEYBOARD_LL, &CapsHook::HookProc, GetModuleHandleW(nullptr), 0));
    if (ready_) SetEvent(ready_);
    if (hook_.load() == nullptr) return;

    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }

    UnhookWindowsHookEx(hook_.load());
    hook_.store(nullptr);
}

LRESULT CALLBACK CapsHook::HookProc(int code, WPARAM wParam, LPARAM lParam) {
    if (code >= 0 && g_hook) {
        const auto* info = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lParam);
        if (g_hook->Handle(wParam, *info)) return 1;
    }
    return CallNextHookEx(nullptr, code, wParam, lParam);
}

void CALLBACK CapsHook::HoldTimerProc(HWND, UINT, UINT_PTR id, DWORD) {
    if (!g_hook || id != kHoldTimerId) return;
    if (g_hook->machine_.OnTick(static_cast<std::int64_t>(GetTickCount64()))) {
        g_hook->Enqueue(Action::Hold);
    }
}

bool CapsHook::Handle(WPARAM wParam, const KBDLLHOOKSTRUCT& info) {
    if (lowIntegrity_) return false;
    if (info.vkCode != VK_CAPITAL) return false;
    // Our own injection must pass through, otherwise the caps toggle would be
    // swallowed and the key would stop working entirely.
    if (info.dwExtraInfo == kInjectionTag) return false;

    Settings settings;
    {
        std::lock_guard<std::mutex> lock(settingsMutex_);
        settings = settings_;
    }
    if (!settings.capsEnabled) return false;

    const bool down = wParam == WM_KEYDOWN || wParam == WM_SYSKEYDOWN;
    const std::int64_t now = static_cast<std::int64_t>(GetTickCount64());
    machine_.SetThreshold(settings.holdThresholdMs);

    if (down) {
        if (!machine_.OnDown(now)) return true;  // auto-repeat while held
        SetTimer(nullptr, kHoldTimerId, static_cast<UINT>(settings.holdThresholdMs),
                 &CapsHook::HoldTimerProc);
        return true;
    }

    KillTimer(nullptr, kHoldTimerId);
    const Gesture gesture = machine_.OnUp(now);
    if (gesture == Gesture::Tap) {
        Enqueue(Action::Tap);
    } else if (gesture == Gesture::Hold) {
        Enqueue(Action::Hold);
    }
    return true;
}

void CapsHook::Enqueue(Action action) {
    {
        std::lock_guard<std::mutex> lock(actionMutex_);
        if (stopping_) return;
        queue_.push_back(action);
    }
    actionCv_.notify_one();
}

void CapsHook::ActionLoop() {
    for (;;) {
        Action action = Action::Tap;
        {
            std::unique_lock<std::mutex> lock(actionMutex_);
            actionCv_.wait(lock, [this] { return stopping_ || !queue_.empty(); });
            if (queue_.empty()) {
                if (stopping_) return;
                continue;
            }
            action = queue_.front();
            queue_.pop_front();
        }
        Fire(action);
    }
}

void CapsHook::Fire(Action action) {
    Settings settings;
    {
        std::lock_guard<std::mutex> lock(settingsMutex_);
        settings = settings_;
    }

    if (action == Action::Tap) {
        // macOS behaviour: a tap turns the light off first when caps is on.
        if (settings.tapTurnsOffCaps && capsOn_.load()) {
            FlipCaps();
            return;
        }
        if (settings.tap == TapAction::SwitchIme) {
            SwitchInputMethod(settings.ime);
        } else {
            FlipCaps();
        }
        return;
    }

    if (settings.hold == HoldAction::ToggleCaps) {
        FlipCaps();
    } else {
        SwitchInputMethod(settings.ime);
    }
}

void CapsHook::FlipCaps() {
    ToggleCapsLock();
    capsOn_.store(!capsOn_.load());
}

}  // namespace pulsebar
