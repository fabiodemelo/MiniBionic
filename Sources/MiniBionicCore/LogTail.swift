import Foundation

/// Keeps today's token stats current by reading only what was added to the log files
/// since the last call, instead of re-parsing megabytes every refresh.
public final class LogTail: @unchecked Sendable {
    private var offsets: [URL: UInt64] = [:]
    private var replies: [LogStats.Reply] = []
    private let lock = NSLock()

    public init() {}

    public func update(files: [URL]) -> LogStats.Summary {
        lock.lock()
        defer { lock.unlock() }
        // A different set of files means a new day: start over.
        if Set(files) != Set(offsets.keys) {
            offsets = Dictionary(uniqueKeysWithValues: files.map { ($0, 0) })
            replies = []
        }
        for file in files {
            replies += readNew(file)
        }
        return LogStats.Summary(replies)
    }

    private func readNew(_ file: URL) -> [LogStats.Reply] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        let start = offsets[file] ?? 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        // Stop at the last complete line; the rest is read next time.
        guard let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = data[data.startIndex...lastNewline]
        offsets[file] = start + UInt64(complete.count)
        return LogStats.parse(String(decoding: complete, as: UTF8.self))
    }
}
