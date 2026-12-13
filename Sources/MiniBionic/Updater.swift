import AppKit
import MiniBionicCore
import Observation

/// Checks GitHub for a newer Mini Bionic and installs it: download the disk image,
/// check it is signed by demelos LLC and notarized, swap the app, reopen it.
@MainActor
@Observable
final class Updater {
    enum Phase: Equatable {
        case idle
        case available(String)
        case working(Stage)
        case failed(String)
    }

    /// The steps of an install, in order.
    enum Stage: Int, CaseIterable {
        case downloading, verifying, installing, reopening

        var label: String {
            switch self {
            case .downloading: "Downloading"
            case .verifying: "Checking signature"
            case .installing: "Installing"
            case .reopening: "Reopening"
            }
        }
    }

    private(set) var phase: Phase = .idle
    /// Called when an install starts, so the app can show its progress window.
    var onInstallStart: (() -> Void)?
    private static let reopenPause: Duration = .milliseconds(900)
    private(set) var release: Release?
    private var timer: Task<Void, Never>?

    static let teamID = "8V6DT796JV"
    static let checkEvery: Duration = .seconds(6 * 60 * 60)

    static var currentVersion: AppVersion {
        AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") ?? AppVersion("0")!
    }

    func start() {
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: Self.checkEvery)
            }
        }
    }

    func check() async {
        switch phase {
        case .working, .available: return
        case .idle, .failed: break
        }
        do {
            var request = URLRequest(url: Release.latestURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("MiniBionic", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let latest = try Release.decode(data)
            if latest.isUpdate(over: Self.currentVersion), latest.dmgURL != nil {
                release = latest
                phase = .available(latest.version.description)
            }
        } catch {
            ActivityLog.write("update check failed: \(error)")
        }
    }

    func installNow() async {
        guard let release, let dmgURL = release.dmgURL else { return }
        do {
            onInstallStart?()
            phase = .working(.downloading)
            let (download, _) = try await URLSession.shared.download(from: dmgURL)
            phase = .working(.verifying)
            let newApp = try await Self.stage(dmg: download)
            phase = .working(.installing)
            try Self.swap(in: newApp)
            ActivityLog.write("updated to \(release.version)")
            phase = .working(.reopening)
            try? await Task.sleep(for: Self.reopenPause)
            Self.relaunch()
        } catch {
            phase = .failed("Update failed: \(error.localizedDescription)")
            ActivityLog.write("update failed: \(error)")
        }
    }

    var targetVersion: String? { release?.version.description ?? pretendTarget }
    /// Screenshot mode only.
    var pretendTarget: String?

    func dismissFailure() { phase = release.map { .available($0.version.description) } ?? .idle }

    // MARK: - Steps

    enum UpdateError: LocalizedError {
        case noAppInImage, untrusted(String), command(String)
        var errorDescription: String? {
            switch self {
            case .noAppInImage: "The download doesn't contain Mini Bionic."
            case .untrusted(let why): "The download isn't signed by demelos LLC (\(why))."
            case .command(let output): output
            }
        }
    }

    /// Mounts the image, copies the app out next to a temp folder, unmounts, verifies it.
    private static func stage(dmg: URL) async throws -> URL {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("MiniBionicUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        _ = try await run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path])
        defer { Task { _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) } }

        let source = mount.appendingPathComponent("Mini Bionic.app")
        guard FileManager.default.fileExists(atPath: source.path) else { throw UpdateError.noAppInImage }
        let staged = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent(".Mini Bionic.update.app")
        try? FileManager.default.removeItem(at: staged)
        _ = try await run("/usr/bin/ditto", [source.path, staged.path])

        try await verify(staged)
        return staged
    }

    /// Signature intact, signed by our team, and accepted by Gatekeeper (notarized).
    private static func verify(_ app: URL) async throws {
        do {
            _ = try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        } catch { throw UpdateError.untrusted("signature broken") }
        let details = (try? await run("/usr/bin/codesign", ["-dv", app.path])) ?? ""
        guard details.contains("TeamIdentifier=\(teamID)") else { throw UpdateError.untrusted("wrong team") }
        do {
            _ = try await run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
        } catch { throw UpdateError.untrusted("not notarized") }
    }

    private static func swap(in staged: URL) throws {
        let current = Bundle.main.bundleURL
        var trashed: NSURL?
        try FileManager.default.trashItem(at: current, resultingItemURL: &trashed)
        do {
            try FileManager.default.moveItem(at: staged, to: current)
        } catch {
            if let trashed { try? FileManager.default.moveItem(at: trashed as URL, to: current) }
            throw error
        }
    }

    /// Opens the new copy a moment after this one quits.
    private static func relaunch() {
        let path = Bundle.main.bundleURL.path
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? helper.run()
        NSApplication.shared.terminate(nil)
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) async throws -> String {
        let result = try await ProcessRunner().run(tool, arguments, timeout: 300)
        guard result.status == 0 else { throw UpdateError.command(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return result.output
    }
}

extension Updater {
    /// Snapshot mode only: shows the update bar without a real release.
    func pretendAvailable(_ version: String) { phase = .available(version) }
    func pretendWorking(_ stage: Stage, to version: String) { pretendTarget = version; phase = .working(stage) }
    func pretendIdle() { phase = .idle }
}
