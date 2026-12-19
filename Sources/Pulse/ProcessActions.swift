import SwiftUI

enum RowAction: String, CaseIterable {
    case open = "Open Application", reveal = "Show in Finder", inspect = "View Process Details"
    case copy = "Copy Process ID", quit = "Quit Application", force = "Force Quit Application"

    func title(_ count: Int) -> String {
        if count > 1 {
            switch self {
            case .quit, .force, .copy: return rawValue + "s"
            default: break
            }
        }
        return rawValue
    }

    static func available(_ rows: [ProcessRow], inspector: Bool = false) -> [Self] {
        guard let row = rows.first else { return [] }
        var result: [Self] = []
        if rows.count == 1 && row.app != nil { result.append(.open) }
        if rows.allSatisfy({ $0.path != nil || $0.app != nil }) { result.append(.reveal) }
        if rows.count == 1 && !inspector { result.append(.inspect) }
        result.append(.copy)
        if rows.contains(where: \.canQuit) { result += [.quit, .force] }
        return result
    }
}

@MainActor
enum ProcessActions {
    static func perform(_ action: RowAction, rows: [ProcessRow], model: ProcessModel, parent: NSWindow? = nil) {
        guard let row = rows.first else { return }
        switch action {
        case .inspect: model.inspect(row)
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rows.map { String($0.id.pid) }.joined(separator: "\n"), forType: .string)
        case .reveal:
            let urls = rows.compactMap { ($0.app?.path ?? $0.path).map { URL(fileURLWithPath: $0) } }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        case .open:
            guard let app = liveApp(row), app.activate(options: []) else {
                message("Cannot open \(row.name)", "The application is unavailable or has already exited.")
                return
            }
        case .quit, .force:
            let targets = rows.filter(\.canQuit)
            guard !targets.isEmpty else { return }
            if action == .force {
                let alert = confirmation(targets)
                guard let window = parent ?? NSApp.keyWindow else { return }
                alert.beginSheetModal(for: window) { response in
                    guard response == .alertSecondButtonReturn else { return }
                    send(targets, force: true, model: model)
                }
            } else {
                send(targets, force: false, model: model)
            }
        }
    }

    static func confirmation(_ rows: [ProcessRow]) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = rows.count == 1 ? "Force quit \(rows[0].name)?" : "Force quit \(rows.count) applications?"
        let names = rows.prefix(6).map(\.name).joined(separator: ", ") + (rows.count > 6 ? "…" : "")
        alert.informativeText = (rows.count > 1 ? names + "\n\n" : "") + "Unsaved changes may be lost."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Force Quit").hasDestructiveAction = true
        return alert
    }

    static func liveApp(_ row: ProcessRow) -> NSRunningApplication? {
        guard let identity = row.app, let app = NSRunningApplication(processIdentifier: row.id.pid),
              !app.isTerminated, app.bundleURL?.path == identity.path, ProcessID.current(row.id.pid) == row.id
        else { return nil }
        return app
    }

    // Only regular user apps are eligible. Never send a signal to a bare PID.
    static func request(_ row: ProcessRow, force: Bool) -> NSRunningApplication? {
        guard row.canQuit, let app = liveApp(row), app.activationPolicy == .regular,
              app != NSRunningApplication.current, app.bundleIdentifier != Bundle.main.bundleIdentifier,
              !["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"]
                .contains(app.bundleIdentifier ?? ""),
              (force ? app.forceTerminate() : app.terminate()) else { return nil }
        return app
    }

    private static func send(_ rows: [ProcessRow], force: Bool, model: ProcessModel) {
        var pending: [NSRunningApplication] = []
        var failures: [String] = []
        for row in rows {
            if let app = request(row, force: force) { pending.append(app) }
            else { failures.append(row.name) }
        }
        Task {
            if !failures.isEmpty {
                message("Couldn’t request quit", failures.joined(separator: ", ") +
                        "\nThe application exited, changed identity or denied the request.")
            }
            for _ in 0..<20 where !pending.isEmpty {
                try? await Task.sleep(for: .milliseconds(350))
                let count = pending.count
                pending.removeAll { $0.isTerminated }
                if count != pending.count { model.refresh() }
            }
            if !pending.isEmpty {
                let names = pending.compactMap(\.localizedName).joined(separator: ", ")
                message("Still running", names + (force ? "\nmacOS has not confirmed an exit." : "\nCheck for a save prompt or a cancelled quit."))
            }
            model.refresh()
        }
    }

    private static func message(_ title: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window) }
        else { alert.runModal() }
    }
}

enum QuitRoute: Equatable {
    case pulse, selected(force: Bool), pass

    static func route(command: Bool, option: Bool, tableFocused: Bool, valid: Bool, inspecting: Bool) -> Self {
        guard command else { return .pass }
        if tableFocused && valid && !inspecting { return .selected(force: option) }
        return option ? .pass : .pulse
    }
}

extension Notification.Name {
    static let pulseFind = Notification.Name("pulse.focusSearch")
}

@MainActor
enum PulseKeys {
    static func quitRoute(in window: NSWindow, option: Bool) -> QuitRoute {
        let table = window.firstResponder as? NativeProcessTable
        return QuitRoute.route(command: true, option: option, tableFocused: table != nil,
                               valid: table?.targets.contains(where: \.canQuit) == true,
                               inspecting: window.identifier?.rawValue != "dashboard" || window.attachedSheet != nil)
    }

    static func handle(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command || flags == [.command, .option] else { return event }
        let dashboard = window.identifier?.rawValue == "dashboard"
        let table = window.firstResponder as? NativeProcessTable
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "f" where dashboard && flags == .command:
            NotificationCenter.default.post(name: .pulseFind, object: nil)
            return nil
        case "q":
            switch quitRoute(in: window, option: flags.contains(.option)) {
            case .selected(let force): table?.run(force ? .force : .quit)
            case .pulse: NSApp.terminate(nil)
            case .pass: return event
            }
            return nil
        case "a" where flags == .command && table != nil:
            table?.selectAll(nil)
            return nil
        default: return event
        }
    }
}
