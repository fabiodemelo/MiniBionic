import Foundation
import Testing
@testable import MiniBionicCore

@Suite("Process runner")
struct ProcessRunnerTests {
    @Test("passes extra environment values to the command")
    func passesEnvironment() async throws {
        let result = try await ProcessRunner().run(
            "/usr/bin/env", [], environment: ["MINI_BIONIC_TEST": "yes"], timeout: 10)
        #expect(result.status == 0)
        #expect(result.output.contains("MINI_BIONIC_TEST=yes"))
        #expect(result.output.contains("NO_COLOR=1"))
    }
}
