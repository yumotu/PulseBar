import Foundation
import CPlatform

public enum ApplicationSort: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, disk
    public var id: String { rawValue }
    public var title: String {
        switch self { case .cpu: return "CPU"; case .memory: return "内存"; case .disk: return "磁盘读写" }
    }
}

public struct ApplicationUsage: Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var bundlePath: String?
    public var pids: [Int32] = []
    // 1.0 = one fully busy logical core; deliberately not capped at 100%.
    public var cpuUsage: Double?
    public var memoryBytes: UInt64 = 0
    public var readRate: Double?
    public var writeRate: Double?
    public var diskRate: Double? {
        guard readRate != nil || writeRate != nil else { return nil }
        return (readRate ?? 0) + (writeRate ?? 0)
    }
    public init(id: String, name: String, bundlePath: String? = nil) {
        self.id = id; self.name = name; self.bundlePath = bundlePath
    }
}

public struct ApplicationsReading: Sendable, Codable {
    public var sampledAt: Date?
    public var entries: [ApplicationUsage] = []
    public var readableProcesses = 0
    public var unreadableProcesses = 0
    public var available = false
    public init() {}

    public func ranked(by sort: ApplicationSort, limit: Int = 10) -> [ApplicationUsage] {
        Array(entries.sorted { left, right in
            let l: Double, r: Double
            switch sort {
            case .cpu: l = left.cpuUsage ?? -1; r = right.cpuUsage ?? -1
            case .memory: l = Double(left.memoryBytes); r = Double(right.memoryBytes)
            case .disk: l = left.diskRate ?? -1; r = right.diskRate ?? -1
            }
            if l != r { return l > r }
            if left.memoryBytes != right.memoryBytes { return left.memoryBytes > right.memoryBytes }
            return left.id < right.id
        }.prefix(max(0, limit)))
    }
}

struct ProcessCounter {
    let pid: Int32
    let parentPID: Int32
    let startTime: UInt64
    let name: String
    let path: String
    let cpuNanoseconds: UInt64
    let memoryBytes: UInt64
    let readBytes: UInt64
    let writeBytes: UInt64
}

enum ApplicationAggregator {
    static func bundlePath(for executable: String) -> String? {
        let parts = (executable as NSString).pathComponents
        guard let index = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
        return NSString.path(withComponents: Array(parts.prefix(index + 1)))
    }

    static func aggregate(current: [ProcessCounter], previous: [Int32: ProcessCounter], elapsed: Double?,
                          names: [String: String] = [:]) -> [ApplicationUsage] {
        let byPID = Dictionary(current.map { ($0.pid, $0) }, uniquingKeysWith: { _, new in new })
        var groups: [String: ApplicationUsage] = [:]
        var ownership: [Int32: String] = [:]
        for process in current {
            var cursor = process
            var visited = Set<Int32>()
            var owner: String?
            while visited.count < 32, visited.insert(cursor.pid).inserted {
                if let path = bundlePath(for: cursor.path) { owner = path; break }
                if let path = ownership[cursor.pid] { owner = path; break }
                guard cursor.parentPID > 1, let parent = byPID[cursor.parentPID], parent.startTime <= cursor.startTime else { break }
                cursor = parent
            }
            if let owner { ownership[process.pid] = owner }
            let id = owner.map { "app:\($0)" } ?? (process.path.isEmpty ? "pid:\(process.pid):\(process.startTime)" : "process:\(process.path)")
            let name = owner.map { names[$0] ?? URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? process.name
            var group = groups[id] ?? ApplicationUsage(id: id, name: name, bundlePath: owner)
            group.pids.append(process.pid)
            group.memoryBytes += process.memoryBytes
            // PID + start time prevents assigning a reused PID's lifetime counters to a new process.
            if let old = previous[process.pid], old.startTime == process.startTime, let elapsed,
               let cpu = MetricMath.rate(current: process.cpuNanoseconds, previous: old.cpuNanoseconds, elapsed: elapsed) {
                group.cpuUsage = (group.cpuUsage ?? 0) + cpu / 1_000_000_000
                if let read = MetricMath.rate(current: process.readBytes, previous: old.readBytes, elapsed: elapsed) {
                    group.readRate = (group.readRate ?? 0) + read
                }
                if let write = MetricMath.rate(current: process.writeBytes, previous: old.writeBytes, elapsed: elapsed) {
                    group.writeRate = (group.writeRate ?? 0) + write
                }
            }
            groups[id] = group
        }
        return groups.values.map { group in var group = group; group.pids.sort(); return group }.sorted { $0.id < $1.id }
    }
}

final class ApplicationSampler {
    private var previous: [Int32: ProcessCounter] = [:]
    private var previousTime: Double?
    private var previousDate: Date?
    private var cached = ApplicationsReading()
    private var bundleNames: [String: String] = [:]
    static let minimumInterval: Double = 2

