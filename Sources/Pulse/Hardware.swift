import SwiftUI

struct Meter: View {
    let percent: Double?
    let tint: Color
    var body: some View {
        ZStack {
            Capsule().fill(.primary.opacity(0.085))
            if let percent {
                Capsule().fill(tint)
                    .scaleEffect(x: min(1, max(0, percent / 100)), anchor: .leading)
                    .animation(.easeOut(duration: 0.3), value: percent)
            }
        }
        .accessibilityHidden(true)
    }
}

struct Hardware: View {
    let reading: Reading
    private var battery: Battery { reading.battery }

    private var diskText: String {
        guard let disk = reading.disk else { return Display.missing }
        return "\(Display.number(disk.used / 1e9)) / \(Display.number(disk.total / 1e9)) GB"
    }

    private var fanText: String {
        guard let speed = reading.fans.max() else { return Display.missing }
        return Display.number(speed, unit: " rpm")
    }

    private var pressureColor: Color {
        switch reading.pressure {
        case .normal: .green
        case .elevated: .orange
        case .critical: .red
        case nil: .secondary
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 9) {
                gauge("Storage", symbol: "internaldrive", color: .teal, text: diskText, percent: reading.disk?.percent)
                    .help("Startup disk · \(Display.percent(reading.disk?.percent)) used")
                Spacer(minLength: 1)
                gauge("Battery", symbol: battery.pluggedIn == true ? "battery.100.bolt" : "battery.75",
                      color: .green, text: Display.percent(battery.percent), percent: battery.percent)
                HStack {
                    Text("Health \(Display.percent(battery.health))")
                    Spacer()
                    Text("\(battery.cycles.map(String.init) ?? Display.missing) cycles")
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(height: 110)
            .panel()
            VStack(spacing: 6) {
                HStack {
                    stat("Download", "arrow.down", Display.rate(reading.network?.down), .blue)
                    stat("Upload", "arrow.up", Display.rate(reading.network?.up), .purple)
                }
                Spacer(minLength: 0)
                HStack {
                    stat("Pressure", "gauge.with.dots.needle.50percent", reading.pressure?.label ?? Display.missing, pressureColor)
                        .help("Memory pressure")
                    stat("Swap", "arrow.left.arrow.right", Display.memory(reading.swap), .orange)
                }
                Spacer(minLength: 0)
                HStack {
                    stat("Power", "bolt.fill", Display.number(reading.watts, digits: 1, unit: " W"), .yellow)
                        .help("System power consumption")
                    stat(reading.fans.count > 1 ? "Fastest fan" : "Fan", "fanblades", fanText, .secondary)
                        .help(reading.fans.isEmpty ? "No fan reading available" : reading.fans.map { Display.number($0, unit: " rpm") }.joined(separator: " · "))
                }
            }
            .panel()
        }
        .lineLimit(1)
    }

    private func gauge(_ label: String, symbol: String, color: Color, text: String, percent: Double?) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 21)
                Text(label).fontWeight(.semibold)
                Spacer()
                Text(text).monospacedDigit().fontWeight(.medium)
            }
            .font(.system(size: 13))
            Meter(percent: percent, tint: color).frame(height: 6)
        }
    }

    private func stat(_ label: String, _ symbol: String, _ text: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(color).fontWeight(.semibold)
                Text(label).foregroundStyle(.secondary)
            }.font(.system(size: 12))
            Text(text).font(.system(size: 15, weight: .medium, design: .rounded)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
