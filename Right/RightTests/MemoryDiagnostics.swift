import AVFoundation
import Foundation
import Testing
@testable import Right

/// Does a Listen session remember earlier turns? Asks something, then a follow-up that can only
/// be answered by recalling it. Cheapest model.
@MainActor
struct MemoryDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func earlierTurnsStayInContext() async throws {
        let path = NSTemporaryDirectory() + "memory.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "Memory.\(UUID().uuidString)")!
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

        let first = try await ask("Please remember this number: forty two. Just acknowledge.")
        note("TURN 1: \(first.isEmpty ? "(EMPTY)" : first)")

        // Answerable only if turn 1 is still in context.
        let second = try await ask("What was the number I asked you to remember?")
        note("TURN 2: \(second.isEmpty ? "(EMPTY)" : second)")
        note("recalled 42: \(second.contains("42") || second.localizedCaseInsensitiveContains("forty"))")

        live.stop()
        suite.removePersistentDomain(forName: suite.description)
    }
}
