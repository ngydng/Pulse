import Foundation
import IOKit

struct Ticks {
    let user, system, idle, nice: UInt32

    func share(since old: Self) -> CPUShare? {
        let user = Double(user &- old.user) + Double(nice &- old.nice)
        let system = Double(system &- old.system)
        let idle = Double(idle &- old.idle)
        let total = user + system + idle
        guard total > 0 else { return nil }
        return CPUShare(user: 100 * user / total, system: 100 * system / total, idle: 100 * idle / total)
    }

    func utilization(since old: Self) -> Double? {
        let work = Double(user &- old.user) + Double(system &- old.system) + Double(nice &- old.nice)
        let total = work + Double(idle &- old.idle)
        return total > 0 ? 100 * work / total : nil
    }
}

enum SystemReader {
    private static let hostPort = mach_host_self()
    static let chip: String = {
        var buffer = [CChar](repeating: 0, count: 128)
        var size = buffer.count
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "Mac" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }()

    static func ticks() -> Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return Ticks(user: user, system: system, idle: idle, nice: nice)
    }

    static func coreTicks() -> [Ticks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var length: mach_msg_type_number_t = 0
        guard host_processor_info(hostPort, PROCESSOR_CPU_LOAD_INFO, &count, &info, &length) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(length) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        guard length >= count * 4 else { return [] }
        return (0..<Int(count)).map {
            let base = $0 * 4
            return Ticks(user: UInt32(bitPattern: info[base]), system: UInt32(bitPattern: info[base+1]),
                         idle: UInt32(bitPattern: info[base+2]), nice: UInt32(bitPattern: info[base+3]))
        }
    }

    // Match logical IDs from the device tree instead of assuming a fixed core order.
    static let clusters: [Int: String] = {
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return [:] }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result: [Int: String] = [:]
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue()
            }
            if let index = property("logical-cpu-id") as? Int, let data = property("cluster-type") as? Data,
               let first = data.first, first == 69 || first == 80 {
                result[index] = first == 69 ? "E" : "P"
            }
        }
        return result
    }()

    static func memory(_ breakdown: inout MemoryBreakdown?) -> Capacity? {
        breakdown = nil
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        // Exclude file cache and purgeable pages, as in Stats' RAM reader.
        let pages = Double(info.active_count) + Double(info.inactive_count) + Double(info.speculative_count)
            + Double(info.wire_count) + Double(info.compressor_page_count)
            - Double(info.purgeable_count) - Double(info.external_page_count)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard total > 0 else { return nil }
        let page = Double(getpagesize())
        let wired = Double(info.wire_count) * page
        let compressed = Double(info.compressor_page_count) * page
        let used = min(total, max(0, pages * page))
        let cached = (Double(info.external_page_count) + Double(info.purgeable_count)) * page
        breakdown = MemoryBreakdown(app: max(0, used - wired - compressed), wired: wired,
                                    compressed: compressed, cached: cached)
        return Capacity(used: used, total: total)
    }

    static func pressure() -> Pressure? {
        var level: Int32 = 0
        var size = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return Pressure(rawValue: level)
    }

    static func swap() -> Double? {
        var info = xsw_usage()
        var size = MemoryLayout.size(ofValue: info)
        guard sysctlbyname("vm.swapusage", &info, &size, nil, 0) == 0 else { return nil }
        return Double(info.xsu_used)
    }

    static func disk() -> Capacity? {
        let root = URL(fileURLWithPath: "/System/Volumes/Data")
        guard let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]),
            let total = values.volumeTotalCapacity, total > 0,
            let free = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init)
        else { return nil }
        return Capacity(used: max(0, Double(total) - Double(free)), total: Double(total))
    }

    // Use 64-bit interface counters. Exclude loopback, tunnels and peer-to-peer paths.
    static func traffic() -> [Int32: Traffic]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        guard sysctl(&mib, 6, buffer, &size, nil, 0) == 0 else { return nil }
        var result: [Int32: Traffic] = [:]
        var offset = 0
        while offset + 4 <= size {
            let item = buffer.advanced(by: offset)
            let length = Int(item.loadUnaligned(as: UInt16.self))
            guard length >= 4, offset + length <= size else { break }
            offset += length
            guard item.load(fromByteOffset: 3, as: UInt8.self) == RTM_IFINFO2,
                  length >= MemoryLayout<if_msghdr2>.size else { continue }
            let message = item.loadUnaligned(as: if_msghdr2.self)
            let index = UInt32(message.ifm_index)
            var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
            guard message.ifm_flags & IFF_UP != 0, let ptr = if_indextoname(index, &name),
                  String(cString: ptr).hasPrefix("en") else { continue }
            result[Int32(index)] = Traffic(down: Double(message.ifm_data.ifi_ibytes), up: Double(message.ifm_data.ifi_obytes))
        }
        return result
    }
}

final class RegistryService {
    private let service: io_service_t
    init(_ name: String) {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
    }
    deinit { if service != 0 { IOObjectRelease(service) } }

    func property<T>(_ key: String) -> T? {
        guard service != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? T
    }

    func gpuLoad(_ reading: inout Reading) -> Double? {
        reading.renderer = nil
        reading.tiler = nil
        guard let stats: [String: Any] = property("PerformanceStatistics"),
              let value = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? NSNumber,
              (0...100).contains(value.doubleValue) else { return nil }
        reading.renderer = (stats["Renderer Utilization %"] as? NSNumber)?.doubleValue
        reading.tiler = (stats["Tiler Utilization %"] as? NSNumber)?.doubleValue
        return value.doubleValue
    }

    func battery() -> Battery {
        let design: Double? = property("DesignCapacity")
        let maximum: Double? = property("AppleRawMaxCapacity") ?? property("NominalChargeCapacity")
        var health: Double?
        if let design, design > 0, let maximum, maximum > 0 { health = min(100, 100 * maximum / design) }
        let load: [String: Any]? = property("PowerTelemetryData")
        let watts = (load?["SystemLoad"] as? NSNumber).map { $0.doubleValue / 1000 }
        let percent: Double? = property("CurrentCapacity")
        return Battery(percent: percent.flatMap { (0...100).contains($0) ? $0 : nil },
                       health: health, cycles: property("CycleCount"), pluggedIn: property("ExternalConnected"),
                       watts: watts.flatMap { (0.01...1000).contains($0) ? $0 : nil })
    }
}
