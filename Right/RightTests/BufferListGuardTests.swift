import AVFoundation
import Testing
@testable import Right

/// Regression tests for the crash that killed the installed app the instant Listen was pressed.
///
/// `AVAudioPCMBuffer(pcmFormat:bufferListNoCopy:)` raises an Objective-C exception — not a nil
/// return — when the buffer list does not match the format. Swift cannot catch it, so the process
/// aborts on the audio thread. Every shape below used to reach that initialiser.
@MainActor
struct BufferListGuardTests {

    private let tap = SystemAudioTap()

    private var stereoInterleaved: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                      channels: 2, interleaved: true)!
    }

    /// Builds a one-buffer list with the given shape.
    private func makeList(
        channels: UInt32, byteSize: UInt32, allocate: Bool = true
    ) -> (UnsafeMutableAudioBufferListPointer, UnsafeMutableRawPointer?) {
        let list = AudioBufferList.allocate(maximumBuffers: 1)
        let data = allocate && byteSize > 0
            ? UnsafeMutableRawPointer.allocate(byteCount: Int(byteSize), alignment: 16)
            : nil
        list[0] = AudioBuffer(mNumberChannels: channels, mDataByteSize: byteSize, mData: data)
        return (list, data)
    }

    @Test func acceptsAWellFormedInterleavedBuffer() {
        let (list, data) = makeList(channels: 2, byteSize: 8 * 512)
        defer { data?.deallocate(); free(list.unsafeMutablePointer) }

        #expect(tap.describes(list.unsafePointer, stereoInterleaved))
    }

    @Test func rejectsAnEmptyBuffer() {
        let (list, data) = makeList(channels: 2, byteSize: 0)
        defer { data?.deallocate(); free(list.unsafeMutablePointer) }

        // A tap with nothing playing delivers exactly this, and it used to abort the app.
        #expect(!tap.describes(list.unsafePointer, stereoInterleaved))
    }

    @Test func rejectsANullDataPointer() {
        let (list, data) = makeList(channels: 2, byteSize: 8 * 512, allocate: false)
        defer { data?.deallocate(); free(list.unsafeMutablePointer) }

        #expect(!tap.describes(list.unsafePointer, stereoInterleaved))
    }

    @Test func rejectsAChannelCountMismatch() {
        let (list, data) = makeList(channels: 1, byteSize: 8 * 512)
        defer { data?.deallocate(); free(list.unsafeMutablePointer) }

        // What an aggregate device can deliver while reconfiguring around a new output device.
        #expect(!tap.describes(list.unsafePointer, stereoInterleaved))
    }

    @Test func rejectsAPartialFrame() {
        // 8 bytes per frame for 2ch Float32, so 12 bytes is one and a half frames.
        let (list, data) = makeList(channels: 2, byteSize: 12)
        defer { data?.deallocate(); free(list.unsafeMutablePointer) }

        #expect(!tap.describes(list.unsafePointer, stereoInterleaved))
    }

    @Test func rejectsTheWrongBufferCountForInterleavedAudio() {
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        let a = UnsafeMutableRawPointer.allocate(byteCount: 2048, alignment: 16)
        let b = UnsafeMutableRawPointer.allocate(byteCount: 2048, alignment: 16)
        list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: a)
        list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: b)
        defer { a.deallocate(); b.deallocate(); free(list.unsafeMutablePointer) }

        // Deinterleaved shape against an interleaved format.
        #expect(!tap.describes(list.unsafePointer, stereoInterleaved))
    }
}
