import Observation

/// macOS's "open at login" setting for this app.
@MainActor
public protocol LoginItemService {
    var isEnabled: Bool { get }
    func register() throws
    func unregister() throws
}

/// Keeps an observable copy of the setting. macOS doesn't tell SwiftUI when it changes, so a
/// checkbox reading it directly never redraws: it looks stuck while each click flips the setting.
@MainActor
@Observable
public final class LoginItem {
    public private(set) var isEnabled: Bool
    private let service: LoginItemService

    public init(service: LoginItemService) {
        self.service = service
        isEnabled = service.isEnabled
    }

    public func set(_ enabled: Bool) throws {
        defer { refresh() }
        if enabled { try service.register() } else { try service.unregister() }
    }

    /// Reads the setting again; it can also be changed in System Settings.
    public func refresh() {
        isEnabled = service.isEnabled
    }
}
