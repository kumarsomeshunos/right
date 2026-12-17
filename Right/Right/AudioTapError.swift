import Foundation

nonisolated enum AudioTapError: LocalizedError {
    case noOutputDevice
    case coreAudio(stage: String, status: OSStatus)
    case ioProcNotCreated
    case noAudioDelivered

    var errorDescription: String? {
        switch self {
        case .noOutputDevice:
            return "No audio output device to tap."
        case .coreAudio(let stage, let status):
            return "System audio failed at \(stage) (OSStatus \(status))."
        case .ioProcNotCreated:
            return "System audio could not start. Quit and reopen Right; if it persists, check "
                 + "Privacy & Security → Screen & System Audio Recording."
        case .noAudioDelivered:
            // Deliberately does NOT blame permissions. An earlier version of this string sent the
            // owner to System Settings repeatedly while TCC was already reporting authValue=2
            // (allowed) for both ScreenCapture and AudioCapture; the real cause was leaked Core
            // Audio contexts inside this process. Name both possibilities, cheapest first.
            return "Connected, but no system audio is arriving. Quit and reopen Right; if it "
                 + "persists, check Privacy & Security → Screen & System Audio Recording."
        }
    }
}
