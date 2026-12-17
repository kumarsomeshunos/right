import AVFoundation
import Foundation
import Testing
@testable import Right

/// End-to-end check that Listen still answers system audio after the recording layer was removed.
///
/// Gated — it makes noise, uses the real key and costs money:
///   TEST_RUNNER_RIGHT_LIVE_DIAG=1 xcodebuild ... -only-testing:RightTests/ListenDiagnostics test
@MainActor
struct ListenDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_LIVE_DIAG"] == "1"))
    func answersSystemAudio() async throws {
        let path = NSTemporaryDirectory() + "listen.txt"
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let live = LiveAssistantController()
        live.select(RealtimeModel.mini)   // cheapest realtime model
        live.select(VisionModel.luna)     // cheapest vision model
        live.start()
        note("isListening: \(live.isListening), status: \(live.status ?? "nil")")

        try await Task.sleep(nanoseconds: 3_000_000_000)
        note("after connect: \(live.status ?? "nil")")

        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: "Quick question. What is the boiling point of water in Celsius?")
        utterance.rate = 0.45
        synth.speak(utterance)
        note("asked a question through system audio")

        for second in 1...18 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if second % 6 == 0 { note("t+\(second)s answersLen=\(live.answers.count)") }
        }

        note("ANSWER: \(live.answers.isEmpty ? "(EMPTY)" : live.answers)")
        #expect(!live.answers.isEmpty, "Listen produced nothing after the refactor")

        let heard = live.entries.compactMap(\.question)
        note("HEARD: \(heard.isEmpty ? "(NONE)" : heard.joined(separator: " | "))")
        #expect(!heard.isEmpty, "No transcript of the question reached the overlay")

        live.stop()
        note("after stop — listening: \(live.isListening)")
    }
}
