import Foundation
import Testing
@testable import PulseCore

struct MetricTests {
    private let zero = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)

    @Test func cpuWeightsByElapsedTicksAcrossCores() throws {
        let current = [CPUTicks(user: 80, system: 10, idle: 10, nice: 0),
                       CPUTicks(user: 0, system: 0, idle: 300, nice: 0)]
        let result = MetricMath.cpu(current: current, previous: [zero, zero])
        let usage = try #require(result.usage)
        let user = try #require(result.user)
        #expect(abs(usage - 0.225) < 0.00001)
        #expect(abs(user - 0.2) < 0.00001)
        #expect(result.cores == [0.9, 0])
    }

    @Test func cpuCounterWrapAfterLongUptime() throws {
        let old = CPUTicks(user: UInt32.max - 4, system: 0, idle: 100, nice: 0)
        let current = CPUTicks(user: 5, system: 0, idle: 110, nice: 0)
        #expect(try #require(MetricMath.cpu(current: [current], previous: [old]).usage) == 0.5)
    }

    @Test func cpuWarmupAndCoreCountChangeAreUnavailable() {
        #expect(MetricMath.cpu(current: [zero], previous: []).usage == nil)
        #expect(MetricMath.cpu(current: [zero, zero], previous: [zero]).usage == nil)
        #expect(MetricMath.cpu(current: [zero], previous: [zero]).usage == nil)
    }

    @Test func rateHandles64BitCountersAndActualElapsedTime() throws {
        let base: UInt64 = 8_000_000_000
        #expect(try #require(MetricMath.rate(current: base + 4096, previous: base, elapsed: 0.5)) == 8192)
    }

    @Test func counterResetAndWakeDoNotProduceSpeedSpikes() {
        #expect(MetricMath.rate(current: 4, previous: 8_000_000_000, elapsed: 1) == nil)
        for duration in [0.0, -1.0, 30.0, 3600.0, Double.nan, Double.infinity] {
            #expect(MetricMath.rate(current: 1000, previous: 0, elapsed: duration) == nil)
        }
    }

    @Test func memoryExcludesReclaimableCacheAndUsesCompressedPhysicalPages() {
        #expect(MetricMath.usedMemory(active: 300, inactive: 200, wired: 100,
            compressed: 50, purgeable: 25, external: 175, total: 1000) == 450)
        #expect(MetricMath.usedMemory(active: 0, inactive: 0, wired: 0,
            compressed: 0, purgeable: 100, external: 100, total: 1000) == 0)
    }

    @Test func missingMeasurementsRemainDistinctFromZero() {
        #expect(MetricFormat.percent(nil) == "—")
        #expect(MetricFormat.rate(nil) == "—")
        #expect(MetricFormat.percent(0) == "0%")
        #expect(MetricFormat.rate(0) == "0 B/s")
        #expect(MetricFormat.rate(1536) == "1.5 KB/s")
        #expect(MetricFormat.bytes(16 * 1024 * 1024 * 1024) == "16 GB")
    }

    @Test func liveSamplingReturnsPlausibleHardwareValuesAndResets() throws {
        let sampler = SystemSampler()
        let first = sampler.sample()
        #expect(first.cpu.usage == nil)
        #expect(first.memory.total > 0)
        #expect(first.disk.total > 0)
        Thread.sleep(forTimeInterval: 0.2)
        let second = sampler.sample()
        let cpu = try #require(second.cpu.usage)
        #expect((0...1).contains(cpu))
        #expect(second.cpu.cores.count == ProcessInfo.processInfo.processorCount)
        #expect(try #require(second.memory.used) <= second.memory.total)
        #expect(second.disk.available <= second.disk.total)
        #expect(second.uptime > 0)
        sampler.resetBaselines()
        let reset = sampler.sample()
        #expect(reset.cpu.usage == nil)
        #expect(reset.network.download == nil)
        #expect(reset.disk.readRate == nil)
    }
}
