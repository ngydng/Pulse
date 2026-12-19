import ServiceManagement

protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

struct LoginItem {
    private let service: (any LoginService)?
    private(set) var status: SMAppService.Status?

    // A standalone SwiftPM executable has no app bundle to register.
    init(service: (any LoginService)? = Bundle.main.bundleURL.pathExtension == "app" ? SMAppService.mainApp : nil) {
        self.service = service
        refresh()
    }

    var enabled: Bool { status == .enabled }

    mutating func refresh() {
        status = service?.status
    }

    mutating func setEnabled(_ requested: Bool) throws {
        guard let service else { return }
        // The user may have changed Login Items outside Pulse.
        refresh()
        guard requested != enabled, status != .requiresApproval else { return }
        defer { refresh() }
        if requested {
            try service.register()
        } else {
            try service.unregister()
        }
    }
}
