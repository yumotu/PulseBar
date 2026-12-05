import SwiftUI
import PulseCore
import ServiceManagement

enum Palette {
    static let cpu = Color(red: 0.12, green: 0.51, blue: 0.91)
    static let memory = Color(red: 0.58, green: 0.36, blue: 0.86)
    static let gpu = Color(red: 0.12, green: 0.66, blue: 0.48)
    static let disk = Color(red: 0.91, green: 0.55, blue: 0.18)
    static let upload = Color(red: 0.50, green: 0.43, blue: 0.86)
}

enum DashboardPage {
    case overview, applications, quota
}

struct DashboardView: View {
    @ObservedObject var store: MonitorStore
    @ObservedObject var preferences: Preferences
    @ObservedObject var quota: QuotaStore
    // Only offscreen previews change this; the popover is always 692 points tall.
    var panelHeight: CGFloat = 692
    var allowsSystemChanges = true
    var conversation: ConversationStore? = nil
    var openActivityMonitor: () -> Void
    var quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.showingSettings {
                SettingsPanel(store: store, preferences: preferences, quota: quota, allowsSystemChanges: allowsSystemChanges)
            } else {
                switch store.page {
                case .overview:
                    overview
                case .applications:
                    ApplicationsView(store: store, preferences: preferences)
                case .quota:
                    QuotaView(quota: quota, conversation: conversation)
                }
            }
            footer
        }
        .frame(width: 424, height: panelHeight)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var showingQuota: Bool { !store.showingSettings && store.page == .quota }
    private var showingBack: Bool { store.showingSettings || store.page != .overview }

    private var headerTitle: String {
        if store.showingSettings { return "偏好设置" }
        switch store.page {
        case .overview: return "PulseBar"
        case .applications: return "应用占用"
        case .quota: return "模型额度"
        }
    }

    private var quotaHasProblem: Bool {
        quota.sources.contains {
            switch $0.state {
            case .unauthorized, .offline, .failed: return true
            default: return false
            }
        }
    }

    private var headerSubtitle: String {
        if showingQuota { return "各提供方的用量接口 · 只读" }
        return preferences.paused ? "已暂停 · 保留最后一次数据" : "实时监控 · 每 \(preferences.intervalLabel) 刷新"
    }

    private var headerDotColor: Color {
        if showingQuota { return quotaHasProblem ? Color.orange : Palette.gpu }
        return preferences.paused ? Color.orange : Palette.gpu
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(Palette.cpu.gradient)
                Image(systemName: "waveform.path.ecg").font(.system(size: 19, weight: .medium)).foregroundStyle(.white)
            }.frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle).font(.system(size: 19, weight: .semibold, design: .rounded))
                HStack(spacing: 4) {
                    Circle().fill(headerDotColor).frame(width: 5, height: 5)
                    Text(headerSubtitle)
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(showingBack ? "" : "本机").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Button {
                if store.showingSettings {
                    store.showingSettings = false
                } else if store.page != .overview {
                    store.page = .overview
                } else {
                    store.showingSettings = true
                    if allowsSystemChanges { refreshLoginState() }
                }
            } label: {
                Image(systemName: showingBack ? "chevron.left" : "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(showingBack ? "返回监控" : "偏好设置")
            .accessibilityLabel(showingBack ? "返回监控" : "偏好设置")
        }
        .padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 14)
    }

    private var overview: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                MetricCard(title: "CPU", symbol: "cpu", tint: Palette.cpu,
                    value: MetricFormat.percent(store.snapshot.cpu.usage),
                    detail: "\(ProcessInfo.processInfo.activeProcessorCount) 核 · 用户 \(MetricFormat.percent(store.snapshot.cpu.user))",
                    points: points(\.cpu), date: store.snapshot.date) {
                    HStack(spacing: 3) {
                        ForEach(Array(store.snapshot.cpu.cores.enumerated()), id: \.offset) { _, value in
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Palette.cpu.opacity(0.10))
                                    Capsule().fill(Palette.cpu.opacity(0.8)).frame(width: max(2, proxy.size.width * value))
                                }
                            }.frame(height: 4)
                        }
                    }.accessibilityLabel("各核心 CPU 占用")
                }
                .contentShape(Rectangle())
                .onTapGesture { store.applicationSort = .cpu; store.page = .applications }
                .help("点击查看 CPU 应用占用排行")
                MetricCard(title: "内存", symbol: "memorychip", tint: Palette.memory,
                    value: MetricFormat.percent(store.snapshot.memory.fraction),
                    detail: memoryDetail,
                    points: points(\.memory), date: store.snapshot.date) {
                    HStack(spacing: 4) {
                        Circle().fill(memoryPressureColor).frame(width: 5, height: 5)
                        Text(memoryPressureLabel).font(.system(size: 9)).foregroundStyle(.secondary)
                        Spacer()
                        Text("交换 \(MetricFormat.bytes(store.snapshot.memory.swapUsed))").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { store.applicationSort = .memory; store.page = .applications }
                .help("点击查看内存应用占用排行")
                MetricCard(title: "GPU", symbol: "square.3.layers.3d", tint: Palette.gpu,
                    value: MetricFormat.percent(store.snapshot.gpu.usage),
                    detail: store.snapshot.gpu.usage == nil ? "系统驱动未提供占用数据" : store.snapshot.gpu.name,
                    points: points(\.gpu), date: store.snapshot.date) {
                    Text(store.snapshot.gpu.memory.map { "图形内存 \(MetricFormat.bytes($0))" } ?? "驱动实时数据")
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                }
                MetricCard(title: "磁盘", symbol: "internaldrive", tint: Palette.disk,
                    value: MetricFormat.percent(store.snapshot.disk.fraction),
                    detail: store.snapshot.disk.total > 0 ? "可用 \(MetricFormat.bytes(store.snapshot.disk.available))" : "正在读取磁盘空间…",
                    points: points(\.disk), date: store.snapshot.date) {
                    HStack(spacing: 3) {
                        Text("读 \(MetricFormat.rate(store.snapshot.disk.readRate, compact: true))")
                        Spacer(minLength: 2)
                        Text("写 \(MetricFormat.rate(store.snapshot.disk.writeRate, compact: true))")
                    }.font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            networkCard
            machineCard
            HStack(spacing: 4) {
                Text("最近 2 分钟趋势")
                Spacer()
                Text("更新于 \(store.snapshot.date.formatted(.dateTime.hour().minute().second()))")
            }.font(.system(size: 9)).foregroundStyle(.tertiary).padding(.horizontal, 2)
            Spacer(minLength: 0)
        }.padding(.horizontal, 18)
    }

    private var networkCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("网络", systemImage: "network").font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(store.snapshot.network.connected ? "主网卡 · \(store.snapshot.network.interface)" : "无活动网卡")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
            }
            HStack {
                networkRate("下载", symbol: "arrow.down", value: store.snapshot.network.download, color: Palette.cpu)
                Spacer()
                networkRate("上传", symbol: "arrow.up", value: store.snapshot.network.upload, color: Palette.upload)
            }
            let maximum = max(1024, store.history.flatMap { [$0.download ?? 0, $0.upload ?? 0] }.max() ?? 1024)
            ZStack {
                TrendGraph(points: points(\.download), date: store.snapshot.date, tint: Palette.cpu, maximum: maximum, fill: true)
                TrendGraph(points: points(\.upload), date: store.snapshot.date, tint: Palette.upload, maximum: maximum, fill: false)
            }.frame(height: 36).accessibilityLabel("网络上传与下载趋势")
            HStack {
                Text("本次运行累计")
                Spacer()
                Text("↓ \(MetricFormat.bytes(store.snapshot.network.receivedSinceLaunch))   ↑ \(MetricFormat.bytes(store.snapshot.network.sentSinceLaunch))")
                    .monospacedDigit()
            }.font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .padding(13)
        .background(.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.055)))
    }

    private func networkRate(_ title: String, symbol: String, value: Double?, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
                Text(MetricFormat.rate(value)).font(.system(size: 20, weight: .medium, design: .rounded)).monospacedDigit()
            }
        }
    }

    private var machineCard: some View {
        VStack(spacing: 8) {
            HStack {
                Label(store.chipName, systemImage: "laptopcomputer").font(.system(size: 10, weight: .medium))
                Spacer()
                if let battery = store.snapshot.battery {
                    Label(MetricFormat.percent(battery.percent) + (battery.charging ? " · 充电中" : battery.onAC ? " · 电源" : ""),
                          systemImage: battery.charging ? "battery.100percent.bolt" : "battery.100percent")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("已运行 \(MetricFormat.uptime(store.snapshot.uptime))")
                Spacer()
                Text(thermalLabel).foregroundStyle(store.snapshot.thermalState >= 2 ? Color.orange : Color.secondary)
            }.font(.system(size: 9)).foregroundStyle(.secondary)
        }.padding(.horizontal, 4).padding(.vertical, 6)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            footerPageButton("总览", symbol: "square.grid.2x2", target: .overview, identifier: "navigation.overview")
            footerPageButton("应用排行", symbol: "list.number", target: .applications, identifier: "navigation.applications")
            footerPageButton("模型额度", symbol: "gauge.with.dots.needle.33percent", target: .quota, identifier: "navigation.quota")
            Button(action: openActivityMonitor) {
                HStack(spacing: 3) {
                    Image(systemName: "waveform.path")
                    Text("活动监视器")
                }
                .lineLimit(1).fixedSize()
            }
            .help("打开 macOS 活动监视器")
            Spacer(minLength: 2)
            Button { preferences.paused.toggle() } label: {
                Image(systemName: preferences.paused ? "play.fill" : "pause.fill").frame(width: 20, height: 20)
            }.help(preferences.paused ? "继续监控" : "暂停采集").accessibilityLabel(preferences.paused ? "继续监控" : "暂停采集")
            Button(action: quit) { Image(systemName: "power").frame(width: 20, height: 20) }
                .help("退出 PulseBar").accessibilityLabel("退出 PulseBar")
                .keyboardShortcut("q")
        }
        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.primary.opacity(0.025))
    }

    private func footerPageButton(_ title: String, symbol: String, target: DashboardPage, identifier: String) -> some View {
        let active = !store.showingSettings && store.page == target
        return Button {
            store.showingSettings = false
            store.page = target
        } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                Text(title)
            }
            .lineLimit(1).fixedSize()
        }
        .foregroundStyle(active ? Palette.cpu : Color.secondary)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func points(_ keyPath: KeyPath<HistoryPoint, Double?>) -> [PlotPoint] {
        store.history.map { PlotPoint(date: $0.date, value: $0[keyPath: keyPath]) }
    }
    private var memoryDetail: String {
        guard let used = store.snapshot.memory.used else { return "正在读取内存…" }
        return "\(MetricFormat.bytes(used)) / \(MetricFormat.bytes(store.snapshot.memory.total))"
    }
    private var memoryPressureLabel: String {
        switch store.snapshot.memory.pressure {
        case 1: return "内存压力正常"
        case 2: return "内存压力偏高"
        case 4: return "内存压力很高"
        default: return "内存压力 —"
        }
    }
    private var memoryPressureColor: Color {
        switch store.snapshot.memory.pressure { case 1: return Palette.gpu; case 2: return .orange; case 4: return .red; default: return .gray }
    }
    private var thermalLabel: String {
        switch store.snapshot.thermalState {
        case 0: return "温控正常"
        case 1: return "温控轻度"
        case 2: return "温控偏高"
        default: return "温控严重"
        }
    }
    private func refreshLoginState() {
        guard allowsSystemChanges else { return }
        store.loginEnabled = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval { store.loginMessage = "请在系统设置 → 通用 → 登录项中允许 PulseBar。" }
    }
}

