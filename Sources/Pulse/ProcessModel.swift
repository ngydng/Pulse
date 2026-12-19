import SwiftUI

enum Scope: String, CaseIterable {
    case top = "Top Applications", apps = "All Applications", all = "All Processes", mine = "My Processes"
}

enum Column: String, CaseIterable {
    case name = "Process", cpu = "CPU", memory = "RAM", power = "CPU Power"
    case cpuTime = "CPU Time", threads = "Threads", wakeups = "Idle Wake Ups"
    case pid = "PID", kind = "Kind", user = "User"

    var width: CGFloat {
        switch self {
        case .name: 0
        case .cpu: 99
        case .power, .memory: 107
        case .cpuTime: 93
        case .threads, .kind: 74
        case .wakeups: 104
        case .pid: 62
        case .user: 105
        }
    }

    var tint: Color {
        switch self {
        case .cpu: .blue
        case .memory: .orange
        case .power: .green
        default: .primary
        }
    }

    func number(_ row: ProcessRow) -> Double? {
        switch self {
        case .cpu: row.cpu
        case .memory: row.memory
        case .power: row.power
        case .threads: row.threads.map(Double.init)
        case .pid: Double(row.id.pid)
        case .cpuTime: row.cpuTime
        case .wakeups: row.wakeups.map(Double.init)
        default: nil
        }
    }

    func text(_ row: ProcessRow) -> String {
        switch self {
        case .name: row.name
        case .cpu: Display.number(row.cpu, digits: 1, unit: "%")
        case .memory: Display.memory(row.memory)
        case .power: Display.power(row.power)
        case .cpuTime: Display.duration(row.cpuTime)
        case .kind: row.kind ?? Display.missing
        case .user: row.user ?? String(row.uid)
        case .pid: String(row.id.pid)
        default: Display.number(number(row))
        }
    }
}

enum TableMode: String {
    case overview, cpu, ram, helpers
    var columns: [Column] {
        switch self {
        case .overview: [.cpu, .memory, .power]
        case .cpu: [.cpu, .cpuTime, .threads, .wakeups, .pid, .kind, .user]
        case .ram: [.memory, .threads, .pid, .kind, .user]
        case .helpers: [.cpu, .memory, .pid]
        }
    }
    var detailed: Bool { self == .cpu || self == .ram }
}

struct TableOptions {
    let mode: TableMode
    var scope: Scope
    var sort: Column
    var descending: Bool
    var hidden: Set<Column>
    var fields: [Column] { mode.columns.filter { !hidden.contains($0) } }

    init(_ mode: TableMode, defaults: UserDefaults = .standard) {
        self.mode = mode
        let key = mode.rawValue
        let fallback: Column = mode == .ram || (mode == .overview && defaults.bool(forKey: "sortByMemory")) ? .memory : .cpu
        scope = Scope(rawValue: defaults.string(forKey: key + ".filter") ?? "") ?? (mode == .overview ? .top : .all)
        sort = Column(rawValue: defaults.string(forKey: key + ".sort") ?? "") ?? fallback
        descending = !defaults.bool(forKey: key + ".ascending")
        hidden = Set((defaults.stringArray(forKey: key + ".hidden") ?? []).compactMap(Column.init(rawValue:)))
    }

    func save(_ defaults: UserDefaults = .standard) {
        let key = mode.rawValue
        defaults.set(scope.rawValue, forKey: key + ".filter")
        defaults.set(sort.rawValue, forKey: key + ".sort")
        defaults.set(!descending, forKey: key + ".ascending")
        defaults.set(hidden.map(\.rawValue), forKey: key + ".hidden")
    }

    mutating func order(by field: Column) {
        descending = sort == field ? !descending : ![.name, .user, .kind, .pid].contains(field)
        sort = field
    }

