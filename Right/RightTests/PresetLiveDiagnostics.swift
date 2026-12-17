import AVFoundation
import Foundation
import Testing
@testable import Right

/// Switching presets during a running session must take effect without restarting Listen.
@MainActor
struct PresetLiveDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func switchingPresetsMidSessionTakesEffect() async throws {
        let path = NSTemporaryDirectory() + "presets.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "Presets.\(UUID().uuidString)")!
        let prompts = PromptSettings(defaults: suite)
        prompts.set(.listen, to: "Answer in one short sentence using only the provided context.")
        prompts.save()

        // Two context presets that give contradictory answers to the same question.
        prompts.set(.context, to: "The office is in BERLIN.")
        prompts.savePreset(named: "Berlin", for: .context)
        prompts.set(.context, to: "The office is in TOKYO.")
        prompts.savePreset(named: "Tokyo", for: .context)
        note("presets: \(prompts.presets(for: .context).map(\.name))")

        let live = LiveAssistantController(defaults: suite, prompts: prompts)
        live.select(RealtimeModel.mini)

        let berlin = prompts.presets(for: .context).first { $0.name == "Berlin" }!
        let tokyo = prompts.presets(for: .context).first { $0.name == "Tokyo" }!

        live.apply(berlin, to: .context)
        live.start()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        note("active before: \(prompts.activePreset(for: .context)?.name ?? "none")")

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

        let first = try await ask("Where is the office?")
        note("ANSWER with Berlin preset: \(first.isEmpty ? "(EMPTY)" : first)")

        // Switch preset without touching Listen.
        live.apply(tokyo, to: .context)
        note("--- switched to Tokyo mid-session ---")
        note("active now: \(prompts.activePreset(for: .context)?.name ?? "none")")
        try await Task.sleep(nanoseconds: 4_000_000_000)
        note("status: \(live.status ?? "nil")")

        let second = try await ask("Tell me where the office is again.")
        note("ANSWER with Tokyo preset: \(second.isEmpty ? "(EMPTY)" : second)")

        note("first says Berlin: \(first.localizedCaseInsensitiveContains("berlin"))")
        note("second says Tokyo: \(second.localizedCaseInsensitiveContains("tokyo"))")

        live.stop()
        suite.removePersistentDomain(forName: suite.description)
    }
}
