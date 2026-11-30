import Foundation
import Darwin
import Testing
import CPlatform
@testable import PulseCore

struct ApplicationTests {
    private func process(_ pid: Int32, parent: Int32 = 1, start: UInt64 = 10,
                         path: String = "/Applications/Editor.app/Contents/MacOS/Editor",
                         cpu: UInt64 = 0, memory: UInt64 = 100, read: UInt64 = 0) -> ProcessCounter {
        ProcessCounter(pid: pid, parentPID: parent, startTime: start,
            name: URL(fileURLWithPath: path).lastPathComponent, path: path,
            cpuNanoseconds: cpu, memoryBytes: memory, readBytes: read, writeBytes: 0)
    }

    @Test func groupsNestedHelpersAndCommandLineChildrenWithoutCappingCPU() throws {
        let old = [process(1, cpu: 1_000_000_000),
                   process(2, path: "/Applications/Editor.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"),
                   process(3, parent: 1, path: "/usr/bin/worker")]
        let current = [process(1, cpu: 5_000_000_000, memory: 1000, read: 4096),
                       process(2, path: old[1].path, cpu: 1_000_000_000, memory: 500),
                       process(3, parent: 1, path: old[2].path, memory: 250)]
        // Parent PID 1 is launchd, so use an ordinary application PID for inheritance.
        let base = old.map { p in process(p.pid + 10, parent: p.pid == 3 ? 11 : 1, path: p.path, cpu: p.cpuNanoseconds) }
        let now = current.map { p in process(p.pid + 10, parent: p.pid == 3 ? 11 : 1, path: p.path,
                                             cpu: p.cpuNanoseconds, memory: p.memoryBytes, read: p.readBytes) }
        let entries = ApplicationAggregator.aggregate(current: now,
            previous: Dictionary(uniqueKeysWithValues: base.map { ($0.pid, $0) }), elapsed: 2,
            names: ["/Applications/Editor.app": "文档编辑器"])
        let app = try #require(entries.first)
        #expect(entries.count == 1)
        #expect(app.name == "文档编辑器")
        #expect(app.pids == [11, 12, 13])
        #expect(app.cpuUsage == 2.5)
        #expect(app.memoryBytes == 1750)
        #expect(app.readRate == 2048)
        #expect(MetricFormat.processCPU(app.cpuUsage) == "250%")
    }

    @Test func anApplicationWithItsOwnBundleKeepsItsIdentity() {
        let parent = process(10)
        let child = process(20, parent: 10, start: 20, path: "/Applications/Browser.app/Contents/MacOS/Browser")
        let groups = ApplicationAggregator.aggregate(current: [parent, child], previous: [:], elapsed: nil)
        #expect(groups.count == 2)
        #expect(Set(groups.map(\.name)) == ["Editor", "Browser"])
        #expect(ApplicationAggregator.bundlePath(for: "/usr/bin/application") == nil)
    }

    @Test func reusedPIDsAndExitedProcessesDoNotLeakCounters() throws {
        let old: [Int32: ProcessCounter] = [10: process(10, start: 10, cpu: 5_000_000_000), 20: process(20)]
        let current = process(10, start: 20, cpu: 6_000_000_000, memory: 900)
        let groups = ApplicationAggregator.aggregate(current: [current], previous: old, elapsed: 2)
        let group = try #require(groups.first)
        #expect(group.pids == [10])
        #expect(group.cpuUsage == nil)
        #expect(group.readRate == nil)
        #expect(group.memoryBytes == 900)
        #expect(ApplicationAggregator.aggregate(current: [], previous: old, elapsed: 2).isEmpty)
    }

    @Test func cyclesAndReusedParentPIDsDoNotMisattributeProcesses() throws {
        let cycle = [process(10, parent: 20, path: "/usr/bin/one"), process(20, parent: 10, path: "/usr/bin/two")]
        #expect(ApplicationAggregator.aggregate(current: cycle, previous: [:], elapsed: nil).count == 2)
        let groups = ApplicationAggregator.aggregate(current: [process(10, start: 50),
            process(20, parent: 10, start: 10, path: "/usr/bin/worker")], previous: [:], elapsed: nil)
        let worker = try #require(groups.first { $0.name == "worker" })
        #expect(worker.bundlePath == nil)
    }

