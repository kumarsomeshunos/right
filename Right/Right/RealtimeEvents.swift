import Foundation

// Every type here is `nonisolated`: the project builds with
// SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor, which would otherwise make these main-actor
// isolated. They are pure data encoded and decoded inside `RealtimeClient`, which is an actor —
// a main-actor-isolated Codable conformance used from there is an error in Swift 6.

// MARK: - Client events (app -> OpenAI)
//
// Shapes come from the GA reference:
// https://developers.openai.com/api/reference/resources/realtime/client-events

/// `session.update` — configures the one session this socket carries.
nonisolated struct SessionUpdate: Encodable {
    let type = "session.update"
    let session: Session

    struct Session: Encodable {
        /// Always "realtime" on the GA interface (vs "transcription").
        let type = "realtime"
        let model: String
        /// `["text"]` gives text-only output. Text and audio cannot both be requested.
        let output_modalities: [String]
        let instructions: String
        let audio: Audio
        let truncation: Truncation?
    }

    struct Audio: Encodable {
        let input: Input
        struct Input: Encodable {
            let format: Format
            let turn_detection: TurnDetection?
            let noise_reduction: NoiseReduction?
            /// Makes the server emit what it heard, so the overlay can show the question beside
            /// its answer. It does not change how the model answers.
            let transcription: Transcription?
        }
    }

    struct Transcription: Encodable {
        let model: String
    }

    /// Only 24 kHz PCM16 is accepted; `rate` is always 24000.
    struct Format: Encodable {
        let type = "audio/pcm"
        let rate = 24_000
    }

    struct TurnDetection: Encodable {
        let type: String            // "server_vad" or "semantic_vad"
        let threshold: Double?
        let prefix_padding_ms: Int?
        let silence_duration_ms: Int?
        let create_response: Bool?
        let interrupt_response: Bool?

        /// Segments speech without asking for a response — correct for a transcription
        /// session, where `create_response` has nothing to create.
        static let segmentOnly = TurnDetection(
            type: "server_vad",
            threshold: 0.5,
            prefix_padding_ms: 300,
            silence_duration_ms: 500,
            create_response: false,
            interrupt_response: false
        )

        /// Answers each detected turn, and — critically — never cancels an answer because more
        /// audio arrived.
        ///
        /// `interrupt_response: true` is right for a voice assistant the user talks over: new
        /// speech should kill the reply being spoken. It is catastrophic here. This app taps
        /// *continuous* system audio, so on a call or with anything playing the audio never goes
        /// quiet. The sequence measured against the live API was:
        ///   response.created -> input_audio_buffer.speech_started -> response.done
        ///   {"status":"cancelled","status_details":{"reason":"turn_detected"},"output":[]}
        /// Every answer was cancelled by the next detected turn before emitting one character,
        /// forever, while the socket stayed healthy and the overlay sat on "Listening...".
        /// With this `false` the identical audio returned "The capital of France is Paris."
        ///
        /// This is invisible to `ListenDiagnostics`, which speaks one utterance into silence —
        /// nothing follows, so nothing interrupts. Do not set this back to `true`.
        static let serverVAD = TurnDetection(
            type: "server_vad",
            threshold: 0.5,
            prefix_padding_ms: 300,
            silence_duration_ms: 500,
            create_response: true,
            interrupt_response: false
        )
    }

    struct NoiseReduction: Encodable {
        let type: String            // "near_field" or "far_field"
    }

    /// Caps how much conversation history is re-sent on every turn.
    struct Truncation: Encodable {
        let type = "retention_ratio"
        let retention_ratio: Double
        let token_limits: TokenLimits
        struct TokenLimits: Encodable { let post_instructions: Int }
    }
}

/// `input_audio_buffer.append` — one chunk of base64 PCM16 @ 24 kHz mono.
nonisolated struct AppendAudio: Encodable {
    let type = "input_audio_buffer.append"
    let audio: String
}

nonisolated struct CommitAudio: Encodable { let type = "input_audio_buffer.commit" }
nonisolated struct ClearAudio: Encodable { let type = "input_audio_buffer.clear" }

