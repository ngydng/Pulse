import Testing
import AppKit
@testable import Pulse

private func row(_ pid: pid_t, start: Int64 = 20, cpu: Double? = nil, power: Double? = nil) -> ProcessRow {
    let identity = AppIdentity(pid: pid, name: "Test \(pid)", path: "/Test\(pid).app")
    return ProcessRow(id: ProcessID(pid, start), parent: 1, uid: getuid(), name: identity.name,
                      path: nil, app: identity, cpu: cpu, memory: Double(5000 - pid), power: power)
}

@Test func filtersAndColumns() throws {
    let key = UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: key))
    defer { prefs.removePersistentDomain(forName: key) }
    var options = TableOptions(.overview, defaults: prefs)
    var apps = (40...55).map { row(pid_t($0), cpu: Double($0), power: Double(100 - $0)) }
    let helper = ProcessRow(id: ProcessID(90, 30), parent: 1, uid: 0, name: "Daemon", path: nil)
    apps.append(helper)
    let data = ProcessSnapshot(rows: apps)
    #expect(options.rows(data, query: "").count == 10)
    #expect(options.rows(data, query: "").first?.id.pid == 55)
    options.order(by: .cpu)
    #expect(options.rows(data, query: "").first?.id.pid == 46)
    options.scope = .apps
    #expect(options.rows(data, query: "").count == 16)
    for field in [Column.memory, .power] {
        options.order(by: field)
        #expect(options.rows(data, query: "").first?.id.pid == 40)
        options.order(by: field)
        #expect(options.rows(data, query: "").first?.id.pid == 55)
    }
    options.scope = .all
    #expect(options.rows(data, query: "DAEmon").first?.id == helper.id)
    #expect(options.rows(data, query: "51").count == 1)
    #expect(options.rows(data, query: "").last?.id == helper.id)
    options.save(prefs)
    let restored = TableOptions(.overview, defaults: prefs)
    #expect(restored.scope == .all && restored.sort == .power && !restored.descending)
    var cpu = TableOptions(.cpu, defaults: prefs)
    cpu.hidden.insert(.wakeups)
    cpu.save(prefs)
    #expect(!TableOptions(.cpu, defaults: prefs).fields.contains(.wakeups))
    #expect(TableOptions(.ram, defaults: prefs).fields.contains(.threads))
}

@Test @MainActor func selectionAndShortcuts() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 300),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.identifier = NSUserInterfaceItemIdentifier("dashboard")
    let table = NativeProcessTable(frame: .init(x: 0, y: 0, width: 650, height: 200))
    let search = NSSearchField(frame: .init(x: 0, y: 230, width: 150, height: 25))
    window.contentView?.addSubview(table)
    window.contentView?.addSubview(search)
    table.configure()
    table.model = ProcessModel()
    let a = row(110), b = row(111), c = row(112)
    let fields = TableMode.overview.columns
    table.render([a,b,c], fields: fields, date: Date(), selected: [])
    window.makeFirstResponder(table)
    #expect(PulseKeys.quitRoute(in: window, option: false) == .pulse)
    table.selectRowIndexes([0], byExtendingSelection: false)
    #expect(PulseKeys.quitRoute(in: window, option: false) == .selected(force: false))
    table.selectRowIndexes([2], byExtendingSelection: true)
    #expect(PulseKeys.quitRoute(in: window, option: true) == .selected(force: true))
    let chosen = Set(table.targets.map(\.id))
    table.render([c,a,b], fields: fields, date: Date(), selected: chosen)
    #expect(table.selectedRowIndexes == [0,1])
    let menu = try #require(table.contextMenu(at: 1))
    #expect(menu.items.contains { $0.title == "Quit Applications" && $0.keyEquivalent == "q" })
    #expect(menu.items.contains { $0.title == "Force Quit Applications" && $0.keyEquivalentModifierMask.contains(.option) })
    window.makeFirstResponder(search)
    #expect(PulseKeys.quitRoute(in: window, option: false) == .pulse)
    window.makeFirstResponder(table)
    window.identifier = NSUserInterfaceItemIdentifier("inspector")
    #expect(PulseKeys.quitRoute(in: window, option: false) == .pulse)
    let single = try #require(table.contextMenu(at: 2))
    #expect(single.items.contains { $0.title == "View Process Details" })
    #expect(table.targets.map(\.id) == [b.id])
    table.render([row(111, start: 30)], fields: fields, date: Date(), selected: [b.id])
    #expect(table.targets.isEmpty)
    #expect(!row(getpid()).canQuit)
    #expect(!row(1).canQuit)
    let alert = ProcessActions.confirmation([a,b])
    #expect(alert.buttons.first?.title == "Cancel")
    #expect(alert.informativeText.contains("Unsaved"))
}

