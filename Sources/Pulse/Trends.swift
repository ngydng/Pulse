import SwiftUI
import Charts

enum Resource: String, CaseIterable, Identifiable {
    case cpu = "CPU", gpu = "GPU", ram = "RAM"
    var id: Self { self }
    var color: Color {
        switch self {
        case .cpu: .blue
        case .gpu: Color(red: 0.62, green: 0.34, blue: 0.94)
        case .ram: .orange
        }
    }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.3.layers.3d"
        case .ram: "memorychip"
        }
    }
    func value(_ sample: Sample) -> Double? {
        switch self {
        case .cpu: sample.cpu
        case .gpu: sample.gpu
        case .ram: sample.ram
        }
    }
}

struct Trend: View {
    let resource: Resource
    let samples: ArraySlice<Sample>
    let reading: Reading
    let duration: Double

    var body: some View {
        let color = resource.color
        let value = resource.value(Sample(reading))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: resource.symbol).foregroundStyle(color).font(.system(size: 17, weight: .medium))
                Text(resource.rawValue).font(.system(size: 15, weight: .semibold))
                Spacer()
                detail.labelStyle(.titleAndIcon).foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(Display.number(value)).font(.system(size: 40, weight: .semibold, design: .rounded))
                if value != nil { Text("%").font(.system(size: 23, weight: .medium, design: .rounded)).foregroundStyle(.secondary) }
                Spacer()
            }
            .monospacedDigit()
            Sparkline(resource: resource, samples: samples, duration: duration)
        }
        .panel()
    }

    @ViewBuilder private var detail: some View {
        switch resource {
        case .cpu: Label(Display.number(reading.temperature, unit: "°C"), systemImage: "thermometer.medium")
        case .gpu: if let count = Self.gpuCores { Text("\(count) cores") }
        case .ram:
            if let memory = reading.memory {
                Text("\(Display.number(memory.used / Display.gib, digits: 1)) / \(Display.number(memory.total / Display.gib)) GB")
            }
        }
    }

    static let gpuCores: Int? = RegistryService("AGXAccelerator").property("gpu-core-count")
}

struct PlotPoint: Identifiable {
    let date: Date
    let value: Double
    let segment: Int
    var id: Date { date }

    // Keep both extremes in each bucket so short spikes survive hour-long views.
    static func make(_ samples: ArraySlice<Sample>, resource: Resource) -> [Self] {
        var series = 0
        var last: Date?
        var points: [Self] = []
        for sample in samples {
            guard let value = resource.value(sample) else { series += 1; continue }
            if let last, sample.date.timeIntervalSince(last) > 15 { series += 1 }
            points.append(Self(date: sample.date, value: value, segment: series))
            last = sample.date
        }
        guard points.count > 180, let first = points.first, let end = points.last else { return points }
        let step = (points.count + 87) / 88
        var result = [first]
        for offset in stride(from: 1, to: points.count - 1, by: step) {
            let group = points[offset..<min(offset + step, points.count - 1)]
            guard let low = group.min(by: { $0.value < $1.value }),
                  let high = group.max(by: { $0.value < $1.value }) else { continue }
            result.append(low.date < high.date ? low : high)
            if low.date != high.date { result.append(low.date < high.date ? high : low) }
        }
        result.append(end)
        return result
    }
}

struct Sparkline: View {
    let resource: Resource
    let samples: ArraySlice<Sample>
    let duration: Double
    @State private var hover: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var timeLabel: String {
        let seconds = Int(duration.rounded())
        let minutes = seconds / 60
        if minutes == 0 { return "−\(seconds)s" }
        return seconds % 60 == 0 ? "−\(minutes)m" : "−\(minutes)m \(seconds % 60)s"
    }

    var body: some View {
        let color = resource.color
        let end = samples.last?.date ?? Date()
        let points = PlotPoint.make(samples, resource: resource)
        let previous = samples.dropLast().last?.date ?? end
        let travel = reduceMotion || hover != nil ? 0 : min(12, 250 * end.timeIntervalSince(previous) / duration)
        let selected = hover.flatMap { fraction in
            let time = end.addingTimeInterval((fraction - 1) * duration)
            return points.min { abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time)) }
        }

        VStack(spacing: 7) {
            Chart {
                ForEach([0, 25, 50, 75, 100], id: \.self) { level in
                    RuleMark(y: .value("Usage", level))
                        .foregroundStyle(.primary.opacity(0.10))
                        .lineStyle(StrokeStyle(lineWidth: 0.8, dash: level == 0 ? [] : [3, 4]))
                }
                ForEach(points) { point in
                    AreaMark(x: .value("Time", point.date), y: .value("Usage", point.value),
                             series: .value("Segment", point.segment), stacking: .unstacked)
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.29), color.opacity(0.025)],
                                                       startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", point.date), y: .value("Usage", point.value),
                             series: .value("Segment", point.segment))
                        .foregroundStyle(color)
                        .interpolationMethod(.monotone)
                        .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let selected {
                    RuleMark(x: .value("Time", selected.date)).foregroundStyle(color.opacity(0.4))
                }
                if let point = selected ?? points.last {
                    PointMark(x: .value("Time", point.date), y: .value("Usage", point.value))
                        .foregroundStyle(color).symbolSize(32)
                }
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartXScale(domain: end.addingTimeInterval(-duration)...end)
            .chartYScale(domain: 0...100)
            // Only translate the rendered layer. Animating each mark would recalculate
            // all three charts on every display frame.
            .phaseAnimator([false, true], trigger: end) { content, entering in
                content.offset(x: entering ? travel : 0)
            } animation: { entering in
                entering ? nil : .easeOut(duration: 0.23)
            }
            .overlay {
                GeometryReader { proxy in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case let .active(location) = phase { hover = location.x / max(1, proxy.size.width) }
                        else { hover = nil }
                    }
                }
                if points.isEmpty { Text("No readings").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 3).clipped()
            HStack {
                Text(timeLabel)
                Spacer()
                if let selected {
                    Text("\(selected.date.formatted(date: .omitted, time: .standard)) · \(Display.percent(selected.value))")
                        .foregroundStyle(color)
                    Spacer()
                }
                Text("Now")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}