/// `response.create` — used when turn detection is off (push to talk).
nonisolated struct CreateResponse: Encodable {
    let type = "response.create"
    let response: Body
    struct Body: Encodable {
        let output_modalities = ["text"]
        let instructions: String?
    }
}

// MARK: - Server events (OpenAI -> app)

/// Only the fields this app acts on. Unknown event types decode to `.unhandled`
/// rather than throwing, because OpenAI adds event types without warning.
nonisolated enum ServerEvent: Decodable {
    case sessionCreated(id: String, expiresAt: Date?)
    case sessionUpdated
    case textDelta(responseID: String, itemID: String, delta: String)
    case textDone(responseID: String, itemID: String, text: String)
    case responseDone(usage: Usage?)
    case inputTranscriptDelta(itemID: String, delta: String)
    case inputTranscriptCompleted(itemID: String, transcript: String)
    case speechStarted
    case speechStopped
    case error(RealtimeError)
    case unhandled(type: String)

    struct Usage: Decodable {
        let total_tokens: Int?
        let input_tokens: Int?
        let output_tokens: Int?
        let input_token_details: Details?
        let output_token_details: Details?
        struct Details: Decodable {
            let text_tokens: Int?
            let audio_tokens: Int?
            let cached_tokens: Int?
        }
    }

    struct RealtimeError: Decodable, Error, CustomStringConvertible {
        let type: String
        let code: String?
        let message: String
        let param: String?
        let event_id: String?
        var description: String { "\(type)\(code.map { " [\($0)]" } ?? ""): \(message)" }
    }

    private enum Keys: String, CodingKey {
        case type, delta, text, transcript, item_id, response_id, error, session, response, usage, id, expires_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "session.created":
            let s = try? c.nestedContainer(keyedBy: Keys.self, forKey: .session)
            let expiry = (try? s?.decodeIfPresent(Double.self, forKey: .expires_at)) ?? nil
            self = .sessionCreated(
                id: (try? s?.decode(String.self, forKey: .id)) ?? "",
                expiresAt: expiry.map { Date(timeIntervalSince1970: $0) })
        case "session.updated":
            self = .sessionUpdated
        case "response.output_text.delta":
            self = .textDelta(
                responseID: try c.decode(String.self, forKey: .response_id),
                itemID: try c.decode(String.self, forKey: .item_id),
                delta: try c.decode(String.self, forKey: .delta))
        case "response.output_text.done":
            self = .textDone(
                responseID: try c.decode(String.self, forKey: .response_id),
                itemID: try c.decode(String.self, forKey: .item_id),
                text: try c.decode(String.self, forKey: .text))
        case "response.done":
            struct Response: Decodable { let usage: Usage? }
            let r = try? c.decode(Response.self, forKey: .response)
            self = .responseDone(usage: r?.usage)
        case "conversation.item.input_audio_transcription.delta":
            self = .inputTranscriptDelta(
                itemID: try c.decode(String.self, forKey: .item_id),
                delta: try c.decode(String.self, forKey: .delta))
        case "conversation.item.input_audio_transcription.completed":
            self = .inputTranscriptCompleted(
                itemID: try c.decode(String.self, forKey: .item_id),
                transcript: try c.decode(String.self, forKey: .transcript))
        case "input_audio_buffer.speech_started":
            self = .speechStarted
        case "input_audio_buffer.speech_stopped":
            self = .speechStopped
        case "error":
            self = .error(try c.decode(RealtimeError.self, forKey: .error))
        default:
            self = .unhandled(type: type)
        }
    }
}


/// A minimal `session.update` carrying only the instructions.
///
/// The API applies only the fields present in the request and leaves the rest untouched, so this
/// can be sent mid-session without restating the whole configuration. `instructions` is not one
/// of the two fields (`voice`, `model`) that are fixed after the session starts.
nonisolated struct InstructionsUpdate: Encodable {
    let type = "session.update"
    let session: Session

    struct Session: Encodable {
        let type = "realtime"
        let instructions: String
    }
}
