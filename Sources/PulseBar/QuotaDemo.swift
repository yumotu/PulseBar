import AppKit
import SwiftUI

/// Holds the demo's model instances without publishing changes, so hardware samples
/// only re-render the hosted DashboardView and never invalidate QuotaDemoView's control bar.
private final class DemoSession: ObservableObject {
    let preferences: Preferences
    let store: MonitorStore
    let quota: QuotaStore
    let conversation: ConversationStore

    init(fixture: QuotaFixture, consumption: ConversationFixture) {
        let demoDefaults = UserDefaults(suiteName: "local.pulsebar.demo") ?? .standard
        let prefs = Preferences(defaults: demoDefaults)
        let monitor = MonitorStore(preferences: prefs)
        monitor.page = .quota
        self.preferences = prefs
        self.store = monitor
        self.quota = QuotaStore(fixture: fixture)
        self.conversation = ConversationStore(fixture: consumption)
    }
}

struct QuotaDemoView: View {
    static let size = NSSize(width: 484, height: 786)

    @State private var fixture: QuotaFixture
    @State private var consumption: ConversationFixture
    @State private var dark: Bool
    @StateObject private var session: DemoSession

    init(fixture: QuotaFixture = .normal, consumption: ConversationFixture = .normal, dark: Bool = false) {
        _fixture = State(initialValue: fixture)
        _consumption = State(initialValue: consumption)
        _dark = State(initialValue: dark)
        _session = StateObject(wrappedValue: DemoSession(fixture: fixture, consumption: consumption))
    }

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            ZStack {
                Color(NSColor.underPageBackgroundColor)
                DemoPanelHost(session: session, dark: dark)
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
            Picker("额度", selection: $fixture) {
                ForEach(QuotaFixture.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 118)
            .onChange(of: fixture) { newFixture in
                session.quota.load(newFixture)
            }
            Picker("消耗", selection: $consumption) {
                ForEach(ConversationFixture.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 124)
            .onChange(of: consumption) { newConsumption in
                session.conversation.load(newConsumption)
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

/// Hosts DashboardView once inside an NSHostingView and updates its AppKit appearance
/// only when the dark toggle actually changes.
private struct DemoPanelHost: NSViewRepresentable {
    let session: DemoSession
    let dark: Bool

    final class Coordinator {
        var dark: Bool
        init(dark: Bool) { self.dark = dark }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(dark: dark)
    }

    func makeNSView(context: Context) -> NSHostingView<DashboardView> {
        let view = NSHostingView(rootView: DashboardView(
            store: session.store,
            preferences: session.preferences,
            quota: session.quota,
            allowsSystemChanges: false,
            conversation: session.conversation,
            openActivityMonitor: {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            },
            quit: {
                NSApp.terminate(nil)
            }
        ))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ nsView: NSHostingView<DashboardView>, context: Context) {
        guard context.coordinator.dark != dark else { return }
        context.coordinator.dark = dark
        nsView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

enum QuotaDemo {
    private static var window: NSWindow?
    private static var delegate: WindowDelegate?

    static func open(fixture: QuotaFixture, consumption: ConversationFixture = .normal, dark: Bool) {
        let hosting = NSHostingView(rootView: QuotaDemoView(fixture: fixture, consumption: consumption, dark: dark))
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

    static func renderPreview(fixture: QuotaFixture, consumption: ConversationFixture = .normal,
                              dark: Bool, path: String) {
        PanelSnapshot.write(QuotaDemoView(fixture: fixture, consumption: consumption, dark: dark),
                            size: QuotaDemoView.size, dark: dark, to: path)
    }

    private final class WindowDelegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            NSApp.terminate(nil)
        }
    }
}
