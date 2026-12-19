import SwiftUI

actor Sampler {
    private let accelerator = RegistryService("IOAccelerator")
    private let battery = RegistryService("AppleSmartBattery")
    private let sensors = Sensors()
    private var previousCores: [Ticks] = []
    private var previousTicks: Ticks?
    private var previousTraffic: [Int32: Traffic]?
    private var lastTime: TimeInterval = 0
    private var lastGPU = -Double.infinity
    private var lastDisk = -Double.infinity
    private var lastBattery = -Double.infinity
    private var value = Reading()

    func read(includeHardware: Bool = true, detail: Resource? = nil) -> Reading {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastTime
        lastTime = now
        value.date = Date()
        let ticks = SystemReader.ticks()
        value.cpu = previousTicks.flatMap { ticks?.utilization(since: $0) }
        value.share = previousTicks.flatMap { ticks?.share(since: $0) }
        let cores = detail == .cpu ? SystemReader.coreTicks() : []
        value.cores = zip(cores, previousCores).map { $0.utilization(since: $1) }
        previousCores = cores
        previousTicks = ticks
        value.memory = SystemReader.memory(&value.distribution)
        value.pressure = SystemReader.pressure()
        value.swap = SystemReader.swap()
        value.gpu = accelerator.gpuLoad(&value)
        let traffic = SystemReader.traffic()
        value.network = nil
        if let traffic, let previousTraffic {
            let rates = traffic.compactMap { key, counter in
                previousTraffic[key].flatMap { counter.rate(since: $0, elapsed: elapsed) }
            }
            if !rates.isEmpty {
                value.network = Traffic(down: rates.reduce(0) { $0 + $1.down }, up: rates.reduce(0) { $0 + $1.up })
            }
        }
        previousTraffic = traffic
        guard includeHardware else {
            lastBattery = -.infinity
            lastDisk = -.infinity
            return value
        }
        if detail == .gpu && now - lastGPU >= 5 {
            sensors.updateGPU(&value)
            lastGPU = now
        }
        if now - lastDisk >= 30 {
            value.disk = SystemReader.disk()
            lastDisk = now
        }
        if now - lastBattery >= 5 {
            value.battery = battery.battery()
            sensors.update(&value)
            lastBattery = now
        }
        return value
    }
}

struct Sample: Identifiable, Sendable {
    let date: Date
    let cpu, gpu, ram: Double?
    let pressure: Pressure?
    var id: Date { date }
    init(_ reading: Reading) {
        date = reading.date
        cpu = reading.cpu
        gpu = reading.gpu
        ram = reading.memory?.percent
        pressure = reading.pressure
    }
}

struct History {
    private(set) var samples: [Sample] = []
    private var started: Date?

    mutating func record(_ sample: Sample) {
        if let last = samples.last, last.date >= sample.date { samples.removeAll(keepingCapacity: true) }
        if samples.isEmpty { started = sample.date }
        samples.append(sample)
        let cutoff = sample.date.addingTimeInterval(-3600)
        if let first = samples.first, first.date < cutoff {
            samples.removeFirst(samples.partitionIndex(since: cutoff))
        }
    }

    func duration(minutes: Int) -> Double {
        guard let started, let last = samples.last else { return 1 }
        return max(1, min(last.date.timeIntervalSince(started), Double(minutes * 60)))
    }

    func recent(minutes: Int) -> ArraySlice<Sample> {
        guard let last = samples.last else { return [] }
        let start = last.date.addingTimeInterval(-60 * Double(minutes))
        return samples[samples.partitionIndex(since: start)...]
    }
}

private extension Array where Element == Sample {
    func partitionIndex(since start: Date) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if self[mid].date < start { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

@MainActor @Observable
final class Monitor {
    @ObservationIgnored var detail: Resource? {
        didSet { if detail != nil && detail != oldValue { resumeSampling() } }
    }
    @ObservationIgnored var dashboardOpen = false {
        didSet { if dashboardOpen && !oldValue { resumeSampling() } }
    }
    private let sampler = Sampler()
    private(set) var current = Reading()
    private(set) var history = History()
    @ObservationIgnored private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    // Populate newly visible sensors promptly, even at a ten-second interval.
    private func resumeSampling() {
        guard task != nil else { return }
        task?.cancel()
        task = nil
        start()
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self, sampler] in
            var first = true
            while !Task.isCancelled {
                guard let self else { break }
                let reading = await sampler.read(includeHardware: dashboardOpen, detail: detail)
                guard !Task.isCancelled else { break }
                current = reading
                history.record(Sample(reading))
                let seconds = UserDefaults.standard.integer(forKey: "interval")
                let interval = [1, 2, 5, 10].contains(seconds) ? seconds : 2
                try? await Task.sleep(for: first ? .milliseconds(500) : .seconds(interval), tolerance: .milliseconds(100))
                first = false
            }
        }
    }
}
