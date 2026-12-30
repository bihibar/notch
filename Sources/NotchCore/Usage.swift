import Foundation

/// One reading of the Mac's resources. Nil means not available (or not known yet).
public struct SystemUsage: Equatable, Sendable {
    public struct Amount: Equatable, Sendable {
        public var used: UInt64
        public var total: UInt64
        public init(used: UInt64, total: UInt64) {
            self.used = used
            self.total = total
        }
        public var fraction: Double { total == 0 ? 0 : min(1, Double(used) / Double(total)) }
    }

    public struct Battery: Equatable, Sendable {
        public var fraction: Double
        public var isCharging: Bool
        public var isPluggedIn: Bool
        public init(fraction: Double, isCharging: Bool, isPluggedIn: Bool) {
            self.fraction = fraction
            self.isCharging = isCharging
            self.isPluggedIn = isPluggedIn
        }
    }

    public var memory: Amount?
    public var cpu: Double?
    public var disk: Amount?
    /// Bytes per second.
    public var download: Double?
    public var upload: Double?
    public var battery: Battery?

    public init(memory: Amount? = nil, cpu: Double? = nil, disk: Amount? = nil,
                download: Double? = nil, upload: Double? = nil, battery: Battery? = nil) {
        self.memory = memory
        self.cpu = cpu
        self.disk = disk
        self.download = download
        self.upload = upload
        self.battery = battery
    }
}

/// The kernel's running CPU tick totals. They are 32-bit and wrap around.
public struct CPUTicks: Equatable, Sendable {
    public var busy: UInt32
    public var idle: UInt32
    public init(busy: UInt32, idle: UInt32) {
        self.busy = busy
        self.idle = idle
    }

    public func load(since old: CPUTicks) -> Double? {
        let busy = Double(self.busy &- old.busy), idle = Double(self.idle &- old.idle)
        return busy + idle > 0 ? busy / (busy + idle) : nil
    }
}

/// Per-interface byte counters, also 32-bit.
public struct NetworkCounters: Equatable, Sendable {
    public var received: [String: UInt32] = [:]
    public var sent: [String: UInt32] = [:]
    public init(received: [String: UInt32] = [:], sent: [String: UInt32] = [:]) {
        self.received = received
        self.sent = sent
    }

    public func rate(since old: NetworkCounters, seconds: Double) -> (download: Double, upload: Double)? {
        guard seconds > 0 else { return nil }
        func total(_ new: [String: UInt32], _ old: [String: UInt32]) -> Double {
            // An interface that just appeared has no baseline, so skip it this time.
            new.reduce(0) { sum, item in sum + (old[item.key].map { Double(item.value &- $0) } ?? 0) }
        }
        return (total(received, old.received) / seconds, total(sent, old.sent) / seconds)
    }
}

public enum Format {
    /// Memory, in the binary units Activity Monitor uses.
    public static func memory(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }

    /// Disk, in the decimal units Finder uses.
    public static func disk(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1e9
        return gb >= 1000 ? String(format: "%.1f TB", gb / 1000) : String(format: "%.0f GB", gb)
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        switch bytesPerSecond {
        case ..<1e3: return "0 KB/s"
        case ..<999_500: return String(format: "%.0f KB/s", bytesPerSecond / 1e3)
        default: return String(format: "%.1f MB/s", bytesPerSecond / 1e6)
        }
    }

    public static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    public static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}
