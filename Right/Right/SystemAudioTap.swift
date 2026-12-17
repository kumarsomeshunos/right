import AVFoundation
import CoreAudio

/// Captures system (loopback) audio with a Core Audio process tap and hands the buffers to a
/// callback. Nothing is written to disk.
///
/// Why a process tap rather than ScreenCaptureKit: an SCStream needs Screen Recording permission
/// even when it captures no video, and while it runs macOS shows the purple screen-recording
/// badge in the menu bar — which IS captured during a screen share, putting a visible "recording"
/// tell in front of exactly the people this app's overlay is hidden from. Measured: a continuous
/// stream changes ~10,674 menu-bar pixels; this tap changes none.
///
/// The shape is: create a system-wide tap, wrap it in a private aggregate device alongside the
/// current output device (which supplies the clock), then run an IOProc on that aggregate.
nonisolated final class SystemAudioTap {

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?

    /// The IOProc runs under real-time constraints, so delivery happens on this queue rather
    /// than on the audio thread itself.
    private let deliveryQueue = DispatchQueue(label: "com.kumarsomesh.Right.systemAudioTap")

    /// Called for every captured buffer, in the tap's own format (interleaved Float32).
    var onAudio: ((AVAudioPCMBuffer, AVAudioFormat) -> Void)?

    /// A tap can start cleanly and still deliver nothing — a denied audio-capture permission
    /// produces silence rather than an error — so this distinguishes "no callbacks at all" from
    /// "callbacks carrying empty buffers".
    private(set) var callbackCount = 0

    /// Callbacks skipped because the buffer list did not match the tap's format. Silently
    /// dropping them is the only safe option (see `deliver`), so the count is how that becomes
    /// visible rather than mysterious silence.
    private(set) var mismatchCount = 0

    /// Starts capture, leaving nothing registered behind if any step fails.
    ///
    /// Every failure path matters here. `AudioHardwareCreateProcessTap` and
    /// `AudioHardwareCreateAggregateDevice` register objects with `coreaudiod` that outlive the
    /// call and are invisible to the rest of the system (`kAudioAggregateDeviceIsPrivateKey`).
    /// Throwing partway through, or starting twice, overwrites `tapID`/`aggregateID` and strands
    /// the previous pair until the process exits. They accumulate, and a process carrying stale
    /// contexts stops receiving audio on *new* taps altogether — the tap starts cleanly,
    /// `AudioDeviceStart` returns `noErr`, and the IOProc is never invoked once.
    ///
    /// Measured on the shipped app: `coreaudiod` reported five IOContexts for one pid, four of
    /// them with "No kDeviceInput streams", after a handful of failed starts. The overlay showed
    /// "Listening…" with zero callbacks, and only relaunching the app cleared it.
    /// - Parameter outputDeviceUID: which output device to tap. `nil` follows the system default.
    func start(outputDeviceUID: String? = nil) throws {
        // Idempotent: re-applying configuration must be safe, and a leftover tap from a previous
        // attempt has to go before a new one is created.
        stop()

        do {
            try begin(outputDeviceUID: outputDeviceUID)
        } catch {
            stop()
            throw error
        }
    }

    private func begin(outputDeviceUID: String?) throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true            // invisible to other processes
        description.muteBehavior = .unmuted     // never mute what the user is listening to

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "creating the tap")
        tapID = tap

        // `withUnsafePointer(to:) { $0 }` would escape a pointer to a local out of the closure,
        // leaving it dangling before `AVAudioFormat` ever reads it. `-Onone` happens to leave the
        // stack slot intact so Debug and `swift file.swift` both look fine; `-O` reuses it, and
        // the Release build built a format of "1 ch, 0 Hz, 4294967280 bytes/packet" from whatever
        // was left behind. Every buffer then failed `describes()`, no audio was ever delivered,
        // and the overlay sat on "Listening…" — but only in the installed app, never under Xcode.
        // `&asbd` keeps the pointer valid for the duration of the call.
        var asbd = try tapFormat(of: tap)
        guard let avFormat = AVAudioFormat(streamDescription: &asbd), avFormat.isUsable else {
            throw AudioTapError.coreAudio(
                stage: "reading the tap format", status: kAudioFormatUnsupportedDataFormatError)
        }
        format = avFormat

        aggregateID = try makeAggregateDevice(
            tapUID: description.uuid.uuidString, outputDeviceUID: outputDeviceUID)

        var procID: AudioDeviceIOProcID?
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, deliveryQueue) {
                [weak self] _, inInputData, _, _, _ in
                self?.deliver(inInputData)
            },
            "creating the IO proc"
        )
        // `AudioDeviceCreateIOProcIDWithBlock` can return `noErr` and still leave `procID` nil.
        // CoreAudio logs "HALDevice::CreateIOProcIDWithBlock: device hasn't been initialized" and
        // carries on; `AudioDeviceStart` then also returns `noErr` against a nil proc, so the tap
        // reports itself healthy and never fires a single callback. Measured on the shipped app:
        // the socket connected, the session configured, and no audio was captured, indefinitely.
        guard let procID else { throw AudioTapError.ioProcNotCreated }
        ioProcID = procID

        // This is where macOS evaluates the audio-capture permission — the tap itself performs
        // no check, so a denial surfaces here as silence rather than an error.
        try check(AudioDeviceStart(aggregateID, procID), "starting capture")
    }

    func stop() {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil

        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }

        format = nil
        callbackCount = 0
        mismatchCount = 0
    }

    private func deliver(_ list: UnsafePointer<AudioBufferList>) {
        guard let format else { return }
        callbackCount += 1

        // `AVAudioPCMBuffer(pcmFormat:bufferListNoCopy:)` RAISES an Objective-C exception when the
        // buffer list does not match the format — it does not return nil. Swift cannot catch an
        // NSException, so the process aborts on the audio thread with SIGABRT. A `guard let` here
        // is decorative; the check has to happen before the initialiser is ever called.
        //
        // Core Audio legitimately hands over empty or differently-shaped lists: a tap with
        // nothing playing, or an aggregate device reconfiguring when the default output changes.
        // Those are normal and must be skipped, not fatal.
        guard describes(list, format) else {
            mismatchCount += 1
            return
        }

        // The buffer list is only valid for this callback, and the consumer copies what it needs.
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list) else { return }
        onAudio?(buffer, format)
    }

    /// Whether `list` is shaped exactly as `format` requires — the conditions AVAudioPCMBuffer
    /// would otherwise throw on.
    func describes(_ list: UnsafePointer<AudioBufferList>, _ format: AVAudioFormat) -> Bool {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let asbd = format.streamDescription.pointee

        guard asbd.mBytesPerFrame > 0 else { return false }

        // Interleaved audio arrives as one buffer of N channels; deinterleaved as N of one each.
        let expectedBuffers = format.isInterleaved ? 1 : Int(asbd.mChannelsPerFrame)
        let expectedChannels = format.isInterleaved ? asbd.mChannelsPerFrame : 1
        guard buffers.count == expectedBuffers else { return false }

        for buffer in buffers {
            guard buffer.mData != nil,
                  buffer.mDataByteSize > 0,
                  buffer.mNumberChannels == expectedChannels,
                  buffer.mDataByteSize % asbd.mBytesPerFrame == 0
            else { return false }
        }

        return true
    }

    // MARK: - Core Audio plumbing

    private func tapFormat(of tap: AudioObjectID) throws -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        try check(
            AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format),
            "reading the tap format"
        )
        return format
    }

    /// A private aggregate device pairing the tap with the current output device. The output
    /// device is there to provide a clock; its own audio is not recorded — the tap is.
    private func makeAggregateDevice(
        tapUID: String, outputDeviceUID: String?
    ) throws -> AudioObjectID {
        // A chosen device that has since been unplugged falls back to the system default rather
        // than refusing to start.
        guard let outputUID = AudioDevices.resolve(outputDeviceUID) else {
            throw AudioTapError.noOutputDevice
        }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Right System Audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var aggregate = AudioObjectID(kAudioObjectUnknown)
        try check(
            AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate),
            "creating the aggregate device"
        )
        return aggregate
    }

    private func check(_ status: OSStatus, _ stage: String) throws {
        guard status != noErr else { return }
        throw AudioTapError.coreAudio(stage: stage, status: status)
    }
}

/// `nonisolated` because the tap builds and checks its format on the capture path, never on
/// the main actor — this project defaults every new declaration to `@MainActor`.
nonisolated private extension AVAudioFormat {
    /// Whether this describes real audio rather than uninitialised memory.
    ///
    /// Worth checking explicitly: `AVAudioFormat(streamDescription:)` happily builds an object
    /// from garbage — the Release build once produced "1 ch, 0 Hz, 4294967280 bytes/packet" from
    /// a dangling pointer and reported no error at all. A format that fails this could never
    /// match a real buffer, so every callback would be silently dropped.
    var isUsable: Bool {
        let d = streamDescription.pointee
        return d.mSampleRate > 0
            && d.mChannelsPerFrame > 0
            && d.mBytesPerFrame > 0
            && d.mBytesPerFrame < 1 << 16
    }
}
