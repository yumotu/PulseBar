import AppKit
import SwiftUI

struct QuotaDemoView: View {
    static let size = NSSize(width: 484, height: 786)

    @State private var fixture: QuotaFixture
    @State private var dark: Bool
    @StateObject private var preferences: Preferences
    @StateObject private var store: MonitorStore
    @StateObject private var quota: QuotaStore

    init(fixture: QuotaFixture = .normal, dark: Bool = false) {
        let demoDefaults = UserDefaults(suiteName: "local.pulsebar.demo") ?? .standard
        let prefs = Preferences(defaults: demoDefaults)
        let monitor = MonitorStore(preferences: prefs)
        monitor.page = .quota
        _fixture = State(initialValue: fixture)
        _dark = State(initialValue: dark)
        _preferences = StateObject(wrappedValue: prefs)
        _store = StateObject(wrappedValue: monitor)
        _quota = StateObject(wrappedValue: QuotaStore(fixture: fixture))
    }

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            ZStack {
                Color(NSColor.underPageBackgroundColor)
                DemoPanelHost(dark: dark) {
                    DashboardView(store: store, preferences: preferences, quota: quota, openActivityMonitor: {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                    }, quit: {
                        NSApp.terminate(nil)
                    })
                }
                .frame(width: 424, height: 692)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(dark ? 0.45 : 0.16), radius: 14, y: 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var controlBar: some View {
        HStack(spacing: 12) {
            Picker("场景", selection: $fixture) {
                ForEach(QuotaFixture.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 150)
            .onChange(of: fixture) { newFixture in
                quota.load(newFixture)
            }
            Spacer()
            Toggle("深色", isOn: $dark)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

/// Hosts the DashboardView inside an NSHostingView whose AppKit appearance tracks the dark toggle,
/// ensuring both SwiftUI semantic colors and NSColor.windowBackgroundColor switch cleanly.
private struct DemoPanelHost<Content: View>: NSViewRepresentable {
    let dark: Bool
    let content: Content

    init(dark: Bool, @ViewBuilder content: () -> Content) {
        self.dark = dark
        self.content = content()
    }

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let view = NSHostingView(rootView: content)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ nsView: NSHostingView<Content>, context: Context) {
        nsView.rootView = content
        nsView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

enum QuotaDemo {
    private static var window: NSWindow?
    private static var delegate: WindowDelegate?

    static func open(fixture: QuotaFixture, dark: Bool) {
        NSApp.setActivationPolicy(.regular)
        let hosting = NSHostingView(rootView: QuotaDemoView(fixture: fixture, dark: dark))
        hosting.frame = NSRect(origin: .zero, size: QuotaDemoView.size)
        let window = NSWindow(
            contentRect: hosting.frame,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PulseBar · 模型额度 Demo"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        let closeDelegate = WindowDelegate()
        window.delegate = closeDelegate
        Self.delegate = closeDelegate
        Self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func renderPreview(fixture: QuotaFixture, dark: Bool, path: String) {
        PanelSnapshot.write(QuotaDemoView(fixture: fixture, dark: dark), size: QuotaDemoView.size, dark: dark, to: path)
    }

    private final class WindowDelegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            NSApp.terminate(nil)
        }
    }
}
