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
    /// `environment` is added on top of the app's own.
    func run(
        _ executable: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval
    ) async throws -> CommandResult
}

/// Talks to Bionic through its `lms` command-line tool.
public struct BionicClient: Sendable {
    public enum CommandError: Error, Equatable, LocalizedError {
        case failed(String)
        case notRunning
        public var errorDescription: String? {
            switch self {
            case .failed(let message): message
            case .notRunning: "Bionic isn't running."
            }
        }
    }

    public static let defaultLMSPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".lmstudio/bin/lms").path
    public static let logRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".lmstudio/apps/bionic/server-logs")

    /// With this set, `lms` only connects to the server the file names. Without it, `lms`
    /// starts Bionic when it's closed, so a status check would undo the user quitting it.
    private static let serverInfoVariable = "LMS_API_SERVER_INFO_PATH"
    private static let cannotConnect = "Failed to connect using"

    private static let quickTimeout: TimeInterval = 20
    private static let loadTimeout: TimeInterval = 600

    let lmsPath: String
    let runner: CommandRunning
    let serverInfoPath: @Sendable () -> String

    public init(
        lmsPath: String = BionicClient.defaultLMSPath,
        runner: CommandRunning = ProcessRunner(),
        serverInfoPath: @escaping @Sendable () -> String = { BionicClient.serverInfoPath() }
    ) {
        self.lmsPath = lmsPath
        self.runner = runner
        self.serverInfoPath = serverInfoPath
    }

    /// Where Bionic writes its server's port while it runs. Older versions used the folder
    /// shared with LM Studio.
    public static func serverInfoPath(
        home: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio").path,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let own = home + "/apps/bionic/.internal/http-server.json"
        let shared = home + "/.internal/http-server.json"
        return !fileExists(own) && fileExists(shared) ? shared : own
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
        let result = try await runner.run(
            lmsPath, arguments, environment: [Self.serverInfoVariable: serverInfoPath()], timeout: timeout)
        guard result.status == 0 else {
            if result.output.contains(Self.cannotConnect) { throw CommandError.notRunning }
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CommandError.failed(message.isEmpty ? "lms \(arguments.first ?? "") failed" : message)
        }
        return result.output
    }
}
