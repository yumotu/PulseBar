import Foundation
import PulseCore

/// Keeps the announced steps on disk so quitting or relaunching never repeats a reminder.
final class QuotaAlertCenter {
    private static let stateKey = "quotaAlerts.state"

    private let defaults: UserDefaults
    private let notifier: QuotaNotifier
    private var state: QuotaAlertRules.State
    private var enabled: Bool

    init(defaults: UserDefaults = .standard, notifier: QuotaNotifier = QuotaNotifier(), enabled: Bool) {
        self.defaults = defaults
        self.notifier = notifier
        self.enabled = enabled
        if let data = defaults.data(forKey: Self.stateKey),
           let decoded = try? JSONDecoder().decode(QuotaAlertRules.State.self, from: data) {
            state = decoded
        } else {
            state = QuotaAlertRules.State()
        }
    }

    func setEnabled(_ enabled: Bool) { self.enabled = enabled }

    /// Steps are tracked even while reminders are off, so switching them on never replays old ones.
    func consume(_ sources: [QuotaSource], now: Date = Date()) {
        var next = state
        let alerts = QuotaAlertRules.evaluate(sources: sources, state: &next)
        if next != state {
            state = next
            if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.stateKey) }
        }
        guard enabled else { return }
        notifier.post(alerts, now: now)
    }
}