    func rows(_ data: ProcessSnapshot, query: String, parent: ProcessID? = nil, keeping selected: Set<ProcessID> = []) -> [ProcessRow] {
        var list: [ProcessRow]
        if let parent {
            list = data.helpers(of: parent)
        } else {
            switch scope {
            case .top, .apps: list = Array(data.apps.values)
            case .all: list = Array(data.processes.values)
            case .mine: list = data.processes.values.filter { $0.uid == getuid() }
            }
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(term) || String($0.id.pid).contains(term) ||
                    $0.user?.localizedCaseInsensitiveContains(term) == true
            }
        }
        // Keep the most active ten even when reversing their display order.
        if scope == .top && parent == nil {
            let ranked = list.sorted { before($0, $1, reverse: true) }
            list = Array(ranked.prefix(10)) + ranked.dropFirst(10).filter { selected.contains($0.id) }
        }
        list.sort { before($0, $1, reverse: descending) }
        return list
    }

    private func before(_ a: ProcessRow, _ b: ProcessRow, reverse: Bool) -> Bool {
        if [.name, .user, .kind].contains(sort) {
            let comparison = sort.text(a).localizedStandardCompare(sort.text(b))
            if comparison != .orderedSame { return reverse ? comparison == .orderedDescending : comparison == .orderedAscending }
        } else {
            let x = sort.number(a), y = sort.number(b)
            if let x, let y, x != y { return reverse ? x > y : x < y }
            if (x == nil) != (y == nil) { return y == nil }
        }
        if scope == .top && a.memory != b.memory { return (a.memory ?? 0) > (b.memory ?? 0) }
        return a.id.pid < b.id.pid
    }
}

@MainActor @Observable
final class ProcessModel {
    var snapshot = ProcessSnapshot()
    var resource: Resource?
    var inspectors: [ProcessRow] = []
    var threadTotal: Int?
    private var lastThreadRead = Date.distantPast
    var failed = false
    var revision = 0
    private let sampler = AppSampler()

    var mode: TableMode {
        switch resource {
        case .cpu: .cpu
        case .ram: .ram
        default: .overview
        }
    }

    func inspect(_ row: ProcessRow) {
        inspectors.append(row)
        revision += 1
    }

    func refresh() { revision += 1 }

    func sample() async {
        guard resource != .gpu else { return }
        let detailed = mode.detailed
        var passes = 0
        while !Task.isCancelled {
            let visible = NSApp?.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) && $0.identifier?.rawValue == "dashboard" } ?? false
            if passes < 2 || visible || snapshot.processes.isEmpty || !inspectors.isEmpty {
                let value = await sampler.read(AppIdentity.running(), detailed: detailed, inspecting: inspectors.last?.id)
                guard !Task.isCancelled else { return }
                if let value { snapshot = value }
                failed = value == nil
            }
            let interval = min(10, max(UserDefaults.standard.integer(forKey: "interval"), 2))
            try? await Task.sleep(for: passes == 0 ? .milliseconds(650) : .seconds(interval), tolerance: .milliseconds(120))
            passes += 1
        }
    }

    // libproc only exposes thread counts for readable tasks. Ask top for its
    // system summary sparingly, without collecting any of its process rows.
    func updateThreads() async {
        let wait = 30 - Date().timeIntervalSince(lastThreadRead)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        while !Task.isCancelled {
            lastThreadRead = Date()
            threadTotal = await Task.detached(priority: .utility) { () -> Int? in
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
                process.arguments = ["-l", "1", "-n", "0", "-stats", "pid"]
                process.environment = ["LC_ALL": "C"]
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return nil }
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let first = String(decoding: output, as: UTF8.self).split(separator: "\n").first
                guard let line = first, let suffix = line.range(of: " threads") else { return nil }
                return line[..<suffix.lowerBound].split(separator: " ").last.flatMap { Int($0) }
            }.value
            try? await Task.sleep(for: .seconds(30))
        }
    }
}

extension Display {
    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds >= 0 else { return missing }
        let n = Int(seconds)
        return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }

    static func power(_ watts: Double?) -> String {
        guard let watts else { return missing }
        if watts > 0 && watts < 0.001 { return "<1 mW" }
        return watts < 1 ? number(watts * 1000, unit: " mW") : number(watts, digits: 2, unit: " W")
    }
}
