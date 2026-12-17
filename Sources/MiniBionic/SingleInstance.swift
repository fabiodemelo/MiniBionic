import AppKit

/// Keeps one Mini Bionic running. A second copy (launched from another folder, or opened
/// twice) asks the running one to show its panel and quits. Right after an update the old
/// copy is still quitting, so a new copy first waits a moment for it to go.
@MainActor
enum SingleInstance {
    static let showPanelNotification = Notification.Name("com.demelos.minibionic.showPanel")
    private static let handoverWait: Duration = .seconds(5)
    private static let pollEvery: Duration = .milliseconds(250)

    private static var others: [NSRunningApplication] {
        let me = ProcessInfo.processInfo.processIdentifier
        let id = Bundle.main.bundleIdentifier ?? "com.demelos.minibionic"
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me && !$0.isTerminated }
    }

    /// True if this copy should keep running.
    static func claim() async -> Bool {
        let deadline = ContinuousClock.now + handoverWait
        while !others.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: pollEvery)
        }
        guard !others.isEmpty else { return true }
        DistributedNotificationCenter.default()
            .postNotificationName(showPanelNotification, object: nil, userInfo: nil, deliverImmediately: true)
        return false
    }

    /// The running copy shows its panel when a second copy is opened.
    static func onSecondLaunch(_ handler: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(
            forName: showPanelNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { handler() }
        }
    }
}
