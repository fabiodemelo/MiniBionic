import Foundation
import Testing
@testable import MiniBionicCore

@Suite("Pulse check decisions")
struct PulsePolicyTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let policy = PulsePolicy(restartCooldown: 180, failuresBeforeRestart: 2)

    func loaded(_ key: String) -> LoadedModel {
        LoadedModel(modelKey: key, displayName: key, identifier: key)
    }

    @Test("starts Bionic when it is not running")
    func startsWhenDown() {
        let result = policy.decide(health: .appNotRunning, loaded: [], keepLoaded: [], state: .init(), now: now)
        #expect(result.actions == [.restartBionic])
        #expect(result.state.lastRestart == now)
    }

    @Test("does not restart again inside the cooldown")
    func respectsCooldown() {
        let state = PulseState(consecutiveFailures: 0, lastRestart: now.addingTimeInterval(-60))
        let result = policy.decide(health: .appNotRunning, loaded: [], keepLoaded: [], state: state, now: now)
        #expect(result.actions.isEmpty)
    }

    @Test("one failed server check waits, the second restarts")
    func serverFailureNeedsTwoStrikes() {
        let first = policy.decide(health: .serverUnresponsive, loaded: [], keepLoaded: [], state: .init(), now: now)
        #expect(first.actions.isEmpty)
        #expect(first.state.consecutiveFailures == 1)
        let second = policy.decide(health: .serverUnresponsive, loaded: [], keepLoaded: [], state: first.state, now: now)
        #expect(second.actions == [.restartBionic])
        #expect(second.state.consecutiveFailures == 0)
    }

    @Test("a healthy check clears the failure count")
    func healthyResets() {
        let state = PulseState(consecutiveFailures: 1, lastRestart: nil)
        let result = policy.decide(health: .running, loaded: [], keepLoaded: [], state: state, now: now)
        #expect(result.state.consecutiveFailures == 0)
    }

    @Test("reloads kept models that are missing, in a stable order")
    func reloadsKeptModels() {
        let result = policy.decide(
            health: .running, loaded: [loaded("a")], keepLoaded: ["c", "a", "b"], state: .init(), now: now)
        #expect(result.actions == [.loadModel("b"), .loadModel("c")])
    }

    @Test("does not load models while Bionic is down")
    func noLoadWhenDown() {
        let result = policy.decide(health: .appNotRunning, loaded: [], keepLoaded: ["a"], state: .init(), now: now)
        #expect(!result.actions.contains(.loadModel("a")))
    }

    @Test("a pinned model loaded only as a :N copy is not loaded again")
    func copyCountsAsLoaded() {
        let copy = LoadedModel(modelKey: "other-key", displayName: "qwen", identifier: "qwen:2")
        let result = policy.decide(health: .running, loaded: [copy], keepLoaded: ["qwen"], state: .init(), now: now)
        #expect(result.actions.isEmpty)
    }
}
