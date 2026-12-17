import Foundation
import Testing
@testable import Right

/// End-to-end check of the screenshot feature. Triggers the Screen Recording permission prompt
/// on first run and costs about a cent.
@MainActor
struct ScreenshotDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func capturesScreenAndAnswers() async throws {
        let path = NSTemporaryDirectory() + "shot.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        guard let key = (try? OpenAIKeychain.read()) ?? nil else {
            note("no API key stored"); return
        }

        do {
            let jpeg = try await ScreenshotAnswer.capture()
            note("captured: \(jpeg.count) bytes of JPEG")
            #expect(jpeg.count > 10_000, "screenshot suspiciously small — likely a blank capture")

            let answer = try await ScreenshotAnswer.ask(
                // Cheapest vision model — these tests check the path works, not answer quality.
                // luna is ≈$0.001/shot against sol's ≈$0.01.
                about: jpeg, apiKey: key, model: VisionModel.luna.rawValue,
                prompt: PromptSettings.defaultScreenshotPrompt)
            note("ANSWER (\(answer.count) chars): \(answer)")
            #expect(!answer.isEmpty)
        } catch {
            note("FAILED: \(error.localizedDescription)")
            throw error
        }
    }
}
