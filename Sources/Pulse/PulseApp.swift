import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let monitor = Monitor()
    private var dashboard: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // SwiftPM launches the executable without the bundle's LSUIElement flag.
        if NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
    }

    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.start()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = NSApp.keyWindow else { return event }
            return PulseKeys.handle(event, in: window)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Create the dashboard only on request, including on macOS 14.
    func showDashboard(settings: OpenSettingsAction) {
        if dashboard == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 940, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("dashboard")
            window.title = "Pulse"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: Dashboard(monitor: monitor) { settings() })
            window.center()
            window.setFrameAutosaveName("Pulse Dashboard")
            dashboard = window
            monitor.dashboardOpen = true
        }
        NSApp.activate(ignoringOtherApps: true)
        dashboard?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        monitor.dashboardOpen = false
        monitor.detail = nil
        dashboard?.contentView = nil
        dashboard = nil
    }
}

@main
struct PulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("showCPU") private var showCPU = true
    @AppStorage("showGPU") private var showGPU = false
    @AppStorage("showRAM") private var showRAM = false

    var body: some Scene {
        MenuBarExtra {
            Overview(monitor: delegate.monitor, presentDashboard: delegate.showDashboard)
        } label: {
            if showCPU || showGPU || showRAM {
                Text(menuTitle).monospacedDigit()
            } else {
                Image(systemName: "waveform.path.ecg").accessibilityLabel("Pulse")
            }
        }
        .menuBarExtraStyle(.window)

        Settings { Preferences() }
    }

    private var menuTitle: String {
        let reading = delegate.monitor.current
        return [
            showCPU ? "CPU " + Display.percent(reading.cpu) : nil,
            showGPU ? "GPU " + Display.percent(reading.gpu) : nil,
            showRAM ? "RAM " + Display.percent(reading.memory?.percent) : nil
        ].compactMap { $0 }.joined(separator: "  ")
    }
}

struct Preferences: View {
    @State private var loginItem: LoginItem
    @State private var loginError: String?

    init(loginItem: LoginItem = LoginItem()) {
        _loginItem = State(initialValue: loginItem)
    }

    @AppStorage("interval") private var interval = 2
    @AppStorage("showCPU") private var showCPU = true
    @AppStorage("showGPU") private var showGPU = false
    @AppStorage("showRAM") private var showRAM = false

    private func changeLoginItem(_ enabled: Bool) {
        do {
            try loginItem.setEnabled(enabled)
        } catch {
            if loginItem.status != .requiresApproval { loginError = error.localizedDescription }
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Launch at Login", isOn: Binding(get: { loginItem.enabled }, set: { changeLoginItem($0) }))
                    .disabled(loginItem.status == nil || loginItem.status == .requiresApproval)
                if loginItem.status == .requiresApproval {
                    Button("Allow Pulse in Login Items…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                } else if loginItem.status == nil {
                    Text("Open Pulse.app to enable login launch.").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Refresh every", selection: $interval) {
                    ForEach([1, 2, 5, 10], id: \.self) { Text("\($0)s").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Menu bar") {
                Toggle("CPU", isOn: $showCPU)
                Toggle("GPU", isOn: $showGPU)
                Toggle("RAM", isOn: $showRAM)
            }
        }
        .formStyle(.grouped)
        .frame(width: 345, height: loginItem.status == .requiresApproval || loginItem.status == nil ? 330 : 290)
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .alert("Couldn’t change Launch at Login", isPresented: Binding(
            get: { loginError != nil }, set: { if !$0 { loginError = nil } }
        )) {
            Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            Button("OK", role: .cancel) {}
        } message: {
            Text(loginError ?? "")
        }
    }
}

struct Overview: View {
    let monitor: Monitor
    let presentDashboard: (OpenSettingsAction) -> Void
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    private func showDashboard() {
        dismiss()
        presentDashboard(openSettings)
    }

    private func showSettings() {
        dismiss()
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some View {
        let reading = monitor.current
        let sample = Sample(reading)
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "waveform.path.ecg").foregroundStyle(.blue)
                Text("Pulse").fontWeight(.semibold)
                Spacer()
                Text(SystemReader.chip).foregroundStyle(.secondary).font(.caption)
            }
            ForEach(Resource.allCases) { resource in
                HStack(spacing: 10) {
                    Text(resource.rawValue).fontWeight(.medium).frame(width: 34, alignment: .leading)
                    Meter(percent: resource.value(sample), tint: resource.color).frame(height: 6)
                    Text(Display.percent(resource.value(sample))).monospacedDigit().frame(width: 43, alignment: .trailing)
                }
            }
            Divider()
            HStack {
                Label(Display.rate(reading.network?.down), systemImage: "arrow.down")
                Spacer()
                Label(Display.rate(reading.network?.up), systemImage: "arrow.up")
            }.font(.callout).monospacedDigit()
            HStack(spacing: 12) {
                Button("Open Dashboard", action: showDashboard)
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button(action: showSettings) { Image(systemName: "gearshape") }.help("Settings")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.help("Quit Pulse")
            }
            .buttonStyle(.plain)
        }
        .padding(16).frame(width: 286)
    }
}
