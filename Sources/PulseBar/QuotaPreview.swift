import AppKit
import SwiftUI

/// Renders the quota page alone, without the panel's header and footer.
enum QuotaPreview {
    static func render(fixture: QuotaFixture, dark: Bool, path: String) {
        PanelSnapshot.write(QuotaView(quota: QuotaStore(fixture: fixture)).background(Color(NSColor.windowBackgroundColor)),
                            dark: dark, to: path)
    }
}
