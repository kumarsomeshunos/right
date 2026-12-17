import AVFoundation
import Foundation
import Testing
@testable import Right

/// Do the Listen conversation and the screenshot request share anything?
///
/// Tests the contamination-free direction: a screenshot is taken mid-conversation, then Listen is
/// asked about it by voice. Listen never received the image, so it cannot know — and if it did,
/// the two paths would be sharing state. Also confirms Listen's own memory survives a screenshot.
@MainActor
struct CrossTalkDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func screenshotsDoNotEnterTheListenConversation() async throws {
        let path = NSTemporaryDirectory() + "crosstalk.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let suite = UserDefaults(suiteName: "CrossTalk.\(UUID().uuidString)")!
        let prompts = PromptSettings(defaults: suite)
        prompts.set(.listen, to: "Answer in one very short sentence. Say plainly if you do not know.")
        prompts.save()

        let live = LiveAssistantController(defaults: suite, prompts: prompts)
        live.select(RealtimeModel.mini)
        live.select(VisionModel.luna)          // cheapest vision model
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

        note("TURN 1: \(try await ask("Remember the word MARMALADE. Just acknowledge."))")

        // Take a screenshot mid-conversation.
        let beforeShot = live.answers.count
        live.askAboutScreen()
        for _ in 0..<40 where live.answers.count == beforeShot {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let shotAnswer = String(live.answers.suffix(live.answers.count - beforeShot))
        note("SCREENSHOT answered (\(shotAnswer.count) chars) — both now share the overlay text")

        // Listen never saw the image. If it can describe the screen, the paths share state.
        let aboutScreen = try await ask("What did you just see on my screen? Say if you cannot see it.")
        note("LISTEN asked about the screen: \(aboutScreen.isEmpty ? "(EMPTY)" : aboutScreen)")

        // And Listen's own memory should be untouched by the screenshot.
        let recall = try await ask("What word did I ask you to remember?")
        note("LISTEN recall: \(recall.isEmpty ? "(EMPTY)" : recall)")
        note("listen still remembers MARMALADE: \(recall.localizedCaseInsensitiveContains("marmalade"))")

        live.stop()
        suite.removePersistentDomain(forName: suite.description)
    }
}
