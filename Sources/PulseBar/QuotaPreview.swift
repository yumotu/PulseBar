import AppKit
import SwiftUI

/// Renders the quota page from a fixture to a PNG, the same way --preview does for the overview.
enum QuotaPreview {
    private static var window: NSWindow?

    static func render(fixture: QuotaFixture, dark: Bool, path: String) {
        let hosting = NSHostingView(rootView: QuotaView(quota: QuotaStore(fixture: fixture))
            .frame(width: 424, height: 692)
            .background(Color(NSColor.windowBackgroundColor)))
        hosting.frame = NSRect(x: 0, y: 0, width: 424, height: 692)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        if dark { window.appearance = NSAppearance(named: .darkAqua) }
        window.contentView = hosting
        Self.window = window
        window.displayIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(2) }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(2) }
            do { try png.write(to: URL(fileURLWithPath: path)); print("Preview: \(path)") }
            catch { fputs("Preview failed: \(error)\n", stderr); exit(2) }
            NSApp.terminate(nil)
        }
    }
}