@Test @MainActor func disposableApplications() async throws {
    guard let directory = ProcessInfo.processInfo.environment["PULSE_TEST_FIXTURE"] else { return }
    _ = NSApplication.shared
    let url = URL(fileURLWithPath: directory).appendingPathComponent("PulseFixture.app/Contents/MacOS/PulseFixture")
    for forced in [false, true] {
        let child = Process()
        child.executableURL = url
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let pid = child.processIdentifier
        for _ in 0..<50 {
            if NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching == true { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let apps = AppIdentity.running()
        let sampler = AppSampler()
        let data = await sampler.read(apps)
        let id = try #require(ProcessID.current(pid))
        let target = try #require(data?.apps[id])
        let instance = try #require(ProcessActions.liveApp(target))
        try #require(instance.bundleIdentifier == "local.pulse.disposable")
        let stale = ProcessRow(id: ProcessID(pid, id.start-1), parent: 1, uid: getuid(), name: target.name,
                               path: target.path, app: target.app)
        #expect(ProcessActions.request(stale, force: false) == nil)
        #expect(child.isRunning)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 190),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("dashboard")
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let table = NativeProcessTable(frame: window.contentView!.bounds)
        table.configure()
        table.model = ProcessModel()
        window.contentView = table
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(table)
        table.render([target], fields: [.cpu], date: Date(), selected: [target.id])
        // Check the route before exercising ⌘Q. The only possible target is our own child.
        try #require(PulseKeys.quitRoute(in: window, option: forced) == .selected(force: forced))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: forced ? [.option, .command] : .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "q",
            charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
        #expect(PulseKeys.handle(event, in: window) == nil)
        if forced {
            let alert = ProcessActions.confirmation([target])
            #expect(alert.buttons[1].hasDestructiveAction)
            #expect(alert.buttons[0].keyEquivalent == "\r")
            try await Task.sleep(for: .milliseconds(350))
            let sheet = try #require(window.attachedSheet)
            #expect(child.isRunning)
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            try await Task.sleep(for: .milliseconds(400))
            try #require(child.isRunning)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(table)
            try #require(PulseKeys.quitRoute(in: window, option: true) == .selected(force: true))
            #expect(PulseKeys.handle(event, in: window) == nil)
            try await Task.sleep(for: .milliseconds(350))
            let retry = try #require(window.attachedSheet)
            #expect(child.isRunning)
            window.endSheet(retry, returnCode: .alertSecondButtonReturn)
        }
        for _ in 0..<50 {
            if !child.isRunning && instance.isTerminated { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!child.isRunning)
        #expect(instance.isTerminated)
        #expect(ProcessID.current(pid) == nil)
        if !child.isRunning && !forced { #expect(child.terminationStatus == 0) }
    }
}

@Test @MainActor func quitMultipleFixtures() async throws {
    guard let directory = ProcessInfo.processInfo.environment["PULSE_TEST_FIXTURE"] else { return }
    _ = NSApplication.shared
    let children = [Process(), Process()]
    defer { for child in children where child.isRunning { child.terminate() } }
    for child in children {
        child.executableURL = URL(fileURLWithPath: directory).appendingPathComponent("PulseFixture.app/Contents/MacOS/PulseFixture")
        try child.run()
    }
    for _ in 0..<50 {
        if children.allSatisfy({ NSRunningApplication(processIdentifier: $0.processIdentifier)?.isFinishedLaunching == true }) { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    let snapshot = await AppSampler().read(AppIdentity.running())
    var selected: [ProcessRow] = []
    for child in children {
        let id = try #require(ProcessID.current(child.processIdentifier))
        let item = try #require(snapshot?.apps[id])
        try #require(ProcessActions.liveApp(item)?.bundleIdentifier == "local.pulse.disposable")
        selected.append(item)
    }
    let model = ProcessModel()
    ProcessActions.perform(.quit, rows: selected, model: model)
    for _ in 0..<60 {
        if children.allSatisfy({ !$0.isRunning }) && model.revision > 0 { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(children.allSatisfy { !$0.isRunning && $0.terminationStatus == 0 })
    #expect(model.revision > 0)
}
