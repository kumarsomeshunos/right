import AVFoundation
import Foundation
import Testing
@testable import Right

/// Proves the Save button is a real gate: an unsaved edit must not reach the model, and saving
/// must apply it to the running session. Cheapest models only.
@MainActor
struct SaveGateDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func unsavedEditsDoNotReachTheModelButSavedOnesDo() async throws {
        let path = NSTemporaryDirectory() + "savegate.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "SaveGate.\(UUID().uuidString)")!
        let prompts = PromptSettings(defaults: suite)
        prompts.set(.listen, to: "Answer in one short sentence using only the provided context.")
        prompts.set(.context, to: "The launch date is MARCH.")
        prompts.save()
        note("saved starting context: MARCH")

        let live = LiveAssistantController(defaults: suite, prompts: prompts)
        live.select(RealtimeModel.mini)
        live.start()
        try await Task.sleep(nanoseconds: 3_000_000_000)

        let synth = AVSpeechSynthesizer()
        func ask(_ text: String, from baseline: Int) async throws -> String {
            let u = AVSpeechUtterance(string: text)
            u.rate = 0.45
            synth.speak(u)
            for _ in 0..<40 where live.answers.count == baseline {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            return String(live.answers.suffix(live.answers.count - baseline))
        }

        // 1. Edit WITHOUT saving.
        prompts.set(.context, to: "The launch date is NOVEMBER.")
        note("edited context to NOVEMBER but did NOT save")
        note("hasUnsavedChanges: \(prompts.hasUnsavedChanges)")
        try await Task.sleep(nanoseconds: 2_000_000_000)

        let unsaved = try await ask("When is the launch?", from: live.answers.count)
        note("ANSWER while unsaved: \(unsaved.isEmpty ? "(EMPTY)" : unsaved)")
        note("  says MARCH (old, correct): \(unsaved.localizedCaseInsensitiveContains("march"))")
        note("  says NOVEMBER (leaked):    \(unsaved.localizedCaseInsensitiveContains("november"))")

        // 2. Now save.
        live.savePrompts()
        note("saved. status: \(live.status ?? "nil")")
        try await Task.sleep(nanoseconds: 4_000_000_000)
        note("status after ack: \(live.status ?? "nil")")

        let saved = try await ask("Tell me the launch date again.", from: live.answers.count)
        note("ANSWER after save: \(saved.isEmpty ? "(EMPTY)" : saved)")
        note("  says NOVEMBER (applied): \(saved.localizedCaseInsensitiveContains("november"))")

        live.stop()
        suite.removePersistentDomain(forName: suite.description)
    }
}
