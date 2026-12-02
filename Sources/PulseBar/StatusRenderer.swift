import AppKit
import PulseCore

enum StatusRenderer {
    static func image(snapshot: Snapshot, preferences: Preferences, quota: QuotaSummary.Tightest? = nil) -> NSImage {
        var columns: [(String, String, CGFloat)] = []
        let s = snapshot
        for metric in BarMetric.allCases where preferences.shows(metric) {
            switch metric {
            case .cpu: columns.append(("CPU", MetricFormat.percent(s.cpu.usage), 41))
            case .memory: columns.append(("MEM", MetricFormat.percent(s.memory.fraction), 41))
            case .gpu: columns.append(("GPU", MetricFormat.percent(s.gpu.usage), 41))
            case .disk: columns.append(("SSD", MetricFormat.percent(s.disk.fraction), 41))
            case .network:
                columns.append(("↑ " + MetricFormat.rate(s.network.upload, compact: true),
                                "↓ " + MetricFormat.rate(s.network.download, compact: true), 77))
            case .battery:
                if let battery = s.battery { columns.append((battery.charging ? "BAT +" : "BAT", MetricFormat.percent(battery.percent), 41)) }
            case .quota:
                let value = quota.map { QuotaFormat.remaining($0.gauge.remaining, limitReached: $0.gauge.limitReached) } ?? "—"
                columns.append(("AI", value, 41))
            }
        }
        let compact = preferences.compact
        let width: CGFloat = 24 + columns.reduce(0) { $0 + (compact ? max(34, $1.2 - 6) : $1.2) }
        let result = NSImage(size: NSSize(width: width, height: 22), flipped: false) { rect in
            let icon = NSImage(systemSymbolName: preferences.paused ? "pause.circle" : "waveform.path.ecg", accessibilityDescription: "PulseBar")!
            let iconRect = NSRect(x: 3, y: 4, width: 17, height: 14)
            icon.draw(in: iconRect)
            var x: CGFloat = 26
            for (top, bottom, columnWidth) in columns {
                let isNetwork = top.hasPrefix("↑")
                let topAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: isNetwork ? 8.5 : 7.5, weight: .semibold),
                    .foregroundColor: NSColor.black
                ]
                let bottomAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: isNetwork ? 8.5 : 10.5, weight: .medium),
                    .foregroundColor: NSColor.black
                ]
                (top as NSString).draw(at: NSPoint(x: x, y: 11), withAttributes: topAttributes)
                (bottom as NSString).draw(at: NSPoint(x: x, y: 0), withAttributes: bottomAttributes)
                x += compact ? max(34, columnWidth - 6) : columnWidth
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
