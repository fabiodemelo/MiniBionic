import Foundation

/// Token counts per reply, read from Bionic's server log
/// (~/.lmstudio/apps/bionic/server-logs/YYYY-MM/YYYY-MM-DD.N.log).
public enum LogStats {
    public struct Reply: Equatable, Sendable {
        public let time: Date?
        public let completionTokens: Int
        public let tokensPerSecond: Double
        public let promptTokens: Int?
    }

    public struct Summary: Equatable, Sendable {
        public let replies: Int
        public let totalCompletionTokens: Int
        public let last: Reply?

        public init(_ replies: [Reply]) {
            self.replies = replies.count
            self.totalCompletionTokens = replies.reduce(0) { $0 + $1.completionTokens }
            self.last = replies.last
        }
    }

    // oMLX: "Chat completion: model=…, 564 tokens in 18.72s (46.4 tok/s), prompt: 41589,"
    private static let omlx = try! NSRegularExpression(
        pattern: #"Chat completion: .*?, (\d+) tokens in [\d.]+s \(([\d.]+) tok/s\), prompt: (\d+)"#)
    // llama.cpp: "| prompt eval time = … / 88852 tokens" then "|   eval time = … / 169 tokens (…, 17.16 tokens per second)"
    private static let llamaPrompt = try! NSRegularExpression(
        pattern: #"\| prompt eval time =\s+[\d.]+ ms /\s+(\d+) tokens"#)
    private static let llamaEval = try! NSRegularExpression(
        pattern: #"\|\s+eval time =\s+[\d.]+ ms /\s+(\d+) tokens \(.*?([\d.]+) tokens per second\)"#)
    private static let stamp = try! NSRegularExpression(pattern: #"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]"#)

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func timestamp(_ text: String) -> Date? { formatter.date(from: text) }

    public static func parse(_ log: String) -> [Reply] {
        var replies: [Reply] = []
        var lastTime: Date?
        var pendingPrompt: Int?
        log.enumerateLines { line, _ in
            if let time = capture(stamp, line).first { lastTime = timestamp(time) }
            let o = capture(omlx, line)
            if o.count == 3, let tokens = Int(o[0]), let speed = Double(o[1]) {
                replies.append(Reply(time: lastTime, completionTokens: tokens, tokensPerSecond: speed, promptTokens: Int(o[2])))
                return
            }
            if let prompt = capture(llamaPrompt, line).first {
                pendingPrompt = Int(prompt)
                return
            }
            let l = capture(llamaEval, line)
            if l.count == 2, let tokens = Int(l[0]), let speed = Double(l[1]) {
                replies.append(Reply(time: lastTime, completionTokens: tokens, tokensPerSecond: speed, promptTokens: pendingPrompt))
                pendingPrompt = nil
            }
        }
        return replies
    }

    private static func capture(_ regex: NSRegularExpression, _ line: String) -> [String] {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range) else { return [] }
        return (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: line).map { String(line[$0]) }
        }
    }

    /// Today's log files, oldest first (Bionic starts a new ".N" file on each launch).
    public static func todaysLogFiles(root: URL, now: Date = Date()) -> [URL] {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let today = day.string(from: now)
        let folder = root.appendingPathComponent(String(today.prefix(7)))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { $0.hasPrefix(today) && $0.hasSuffix(".log") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { folder.appendingPathComponent($0) }
    }
}
