import SwiftUI
import Testing
@testable import Pulse

// Opt-in local snapshots. These contain real readings and application names.
@Test @MainActor func renderWindows() async throws {
    guard let output = ProcessInfo.processInfo.environment["PULSE_SNAPSHOTS"] else { return }
    _ = NSApplication.shared
    let monitor = Monitor()
    monitor.dashboardOpen = true
    monitor.start()
    let dashboard = Dashboard(monitor: monitor) {}
    var views: [(String, AnyView, NSSize)] = [
        ("Dashboard", AnyView(dashboard), .init(width: 940, height: 680)),
        ("Small", AnyView(dashboard), .init(width: 878, height: 654)),
        ("Menu", AnyView(Overview(monitor: monitor) { _ in }.background(.background)), .init(width: 286, height: 235)),
        ("Settings", AnyView(Preferences(loginItem: LoginItem(service: TestLoginService()))), .init(width: 345, height: 290))
    ]
    let detail = await AppSampler().read(AppIdentity.running(), detailed: true)
    for resource in Resource.allCases {
        let session = ProcessModel()
        session.resource = resource
        let liveMonitor = Monitor()
        liveMonitor.dashboardOpen = true
        liveMonitor.detail = resource
        liveMonitor.start()
        let page = Dashboard(monitor: liveMonitor, processes: session) {}
        views.append((resource.rawValue, AnyView(page), .init(width: 940, height: 680)))
    }
    if let detail, let app = detail.apps.values.max(by: { $0.count < $1.count }) {
        let session = ProcessModel()
        session.snapshot = detail
        session.inspectors = [app]
        let inspector = Inspector(model: session, target: app).background(.background).task { await session.sample() }
        views.append(("Inspector", AnyView(inspector), .init(width: 610, height: 610)))
    }
    var windows = [NSWindow]()
    for (name, view, size) in views {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: ["Small", "RAM"].contains(name) ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        windows.append(window)
    }
    try await Task.sleep(for: .milliseconds(9700))
    for (window, (name, _, _)) in zip(windows, views) {
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
    }
}
