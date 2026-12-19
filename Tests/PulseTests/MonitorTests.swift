import Testing
import Foundation
@testable import Pulse

@Test func cpuDelta() {
    let ticks = Ticks(user: 90, system: 12, idle: 2040, nice: 0)
    #expect(ticks.utilization(since: ticks) == nil)
    #expect(ticks.utilization(since: Ticks(user: 84, system: 8, idle: 2010, nice: 0)) == 25)
    #expect(Ticks(user: 0, system: 0, idle: 1, nice: 0)
        .utilization(since: Ticks(user: .max, system: 0, idle: 0, nice: 0)) == 50)
}

@Test func trafficDelta() {
    let prior = Traffic(down: 1200, up: 700)
    let later = Traffic(down: 2000, up: 800)
    #expect(later.rate(since: prior, elapsed: 2)?.down == 400)
    #expect(later.rate(since: prior, elapsed: 2)?.up == 50)
    #expect(prior.rate(since: later, elapsed: 2) == nil)
    #expect(later.rate(since: prior, elapsed: 0) == nil)
}

@Test func historyExpires() {
    var history = History()
    let start = Date()
    for i in 0...3800 { history.record(Sample(Reading(date: start.addingTimeInterval(Double(i))))) }
    for minutes in [1, 5, 15, 60] {
        #expect(history.recent(minutes: minutes).count == minutes * 60 + 1)
    }
    #expect(history.samples.count == 3601)
    history.record(Sample(Reading(date: start)))
    #expect(history.samples.count == 1)
}

@Test func liveSystem() async throws {
    let sampler = Sampler()
    _ = await sampler.read()
    try await Task.sleep(for: .milliseconds(500))
    let reading = await sampler.read(detail: .gpu)
    let share = try #require(reading.share)
    #expect(abs(share.user + share.system + share.idle - 100) < 0.0001)
    let memory = try #require(reading.distribution)
    #expect(memory.app + memory.wired + memory.compressed == reading.memory?.used)
    _ = await sampler.read(detail: .cpu)
    try await Task.sleep(for: .milliseconds(300))
    let cpuDetail = await sampler.read(detail: .cpu)
    #expect(cpuDetail.cores.count == ProcessInfo.processInfo.activeProcessorCount)
    #expect(cpuDetail.cores.compactMap { $0 }.allSatisfy { (0...100).contains($0) })
    #expect((0...100).contains(try #require(reading.cpu)))
    #expect((0...100).contains(try #require(reading.memory?.percent)))
    #expect(reading.disk != nil)
    if let gpu = reading.gpu { #expect((0...100).contains(gpu)) }
    if let temperature = reading.temperature { #expect((1...125).contains(temperature)) }
}

@Test func groupProcesses() throws {
    let app = AppIdentity(pid: 10, name: "Test", path: "/Test.app")
    let main = ProcessRow(id: ProcessID(10, 1), parent: 1, uid: getuid(), name: "Test", path: nil, app: app, cpu: 50, memory: 50)
    let child = ProcessRow(id: ProcessID(11, 2), parent: 10, uid: getuid(), name: "Child", path: nil, memory: 30)
    let helper = ProcessRow(id: ProcessID(12, 3), parent: 1, uid: getuid(), name: "Helper", path: "/Test.app/Contents/Helper", memory: 40)
    let result = ProcessSnapshot(rows: [main, child, helper])
    let usage = try #require(result.apps[main.id])
    #expect(usage.count == 3)
    #expect(usage.memory == 120)
    #expect(usage.cpu == 50)
}

@Test @MainActor func runningApplications() async throws {
    let reader = AppSampler()
    let apps = AppIdentity.running()
    _ = await reader.read(apps)
    try await Task.sleep(for: .milliseconds(500))
    let result = await reader.read(apps, detailed: true)
    let snapshot = try #require(result)
    let totals = snapshot.apps.values
    let ownID = try #require(ProcessID.current(getpid()))
    #expect(snapshot.processes[ownID]?.threads != nil)
    print("Counter coverage", snapshot.processes.count, snapshot.processes.values.compactMap(\.power).count, snapshot.processes.values.compactMap(\.power).reduce(0,+))
    print("Apps", totals.count, "processes", totals.map(\.count).reduce(0,+),
          "app CPU", totals.compactMap(\.cpu).reduce(0,+))
    if !apps.isEmpty {
        #expect(totals.contains { ($0.memory ?? 0) > 0 && $0.cpu != nil })
    }
}

@Test func boundedChartPreservesSpikes() throws {
    let origin = Date()
    var history = History()
    for i in 0...3600 {
        history.record(Sample(Reading(date: origin.addingTimeInterval(Double(i)), cpu: i == 423 ? 100 : 5)))
    }
    let points = PlotPoint.make(history.recent(minutes: 60), resource: .cpu)
    #expect(points.count <= 180)
    #expect(points.first?.date == origin)
    #expect(points.last?.date == origin.addingTimeInterval(3600))
    #expect(points.map(\.value).max() == 100)
    #expect(history.duration(minutes: 1) == 60)
    #expect(history.duration(minutes: 60) == 3600)
    #expect(PlotPoint.make(history.recent(minutes: 60), resource: .gpu).isEmpty)
}

@Test func chartBreaksAtMissingReadingsAndSleep() {
    var history = History()
    let origin = Date()
    for i in [0, 1, 2, 60] {
        history.record(Sample(Reading(date: origin.addingTimeInterval(Double(i)), gpu: i == 1 ? nil : 10)))
    }
    let points = PlotPoint.make(history.recent(minutes: 1), resource: .gpu)
    #expect(points.map(\.segment) == [0, 1, 2])
}
