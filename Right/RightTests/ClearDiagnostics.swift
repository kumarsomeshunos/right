import AVFoundation
import Foundation
import Testing
@testable import Right

/// Does Clear actually make the model forget? Tells it a token, clears, then asks for it back.
@MainActor
struct ClearDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func clearingMakesTheModelForget() async throws {
        let path = NSTemporaryDirectory() + "clear.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "Clear.\(UUID().uuidString)")!
        let prompts = PromptSettings(defaults: suite)
        prompts.set(.listen, to: "Answer in one very short sentence.")
        prompts.save()

        let live = LiveAssistantController(defaults: suite, prompts: prompts)
        live.select(RealtimeModel.mini)
        live.start()
        try await Task.sleep(nanoseconds: 3_000_000_000)

        let synth = AVSpeechSynthesizer()
        func ask(_ text: String) async throws -> String {
            let baseline = live.answers.count
            let u = AVSpeechUtterance(string: text)
            u.rate = 0.45
            synth.speak(u)
            for _ in 0..<45 where live.answers.count == baseline {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            return String(live.answers.suffix(live.answers.count - baseline))
        }

        note("TURN 1: \(try await ask("Please remember the code word ZEBRA. Just acknowledge."))")
        note("TURN 2 (before clear): \(try await ask("What was the code word?"))")

        live.clearConversation()
        note("--- pressed Clear ---")
        note("answers now empty: \(live.answers.isEmpty)")
        try await Task.sleep(nanoseconds: 6_000_000_000)   // reconnect
        note("status: \(live.status ?? "nil")")

        let after = try await ask("What was the code word I gave you?")
        note("TURN 3 (after clear): \(after.isEmpty ? "(EMPTY)" : after)")
        note("still remembers ZEBRA: \(after.localizedCaseInsensitiveContains("zebra"))")

        // Prompts and context must have survived the reconnect.
        note("prompt survived: \(prompts.listenPrompt == "Answer in one very short sentence.")")

        live.stop()
        suite.removePersistentDomain(forName: suite.description)
    }
}
