import Foundation

/// A dotted version like "1.2.0" (a leading "v" is ignored). Missing parts count as 0.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ text: String) {
        let trimmed = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = trimmed.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        self.parts = parts.compactMap { $0 }
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }
}

/// The latest GitHub release, from api.github.com/repos/<owner>/<repo>/releases/latest.
public struct Release: Sendable {
    public let version: AppVersion
    public let pageURL: URL?
    public let dmgURL: URL?
    public let notes: String

    public static let repository = "fabiodemelo/MiniBionic"
    public static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    public enum DecodeError: Error { case badVersion(String) }

    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let html_url: String?
        let body: String?
        let assets: [Asset]
    }

    public static func decode(_ data: Data) throws -> Release {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let version = AppVersion(payload.tag_name) else { throw DecodeError.badVersion(payload.tag_name) }
        let dmg = payload.assets
            .first { $0.name.lowercased().hasSuffix(".dmg") }
            .flatMap { URL(string: $0.browser_download_url) }
            .flatMap(Self.trusted)
        return Release(version: version, pageURL: payload.html_url.flatMap(URL.init(string:)), dmgURL: dmg, notes: payload.body ?? "")
    }

    /// Only downloads served from this repository's GitHub releases are used.
    private static func trusted(_ url: URL) -> URL? {
        guard url.scheme == "https", url.host == "github.com",
              url.path.hasPrefix("/\(repository)/releases/download/") else { return nil }
        return url
    }

    public func isUpdate(over current: AppVersion) -> Bool { version > current }
}

public enum ProcessTree {
    /// The roots plus every process started under them, sorted.
    public static func descendants(of roots: [Int32], in table: [(pid: Int32, ppid: Int32)]) -> [Int32] {
        var children: [Int32: [Int32]] = [:]
        for row in table { children[row.ppid, default: []].append(row.pid) }
        var found = Set<Int32>()
        var queue = roots
        while let pid = queue.popLast() {
            guard found.insert(pid).inserted else { continue }
            queue += children[pid] ?? []
        }
        return found.sorted()
    }
}
