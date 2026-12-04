import AppKit
import SwiftUI
import PulseCore

/// Renders the quota page alone, without the panel's header and footer.
enum QuotaPreview {
    static func render(fixture: QuotaFixture, consumption: ConversationFixture = .normal,
                       period: ConversationPeriod = .today, height: CGFloat = 692,
                       toolchain: Toolchain = .complete, dark: Bool, path: String) {
        let quota = QuotaStore(fixture: fixture, toolchain: toolchain)
        let conversation = ConversationStore(fixture: consumption, period: period, toolchain: toolchain)
        PanelSnapshot.write(QuotaView(quota: quota, conversation: conversation)
                                .background(Color(NSColor.windowBackgroundColor)),
                            size: NSSize(width: 424, height: height), dark: dark, to: path)
    }
}
