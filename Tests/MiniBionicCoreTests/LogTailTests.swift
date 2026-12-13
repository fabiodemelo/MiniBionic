import Foundation
import Testing
@testable import MiniBionicCore

@Suite("Reading only new log lines")
struct LogTailTests {
    let line1 = "[2026-12-13 08:01:02][DEBUG] INFO:omlx.server:Chat completion: model=m, 27 tokens in 0.86s (51.8 tok/s), prompt: 26400, x\n"
    let line2 = "[2026-12-13 09:00:00][DEBUG] INFO:omlx.server:Chat completion: model=m, 100 tokens in 2.00s (50.0 tok/s), prompt: 30000, x\n"

    func tempFile(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".log")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("counts appended replies once")
    func appends() throws {
        let file = try tempFile(line1)
        let tail = LogTail()
        #expect(tail.update(files: [file]).replies == 1)
        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write(Data(line2.utf8))
        try handle.close()
        let summary = tail.update(files: [file])
        #expect(summary.replies == 2)
        #expect(summary.totalCompletionTokens == 127)
        #expect(tail.update(files: [file]).replies == 2)
    }

    @Test("a half-written last line waits for the rest")
    func partialLine() throws {
        let file = try tempFile(String(line1.dropLast(20)))
        let tail = LogTail()
        #expect(tail.update(files: [file]).replies == 0)
        try (line1 + line2).write(to: file, atomically: false, encoding: .utf8)
        #expect(tail.update(files: [file]).replies == 2)
    }

    @Test("a new day's files start a fresh count")
    func newDay() throws {
        let tail = LogTail()
        _ = tail.update(files: [try tempFile(line1)])
        #expect(tail.update(files: [try tempFile(line2)]).totalCompletionTokens == 100)
    }
}
