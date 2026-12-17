import Foundation
import AVFoundation

/// Converts the app's capture formats to what the Realtime API accepts:
/// 24 kHz, mono, signed 16-bit little-endian PCM.
///
/// `AVAudioConverter` is stateful across calls — the resampler carries filter
/// history — so one encoder must be kept per source for the life of a recording.
/// It is not `Sendable`; keep it on the capture thread and hand out `Data`.
nonisolated final class PCM24kEncoder {
    /// The only input format the Realtime API accepts.
    static let target = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!

    private let converter: AVAudioConverter
    private let ratio: Double

    /// - Parameter source: the tap's format. Both of Right's sources work:
    ///   1 ch 48 kHz Float32 deinterleaved (mic) and 2 ch 48 kHz Float32
    ///   interleaved (process tap); the converter downmixes stereo to mono.
    init?(source: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: source, to: Self.target) else { return nil }
        self.converter = converter
        self.ratio = Self.target.sampleRate / source.sampleRate
    }

    /// Returns little-endian PCM16 bytes ready to base64-encode, or `nil` on failure.
    ///
    /// The first call returns fewer frames than the ratio implies — the
    /// resampler primes its filter. Send whatever comes back; do not assume a
    /// fixed byte count per buffer.
    func encode(_ input: AVAudioPCMBuffer) -> Data? {
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.target, frameCapacity: capacity) else {
            return nil
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        guard let channel = output.int16ChannelData else { return nil }
        return Data(bytes: channel[0], count: Int(output.frameLength) * MemoryLayout<Int16>.size)
    }
}
