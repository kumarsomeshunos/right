import Foundation
import Testing
@testable import Right

/// Live end-to-end check of the personal-answer path, with timings for each stage.
///
/// Gated — it calls the real notes server and OpenAI:
///   TEST_RUNNER_RIGHT_LIVE_DIAG=1 TEST_RUNNER_RIGHT_MCP_TOKEN=... xcodebuild ... \
///     -only-testing:RightTests/PersonalMemoryDiagnostics test
/// Pins the cheapest model (decision: diagnostics verify a path, not answer quality).
/// Runs under Xcode, so it says nothing about the installed app's permissions.
@MainActor
struct PersonalMemoryDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func personalPathWorksAndIsTimed() async throws {
        let token = try #require(ProcessInfo.processInfo.environment["RIGHT_MCP_TOKEN"])
        let apiKey = try #require(try OpenAIKeychain.read())
        let question = ProcessInfo.processInfo.environment["RIGHT_DIAG_QUESTION"]
            ?? "Which code editor does Somesh use, and what is two plus two?"

        let memory = MemoryClient(token: token)
        var clock = ContinuousClock.now
        var report: [String] = []
        func lap(_ label: String) {
            let now = ContinuousClock.now
            report.append("\(label): \(clock.duration(to: now))")
            clock = now
        }

        try await memory.warmUp()
        lap("session handshake")

        let queries = try await PersonalAnswer.queries(for: question, apiKey: apiKey)
        lap("refine -> \(queries)")

        let notes = try await memory.search(queries.first ?? question)
        lap("search (\(notes.count) chars)")
        #expect(!notes.isEmpty)

        let answer = try await PersonalAnswer.compose(
            question: question, earlier: ProcessInfo.processInfo.environment["RIGHT_DIAG_EARLIER"] ?? "",
            notes: String(notes.prefix(8_000)), apiKey: apiKey,
            model: VisionModel.luna.rawValue, instructions: "Answer briefly.")
        lap("compose")
        report.append("answer: \(answer.map { String($0.prefix(300)) } ?? "NONE")")
        // stdout is not surfaced by xcodebuild, so the report travels as a recorded issue.
        // Read it from the result bundle; it is a report, not a failure.
        let line = "REPORT " + report.joined(separator: " | ")
        Issue.record(Comment(rawValue: line))
    }
}
