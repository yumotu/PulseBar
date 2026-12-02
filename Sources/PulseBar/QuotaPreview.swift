import AppKit
import SwiftUI
import PulseCore

/// Renders the quota page alone, without the panel's header and footer.
enum QuotaPreview {
    static func render(fixture: QuotaFixture, consumption: ConversationFixture = .normal,
                       period: ConversationPeriod = .today, height: CGFloat = 692,
                       dark: Bool, path: String) {
        let quota = QuotaStore(fixture: fixture)
        let conversation = ConversationStore(fixture: consumption, period: period)
        PanelSnapshot.write(QuotaView(quota: quota, conversation: conversation)
                                .background(Color(NSColor.windowBackgroundColor)),
                            size: NSSize(width: 424, height: height), dark: dark, to: path)
    }
}
