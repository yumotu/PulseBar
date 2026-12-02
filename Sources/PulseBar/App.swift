import AppKit
import SwiftUI
import Combine
import PulseCore
import ServiceManagement

@main
enum PulseBarMain {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--diagnose") {
            diagnose(arguments)
            return
        }
        if arguments.contains("--report") {
            let sampler = SystemSampler()
            _ = sampler.sample()
            Thread.sleep(forTimeInterval: 2.1)
            print(ApplicationReport.make(snapshot: sampler.sample()))
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(arguments.contains("--quota-demo") ? .regular : .accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func diagnose(_ arguments: [String]) {
        let count: Int
        if let index = arguments.firstIndex(of: "--samples"), arguments.indices.contains(index + 1) {
            count = min(60, max(2, Int(arguments[index + 1]) ?? 3))
        } else { count = 3 }
        let sampler = SystemSampler()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        for index in 0..<count {
            let sample = sampler.sample()
            if let data = try? encoder.encode(sample), let text = String(data: data, encoding: .utf8) { print(text) }
            if index + 1 < count { Thread.sleep(forTimeInterval: 1) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private lazy var store = MonitorStore(preferences: preferences)
    private lazy var quota = QuotaStore(fixture: Self.fixtureArgument(in: CommandLine.arguments))
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let path = Self.demoPreviewPath(in: args) {
            let fixture = Self.fixtureArgument(in: args) ?? .normal
            let dark = args.contains("--dark")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                QuotaDemo.renderPreview(fixture: fixture, dark: dark, path: path)
            }
            return
        }
        if args.contains("--quota-demo") {
            let fixture = Self.fixtureArgument(in: args) ?? .normal
            QuotaDemo.open(fixture: fixture, dark: args.contains("--dark"))
            return
        }

        if args.contains("--show-quota") { store.page = .quota }
        else if args.contains("--show-apps") { store.page = .applications }

        let render: (() -> Void)?
        if let index = args.firstIndex(of: "--quota-preview"), args.indices.contains(index + 2) {
            let fixture = Self.fixture(args[index + 1])
            let dark = args.contains("--dark")
            let path = args[index + 2]
            guard path != "--dark" else { Self.usage("--quota-preview <fixture> <path> [--dark]") }
            render = { QuotaPreview.render(fixture: fixture, dark: dark, path: path) }
        } else if let index = args.firstIndex(of: "--preview"), args.indices.contains(index + 1) {
            let path = args[index + 1]
            render = { [weak self] in self?.renderPreview(path: path) }
        } else { render = nil }

        // An offscreen render never shows a status item: a second one would share the running app's saved position.
        if render == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "PulseBar.Monitor"
            if let button = item.button {
                button.target = self
                button.action = #selector(statusClicked)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.setAccessibilityLabel("PulseBar 系统监控")
                button.setAccessibilityIdentifier("PulseBar.StatusItem")
            }
            statusItem = item
        }
        let controller = NSViewController()
        controller.view = NSHostingView(rootView: dashboard)
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 424, height: 692)
        popover.behavior = .transient
        popover.animates = false
        store.loginEnabled = SMAppService.mainApp.status == .enabled
        store.$snapshot.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }.store(in: &subscriptions)
        preferences.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }.store(in: &subscriptions)
        updateStatus()

        if let render {
            // The full panel needs a moment for real readings; a fixture page is complete at once.
            let delay: TimeInterval = args.contains("--quota-preview") ? 0.5 : 3
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: render)
        } else if args.contains("--show") || args.contains("--show-apps") || args.contains("--show-quota") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showPopover() }
        }
    }

    private static func fixtureArgument(in args: [String]) -> QuotaFixture? {
        guard let index = args.firstIndex(of: "--fixture") else { return nil }
        guard args.indices.contains(index + 1) else { usage("--fixture <fixture>") }
        return fixture(args[index + 1])
    }

    private static func fixture(_ name: String) -> QuotaFixture {
        guard let fixture = QuotaFixture(rawValue: name) else { usage("未知的 fixture「\(name)」") }
        return fixture
    }

    private static func usage(_ problem: String) -> Never {
        let names = QuotaFixture.allCases.map(\.rawValue).joined(separator: " | ")
        fputs("参数错误：\(problem)。fixture 可选：\(names)\n", stderr)
        exit(2)
    }

    private static func demoPreviewPath(in args: [String]) -> String? {
        guard let index = args.firstIndex(of: "--quota-demo-preview"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    private var dashboard: DashboardView {
        DashboardView(store: store, preferences: preferences, quota: quota, openActivityMonitor: { [weak self] in
            self?.popover.performClose(nil)
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
        }, quit: { NSApp.terminate(nil) })
    }

    private func updateStatus() {
        guard let button = statusItem?.button else { return }
        button.image = StatusRenderer.image(snapshot: store.snapshot, preferences: preferences)
        button.imagePosition = .imageOnly
        let s = store.snapshot
        button.toolTip = "PulseBar\(preferences.paused ? " · 已暂停" : "")\nCPU \(MetricFormat.percent(s.cpu.usage)) · 内存 \(MetricFormat.percent(s.memory.fraction)) · GPU \(MetricFormat.percent(s.gpu.usage))\n磁盘已用 \(MetricFormat.percent(s.disk.fraction)) · ↓ \(MetricFormat.rate(s.network.download)) · ↑ \(MetricFormat.rate(s.network.upload))\n点击查看详情，右键打开快捷菜单"
        button.setAccessibilityValue(button.toolTip)
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            addMenuItem("打开监控面板", action: #selector(openOverview), menu: menu)
            addMenuItem("应用占用排行…", action: #selector(openApplications), menu: menu)
            addMenuItem("模型额度…", action: #selector(openQuota), menu: menu)
            addMenuItem("偏好设置…", action: #selector(openSettings), menu: menu)
            menu.addItem(.separator())
            addMenuItem(preferences.paused ? "继续监控" : "暂停采集", action: #selector(togglePause), menu: menu)
            menu.addItem(.separator())
            addMenuItem("退出 PulseBar", action: #selector(quit), menu: menu)
            popover.performClose(nil)
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else if popover.isShown { popover.performClose(nil) }
        else { showPopover() }
    }

    private func addMenuItem(_ title: String, action: Selector, menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func openOverview() { store.showingSettings = false; store.page = .overview; showPopover() }
    @objc private func openApplications() { store.showingSettings = false; store.page = .applications; showPopover() }
    @objc private func openQuota() { store.showingSettings = false; store.page = .quota; showPopover() }
    @objc private func openSettings() { store.showingSettings = true; showPopover() }
    @objc private func togglePause() { preferences.paused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return true
    }

    // Captures the actual SwiftUI view, populated with local hardware readings.
    private func renderPreview(path: String) {
        PanelSnapshot.write(dashboard, dark: CommandLine.arguments.contains("--dark"), to: path)
    }
}
