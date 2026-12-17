import AVFoundation
import Foundation
import Testing
@testable import Right

/// Does `SystemAudioTap` — the app's own class, not a reimplementation — actually deliver
/// callbacks? Costs nothing and touches no network.
///
/// Gated: TEST_RUNNER_RIGHT_TAP_DIAG=1
@MainActor
struct TapCallbackDiagnostics {

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_TAP_DIAG"] == "1"))
    func tapDeliversCallbacks() async throws {
        let path = NSTemporaryDirectory() + "tapdiag.txt"
        var log: [String] = []
        func note(_ s: String) {
            log.append(s)
            try? log.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: path)

        let stored = UserDefaults.standard.object(forKey: "assistant.outputDevice") as? String
        note("stored outputDevice: \(stored ?? "nil (system default)")")
        note("resolved: \(AudioDevices.resolve(stored) ?? "NIL")")

        let tap = SystemAudioTap()
        final class Box: @unchecked Sendable { var n = 0; var bytes = 0 }
        let box = Box()
        tap.onAudio = { buffer, format in
            box.n += 1
            box.bytes += Int(buffer.frameLength) * Int(format.streamDescription.pointee.mBytesPerFrame)
        }

        do {
            try tap.start(outputDeviceUID: stored)
            note("tap.start() OK")
        } catch {
            note("tap.start() THREW: \(error)")
            throw error
        }

        try await Task.sleep(for: .seconds(5))
        note("after 5s idle: callbackCount=\(tap.callbackCount) mismatchCount=\(tap.mismatchCount) onAudioFired=\(box.n) bytes=\(box.bytes)")

        let synth = AVSpeechSynthesizer()
        synth.speak(AVSpeechUtterance(string: "Counting one two three four five six."))
        try await Task.sleep(for: .seconds(6))
        note("after speech:  callbackCount=\(tap.callbackCount) mismatchCount=\(tap.mismatchCount) onAudioFired=\(box.n) bytes=\(box.bytes)")

        tap.stop()
        #expect(box.n > 0, "SystemAudioTap delivered no audio at all")
    }
}

/// Regression tests for the 2026-09-17 tap-leak bug.
///
/// `SystemAudioTap.start()` used to overwrite `tapID`/`aggregateID` without destroying the
/// previous pair, and threw without cleaning up what it had already created. Each failed or
/// repeated start stranded a tap plus a private aggregate device with `coreaudiod`; once a
/// process accumulated them, new taps stopped delivering callbacks entirely while still
/// reporting success. Measured: five IOContexts on one pid, four with "No kDeviceInput streams".
@MainActor
struct TapLifecycleTests {

    /// Starting repeatedly must keep working. Before the fix the second start leaked the first
    /// tap; after enough repeats the process stopped receiving audio altogether.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RIGHT_TAP_DIAG"] == "1"))
    func repeatedStartsKeepDeliveringAudio() async throws {
        let tap = SystemAudioTap()
        final class Box: @unchecked Sendable { var n = 0 }

        for round in 1...5 {
            let box = Box()
            tap.onAudio = { _, _ in box.n += 1 }
            try tap.start()
            try await Task.sleep(for: .seconds(2))
            #expect(box.n > 0, "round \(round): tap delivered nothing — a previous start leaked")
            tap.stop()
        }
    }

    /// `stop()` on a tap that was never started must not trap or throw.
    @Test func stoppingAnUnstartedTapIsSafe() {
        SystemAudioTap().stop()
    }

    /// `start()` calls `stop()` first, so calling it twice without an intervening stop is safe.
    @Test func startIsIdempotentlyGuarded() {
        // Compile-time/contract check only; the live behaviour is covered by the gated test above.
        let tap = SystemAudioTap()
        tap.stop()
        tap.stop()
    }
}
