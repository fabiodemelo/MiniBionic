import Foundation

public struct CommandResult: Equatable, Sendable {
    public let status: Int32
    public let output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }
}

public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> CommandResult
}

/// Talks to Bionic through its `lms` command-line tool.
public struct BionicClient: Sendable {
    public enum CommandError: Error, Equatable, LocalizedError {
        case failed(String)
        public var errorDescription: String? {
            switch self { case .failed(let message): message }
        }
    }

    public static let defaultLMSPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".lmstudio/bin/lms").path
    public static let logRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".lmstudio/apps/bionic/server-logs")

    private static let quickTimeout: TimeInterval = 20
    private static let loadTimeout: TimeInterval = 600

    let lmsPath: String
    let runner: CommandRunning

    public init(lmsPath: String = BionicClient.defaultLMSPath, runner: CommandRunning = ProcessRunner()) {
        self.lmsPath = lmsPath
        self.runner = runner
    }

    public func health(appRunning: Bool) async -> BionicHealth {
        guard appRunning else { return .appNotRunning }
        return (try? await loaded()) != nil ? .running : .serverUnresponsive
    }

    public func loaded() async throws -> [LoadedModel] {
        try ModelList.decodeLoaded(try await lms(["ps", "--json"], timeout: Self.quickTimeout))
    }

    public func onDisk() async throws -> [DiskModel] {
        try ModelList.decodeDisk(try await lms(["ls", "--json"], timeout: Self.quickTimeout))
    }

    /// Loads with the model's own Bionic defaults (context length etc.).
    public func load(modelKey: String) async throws {
        _ = try await lms(["load", modelKey, "-y"], timeout: Self.loadTimeout)
    }

    public func unload(identifier: String) async throws {
        _ = try await lms(["unload", identifier], timeout: Self.quickTimeout)
    }

    /// Token stats for today, from Bionic's server logs (only new lines are read).
    public func todaysStats() -> LogStats.Summary {
        logTail.update(files: LogStats.todaysLogFiles(root: Self.logRoot))
    }

    private let logTail = LogTail()

    private func lms(_ arguments: [String], timeout: TimeInterval) async throws -> String {
        let result = try await runner.run(lmsPath, arguments, timeout: timeout)
        guard result.status == 0 else {
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CommandError.failed(message.isEmpty ? "lms \(arguments.first ?? "") failed" : message)
        }
        return result.output
    }
}
