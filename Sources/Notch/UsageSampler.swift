import Darwin
import Foundation
import IOKit.ps
import NotchCore

/// Reads the Mac's resource use. Rates cover the time since the previous call.
/// Not thread-safe: `AppModel` only touches it on one serial queue.
final class UsageSampler: @unchecked Sendable {
    private var ticks: CPUTicks?
    private var network: (counters: NetworkCounters, time: TimeInterval)?
    private var disk: (amount: SystemUsage.Amount?, time: TimeInterval)?
    private let host = mach_host_self()

    func sample() -> SystemUsage {
        let now = ProcessInfo.processInfo.systemUptime
        var usage = SystemUsage(memory: memory(), battery: battery())

        if let new = cpuTicks() {
            usage.cpu = ticks.flatMap { new.load(since: $0) }
            ticks = new
        }

        let counters = networkCounters()
        if let old = network, let rate = counters.rate(since: old.counters, seconds: now - old.time) {
            usage.download = rate.download
            usage.upload = rate.upload
        }
        network = (counters, now)

        // Free space changes slowly and is comparatively expensive to ask for.
        if disk.map({ now - $0.time > 30 }) ?? true { disk = (diskAmount(), now) }
        usage.disk = disk?.amount
        return usage
    }

    /// "Memory Used" as Activity Monitor defines it: app + wired + compressed.
    private func memory() -> SystemUsage.Amount? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let internalPages = UInt64(stats.internal_page_count), purgeable = UInt64(stats.purgeable_count)
        let app = internalPages > purgeable ? internalPages - purgeable : 0
        let pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return .init(used: pages * UInt64(getpagesize()), total: ProcessInfo.processInfo.physicalMemory)
    }

    private func cpuTicks() -> CPUTicks? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = load.cpu_ticks
        return CPUTicks(busy: user &+ system &+ nice, idle: idle)
    }

    private func diskAmount() -> SystemUsage.Amount? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage, Int64(total) >= free
        else { return nil }
        return .init(used: UInt64(Int64(total) - free), total: UInt64(total))
    }

    private func networkCounters() -> NetworkCounters {
        var counters = NetworkCounters()
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return counters }
        defer { freeifaddrs(first) }
        for item in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let address = entry.ifa_addr, let data = entry.ifa_data,
                  address.pointee.sa_family == UInt8(AF_LINK) else { continue }
            // Physical links only; counting VPN tunnels too would count the same bytes twice.
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            counters.received[name] = stats.ifi_ibytes
            counters.sent[name] = stats.ifi_obytes
        }
        return counters
    }

    private func battery() -> SystemUsage.Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = values[kIOPSCurrentCapacityKey] as? Int,
                  let max = values[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return .init(fraction: Double(current) / Double(max),
                         isCharging: values[kIOPSIsChargingKey] as? Bool ?? false,
                         isPluggedIn: values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}