private struct MetricCard<Bottom: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let value: String
    let detail: String
    let points: [PlotPoint]
    let date: Date
    @ViewBuilder var bottom: () -> Bottom

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title)
                Spacer()
                Circle().fill(tint.opacity(0.65)).frame(width: 4, height: 4)
            }.font(.system(size: 11, weight: .semibold))
            Text(value).font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit()
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            TrendGraph(points: points, date: date, tint: tint, maximum: 1, fill: true).frame(height: 31)
            bottom().frame(height: 12)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 155)
        .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(tint.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}

struct PlotPoint {
    let date: Date
    let value: Double?
}

struct TrendGraph: View {
    let points: [PlotPoint]
    let date: Date
    let tint: Color
    let maximum: Double
    let fill: Bool

    var body: some View {
        Canvas { context, size in
            var grid = Path()
            for fraction in [0.0, 0.5, 1.0] {
                let y = size.height * fraction
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(tint.opacity(0.10)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            var segments: [[CGPoint]] = [], segment: [CGPoint] = []
            for point in points {
                guard let value = point.value, value.isFinite else {
                    if !segment.isEmpty { segments.append(segment); segment = [] }
                    continue
                }
                let x = size.width * max(0, min(1, 1 - date.timeIntervalSince(point.date) / 120))
                let y = size.height * (1 - max(0, min(1, value / max(0.0001, maximum))))
                segment.append(CGPoint(x: x, y: y))
            }
            if !segment.isEmpty { segments.append(segment) }
            for segment in segments {
                guard let first = segment.first, let last = segment.last else { continue }
                var line = Path(); line.addLines(segment)
                if fill, segment.count > 1 {
                    var area = line
                    area.addLine(to: CGPoint(x: last.x, y: size.height))
                    area.addLine(to: CGPoint(x: first.x, y: size.height)); area.closeSubpath()
                    context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.25), tint.opacity(0.01)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                }
                context.stroke(line, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                if segment.count == 1 { context.fill(Path(ellipseIn: CGRect(x: first.x - 1.5, y: first.y - 1.5, width: 3, height: 3)), with: .color(tint)) }
            }
        }.accessibilityHidden(true)
    }
}

private struct SettingsPanel: View {
    @ObservedObject var store: MonitorStore
    @ObservedObject var preferences: Preferences
    @ObservedObject var quota: QuotaStore
    var allowsSystemChanges = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsGroup("菜单栏显示") {
                    ForEach(BarMetric.allCases) { metric in
                        Toggle(metric.title, isOn: Binding(get: { preferences.shows(metric) }, set: { preferences.set(metric, visible: $0) }))
                            .accessibilityIdentifier("metric.\(metric.rawValue)")
                    }
                    Divider().padding(.vertical, 3)
                    Toggle("紧凑排列", isOn: $preferences.compact)
                    Text("可按住 ⌘ 拖动顶部图标，调整菜单栏位置。")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                settingsGroup("刷新频率") {
                    Picker("刷新频率", selection: $preferences.interval) {
                        ForEach(Preferences.intervals, id: \.self) { interval in
                            Text(interval == 0.5 ? "0.5 秒" : "\(Int(interval)) 秒").tag(interval)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    Text("较长的刷新间隔可以降低监控自身的能耗。")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                settingsGroup("启动与采集") {
                    if allowsSystemChanges {
                        Toggle("登录时启动", isOn: Binding(get: { store.loginEnabled }, set: setLogin))
                    } else {
                        Toggle("登录时启动", isOn: .constant(false))
                            .disabled(true)
                        Text("Demo 中不可用")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Toggle("暂停采集", isOn: $preferences.paused)
                    if allowsSystemChanges, let message = store.loginMessage {
                        Text(message).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if SMAppService.mainApp.status == .requiresApproval {
                            Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                        }
                    }
                }
                settingsGroup("额度提醒") {
                    Toggle("额度提醒", isOn: $preferences.quotaAlerts)
                        .accessibilityIdentifier("quota.alerts")
                    Text("剩余额度每跨过 75% / 50% / 25% / 10% / 5% 各提醒一次，用尽时再提醒一次；首次提醒时系统会询问通知权限。若未收到提醒，请在系统设置 → 通知中允许 PulseBar。")
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("发送测试提醒") {
                        guard allowsSystemChanges else { return }
                        QuotaNotifier().preview()
                    }
                    .controlSize(.small)
                    .disabled(!allowsSystemChanges)
                    if !allowsSystemChanges {
                        Text("Demo 中不可用")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                settingsGroup("探测项目") {
                    Text("启动时和每次打开面板时自动检测本机已安装的工具，只显示用得上的项目。")
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("已检测到：" + (quota.toolchain.detectedNames.isEmpty ? "无" : quota.toolchain.detectedNames.joined(separator: " · ")))
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("probe.detected")
                    if !quota.toolchain.missingNames.isEmpty {
                        Text("未检测到：" + quota.toolchain.missingNames.joined(separator: " · "))
                            .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Button("重新检测") {
                        guard allowsSystemChanges else { return }
                        quota.redetect()
                    }
                    .controlSize(.small)
                    .disabled(!allowsSystemChanges)
                    .accessibilityIdentifier("probe.redetect")
                    if !allowsSystemChanges {
                        Text("Demo 中不可用")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("PulseBar 1.6.0").font(.system(size: 11, weight: .medium))
                    Text("内存统计扣除可回收文件缓存；磁盘百分比为启动盘已用空间，读写速度统计内置磁盘。GPU 显示负载最高的设备，驱动不支持时显示 —。网络累计仅计算本次运行的有效采样区间。")
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Link("开源参考与许可 · Stats（MIT）", destination: URL(string: "https://github.com/exelban/stats")!)
                        Link("zstd（BSD）", destination: URL(string: "https://github.com/facebook/zstd")!)
                    }
                    .font(.system(size: 10))
                }.padding(.horizontal, 2)
            }.padding(.horizontal, 18).padding(.bottom, 15)
        }
        .toggleStyle(.switch).controlSize(.small)
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 9, content: content)
                .font(.system(size: 12)).padding(13).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private func setLogin(_ enabled: Bool) {
        guard allowsSystemChanges else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            let status = SMAppService.mainApp.status
            store.loginEnabled = status == .enabled
            store.loginMessage = status == .requiresApproval ? "请在系统设置 → 通用 → 登录项中允许 PulseBar。" : nil
        } catch {
            store.loginEnabled = SMAppService.mainApp.status == .enabled
            store.loginMessage = "登录启动未能更新：\(error.localizedDescription)"
        }
    }
}
