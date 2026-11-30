import Foundation

public struct CPUReading: Sendable, Codable {
    public var usage: Double?
    public var user: Double?
    public var system: Double?
    public var cores: [Double] = []
    public init() {}
}

public struct MemoryReading: Sendable, Codable {
    public var total: UInt64 = 0
    public var used: UInt64?
    public var wired: UInt64 = 0
    public var compressed: UInt64 = 0
    public var cached: UInt64 = 0
    public var swapUsed: UInt64 = 0
    public var pressure: Int?
    public var fraction: Double? { used.flatMap { total > 0 ? Double($0) / Double(total) : nil } }
    public init() {}
}

public struct GPUReading: Sendable, Codable {
    public var name: String = "GPU"
    public var usage: Double?
    public var renderer: Double?
    public var tiler: Double?
    public var memory: UInt64?
    public init() {}
}

public struct DiskReading: Sendable, Codable {
    public var total: UInt64 = 0
    public var available: UInt64 = 0
    public var readRate: Double?
    public var writeRate: Double?
    public var fraction: Double? { total > 0 ? 1 - Double(available) / Double(total) : nil }
    public init() {}
}

public struct NetworkReading: Sendable, Codable {
    public var interface: String = ""
    public var connected: Bool = false
    public var download: Double?
    public var upload: Double?
    public var receivedSinceLaunch: UInt64 = 0
    public var sentSinceLaunch: UInt64 = 0
    public init() {}
}

public struct BatteryReading: Sendable, Codable {
    public var percent: Double = 0
    public var charging: Bool = false
    public var onAC: Bool = false
    public var minutesRemaining: Int?
    public init() {}
}

public struct Snapshot: Sendable, Codable {
    public var date = Date()
    public var cpu = CPUReading()
    public var memory = MemoryReading()
    public var gpu = GPUReading()
    public var disk = DiskReading()
    public var network = NetworkReading()
    public var applications = ApplicationsReading()
    public var battery: BatteryReading?
    public var uptime: Double = 0
    public var thermalState: Int = 0
    public init() {}
}

public struct CPUTicks: Sendable {
    public let user: UInt32
    public let system: UInt32
    public let idle: UInt32
    public let nice: UInt32
    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }

    // Mach counters are 32 bit and wrap on long-running systems.
    public func delta(from old: CPUTicks) -> (user: Double, system: Double, total: Double) {
        let u = Double(user &- old.user) + Double(nice &- old.nice)
        let s = Double(system &- old.system)
        return (u, s, u + s + Double(idle &- old.idle))
    }
}

public enum MetricMath {
    public static func cpu(current: [CPUTicks], previous: [CPUTicks]) -> CPUReading {
        var result = CPUReading()
        guard current.count == previous.count, !current.isEmpty else { return result }
        var user = 0.0, system = 0.0, total = 0.0
        for (new, old) in zip(current, previous) {
            let d = new.delta(from: old)
            result.cores.append(d.total > 0 ? (d.user + d.system) / d.total : 0)
            user += d.user; system += d.system; total += d.total
        }
        if total > 0 {
            result.usage = (user + system) / total
            result.user = user / total
            result.system = system / total
        }
        return result
    }

    public static func rate(current: UInt64, previous: UInt64, elapsed: Double) -> Double? {
        guard elapsed.isFinite, elapsed > 0, elapsed < 30, current >= previous else { return nil }
        return Double(current - previous) / elapsed
    }

    public static func usedMemory(active: UInt64, inactive: UInt64, wired: UInt64,
                                  compressed: UInt64, purgeable: UInt64, external: UInt64,
                                  total: UInt64) -> UInt64 {
        // File-backed and purgeable pages are reclaimable; compressor pages are physical bytes.
        let resident = active + inactive + wired + compressed
        let reclaimable = purgeable + external
        return min(total, resident > reclaimable ? resident - reclaimable : 0)
    }
}

public enum MetricFormat {
    public static func processCPU(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        let percent = value * 100
        return String(format: percent > 0 && percent < 10 ? "%.1f%%" : "%.0f%%", percent)
    }

    public static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.0f%%", min(1, max(0, value)) * 100)
    }

    public static func bytes(_ bytes: UInt64) -> String {
        amount(Double(bytes), rate: false, compact: false)
    }

    public static func rate(_ value: Double?, compact: Bool = false) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        return amount(value, rate: true, compact: compact)
    }

    private static func amount(_ value: Double, rate: Bool, compact: Bool) -> String {
        let units = compact ? ["B", "K", "M", "G", "T"] : ["B", "KB", "MB", "GB", "TB"]
        var amount = value
        var index = 0
        while amount >= 1024 && index < units.count - 1 { amount /= 1024; index += 1 }
        let digits = index > 0 && amount < 10 ? 1 : 0
        return String(format: "%.*f", digits, amount) + (compact ? "" : " ") + units[index] + (rate ? "/s" : "")
    }

    public static func uptime(_ seconds: Double) -> String {
        let minutes = max(0, Int(seconds) / 60)
        let days = minutes / 1440
        let hours = minutes / 60 % 24
        return days > 0 ? "\(days) 天 \(hours) 小时" : "\(hours) 小时 \(minutes % 60) 分钟"
    }
}
