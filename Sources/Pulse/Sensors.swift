import Foundation
import IOKit

// Read-only AppleSMC protocol and thermal zones adapted from exelban/stats.
// Copyright (c) 2019 Serhiy Mytrovtsiy. See Resources/Stats-LICENSE.txt.
final class Sensors {
    private var connection: io_connect_t = 0
    private var keys: [String: (size: UInt32, type: UInt32)] = [:]
    private var unavailable: Set<String> = []
    private let zones: [String]

    init() {
        zones = Self.temperatureKeys(for: SystemReader.chip)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) != KERN_SUCCESS { connection = 0 }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    func update(_ reading: inout Reading) {
        let values = zones.compactMap(read).filter { (1...125).contains($0) }
        reading.temperature = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        let count = read("FNum").flatMap { (0...8).contains($0) ? Int($0) : nil } ?? 0
        reading.fans = (0..<count).compactMap { read("F\($0)Ac") }.filter { (0...20000).contains($0) }
        reading.watts = read("PSTR").flatMap { (0.01...1000).contains($0) ? $0 : nil } ?? reading.battery.watts
    }

    func updateGPU(_ reading: inout Reading) {
        let names: String
        switch SystemReader.chip.split(separator: " ").dropFirst().first {
        case "M1": names = "Tg05 Tg0D Tg0L Tg0T"
        case "M2": names = "Tg0f Tg0j"
        case "M3": names = "Tf14 Tf18 Tf19 Tf1A Tf24 Tf28 Tf29 Tf2A"
        case "M4":
            let first = SystemReader.chip == "Apple M4" ? "Tg0G Tg0H" : "Tg1U Tg1k"
            names = first + " Tg0K Tg0L Tg0d Tg0e Tg0j Tg0k"
        case "M5": names = "Tg0U Tg0X Tg0d Tg0g Tg0j Tg1Y Tg1c Tg1g"
        case "M6": names = "Tg1e Tg0d Tg0c Tg0b Tg1c Tg1d Tg07 Tg1f Tg09 Tg0a Tg1g Tg1h"
        default: names = "TG0D"
        }
        let values = names.split(separator: " ").compactMap { read(String($0)) }.filter { (1...125).contains($0) }
        reading.gpuTemperature = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        reading.gpuWatts = (read("PG0C") ?? read("PG0R")).flatMap { (0...500).contains($0) ? $0 : nil }
    }

    // SMCKeyData has an 80-byte wire layout. Only metadata and byte reads are used.
    private enum Command: UInt8 { case metadata = 9, value = 5 }

    private func request(_ command: Command, key: String, size: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80)
        var output = input
        input.replaceSubrange(0..<4, with: key.utf8.reversed())
        input.withUnsafeMutableBytes { $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self) }
        input[42] = command.rawValue
        var length = output.count
        let status = IOConnectCallStructMethod(connection, 2, &input, input.count, &output, &length)
        guard status == KERN_SUCCESS, length == 80, output[40] == 0 else { return nil }
        return output
    }

    private func read(_ key: String) -> Double? {
        guard connection != 0, !unavailable.contains(key) else { return nil }
        if keys[key] == nil {
            guard let reply = request(.metadata, key: key) else {
                unavailable.insert(key)
                return nil
            }
            keys[key] = reply.withUnsafeBytes {
                ($0.loadUnaligned(fromByteOffset: 28, as: UInt32.self),
                 $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self))
            }
        }
        guard let info = keys[key], (1...4).contains(info.size),
              let reply = request(.value, key: key, size: info.size) else { return nil }
        let pair = UInt16(reply[48]) << 8 | UInt16(reply[49])
        switch info.type {
        case 0x666c7420: // flt
            return Double(reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Float.self) })
        case 0x73703738: return Double(Int16(bitPattern: pair)) / 256 // sp78
        case 0x66706532: return Double(pair) / 4 // fpe2
        case 0x75693820: return Double(reply[48]) // ui8
        case 0x75693136: return Double(pair) // ui16
        default: return nil
        }
    }

    private static func temperatureKeys(for chip: String) -> [String] {
        switch chip.split(separator: " ").dropFirst().first {
        case "M1": return ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
        case "M2": return ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
        case "M3": return ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
        case "M4": return ["Te05", "Te09", "Te0H", "Te0S", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        case "M5": return ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0X", "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"]
        case "M6": return ["Tp0j", "Tp0g", "Tp09", "Tp07", "Tp0m", "Tp0L", "Tp0I", "Tp0d", "Tp0E", "Tp0G", "Tp0b", "Tp05", "Te07", "Te08", "Te09", "Te0c", "Te0h", "Te0i"]
        default: return ["TC0D", "TC0P"]
        }
    }
}
