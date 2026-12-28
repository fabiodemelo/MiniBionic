import Foundation
import Testing
@testable import MiniBionicCore

/// Records the commands it was asked to run and answers from a script.
final class FakeRunner: CommandRunning, @unchecked Sendable {
    var calls: [[String]] = []
    var environments: [[String: String]] = []
    var answers: [String: CommandResult] = [:]

    func run(
        _ executable: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval
    ) async throws -> CommandResult {
        calls.append(arguments)
        environments.append(environment)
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

    @Test("every lms command is told to use a running Bionic, so none can start it")
    func neverStartsBionic() async {
        let runner = FakeRunner()
        let client = BionicClient(lmsPath: "/x/lms", runner: runner, serverInfoPath: { "/x/http-server.json" })
        _ = await client.health(appRunning: true)
        _ = try? await client.loaded()
        _ = try? await client.onDisk()
        try? await client.load(modelKey: "qwen")
        try? await client.unload(identifier: "qwen")
        #expect(runner.calls.count == 5)
        #expect(runner.environments.allSatisfy { $0 == ["LMS_API_SERVER_INFO_PATH": "/x/http-server.json"] })
    }

    @Test("a closed Bionic gives a plain message instead of lms's file path")
    func closedBionicMessage() async {
        let runner = FakeRunner()
        runner.answers["load qwen -y"] = CommandResult(
            status: 1, output: "Error: Failed to connect using /x/http-server.json.\n")
        let client = BionicClient(lmsPath: "/x/lms", runner: runner)
        await #expect(throws: BionicClient.CommandError.notRunning) {
            try await client.load(modelKey: "qwen")
        }
    }

    @Test("uses Bionic's own server file, and the shared one only when that is missing")
    func serverInfoPath() {
        let own = "/h/apps/bionic/.internal/http-server.json"
        let shared = "/h/.internal/http-server.json"
        #expect(BionicClient.serverInfoPath(home: "/h", fileExists: { _ in true }) == own)
        #expect(BionicClient.serverInfoPath(home: "/h", fileExists: { $0 == shared }) == shared)
        #expect(BionicClient.serverInfoPath(home: "/h", fileExists: { _ in false }) == own)
    }
}
