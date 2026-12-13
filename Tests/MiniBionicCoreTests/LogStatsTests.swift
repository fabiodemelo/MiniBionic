import Foundation
import Testing
@testable import MiniBionicCore

@Suite("Token stats from Bionic's server log")
struct LogStatsTests {
    let omlx = """
    [2026-12-13 08:01:02][DEBUG] INFO:omlx.server:Chat completion: model=lmstudio-05, 27 tokens in 0.86s (51.8 tok/s), prompt: 26400, finish_reason=tool_calls
    [2026-12-13 12:38:17][DEBUG] INFO:omlx.server:Chat completion: model=lmstudio-05, 564 tokens in 18.72s (46.4 tok/s), prompt: 41589, finish_reason=tool_calls
    """

    let llama = """
    [2026-11-21 15:48:56][DEBUG] 3.38.058.769 I slot print_timing: id  0 | task 0 | prompt eval time =  192954.47 ms / 88852 tokens (    2.17 ms per token,   460.48 tokens per second)
    3.38.058.772 I slot print_timing: id  0 | task 0 |        eval time =    9791.59 ms /   169 tokens (   58.28 ms per token,    17.16 tokens per second)
    """

    @Test("reads oMLX completion lines")
    func omlxLines() {
        let stats = LogStats.parse(omlx)
        #expect(stats.count == 2)
        #expect(stats[1].completionTokens == 564)
        #expect(stats[1].tokensPerSecond == 46.4)
        #expect(stats[1].promptTokens == 41589)
        #expect(stats[1].time == LogStats.timestamp("2026-12-13 12:38:17"))
    }

    @Test("reads llama.cpp timings and pairs the prompt size")
    func llamaLines() {
        let stats = LogStats.parse(llama)
        #expect(stats.count == 1)
        #expect(stats[0].completionTokens == 169)
        #expect(stats[0].tokensPerSecond == 17.16)
        #expect(stats[0].promptTokens == 88852)
    }

    @Test("summary totals output tokens and keeps the last reply")
    func summary() {
        let summary = LogStats.Summary(LogStats.parse(omlx))
        #expect(summary.replies == 2)
        #expect(summary.totalCompletionTokens == 591)
        #expect(summary.last?.completionTokens == 564)
    }

    @Test("an empty log gives an empty summary")
    func empty() {
        let summary = LogStats.Summary(LogStats.parse(""))
        #expect(summary.replies == 0)
        #expect(summary.last == nil)
    }
}
