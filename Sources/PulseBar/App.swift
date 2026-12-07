import AppKit
import SwiftUI
import Combine
import PulseCore
import ServiceManagement
import UserNotifications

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
        if arguments.contains("--quota-diagnose") {
            diagnoseQuota()
            return
        }
        if arguments.contains("--quota-alerts-check") {
            checkQuotaAlerts(arguments)
            return
        }
        if arguments.contains("--conversation-diagnose") {
            diagnoseConversation(arguments)
            return
        }
        if arguments.contains("--pace-diagnose") {
            diagnosePace(arguments)
            return
        }
        if arguments.contains("--local-records-check") {
            checkLocalRecords()
            return
        }
        if arguments.contains("--conversation-switch-check") {
            checkConversationSwitch()
            return
        }
        if arguments.contains("--detect") {
            detectTools()
            return
        }
        if let index = arguments.firstIndex(of: "--status-preview"), arguments.indices.contains(index + 1) {
            statusPreview(arguments, path: arguments[index + 1])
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

    // Renders the menu bar image to a PNG so its columns can be reviewed without a screen capture.
    private static func statusPreview(_ arguments: [String], path: String) {
        let sampler = SystemSampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 1.1)
        let snapshot = sampler.sample()
        let defaults = UserDefaults(suiteName: "local.pulsebar.statuspreview") ?? .standard
        let preferences = Preferences(defaults: defaults)
        preferences.metrics = ["cpu", "memory", "quota"]
        preferences.compact = arguments.contains("--compact")
        var tightest: QuotaSummary.Tightest?
        if let index = arguments.firstIndex(of: "--fixture"), arguments.indices.contains(index + 1),
           let fixture = QuotaFixture(rawValue: arguments[index + 1]) {
            tightest = QuotaSummary.tightest(in: QuotaFixtures.make(fixture, now: Date()))
        }
        let dark = arguments.contains("--dark")
        var image = StatusRenderer.image(snapshot: snapshot, preferences: preferences, quota: tightest)
        image.isTemplate = false
        if dark { image = tinted(image, .white) }
        let scale: CGFloat = 3
        let width = Int((image.size.width * scale).rounded(.up))
        let height = Int((image.size.height * scale).rounded(.up))
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(2) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        (dark ? NSColor(white: 0.08, alpha: 1) : NSColor.white).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(2) }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("Preview: \(path)")
        } catch {
            fputs("Preview failed: \(error)\n", stderr)
            exit(2)
        }
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let result = NSImage(size: image.size)
        result.lockFocus()
        let rect = NSRect(origin: .zero, size: image.size)
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        result.unlockFocus()
        result.isTemplate = false
        return result
    }

    // Prints what every source actually reports right now, without credentials or account details.
    private static func diagnoseQuota() {
        let client = QuotaClient()
        let sources = QuotaCatalog.order.map { client.fetch($0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(sources), let text = String(data: data, encoding: .utf8) {
            print(text)
        } else {
            fputs("无法编码额度数据\n", stderr)
            exit(2)
        }
    }

    private struct AlertsCheck: Codable {
        let fixture: String
        let first: [QuotaAlertRules.Alert]
        let second: [QuotaAlertRules.Alert]
        let trackedGauges: Int
        let notificationAuthorization: String
    }

    // Runs the reminder rules over a fixture twice: the first pass shows what would be posted, the
    // second proves identical figures stay quiet. Nothing is posted and no saved steps are touched.
    private static func checkQuotaAlerts(_ arguments: [String]) {
        let name: String
        if let index = arguments.firstIndex(of: "--fixture"), arguments.indices.contains(index + 1) {
            name = arguments[index + 1]
        } else {
            name = "normal"
        }
        guard let fixture = QuotaFixture(rawValue: name) else {
            let names = QuotaFixture.allCases.map(\.rawValue).joined(separator: " | ")
            fputs("未知的 fixture「\(name)」。可选：\(names)\n", stderr)
            exit(2)
        }
        let now = Date()
        var state = QuotaAlertRules.State()
        let sources = QuotaFixtures.make(fixture, now: now)
        let first = QuotaAlertRules.evaluate(sources: sources, state: &state)
        let second = QuotaAlertRules.evaluate(sources: sources, state: &state)
        let report = AlertsCheck(fixture: fixture.rawValue, first: first, second: second,
                                 trackedGauges: state.gauges.count,
                                 notificationAuthorization: notificationAuthorization())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            print(text)
        } else {
            fputs("无法编码提醒结果\n", stderr)
            exit(2)
        }
    }

    // Prints the live conversation totals from local session records; no content or credentials.
    private static func diagnoseConversation(_ arguments: [String]) {
        let name: String
        if let index = arguments.firstIndex(of: "--period"), arguments.indices.contains(index + 1) {
            name = arguments[index + 1]
        } else {
            name = "today"
        }
        guard let period = ConversationPeriod(rawValue: name) else {
            fputs("未知的统计周期「\(name)」，可选：today | week\n", stderr)
            exit(2)
        }
        let now = moment(in: arguments) ?? Date()
        let report = ConversationClient().fetch(period: period, now: now, toolchain: toolchain(in: arguments))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            print(text)
        } else {
            fputs("无法编码消耗数据\n", stderr)
            exit(2)
        }
    }

    /// Says what was found on this Mac and what the quota page shows for it. The installer runs
    /// it once the app is in place.
    private static func detectTools() {
        let chain = Toolchain.detect()
        func list(_ names: [String]) -> String { names.isEmpty ? "无" : names.joined(separator: " · ") }
        let cards = chain.quotaSourceIDs.map { QuotaCatalog.placeholder($0).name }
        print("""
        PulseBar 探测结果
          已检测到：\(list(chain.detectedNames))
          未检测到：\(list(chain.missingNames))
          额度卡片：\(list(cards))
          对话消耗：\(list(chain.conversationApps.map(\.title)))
          响应速度：\(chain.timingNote)
        """)
    }

    /// Says how closely the applications' own records match the log cc-switch keeps of the same
    /// requests, so the reading without cc-switch can be told apart from a wrong one.
    private static func checkLocalRecords() {
        print("本地记录与 cc-switch 日志对照（近 7 天，按会话和秒配对）")
        for (app, check) in ConversationClient().localRecordsCheck() {
            print("  \(app.title)：本地 \(check.local) 条，模型与 token 一致 \(check.paired) 条，数值不同 \(check.differing) 条，"
                  + "仅本地 \(check.onlyLocal) 条，仅日志 \(check.onlyGateway) 条")
            print("    计时相差超过 \(ConversationClient.timingToleranceMs) 毫秒或一侧缺失：\(check.timingOff) 条"
                  + (check.timingOff > 0 ? "，最大相差 \(check.largestTimingGapMs) 毫秒" : ""))
        }
    }

    /// Reads the live records and switches the period, to show that the other period's figures
    /// are there at once and that a new reading leaves the figures on screen while it runs.
    private static func checkConversationSwitch() {
        let store = ConversationStore(period: .today)
        func describe(_ report: ConversationReport) -> String {
            switch report.state {
            case .ready: return "ready（\(report.models.count) 个模型）"
            case .empty: return "empty"
            case .unavailable: return "unavailable"
            case .loading: return "loading"
            }
        }
        // The store delivers on the main queue, which only runs while the run loop turns.
        func settle() -> TimeInterval {
            let started = Date()
            while store.reading || store.report.state == .loading, Date().timeIntervalSince(started) < 600 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            return Date().timeIntervalSince(started)
        }
        func seconds(_ value: TimeInterval) -> String { String(format: "%.1f", value) }
        print("切换统计周期检查（今天 → 近 7 天）")
        // Nothing is read until the panel opens, so what a run starts with is what an earlier one saved.
        print("  启动时的内容：\(describe(store.report))")
        store.refresh()
        print("  读取会话记录：\(seconds(settle())) 秒，完成后 \(describe(store.report))")
        store.setPeriod(.week)
        let behind = store.reading ? "后台正在重新读取" : "上次的读取还不满 5 分钟，没有重新读取"
        print("  切换到近 7 天：立即显示 \(describe(store.report))；\(behind)")
        let afterSwitch = settle()
        if afterSwitch > 0 { print("  后台读取：\(seconds(afterSwitch)) 秒") }
        store.refresh()
        let during = describe(store.report)
        let again = settle()
        print("  手动刷新：读取期间显示 \(during)，\(seconds(again)) 秒后更新为 \(describe(store.report))")
    }

    /// The tools a run stands for. `--local-records` leaves cc-switch out, so the applications'
    /// own records are read the way they would be on a Mac without it.
    private static func toolchain(in arguments: [String]) -> Toolchain {
        Toolchain.detect(ignoringGateway: arguments.contains("--local-records"))
    }

    /// The `--at` moment a diagnose run stands at; nil means now.
    private static func moment(in arguments: [String]) -> Date? {
        guard let index = arguments.firstIndex(of: "--at"), arguments.indices.contains(index + 1) else { return nil }
        guard let date = ConversationParsing.date(from: arguments[index + 1]) else {
            fputs("无法解析 --at 时间「\(arguments[index + 1])」，请用 ISO 8601\n", stderr)
            exit(2)
        }
        return date
    }

    private struct PaceDiagnosis: Codable {
        var state: String
        var reason: String?
        var pace: ConversationPace?
    }

    private static func diagnosePace(_ arguments: [String]) {
        let diagnosis: PaceDiagnosis
        let chain = toolchain(in: arguments)
        let result = ConversationClient().pace(now: moment(in: arguments) ?? Date(), toolchain: chain)
        switch result {
        case .ready(let pace): diagnosis = PaceDiagnosis(state: "ready", reason: nil, pace: pace)
        case .idle: diagnosis = PaceDiagnosis(state: "idle", reason: nil, pace: nil)
        case .loading: diagnosis = PaceDiagnosis(state: "loading", reason: nil, pace: nil)
        case .unavailable(let reason): diagnosis = PaceDiagnosis(state: "unavailable", reason: reason, pace: nil)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(diagnosis), let text = String(data: data, encoding: .utf8) {
            print(text)
        } else {
            fputs("无法编码速度数据\n", stderr)
            exit(2)
        }
    }

    // Read-only: reports whether the bundle may post notifications without asking for permission.
    private static func notificationAuthorization() -> String {
        guard Bundle.main.bundleIdentifier != nil else { return "不可用（没有应用包）" }
        let semaphore = DispatchSemaphore(value: 0)
        var value = "未知"
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined: value = "notDetermined"
            case .denied: value = "denied"
            case .authorized: value = "authorized"
            case .provisional: value = "provisional"
            case .ephemeral: value = "ephemeral"
            @unknown default: value = "未知"
            }
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 3)
        return value
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let preferences = Preferences()
    private lazy var store = MonitorStore(preferences: preferences)
    private lazy var alerts = QuotaAlertCenter(enabled: preferences.quotaAlerts)
    private lazy var quota: QuotaStore = {
        if let fixture = Self.fixtureArgument(in: CommandLine.arguments) {
            return QuotaStore(fixture: fixture, toolchain: Self.environment(in: CommandLine.arguments).toolchain)
        }
        return QuotaStore(ignoringGateway: CommandLine.arguments.contains("--local-records"))
    }()
    private lazy var conversation: ConversationStore = {
        if Self.fixtureArgument(in: CommandLine.arguments) != nil {
            return ConversationStore(fixture: .normal, toolchain: Self.environment(in: CommandLine.arguments).toolchain)
        }
        return ConversationStore(period: Self.consumptionPeriod(in: CommandLine.arguments),
                                 ignoringGateway: CommandLine.arguments.contains("--local-records"))
    }()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let path = Self.demoPreviewPath(in: args) {
            let fixture = Self.fixtureArgument(in: args) ?? .normal
            let consumption = Self.consumptionFixture(in: args)
            let environment = Self.environment(in: args)
            let dark = args.contains("--dark")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                QuotaDemo.renderPreview(fixture: fixture, consumption: consumption, environment: environment,
                                        dark: dark, path: path)
            }
            return
        }
        if args.contains("--quota-demo") {
            let fixture = Self.fixtureArgument(in: args) ?? .normal
            QuotaDemo.open(fixture: fixture, consumption: Self.consumptionFixture(in: args),
                           environment: Self.environment(in: args), dark: args.contains("--dark"))
            return
        }

        if args.contains("--show-quota") { store.page = .quota }
        else if args.contains("--show-apps") { store.page = .applications }
        if args.contains("--show-settings") { store.showingSettings = true }

        let render: (() -> Void)?
        if let index = args.firstIndex(of: "--quota-preview"), args.indices.contains(index + 2) {
            let fixture = Self.fixture(args[index + 1])
            let consumption = Self.consumptionFixture(in: args)
            let period = Self.consumptionPeriod(in: args)
            let height = CGFloat(Self.doubleArgument("--preview-height", in: args) ?? 692)
            let dark = args.contains("--dark")
            let path = args[index + 2]
            guard path != "--dark" else { Self.usage("--quota-preview <fixture> <path> [--dark]") }
            render = {
                QuotaPreview.render(fixture: fixture, consumption: consumption, period: period,
                                    height: height, toolchain: Self.environment(in: args).toolchain,
                                    dark: dark, path: path)
            }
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
        controller.view = NSHostingView(rootView: dashboard())
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 424, height: 692)
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        store.loginEnabled = SMAppService.mainApp.status == .enabled
        store.$snapshot.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }.store(in: &subscriptions)
        // Fixture and preview runs must not advance the steps the live app has already announced.
        let alertsActive = !quota.usesFixtures && !Self.isPlaybackRun(args)
        quota.$sources.sink { [weak self] sources in
            DispatchQueue.main.async {
                self?.updateStatus()
                if alertsActive { self?.alerts.consume(sources) }
            }
        }.store(in: &subscriptions)
        preferences.$quotaAlerts.sink { [weak self] enabled in self?.alerts.setEnabled(enabled) }
            .store(in: &subscriptions)
        preferences.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }.store(in: &subscriptions)
        preferences.$paused.sink { [weak self] paused in self?.quota.setPaused(paused) }.store(in: &subscriptions)
        preferences.$metrics.sink { [weak self] metrics in self?.quota.setBackgroundEnabled(metrics.contains("quota")) }
            .store(in: &subscriptions)
        updateStatus()
        if args.contains("--show-quota") {
            quota.setActive(true)
            conversation.setActive(true)
        }

        if let render {
            // The full panel needs a moment for real readings; a fixture page is complete at once.
            let delay = Self.doubleArgument("--preview-wait", in: args) ?? (args.contains("--quota-preview") ? 0.5 : 3)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: render)
        } else if args.contains("--show") || args.contains("--show-apps") || args.contains("--show-quota")
                    || args.contains("--show-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showPopover() }
        }
    }

    func popoverDidShow(_ notification: Notification) {
        quota.setActive(true)
        conversation.setActive(true)
    }
    func popoverDidClose(_ notification: Notification) {
        quota.setActive(false)
        conversation.setActive(false)
    }

    private static func doubleArgument(_ flag: String, in args: [String]) -> TimeInterval? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return Double(args[index + 1])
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

    private static func consumptionFixture(in args: [String]) -> ConversationFixture {
        guard let index = args.firstIndex(of: "--consumption") else { return .normal }
        guard args.indices.contains(index + 1) else { usage("--consumption <fixture>") }
        let name = args[index + 1]
        guard let fixture = ConversationFixture(rawValue: name) else {
            let names = ConversationFixture.allCases.map(\.rawValue).joined(separator: " | ")
            usage("未知的消耗场景「\(name)」，可选：\(names)")
        }
        return fixture
    }

    /// The machine the demo stands for; the real one unless `--environment` names another.
    private static func environment(in args: [String]) -> DemoEnvironment {
        guard let index = args.firstIndex(of: "--environment"), args.indices.contains(index + 1) else { return .complete }
        return DemoEnvironment(rawValue: args[index + 1]) ?? .complete
    }

    private static func consumptionPeriod(in args: [String]) -> ConversationPeriod {
        guard let index = args.firstIndex(of: "--consumption-period") else { return .today }
        guard args.indices.contains(index + 1) else { usage("--consumption-period <today|week>") }
        let name = args[index + 1]
        guard let period = ConversationPeriod(rawValue: name) else {
            usage("未知的消耗周期「\(name)」，可选：today | week")
        }
        return period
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

    private static func isPlaybackRun(_ args: [String]) -> Bool {
        ["--preview", "--quota-preview", "--quota-demo", "--quota-demo-preview", "--status-preview"]
            .contains { args.contains($0) }
    }

    private func dashboard(height: CGFloat = 692) -> DashboardView {
        DashboardView(store: store, preferences: preferences, quota: quota, panelHeight: height,
                      conversation: conversation, openActivityMonitor: { [weak self] in
            self?.popover.performClose(nil)
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
        }, quit: { NSApp.terminate(nil) })
    }

    private func updateStatus() {
        guard let button = statusItem?.button else { return }
        let tightest = QuotaSummary.tightest(in: quota.sources)
        button.image = StatusRenderer.image(snapshot: store.snapshot, preferences: preferences, quota: tightest)
        button.imagePosition = .imageOnly
        let s = store.snapshot
        let quotaLine: String
        if let tightest {
            let name = quota.sources.first { $0.id == tightest.source }?.name ?? tightest.source
            let remaining = QuotaFormat.remaining(tightest.gauge.remaining, limitReached: tightest.gauge.limitReached)
            let suffix = QuotaFormat.reset(tightest.gauge.resetsAt, now: Date()).map { "，\($0)" } ?? ""
            quotaLine = "模型额度：\(name) \(tightest.gauge.label) 剩余 \(remaining)\(suffix)"
        } else {
            quotaLine = "模型额度：尚未读取"
        }
        button.toolTip = "PulseBar\(preferences.paused ? " · 已暂停" : "")\nCPU \(MetricFormat.percent(s.cpu.usage)) · 内存 \(MetricFormat.percent(s.memory.fraction)) · GPU \(MetricFormat.percent(s.gpu.usage))\n磁盘已用 \(MetricFormat.percent(s.disk.fraction)) · ↓ \(MetricFormat.rate(s.network.download)) · ↑ \(MetricFormat.rate(s.network.upload))\n\(quotaLine)\n点击查看详情，右键打开快捷菜单"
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
        let height = Self.doubleArgument("--preview-height", in: CommandLine.arguments).map { CGFloat($0) } ?? 692
        PanelSnapshot.write(dashboard(height: height), size: NSSize(width: 424, height: height),
                            dark: CommandLine.arguments.contains("--dark"), to: path)
    }
}
