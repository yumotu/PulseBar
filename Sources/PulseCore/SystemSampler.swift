import Foundation
import Darwin
import IOKit
import IOKit.ps
import CPlatform

// Own and call a sampler from one serial queue. No shell commands or elevated privileges.
public final class SystemSampler {
    private let host = mach_host_self()
    private var previousCPU: [CPUTicks] = []
    private var previousTime: Double?
    private var previousWallTime: Date?
    private var previousNetwork: (id: String, received: UInt64, sent: UInt64)?
    private var previousDisk: (id: String, read: UInt64, write: UInt64)?
    private var sessionReceived: UInt64 = 0
    private var sessionSent: UInt64 = 0
    private let applicationSampler = ApplicationSampler()

    public init() {}
    deinit { mach_port_deallocate(mach_task_self_, host) }

    public func resetBaselines() {
        previousCPU = []; previousTime = nil; previousWallTime = nil
        previousNetwork = nil; previousDisk = nil
        applicationSampler.reset()
    }

    public func sample() -> Snapshot {
        var result = Snapshot()
        let time = ProcessInfo.processInfo.systemUptime
        let elapsed = previousTime.map { time - $0 }
        let awake = previousWallTime.map { result.date.timeIntervalSince($0) < 30 } ?? false
        let ticks = readCPU()
        if awake { result.cpu = MetricMath.cpu(current: ticks, previous: previousCPU) }
        previousCPU = ticks
        result.memory = readMemory()
        result.gpu = readGPU()
        result.disk = readDiskCapacity()

        if let counters = readDiskCounters() {
            if awake, let old = previousDisk, old.id == counters.id, let elapsed {
                result.disk.readRate = MetricMath.rate(current: counters.read, previous: old.read, elapsed: elapsed)
                result.disk.writeRate = MetricMath.rate(current: counters.write, previous: old.write, elapsed: elapsed)
            }
            previousDisk = counters
        } else { previousDisk = nil }

        var network = pb_network_counters()
        let name = withUnsafePointer(to: &network.interface_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: 32) { String(cString: $0) }
        }
        result.network.interface = name
        result.network.connected = network.valid
        if network.valid {
            if awake, let old = previousNetwork, old.id == name, let elapsed {
                result.network.download = MetricMath.rate(current: network.received, previous: old.received, elapsed: elapsed)
                result.network.upload = MetricMath.rate(current: network.sent, previous: old.sent, elapsed: elapsed)
                if result.network.download != nil { sessionReceived += network.received - old.received }
                if result.network.upload != nil { sessionSent += network.sent - old.sent }
            }
            previousNetwork = (name, network.received, network.sent)
        } else { previousNetwork = nil }
        result.network.receivedSinceLaunch = sessionReceived
        result.network.sentSinceLaunch = sessionSent
        result.battery = readBattery()
        result.applications = applicationSampler.sample()
        result.uptime = time
        result.thermalState = ProcessInfo.processInfo.thermalState.rawValue
        previousTime = time
        previousWallTime = result.date
        return result
    }

    private func readCPU() -> [CPUTicks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.size)) }
        return (0..<Int(count)).map { core in
            let start = core * Int(CPU_STATE_MAX)
            return CPUTicks(user: UInt32(bitPattern: info[start + Int(CPU_STATE_USER)]),
                            system: UInt32(bitPattern: info[start + Int(CPU_STATE_SYSTEM)]),
                            idle: UInt32(bitPattern: info[start + Int(CPU_STATE_IDLE)]),
                            nice: UInt32(bitPattern: info[start + Int(CPU_STATE_NICE)]))
        }
    }

    private func readMemory() -> MemoryReading {
        var result = MemoryReading()
        result.total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            result.wired = UInt64(stats.wire_count) * page
            result.compressed = UInt64(stats.compressor_page_count) * page
            result.cached = UInt64(stats.external_page_count) * page
            result.used = MetricMath.usedMemory(active: UInt64(stats.active_count) * page,
                inactive: UInt64(stats.inactive_count) * page, wired: result.wired,
                compressed: result.compressed, purgeable: UInt64(stats.purgeable_count) * page,
                external: result.cached, total: result.total)
        }
        var pressure: Int32 = 0
        var pressureSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &pressureSize, nil, 0) == 0 {
            result.pressure = Int(pressure)
        }
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 { result.swapUsed = swap.xsu_used }
        return result
    }

    private func readGPU() -> GPUReading {
        // Driver counter names also documented by exelban/Stats (MIT); see THIRD_PARTY_NOTICES.
        var result = GPUReading()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = property(service, "PerformanceStatistics") as? [String: Any] else { continue }
            let usage = (stats["Device Utilization %"] as? NSNumber ?? stats["GPU Activity(%)"] as? NSNumber)?.doubleValue
            guard let usage, usage.isFinite else { continue }
            let fraction = min(1, max(0, usage / 100))
            if result.usage == nil || fraction > result.usage! {
                result.name = property(service, "model") as? String ?? "GPU"
                result.usage = fraction
                result.renderer = (stats["Renderer Utilization %"] as? NSNumber).map { min(1, max(0, $0.doubleValue / 100)) }
                result.tiler = (stats["Tiler Utilization %"] as? NSNumber).map { min(1, max(0, $0.doubleValue / 100)) }
                result.memory = (stats["In use system memory"] as? NSNumber)?.uint64Value
            }
        }
        return result
    }

    private func readDiskCapacity() -> DiskReading {
        var result = DiskReading()
        var fs = statfs()
        // The writable Data volume shares the startup APFS container's actual free space.
        if statfs("/System/Volumes/Data", &fs) == 0 || statfs("/", &fs) == 0 {
            result.total = fs.f_blocks * UInt64(fs.f_bsize)
            result.available = min(result.total, fs.f_bavail * UInt64(fs.f_bsize))
        }
        return result
    }

    private func readDiskCounters() -> (id: String, read: UInt64, write: UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var ids: [UInt64] = [], read: UInt64 = 0, write: UInt64 = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let proto = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Protocol Characteristics" as CFString,
                    kCFAllocatorDefault, IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)) as? [String: Any],
               let location = proto["Physical Interconnect Location"] as? String, location != "Internal" { continue }
            guard let stats = property(service, "Statistics") as? [String: Any],
                  let r = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value,
                  let w = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value else { continue }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { continue }
            ids.append(id); read += r; write += w
        }
        guard !ids.isEmpty else { return nil }
        return (ids.sorted().map(String.init).joined(separator: ","), read, write)
    }

    private func readBattery() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let value = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  value[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = (value[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
                  let max = (value[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue, max > 0 else { continue }
            var result = BatteryReading()
            result.percent = min(1, current / max)
            result.charging = value[kIOPSIsChargingKey] as? Bool ?? false
            result.onAC = value[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let key = result.charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            if let minutes = value[key] as? Int, minutes > 0 { result.minutesRemaining = minutes }
            return result
        }
        return nil
    }

    private func property(_ service: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    public static var chipName: String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "Mac" }
        return String(cString: bytes)
    }
}
