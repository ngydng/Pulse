import ServiceManagement
import Testing
@testable import Pulse

final class TestLoginService: LoginService {
    var status: SMAppService.Status = .notRegistered
    var registrations = 0
    var removals = 0
    var deny = false

    func register() throws {
        registrations += 1
        if deny {
            status = .requiresApproval
            throw CocoaError(.userCancelled)
        }
        status = .enabled
    }

    func unregister() throws {
        removals += 1
        status = .notRegistered
    }
}

@Test func loginIsOptIn() throws {
    let service = TestLoginService()
    var item = LoginItem(service: service)
    #expect(!item.enabled)
    #expect(service.registrations == 0)
    try item.setEnabled(true)
    try item.setEnabled(true)
    #expect(item.enabled)
    #expect(service.registrations == 1)
    try item.setEnabled(false)
    #expect(!item.enabled)
    #expect(service.removals == 1)
}

@Test func loginReflectsSystemApproval() throws {
    let service = TestLoginService()
    var item = LoginItem(service: service)
    service.deny = true
    #expect(throws: CocoaError.self) { try item.setEnabled(true) }
    #expect(item.status == .requiresApproval)
    #expect(!item.enabled)
    try item.setEnabled(true)
    #expect(service.registrations == 1)
    service.status = .enabled
    item.refresh()
    #expect(item.enabled)
    service.status = .notRegistered
    try item.setEnabled(false)
    #expect(service.removals == 0)
    #expect(!item.enabled)
}
