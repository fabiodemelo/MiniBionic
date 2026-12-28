import Foundation
import Observation
import Testing
@testable import MiniBionicCore

/// Stands in for macOS's login item setting.
@MainActor
final class FakeLoginService: LoginItemService {
    struct Refused: Error {}
    var isEnabled: Bool
    var refuses = false

    init(isEnabled: Bool) { self.isEnabled = isEnabled }

    func register() throws {
        if refuses { throw Refused() }
        isEnabled = true
    }

    func unregister() throws {
        if refuses { throw Refused() }
        isEnabled = false
    }
}

@MainActor
@Suite("Open at login")
struct LoginItemTests {
    /// Runs `change` and says if a view reading `isEnabled` would redraw.
    private func redraws(_ item: LoginItem, after change: () throws -> Void) rethrows -> Bool {
        final class Flag: @unchecked Sendable { var fired = false }
        let flag = Flag()
        withObservationTracking { _ = item.isEnabled } onChange: { flag.fired = true }
        try change()
        return flag.fired
    }

    @Test("turning it off updates the setting and redraws the checkbox")
    func turnsOff() throws {
        let service = FakeLoginService(isEnabled: true)
        let item = LoginItem(service: service)
        #expect(try redraws(item) { try item.set(false) })
        #expect(!service.isEnabled)
        #expect(!item.isEnabled)
    }

    @Test("turning it on updates the setting and redraws the checkbox")
    func turnsOn() throws {
        let service = FakeLoginService(isEnabled: false)
        let item = LoginItem(service: service)
        #expect(try redraws(item) { try item.set(true) })
        #expect(service.isEnabled)
        #expect(item.isEnabled)
    }

    @Test("when macOS refuses, the checkbox keeps showing the real setting")
    func refused() {
        let service = FakeLoginService(isEnabled: true)
        service.refuses = true
        let item = LoginItem(service: service)
        #expect(throws: FakeLoginService.Refused.self) { try item.set(false) }
        #expect(item.isEnabled)
    }

    @Test("picks up a change made in System Settings")
    func refreshes() {
        let service = FakeLoginService(isEnabled: true)
        let item = LoginItem(service: service)
        service.isEnabled = false
        #expect(redraws(item) { item.refresh() })
        #expect(!item.isEnabled)
    }
}