    func reset() {
        previous = [:]; previousTime = nil; previousDate = nil; cached = ApplicationsReading()
    }

    func sample() -> ApplicationsReading {
        let now = ProcessInfo.processInfo.systemUptime
        let date = Date()
        if let previousTime, now - previousTime < Self.minimumInterval { return cached }
        let list = pb_process_list()
        defer { pb_free_process_list(list) }
        var reading = ApplicationsReading()
        reading.sampledAt = date
        reading.available = list.valid
        reading.unreadableProcesses = Int(list.unreadable_count)
        var current: [ProcessCounter] = []
        if let items = list.items, list.count > 0 {
            current.reserveCapacity(Int(list.count))
            for index in 0..<Int(list.count) {
                var item = items[index]
                let name = withUnsafePointer(to: &item.name) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
                }
                let path = withUnsafePointer(to: &item.path) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: 4096) { String(cString: $0) }
                }
                current.append(ProcessCounter(pid: item.pid, parentPID: item.parent_pid, startTime: item.start_time,
                    name: name, path: path, cpuNanoseconds: item.cpu_nanoseconds,
                    memoryBytes: item.memory_bytes, readBytes: item.read_bytes, writeBytes: item.write_bytes))
                if let app = ApplicationAggregator.bundlePath(for: path), bundleNames[app] == nil {
                    let bundle = Bundle(path: app)
                    bundleNames[app] = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                        ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                        ?? URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent
                }
            }
        }
        let awake = previousDate.map { date.timeIntervalSince($0) < 30 } ?? false
        let elapsed = awake ? previousTime.map { now - $0 } : nil
        reading.readableProcesses = current.count
        reading.entries = ApplicationAggregator.aggregate(current: current, previous: previous, elapsed: elapsed, names: bundleNames)
        previous = Dictionary(current.map { ($0.pid, $0) }, uniquingKeysWith: { _, new in new })
        previousTime = now; previousDate = date; cached = reading
        return reading
    }
}

public enum ApplicationReport {
    public static func make(snapshot: Snapshot, paused: Bool = false, limit: Int = 10) -> String {
        let sampledAt = snapshot.applications.sampledAt ?? snapshot.date
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZ"
        var lines = ["PulseBar 应用占用报告", "采样时间：\(formatter.string(from: sampledAt))\(paused ? "（已暂停，最后一次采样）" : "")",
            "系统：CPU \(MetricFormat.percent(snapshot.cpu.usage))，内存 \(snapshot.memory.used.map(MetricFormat.bytes) ?? "—") / \(MetricFormat.bytes(snapshot.memory.total))，GPU \(MetricFormat.percent(snapshot.gpu.usage))",
            "范围：已读取 \(snapshot.applications.readableProcesses) 个进程，\(snapshot.applications.entries.count) 个应用/进程组；\(snapshot.applications.unreadableProcesses) 个进程无法读取", ""]
        for sort in ApplicationSort.allCases {
            lines.append("【\(sort.title) 占用排行 · 前 \(max(0, limit))】")
            let ranked = snapshot.applications.ranked(by: sort, limit: limit)
            if ranked.isEmpty { lines.append("暂无可读取数据") }
            for (index, app) in ranked.enumerated() {
                lines.append("\(index + 1). \(app.name) | CPU \(MetricFormat.processCPU(app.cpuUsage)) | 内存 \(MetricFormat.bytes(app.memoryBytes)) | 读 \(MetricFormat.rate(app.readRate))，写 \(MetricFormat.rate(app.writeRate)) | \(app.pids.count) 个进程（PID \(app.pids.map(String.init).joined(separator: ", "))）")
            }
            lines.append("")
        }
        lines.append("口径：应用及辅助进程合并；可识别父应用的命令行进程计入该应用。CPU 100% = 占满 1 个逻辑核心，可超过 100%；内存按各进程 physical footprint 合计。")
        lines.append("速率来自有效采样区间，首次采样、进程新建/重启、唤醒或恢复后的读数可能显示 —；已退出和无权限读取的进程不计入。内存组计不等于系统内存总用量。")
        return lines.joined(separator: "\n")
    }
}
