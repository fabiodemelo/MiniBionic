import Foundation
import Testing
@testable import MiniBionicCore

@Suite("Versions and releases")
struct UpdateTests {
    @Test("compares versions by number, not text", arguments: [
        ("1.0.0", "1.0.1", true), ("1.0.9", "1.0.10", true), ("1.2", "1.2.0", false),
        ("v1.1.0", "1.0.9", false), ("2.0.0", "v2.1.0", true), ("1.0.0", "1.0.0", false),
    ])
    func ordering(current: String, candidate: String, isNewer: Bool) {
        #expect((AppVersion(candidate)! > AppVersion(current)!) == isNewer)
    }

    @Test("rejects text that isn't a version")
    func invalid() {
        #expect(AppVersion("latest") == nil)
        #expect(AppVersion("") == nil)
    }

    let releaseJSON = """
    {"tag_name":"v1.2.0","html_url":"https://github.com/fabiodemelo/MiniBionic/releases/tag/v1.2.0",
     "draft":false,"prerelease":false,"body":"Faster refresh",
     "assets":[{"name":"MiniBionic-1.2.0.dmg","browser_download_url":"https://github.com/fabiodemelo/MiniBionic/releases/download/v1.2.0/MiniBionic-1.2.0.dmg","size":2048},
               {"name":"checksums.txt","browser_download_url":"https://github.com/x/y/z.txt","size":10}]}
    """

    @Test("reads the latest release and its disk image")
    func parsesRelease() throws {
        let release = try Release.decode(Data(releaseJSON.utf8))
        #expect(release.version == AppVersion("1.2.0"))
        #expect(release.dmgURL?.lastPathComponent == "MiniBionic-1.2.0.dmg")
        #expect(release.notes == "Faster refresh")
    }

    @Test("offers an update only when the release is newer")
    func offers() throws {
        let release = try Release.decode(Data(releaseJSON.utf8))
        #expect(release.isUpdate(over: AppVersion("1.1.0")!))
        #expect(!release.isUpdate(over: AppVersion("1.2.0")!))
    }

    @Test("ignores a download that isn't on GitHub")
    func onlyGitHubDownloads() throws {
        let json = releaseJSON.replacingOccurrences(
            of: "https://github.com/fabiodemelo/MiniBionic/releases/download/v1.2.0/MiniBionic-1.2.0.dmg",
            with: "https://evil.example.com/MiniBionic-1.2.0.dmg")
        #expect(try Release.decode(Data(json.utf8)).dmgURL == nil)
    }
}

@Suite("Process tree")
struct ProcessTreeTests {
    @Test("collects every descendant of the roots")
    func descendants() {
        let table: [(pid: Int32, ppid: Int32)] = [(1, 0), (10, 1), (11, 10), (12, 11), (20, 1), (21, 20)]
        #expect(ProcessTree.descendants(of: [10], in: table) == [10, 11, 12])
        #expect(ProcessTree.descendants(of: [10, 20], in: table) == [10, 11, 12, 20, 21])
    }

    @Test("a root that isn't in the table is still counted")
    func missingRoot() {
        #expect(ProcessTree.descendants(of: [99], in: []) == [99])
    }
}
