import Foundation

/// Decides when a subscription window deserves a reminder: once as remaining allowance crosses
/// 75%, 50%, 25%, 10% and 5%, and once more when it runs out. Per window per reset cycle, the same
/// figures never announce twice.
public enum QuotaAlertRules {
    /// Remaining percentages that each trigger one reminder.
    public static let thresholds = [75, 50, 25, 10, 5, 0]

    public struct GaugeState: Codable, Sendable, Equatable {
        /// Identifies one reset cycle; empty when the window reports no reset time.
        public var cycle: String
        public var lastRemaining: Double
        public var notified: [Int]

        public init(cycle: String = "", lastRemaining: Double = 1, notified: [Int] = []) {
            self.cycle = cycle; self.lastRemaining = lastRemaining; self.notified = notified
        }
    }

    public struct State: Codable, Sendable, Equatable {
        /// Keyed by "<source id>|<gauge id>".
        public var gauges: [String: GaugeState]

        public init(gauges: [String: GaugeState] = [:]) { self.gauges = gauges }
    }

    public struct Alert: Sendable, Codable, Equatable {
        public var sourceID: String
        public var sourceName: String
        public var gaugeID: String
        public var label: String
        public var remaining: Double
        public var resetsAt: Date?
        /// The 25% step that was crossed; 0 means the window is spent.
        public var threshold: Int

        public init(sourceID: String, sourceName: String, gaugeID: String, label: String,
                    remaining: Double, resetsAt: Date?, threshold: Int) {
            self.sourceID = sourceID; self.sourceName = sourceName; self.gaugeID = gaugeID
            self.label = label; self.remaining = remaining; self.resetsAt = resetsAt; self.threshold = threshold
        }
    }

    /// Compares the figures with what was already announced and returns the reminders to post.
    /// Steps crossed in one sampling interval are folded into a single reminder; its text carries
    /// the real remaining figure, so the lowest crossed step is only the event that fired.
    public static func evaluate(sources: [QuotaSource], state: inout State) -> [Alert] {
        var alerts: [Alert] = []
        for source in sources {
            guard source.kind == .subscription, source.state == .ready || source.state == .refreshing else { continue }
            for group in source.groups {
                for gauge in group.gauges where gauge.kind == .window {
                    guard let remaining = gauge.remaining, remaining.isFinite else { continue }
                    let percent = min(1, max(0, remaining)) * 100
                    let key = "\(source.id)|\(gauge.id)"
                    let cycle = gauge.resetsAt.map { String($0.timeIntervalSince1970) } ?? ""
                    var entry = state.gauges[key] ?? GaugeState()
                    // A new reset time, or a figure that jumped back up, starts the steps over.
                    if entry.cycle != cycle || remaining > entry.lastRemaining + 0.2 {
                        entry = GaugeState(cycle: cycle)
                    }
                    let crossed = thresholds.filter {
                        percent <= Double($0) && entry.lastRemaining * 100 > Double($0) && !entry.notified.contains($0)
                    }
                    if let lowest = crossed.min() {
                        alerts.append(Alert(sourceID: source.id, sourceName: source.name, gaugeID: gauge.id,
                                            label: gauge.label, remaining: remaining, resetsAt: gauge.resetsAt,
                                            threshold: lowest))
                    }
                    for threshold in thresholds where percent <= Double(threshold) && !entry.notified.contains(threshold) {
                        entry.notified.append(threshold)
                    }
                    entry.notified.sort()
                    entry.lastRemaining = remaining
                    state.gauges[key] = entry
                }
            }
        }
        return alerts
    }

    /// The text shown in a system notification; kept next to the rules so both stay in step.
    public static func message(_ alert: Alert, now: Date) -> (title: String, body: String) {
        let spent = alert.threshold == 0 && alert.remaining <= 0.0001
        let title = spent ? "额度已用尽" : "额度提醒"
        let head = "\(alert.sourceName) · \(alert.label)"
        let amount = spent ? "已用尽" : "剩余 \(QuotaFormat.remaining(alert.remaining))"
        let reset = QuotaFormat.reset(alert.resetsAt, now: now).map { "，\($0)" } ?? ""
        return (title, head + " " + amount + reset)
    }
}
