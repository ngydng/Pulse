import Foundation

struct Capacity: Sendable {
    let used: Double
    let total: Double
    var percent: Double { 100 * used / total }
}

enum Pressure: Int32, Sendable {
    case normal = 1, elevated = 2, critical = 4
    var label: String {
        switch self {
        case .normal: "Normal"
        case .elevated: "Elevated"
        case .critical: "Critical"
        }
    }
}

struct Battery: Sendable {
    var percent: Double?
    var health: Double?
    var cycles: Int?
    var pluggedIn: Bool?
    var watts: Double?
}

struct MemoryBreakdown: Sendable {
    let app, wired, compressed, cached: Double
}

struct CPUShare: Sendable {
    let user, system, idle: Double
}

struct Reading: Sendable {
    var share: CPUShare?
    var cores: [Double?] = []
    var distribution: MemoryBreakdown?
    var gpuTemperature: Double?
    var gpuWatts: Double?
    var renderer: Double?
    var tiler: Double?
    var date = Date()
    var cpu: Double?
    var gpu: Double?
    var memory: Capacity?
    var pressure: Pressure?
    var swap: Double?
    var disk: Capacity?
    var battery = Battery()
    var temperature: Double?
    var fans: [Double] = []
    var watts: Double?
    var network: Traffic?
}

struct Traffic: Sendable {
    let down: Double
    let up: Double

    func rate(since old: Traffic, elapsed: Double) -> Traffic? {
        guard elapsed > 0, down >= old.down, up >= old.up else { return nil }
        return Traffic(down: (down - old.down) / elapsed, up: (up - old.up) / elapsed)
    }
}

enum Display {
    static let missing = "—"
    static let gib = 1_073_741_824.0

    static func number(_ value: Double?, digits: Int = 0, unit: String = "") -> String {
        guard let value, value.isFinite else { return missing }
        return value.formatted(.number.precision(.fractionLength(digits))) + unit
    }

    static func percent(_ value: Double?) -> String { number(value, unit: "%") }

    static func memory(_ bytes: Double?) -> String {
        guard let bytes else { return missing }
        return bytes >= gib || bytes == 0
            ? number(bytes / gib, digits: 1, unit: " GB")
            : number(bytes / 1_048_576, unit: " MB")
    }

    static func rate(_ bytes: Double?) -> String {
        guard let bytes else { return missing }
        switch bytes {
        case 0..<1000: return number(bytes, unit: " B/s")
        case 1000..<1e6: return number(bytes / 1e3, digits: 1, unit: " KB/s")
        case 1e6..<1e9: return number(bytes / 1e6, digits: 1, unit: " MB/s")
        default: return number(bytes / 1e9, digits: 2, unit: " GB/s")
        }
    }
}