    @Test func rankingsPutUnknownValuesAfterMeasuredZeroAndBreakTiesStably() {
        var unknown = ApplicationUsage(id: "unknown", name: "Unknown"); unknown.memoryBytes = 10000
        var idle = ApplicationUsage(id: "idle", name: "Idle"); idle.cpuUsage = 0; idle.readRate = 0
        var busy = ApplicationUsage(id: "busy", name: "Busy"); busy.cpuUsage = 2; busy.memoryBytes = 500; busy.readRate = 100
        var reading = ApplicationsReading(); reading.entries = [unknown, idle, busy]
        #expect(reading.ranked(by: .cpu).map(\.id) == ["busy", "idle", "unknown"])
        #expect(reading.ranked(by: .memory, limit: 1).first?.id == "unknown")
        #expect(reading.ranked(by: .disk).map(\.id) == ["busy", "idle", "unknown"])
        #expect(reading.ranked(by: .cpu, limit: -1).isEmpty)
    }

    @Test func reportIncludesAllRankingsAndExplainsMulticoreUnits() {
        var snapshot = Snapshot()
        var app = ApplicationUsage(id: "editor", name: "Editor")
        app.cpuUsage = 2.5; app.memoryBytes = 1_073_741_824; app.pids = [42, 43]
        snapshot.applications.entries = [app]
        snapshot.applications.readableProcesses = 2
        let report = ApplicationReport.make(snapshot: snapshot, paused: true)
        #expect(report.contains("CPU 占用排行"))
        #expect(report.contains("内存 占用排行"))
        #expect(report.contains("磁盘读写 占用排行"))
        #expect(report.contains("CPU 250%"))
        #expect(report.contains("内存 1.0 GB"))
        #expect(report.contains("PID 42, 43"))
        #expect(report.contains("已暂停"))
        #expect(report.contains("CPU 100% = 占满 1 个逻辑核心"))
        #expect(!report.contains("CPU 100% |"))
    }

    @Test func nativeCPUCounterIsConvertedFromMachTicksToNanoseconds() throws {
        func clockNanoseconds() -> UInt64 {
            var time = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
            return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
        }
        func ownCPU() throws -> UInt64 {
            let list = pb_process_list()
            defer { pb_free_process_list(list) }
            let items = try #require(list.items)
            let own = (0..<Int(list.count)).first { items[$0].pid == getpid() }
            return items[try #require(own)].cpu_nanoseconds
        }
        let clockBefore = clockNanoseconds()
        let before = try ownCPU()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.08
        var loops = 0
        while ProcessInfo.processInfo.systemUptime < deadline { loops &+= 1 }
        let after = try ownCPU()
        let clockAfter = clockNanoseconds()
        let ratio = Double(after - before) / Double(clockAfter - clockBefore)
        #expect(loops > 0)
        #expect((0.3...1.5).contains(ratio))
    }

    @Test func liveApplicationSamplingReturnsNamedGroupsAndResetsRates() {
        let sampler = ApplicationSampler()
        let first = sampler.sample()
        #expect(first.available)
        #expect(first.readableProcesses > 0)
        #expect(!first.entries.isEmpty)
        #expect(first.entries.allSatisfy { !$0.name.isEmpty && !$0.pids.isEmpty && $0.cpuUsage == nil })
        Thread.sleep(forTimeInterval: 2.1)
        let next = sampler.sample()
        #expect(next.entries.contains { ($0.cpuUsage ?? -1) >= 0 })
        #expect(next.readableProcesses == next.entries.reduce(0) { $0 + $1.pids.count })
        sampler.reset()
        #expect(sampler.sample().entries.allSatisfy { $0.cpuUsage == nil && $0.readRate == nil })
    }
}
