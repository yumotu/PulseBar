import AppKit
import SwiftUI

/// Offscreen snapshots of SwiftUI panels for review; --preview and --quota-preview both end up here.
enum PanelSnapshot {
    private static var window: NSWindow?

    static func write<V: View>(_ view: V, size: NSSize = NSSize(width: 424, height: 692), dark: Bool, to path: String) {
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        if dark { window.appearance = NSAppearance(named: .darkAqua) }
        window.contentView = hosting
        Self.window = window
        window.displayIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            // Offscreen windows have no backing scale, so the Retina density is requested explicitly.
            let bounds = hosting.bounds
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(2) }
            bitmap.size = bounds.size
            hosting.cacheDisplay(in: bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(2) }
            do { try png.write(to: URL(fileURLWithPath: path)); print("Preview: \(path)") }
            catch { fputs("Preview failed: \(error)\n", stderr); exit(2) }
            NSApp.terminate(nil)
        }
    }
}
