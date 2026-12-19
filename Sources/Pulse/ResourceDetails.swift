import SwiftUI

struct ResourceDetails: View {
    let resource: Resource
    let reading: Reading
    let samples: ArraySlice<Sample>
    let span: Double
    let model: ProcessModel

    var body: some View {
        if resource == .gpu {
            VStack(spacing: 14) {
                Trend(resource: .gpu, samples: samples, reading: reading, duration: span)
                VStack(spacing: 20) {
                    HStack {
                        Stat("GPU cores", Trend.gpuCores.map(String.init) ?? Display.missing)
                        Stat("Temperature", Display.number(reading.gpuTemperature, unit: "°C"))
                        Stat("GPU power", Display.power(reading.gpuWatts))
                        Stat("Unified memory", Display.memory(reading.memory?.total))
                    }
                    Divider()
                    HStack(spacing: 30) {
                        gauge("Renderer", reading.renderer)
                        gauge("Tiler", reading.tiler)
                    }
                }.panel()
            }
        } else {
            VStack(spacing: 14) {
                GeometryReader { proxy in
                    HStack(spacing: 14) {
                        Trend(resource: resource, samples: samples, reading: reading, duration: span)
                            .frame(width: (proxy.size.width - 28) / 3)
                        if resource == .cpu { cpuPanel } else { ramPanel }
                    }
                }
                .frame(height: 232)
                AppList(model: model, mode: model.mode).id(resource).panel()
            }
        }
    }

    private func gauge(_ label: String, _ value: Double?) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text(Display.percent(value)).monospacedDigit()
            }
            Meter(percent: value, tint: Resource.gpu.color).frame(height: 7)
        }
    }

    private var cpuPanel: some View {
        VStack(spacing: 12) {
            HStack {
                Stat("User", Display.percent(reading.share?.user))
                Stat("System", Display.percent(reading.share?.system))
                Stat("Idle", Display.percent(reading.share?.idle))
                Stat("Processes", model.snapshot.processes.isEmpty ? Display.missing : String(model.snapshot.processes.count))
                Stat("Threads", model.threadTotal.map(String.init) ?? Display.missing).help("System total · refreshed every 30 seconds")
            }
            Divider()
            HStack(spacing: 22) {
                let groups = SystemReader.clusters
                if groups.count == reading.cores.count && !groups.isEmpty {
                    coreGroup("Efficiency", indices: reading.cores.indices.filter { groups[$0] == "E" })
                    coreGroup("Performance", indices: reading.cores.indices.filter { groups[$0] == "P" })
                } else if !reading.cores.isEmpty {
                    coreGroup("CPU cores", indices: Array(reading.cores.indices))
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel()
        .task { await model.updateThreads() }
    }

    @ViewBuilder private func coreGroup(_ title: String, indices: [Int]) -> some View {
        if !indices.isEmpty {
            let values = indices.compactMap { reading.cores[$0] }
            VStack(spacing: 8) {
                HStack {
                    Text(title).fontWeight(.medium)
                    Spacer()
                    Text(Display.percent(values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    ForEach(indices, id: \.self) { i in
                        VStack(spacing: 4) {
                            GeometryReader { geometry in
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.06))
                                    if let value = reading.cores[i] {
                                        RoundedRectangle(cornerRadius: 4).fill(.blue)
                                            .frame(height: geometry.size.height * value / 100)
                                            .animation(.easeOut(duration: 0.22), value: value)
                                    }
                                }
                            }
                            Text("\(i + 1)").font(.caption).foregroundStyle(.secondary)
                        }
                        .help("Core \(i + 1) · \(Display.percent(reading.cores[i]))")
                    }
                }
            }.frame(maxWidth: .infinity)
        }
    }

    private var ramPanel: some View {
        let memory = reading.distribution
        return VStack(spacing: 10) {
            HStack {
                Stat("Physical", Display.memory(reading.memory?.total))
                Stat("Used", Display.memory(reading.memory?.used))
                Stat("Cached files", Display.memory(memory?.cached))
                Stat("Swap", Display.memory(reading.swap))
            }
            GeometryReader { geo in
                if let memory, let capacity = reading.memory {
                    HStack(spacing: 0) {
                        Color.orange.frame(width: geo.size.width * memory.app / capacity.total)
                        Color.indigo.frame(width: geo.size.width * memory.wired / capacity.total)
                        Color.teal.frame(width: geo.size.width * memory.compressed / capacity.total)
                        Color.primary.opacity(0.08)
                    }.clipShape(Capsule())
                }
            }.frame(height: 10)
            HStack {
                legend("App", memory?.app, .orange)
                Spacer()
                legend("Wired", memory?.wired, .indigo)
                Spacer()
                legend("Compressed", memory?.compressed, .teal)
            }
            Divider()
            HStack {
                Text("Memory pressure").fontWeight(.medium)
                Spacer()
                Text(reading.pressure?.label ?? Display.missing).foregroundStyle(.secondary)
            }
            PressureHistory(samples: samples, span: span)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel()
    }

    private func legend(_ label: String, _ bytes: Double?, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
            Text(Display.memory(bytes)).monospacedDigit()
        }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
    }
}

struct Stat: View {
    let label: String
    let value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16, weight: .medium, design: .rounded)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PressureHistory: View {
    let samples: ArraySlice<Sample>
    let span: Double

    var body: some View {
        Canvas { context, size in
            guard let end = samples.last?.date else { return }
            for (current, next) in zip(samples, samples.dropFirst()) {
                let seconds = next.date.timeIntervalSince(current.date)
                guard let level = current.pressure, seconds <= 15 else { continue }
                let x = size.width * (1 - end.timeIntervalSince(current.date) / span)
                let height = size.height * (level == .normal ? 0.33 : level == .elevated ? 0.66 : 1)
                let rect = CGRect(x: x, y: size.height - height, width: seconds / span * size.width + 0.5, height: height)
                context.fill(Path(rect), with: .color(level == .normal ? .green : level == .elevated ? .orange : .red))
            }
        }
        .background(.primary.opacity(0.035)).clipShape(RoundedRectangle(cornerRadius: 4))
        .help("Memory pressure over the selected range · green normal, orange elevated, red critical")
    }
}
