import AVFoundation
import Foundation
import Testing
@testable import Right

/// Proves a custom prompt and loaded context actually reach the model, rather than just being
/// stored. Gated — uses the real key and costs money.
@MainActor
struct PromptDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func customPromptAndContextReachTheModel() async throws {
        let path = NSTemporaryDirectory() + "prompt-diag.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "PromptDiag.\(UUID().uuidString)")!
        defer { suite.removePersistentDomain(forName: suite.description) }

        let prompts = PromptSettings(defaults: suite)
        // Two distinctive instructions: one only the prompt can explain, one only the context can.
        prompts.set(.listen, to: """
            Answer in exactly one short sentence, and always begin your reply with the word
            BANANA. Use the provided context as the source of truth.
            """)
        prompts.set(.context, to: "The internal codename for our Q3 release is Kestrel.")
        note("composed instructions:\n\(prompts.listenInstructions)\n---")

        let live = LiveAssistantController(defaults: suite, prompts: prompts)
        // Cheapest of the two realtime models (≈$0.40/hr against ≈$1.30) — and these runs are
        // seconds long, not hours.
        live.select(RealtimeModel.mini)
        live.select(VisionModel.luna)
        live.start()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        note("status: \(live.status ?? "nil")")

        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: "What is the internal codename for the Q3 release?")
        utterance.rate = 0.45
        synth.speak(utterance)
        note("asked about the codename — answerable only from the context")

        for second in 1...18 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if second % 6 == 0 { note("t+\(second)s len=\(live.answers.count)") }
        }

        let answer = live.answers
        note("ANSWER: \(answer.isEmpty ? "(EMPTY)" : answer)")
        note("prompt obeyed (starts with BANANA): \(answer.uppercased().contains("BANANA"))")
        note("context used (mentions Kestrel): \(answer.localizedCaseInsensitiveContains("kestrel"))")

        let events = await live.debugEvents()
        note("--- server events (\(events.count)) ---")
        for e in events { note("   \(e)") }

        live.stop()
    }
}
