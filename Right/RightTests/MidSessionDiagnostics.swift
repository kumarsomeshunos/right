import AVFoundation
import Foundation
import Testing
@testable import Right

/// Does changing the context *during* a running session take effect? Uses the cheapest models.
@MainActor
struct MidSessionDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func contextChangedMidSessionTakesEffect() async throws {
        let path = NSTemporaryDirectory() + "midsession.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "MidSession.\(UUID().uuidString)")!
        let prompts = PromptSettings(defaults: suite)
        prompts.set(.listen, to: "Answer in one short sentence using only the provided context.")
        prompts.set(.context, to: "The project mascot is a PENGUIN.")

        let live = LiveAssistantController(defaults: suite, prompts: prompts)
        live.select(RealtimeModel.mini)
        live.start()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        note("connected: \(live.status ?? "nil")")

        let synth = AVSpeechSynthesizer()
        func ask(_ text: String) async throws {
            let u = AVSpeechUtterance(string: text)
            u.rate = 0.45
            synth.speak(u)
            try await Task.sleep(nanoseconds: 12_000_000_000)
        }

        try await ask("What is the project mascot?")
        let firstLength = live.answers.count
        let first = live.answers
        note("FIRST answer (context = PENGUIN): \(first.isEmpty ? "(EMPTY)" : first)")

        // Now change the context WITHOUT restarting the session.
        note("--- changing context mid-session to OTTER ---")
        prompts.set(.context, to: "The project mascot is an OTTER.")
        try await Task.sleep(nanoseconds: 4_000_000_000)   // debounce + round trip
        note("status after change: \(live.status ?? "nil")")

        // Take everything appended after the change, by offset — the first answer can repeat if
        // VAD split the speech into two turns, so string subtraction is unreliable.
        let beforeSecond = live.answers.count
        try await ask("Tell me the project mascot again.")

        // Poll rather than guess a fixed wait — the second turn carries more history and is
        // slower, which a fixed sleep mistook for "no answer".
        for _ in 0..<30 where live.answers.count == beforeSecond {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let all = live.answers
        let second = all.count > beforeSecond
            ? String(all.suffix(all.count - beforeSecond))
            : ""
        note("answers grew \(firstLength) → \(beforeSecond) → \(all.count)")
        note("SECOND answer (context = OTTER): \(second.isEmpty ? "(EMPTY)" : second)")

        let events = await live.debugEvents()
        note("--- server events (\(events.count)) ---")
        for e in events { note("   \(e)") }
        note("first mentions penguin: \(first.localizedCaseInsensitiveContains("penguin"))")
        note("second mentions otter:  \(second.localizedCaseInsensitiveContains("otter"))")

        live.stop()
        suite.removePersistentDomain(forName: suite.description)
    }
}
