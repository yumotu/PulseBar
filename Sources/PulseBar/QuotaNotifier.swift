import Foundation
import PulseCore
import UserNotifications

/// Posts reminders through the system notification centre. That centre needs a real app bundle,
/// so a development run of the bare executable simply skips delivery.
final class QuotaNotifier {
    func post(_ alerts: [QuotaAlertRules.Alert], now: Date = Date()) {
        guard !alerts.isEmpty, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { Self.deliver(alerts, now: now) }
                }
            case .authorized, .provisional, .ephemeral:
                Self.deliver(alerts, now: now)
            default:
                break
            }
        }
    }

    /// The settings button asks for permission and shows one sample reminder.
    func preview() {
        let alert = QuotaAlertRules.Alert(sourceID: "preview", sourceName: "PulseBar", gaugeID: "preview",
                                          label: "5 小时", remaining: 0.24,
                                          resetsAt: Date().addingTimeInterval(1_800), threshold: 25)
        post([alert])
    }

    private static func deliver(_ alerts: [QuotaAlertRules.Alert], now: Date) {
        let center = UNUserNotificationCenter.current()
        for alert in alerts {
            let message = QuotaAlertRules.message(alert, now: now)
            let content = UNMutableNotificationContent()
            content.title = message.title
            content.body = message.body
            content.sound = .default
            let identifier = "quota-\(alert.sourceID)-\(alert.gaugeID)-\(UUID().uuidString)"
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }
}
