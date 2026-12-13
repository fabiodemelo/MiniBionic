import AppKit

/// Starts, stops and checks the Bionic desktop app.
@MainActor
enum BionicApp {
    static let bundleID = "ai.elementlabs.bionic"
    private static let quitWaitSeconds = 20

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Opens Bionic. Pulse restarts keep it hidden in the background; only "Open Bionic" shows it.
    static func launch(activate: Bool = false) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw LaunchError.notInstalled
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = activate
        config.hides = !activate
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// Asks Bionic to quit, force-quits it if it hangs, then opens it again.
    static func restart() async throws {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            app.terminate()
        }
        for _ in 0..<quitWaitSeconds where isRunning {
            try await Task.sleep(for: .seconds(1))
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            app.forceTerminate()
        }
        try await Task.sleep(for: .seconds(2))
        try await launch()
    }

    enum LaunchError: LocalizedError {
        case notInstalled
        var errorDescription: String? { "Bionic isn't installed in Applications." }
    }
}
