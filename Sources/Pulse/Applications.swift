import AppKit

struct AppIdentity: Sendable {
    let pid: pid_t
    let name: String
    let path: String
    var regular = true

    @MainActor static func running() -> [Self] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated, let url = app.bundleURL, url.pathExtension == "app",
                  let name = app.localizedName else { return nil }
            let regular = app.activationPolicy == .regular
            guard regular || (app.activationPolicy == .accessory && !url.path.contains(".app/")) else { return nil }
            return Self(pid: app.processIdentifier, name: name, path: url.path, regular: regular)
        }
    }
}

struct ProcessID: Hashable, Sendable {
    let pid: pid_t
    let start: Int64  // BSD start time in microseconds, stable across samples
    var date: Date { Date(timeIntervalSince1970: Double(start) / 1e6) }

    init(_ pid: pid_t, _ start: Int64) {
        self.pid = pid
        self.start = start
    }

    static func current(_ pid: pid_t) -> Self? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Self(pid, Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec))
    }
}

struct ProcessRow: Identifiable, Sendable {
    let id: ProcessID
    let parent: pid_t
    let uid: uid_t
    let name: String
    let path: String?
    var app: AppIdentity?
    var owner: ProcessID?
    var cpu: Double?
    var memory: Double?
    var power: Double?
    var cpuTime: Double?
    var wakeups: UInt64?
    var threads: Int?
    var user: String?
    var kind: String?
    var count = 1

    var canQuit: Bool {
        guard let app, app.regular, app.pid == id.pid, uid == getuid(),
              id.pid > 1, id.pid != getpid(), id.start > 0 else { return false }
        return !app.path.hasPrefix("/System/Library/") && !app.path.contains(".app/")
    }

    mutating func add(_ helper: Self) {
        count += 1
        cpu = sum(cpu, helper.cpu)
        memory = sum(memory, helper.memory)
        power = sum(power, helper.power)
        cpuTime = sum(cpuTime, helper.cpuTime)
        threads = sum(threads, helper.threads)
        wakeups = sum(wakeups, helper.wakeups)
    }

    private func sum<T: AdditiveArithmetic>(_ a: T?, _ b: T?) -> T? {
        a == nil && b == nil ? nil : (a ?? .zero) + (b ?? .zero)
    }
}

struct ProcessSnapshot: Sendable {
    var date = Date()
    var processes: [ProcessID: ProcessRow] = [:]
    var apps: [ProcessID: ProcessRow] = [:]

    init(rows: [ProcessRow] = []) {
        let byPID = Dictionary(rows.map { ($0.id.pid, $0) }, uniquingKeysWith: { _, new in new })
        var bundles: [String: ProcessID] = [:]
        for row in rows {
            if let app = row.app {
                apps[row.id] = row
                bundles[app.path] = row.id
            }
        }
        for var row in rows {
            if row.app == nil {
                // launchd may own nested helpers, so also check the outer app bundle.
                var next = row
                for _ in 0..<32 {
                    if let path = next.path, let end = path.range(of: ".app/")?.upperBound,
                       let owner = bundles[String(path[..<path.index(before: end)])] {
                        row.owner = owner
                        break
                    }
                    guard next.parent > 1, let parent = byPID[next.parent], parent.id.start <= next.id.start else { break }
                    if parent.app != nil {
                        row.owner = parent.id
                        break
                    }
                    next = parent
                }
                if let owner = row.owner { apps[owner]?.add(row) }
            }
            processes[row.id] = row
        }
    }

    func helpers(of root: ProcessID) -> [ProcessRow] {
        if apps[root] != nil { return processes.values.filter { $0.owner == root } }
        return processes.values.filter { $0.parent == root.pid && $0.id.start >= root.start && $0.id != root }
    }
}

private struct Counters {
    let ticks: UInt64
    let energy: UInt64?
    let memory: Double
    let wakeups: UInt64

