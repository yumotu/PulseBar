import SwiftUI
import AppKit
import PulseCore

struct ApplicationsView: View {
    @ObservedObject var store: MonitorStore
    @ObservedObject var preferences: Preferences
    @State private var copied = false

    private var reading: ApplicationsReading { store.snapshot.applications }
    private var ranked: [ApplicationUsage] { reading.ranked(by: store.applicationSort) }
    private var tint: Color {
        switch store.applicationSort { case .cpu: return Palette.cpu; case .memory: return Palette.memory; case .disk: return Palette.disk }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("排行指标", selection: $store.applicationSort) {
                ForEach(ApplicationSort.allCases) { sort in Text(sort.title).tag(sort) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("applications.sort")
            HStack {
                Text("占用最高的应用与进程").font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("TOP 10").font(.system(size: 9, weight: .semibold, design: .rounded)).foregroundStyle(tint)
            }
            if ranked.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "list.bullet.rectangle").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text(reading.sampledAt == nil ? "正在读取应用占用…" : "暂无可读取的应用数据")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(ranked.enumerated()), id: \.element.id) { index, app in
                            applicationRow(app, rank: index + 1)
                        }
                    }.padding(.trailing, 2)
                }
                .accessibilityIdentifier("applications.ranking")
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("已读取 \(reading.readableProcesses) 个进程")
                    Spacer()
                    if let date = reading.sampledAt {
                        Text(date.formatted(.dateTime.hour().minute().second())).monospacedDigit()
                    }
                }
                Text("合并应用辅助进程 · 每 \(Int(max(2, preferences.interval))) 秒更新")
                if reading.unreadableProcesses > 0 { Text("另有 \(reading.unreadableProcesses) 个进程无法读取") }
                Text("CPU 100% = 1 个逻辑核心，可超过 100%。")
                    .help("内存按各进程 physical footprint 合计，不等于系统内存总用量。命令行进程会计入可识别的父应用。")
            }
            .font(.system(size: 9)).foregroundStyle(.secondary)
            HStack {
                Text(preferences.paused ? "报告使用暂停前的数据" : "复制当前 CPU、内存和磁盘排行")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button {
                    let report = ApplicationReport.make(snapshot: store.snapshot, paused: preferences.paused)
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(report, forType: .string)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                } label: {
                    Label(copied ? "已复制" : "复制报告", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent).tint(tint).controlSize(.small)
                .disabled(ranked.isEmpty)
                .accessibilityIdentifier("applications.copyReport")
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 14)
    }

    private func applicationRow(_ app: ApplicationUsage, rank: Int) -> some View {
        HStack(spacing: 9) {
            Text(String(rank)).font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(rank == 1 ? tint : Color.secondary).frame(width: 12)
            Image(nsImage: ApplicationIconCache.image(for: app)).resizable().interpolation(.high).frame(width: 27, height: 27)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.system(size: 12, weight: rank == 1 ? .semibold : .medium))
                    .lineLimit(1).truncationMode(.middle)
                Text(app.bundlePath == nil ? "\(app.pids.count) 个后台进程" : "\(app.pids.count) 个应用及辅助进程")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            VStack(alignment: .trailing, spacing: 3) {
                Text(primaryValue(app)).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(tint).monospacedDigit()
                Text(secondaryValue(app)).font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(tint.opacity(rank == 1 ? 0.09 : 0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(rank == 1 ? 0.16 : 0)))
        .help("\(app.name) · PID \(app.pids.map(String.init).joined(separator: ", "))")
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("applications.rank.\(rank)")
    }

    private func primaryValue(_ app: ApplicationUsage) -> String {
        switch store.applicationSort {
        case .cpu: return MetricFormat.processCPU(app.cpuUsage)
        case .memory: return MetricFormat.bytes(app.memoryBytes)
        case .disk: return MetricFormat.rate(app.diskRate)
        }
    }

    private func secondaryValue(_ app: ApplicationUsage) -> String {
        switch store.applicationSort {
        case .cpu: return MetricFormat.bytes(app.memoryBytes)
        case .memory: return "CPU \(MetricFormat.processCPU(app.cpuUsage))"
        case .disk: return "读 \(MetricFormat.rate(app.readRate, compact: true))"
        }
    }
}

private enum ApplicationIconCache {
    private static var icons: [String: NSImage] = [:]
    static func image(for app: ApplicationUsage) -> NSImage {
        guard let path = app.bundlePath else {
            return NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)!
        }
        if let icon = icons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }
}
