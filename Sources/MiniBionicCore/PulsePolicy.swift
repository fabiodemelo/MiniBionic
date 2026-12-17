import Foundation

public enum BionicHealth: Equatable, Sendable {
    case running
    case appNotRunning
    case serverUnresponsive
}

public enum PulseAction: Equatable, Sendable {
    case restartBionic
    case loadModel(String)
}

public struct PulseState: Equatable, Sendable {
    public var consecutiveFailures: Int
    public var lastRestart: Date?

    public init(consecutiveFailures: Int = 0, lastRestart: Date? = nil) {
        self.consecutiveFailures = consecutiveFailures
        self.lastRestart = lastRestart
    }
}

/// Decides what a pulse check should do. Pure, so it can be tested without Bionic.
public struct PulsePolicy: Sendable {
    /// Seconds to wait after a restart before restarting again (stops restart loops).
    public let restartCooldown: TimeInterval
    /// Failed server checks in a row before a running Bionic is restarted.
    public let failuresBeforeRestart: Int

    public init(restartCooldown: TimeInterval = 180, failuresBeforeRestart: Int = 2) {
        self.restartCooldown = restartCooldown
        self.failuresBeforeRestart = failuresBeforeRestart
    }

    public func decide(
        health: BionicHealth, loaded: [LoadedModel], keepLoaded: Set<String>, state: PulseState, now: Date
    ) -> (actions: [PulseAction], state: PulseState) {
        switch health {
        case .running:
            // A ":N" copy counts as loaded, so a pinned model is never loaded twice.
            let missing = keepLoaded.filter { !MemoryPolicy.isLoaded($0, in: loaded) }.sorted().map(PulseAction.loadModel)
            return (missing, PulseState(consecutiveFailures: 0, lastRestart: state.lastRestart))
        case .appNotRunning:
            return restartIfAllowed(state: PulseState(consecutiveFailures: 0, lastRestart: state.lastRestart), now: now)
        case .serverUnresponsive:
            let failures = state.consecutiveFailures + 1
            let counted = PulseState(consecutiveFailures: failures, lastRestart: state.lastRestart)
            guard failures >= failuresBeforeRestart else { return ([], counted) }
            return restartIfAllowed(state: counted, now: now)
        }
    }

    private func restartIfAllowed(state: PulseState, now: Date) -> (actions: [PulseAction], state: PulseState) {
        if let last = state.lastRestart, now.timeIntervalSince(last) < restartCooldown {
            return ([], state)
        }
        return ([.restartBionic], PulseState(consecutiveFailures: 0, lastRestart: now))
    }
}
