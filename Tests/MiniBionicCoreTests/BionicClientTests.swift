import Foundation
import Testing
@testable import MiniBionicCore

/// Records the commands it was asked to run and answers from a script.
final class FakeRunner: CommandRunning, @unchecked Sendable {
    var calls: [[String]] = []
    var answers: [String: CommandResult] = [:]

    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> CommandResult {
        calls.append(arguments)
        return answers[arguments.joined(separator: " ")] ?? CommandResult(status: 1, output: "")
    }
}

@Suite("Bionic client")
struct BionicClientTests {
    @Test("server is healthy when lms ps answers with JSON")
    func healthyServer() async {
        let runner = FakeRunner()
        runner.answers["ps --json"] = CommandResult(status: 0, output: "[]")
        let client = BionicClient(lmsPath: "/x/lms", runner: runner)
        #expect(await client.health(appRunning: true) == .running)
    }

    @Test("server is unresponsive when lms ps fails")
    func failingServer() async {
        let client = BionicClient(lmsPath: "/x/lms", runner: FakeRunner())
        #expect(await client.health(appRunning: true) == .serverUnresponsive)
    }

    @Test("app not running wins without calling lms")
    func appDown() async {
        let runner = FakeRunner()
        let client = BionicClient(lmsPath: "/x/lms", runner: runner)
        #expect(await client.health(appRunning: false) == .appNotRunning)
        #expect(runner.calls.isEmpty)
    }

    @Test("load passes the model key and skips the prompt")
    func load() async throws {
        let runner = FakeRunner()
        runner.answers["load qwen -y"] = CommandResult(status: 0, output: "Model loaded")
        let client = BionicClient(lmsPath: "/x/lms", runner: runner)
        try await client.load(modelKey: "qwen")
        #expect(runner.calls == [["load", "qwen", "-y"]])
    }

    @Test("a failed load throws with lms's message")
    func loadFails() async {
        let runner = FakeRunner()
        runner.answers["load bad -y"] = CommandResult(status: 1, output: "Error: not enough memory")
        let client = BionicClient(lmsPath: "/x/lms", runner: runner)
        await #expect(throws: BionicClient.CommandError.failed("Error: not enough memory")) {
            try await client.load(modelKey: "bad")
        }
    }
}