    static func read(_ pid: pid_t) -> Self? {
        var usage = rusage_info_v6()
        func fetch(_ flavor: Int32) -> Int32 {
            withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, flavor, $0)
                }
            }
        }
        let hasEnergy = fetch(RUSAGE_INFO_V6) == 0
        guard hasEnergy || (errno == EINVAL && fetch(RUSAGE_INFO_V0) == 0) else { return nil }
        return Self(ticks: usage.ri_user_time + usage.ri_system_time,
                    energy: hasEnergy && usage.ri_energy_nj > 0 ? usage.ri_energy_nj : nil,
                    memory: Double(usage.ri_phys_footprint), wakeups: usage.ri_pkg_idle_wkups)
    }
}

actor AppSampler {
    private var earlier: [ProcessID: Counters] = [:]
    private var metadata: [ProcessID: ProcessRow] = [:]
    private var users: [uid_t: String] = [:]
    private var lastTime: UInt64 = 0
    private let secondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()

    func read(_ apps: [AppIdentity], detailed: Bool = false, inspecting: ProcessID? = nil) -> ProcessSnapshot? {
        guard let entries = Self.list() else { return nil }
        let now = mach_absolute_time()
        let elapsed = Double(now - lastTime)
        let roots = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var counters: [ProcessID: Counters] = [:]
        var records: [ProcessID: ProcessRow] = [:]
        var rows: [ProcessRow] = []
        rows.reserveCapacity(entries.count)
        for var entry in entries {
            let pid = entry.kp_proc.p_pid
            let time = entry.kp_proc.p_un.__p_starttime
            let id = ProcessID(pid, Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec))
            let uid = entry.kp_eproc.e_ucred.cr_uid
            let parent = entry.kp_eproc.e_ppid
            let app = roots[pid]
            var row: ProcessRow
            if let cached = metadata[id], cached.uid == uid, cached.parent == parent,
               cached.app?.path == app?.path {
                row = cached
            } else {
                let path = Self.path(pid)
                let short = withUnsafeBytes(of: &entry.kp_proc.p_comm) {
                    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
                }
                let name = app?.name ?? path?.split(separator: "/").last.map(String.init) ?? short
                row = ProcessRow(id: id, parent: parent, uid: uid, name: name.isEmpty ? "PID \(pid)" : name,
                                 path: path, app: app)
            }
            let details = detailed || inspecting == id
            if details && row.user == nil {
                row.user = user(uid)
                row.kind = Self.kind(pid)
            }
            records[id] = row
            if let usage = Counters.read(pid) {
                counters[id] = usage
                row.memory = usage.memory
                if details {
                    row.cpuTime = Double(usage.ticks) * secondsPerTick
                    row.wakeups = usage.wakeups
                    var task = proc_taskinfo()
                    let size = Int32(MemoryLayout.size(ofValue: task))
                    if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size {
                        row.threads = Int(task.pti_threadnum)
                    }
                }
                if let past = earlier[id], elapsed > 0, usage.ticks >= past.ticks {
                    row.cpu = 100 * Double(usage.ticks - past.ticks) / elapsed
                    if let energy = usage.energy, let prior = past.energy, energy >= prior {
                        row.power = Double(energy - prior) / 1e9 / (elapsed * secondsPerTick)
                    }
                }
            }
            rows.append(row)
        }
        lastTime = now
        metadata = records
        earlier = counters
        return ProcessSnapshot(rows: rows)
    }

    private static func list() -> [kinfo_proc]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        let stride = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
        var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 128)
        size = entries.count * stride
        guard sysctl(&mib, 4, &entries, &size, nil, 0) == 0 else { return nil }
        entries.removeLast(entries.count - size / stride)
        return entries
    }

    static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func kind(_ pid: pid_t) -> String? {
        var arch = proc_archinfo()
        let size = Int32(MemoryLayout.size(ofValue: arch))
        guard proc_pidinfo(pid, PROC_PIDARCHINFO, 0, &arch, size) == size else { return nil }
        switch arch.p_cputype {
        case CPU_TYPE_ARM64, CPU_TYPE_ARM: return "Apple"
        case CPU_TYPE_X86_64, CPU_TYPE_X86: return "Intel"
        default: return nil
        }
    }

    private func user(_ uid: uid_t) -> String {
        if let name = users[uid] { return name }
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16384)
        if getpwuid_r(uid, &record, &buffer, buffer.count, &result) == 0, let result {
            users[uid] = String(cString: result.pointee.pw_name)
        }
        return users[uid] ?? String(uid)
    }
}
