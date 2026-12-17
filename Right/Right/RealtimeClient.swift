import Foundation
import OSLog
import os

/// What the overlay needs to know. Everything else is swallowed by the client.
enum RealtimeUpdate: Sendable {
    case connected(sessionID: String)
    case textDelta(String)
    case textCompleted(String)
    case heardUser(String)          // input transcription, when enabled
    case disconnected(reason: String)
    /// The server acknowledged new instructions — a real confirmation, not an assumption.
    case instructionsApplied
    case serverError(String)        // non-fatal: a rejected config, a bad field
    case failed(String)             // fatal: bad key, refused, out of retries
}

/// Long-lived WebSocket client for the OpenAI Realtime API.
///
/// Owns exactly one socket at a time. Audio arrives through `send(pcm24k:)`
/// from the audio thread, which never blocks; updates leave through `updates`.
actor RealtimeClient {
    struct Configuration: Sendable {
        var model = "gpt-realtime-2.1-mini"
        var instructions = ""
        /// `nil` disables server VAD — you then drive turns yourself.
        var turnDetection: SessionUpdate.TurnDetection? = .serverVAD
        /// Bounds how much history is re-sent (and re-billed) each turn.
        var postInstructionTokenLimit = 4_000
        var maximumMessageSize = 4 << 20    // 4 MiB; default is 1 MiB
        var pingInterval: Duration = .seconds(20)
        var maximumReconnectAttempts = 6

        /// How long before the server's own `expires_at` to roll the session
        /// over, so the reconnect happens at a moment of our choosing rather
        /// than mid-answer. Sessions are capped at 60 minutes.
        var rolloverMargin: Duration = .seconds(120)
    }

    private let log = Logger(subsystem: "com.kumarsomesh.Right", category: "realtime")
    private let config: Configuration
    private let apiKey: String
    private let session: URLSession

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var rolloverTask: Task<Void, Never>?
    private var configureTask: Task<Void, Never>?
    /// One drain task for the whole client's life, not one per socket:
    /// an AsyncStream has a single iterator, and re-entering `for await` on a
    /// new socket would be undefined behaviour.
    private var drainTask: Task<Void, Never>?
    /// Diagnostics. A session can connect and stay silent for several different reasons —
    /// no audio reaching the socket, audio rejected, or simply nobody talking. These separate them.
    private(set) var appendsSent = 0
    private(set) var bytesSent = 0
    private(set) var chunksDropped = 0
    /// Last few raw server event types, plus any error text. A rejected session.update arrives
    /// as a non-fatal error event that is otherwise only logged — invisible when debugging why
    /// nothing comes back.
    private(set) var recentEvents: [String] = []

    /// Set while an instructions update is in flight, so the next `session.updated` can be
    /// reported as confirmation rather than ignored as routine.
    private var awaitingInstructionsAck = false

    private var isSessionReady = false
    private var isStopping = false
    private var attempt = 0

    /// Audio ingress. `.bufferingNewest` means a stalled socket drops old
    /// audio rather than growing without bound — correct for live capture.
    private let audioIn: AsyncStream<Data>
    private let audioInContinuation: AsyncStream<Data>.Continuation

    let updates: AsyncStream<RealtimeUpdate>
    private let updatesContinuation: AsyncStream<RealtimeUpdate>.Continuation

    init(apiKey: String, configuration: Configuration = .init()) {
        self.apiKey = apiKey
        self.config = configuration

        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.waitsForConnectivity = true
        urlConfig.timeoutIntervalForRequest = 30
        // NB: never put Authorization in httpAdditionalHeaders — Apple documents
        // that header as reserved there. It goes on the URLRequest instead.
        self.session = URLSession(configuration: urlConfig)

        (audioIn, audioInContinuation) = AsyncStream.makeStream(
            of: Data.self, bufferingPolicy: .bufferingNewest(200))     // ~20 s at 100 ms/chunk
        (updates, updatesContinuation) = AsyncStream.makeStream(of: RealtimeUpdate.self)
    }

    // MARK: - Lifecycle

    func start() {
        guard socket == nil, !isStopping else { return }
        isStopping = false
        attempt = 0
        drainTask = Task { [weak self] in await self?.drainAudio() }
        connect()
    }

    func stop() {
        isStopping = true
        drainTask?.cancel(); drainTask = nil
        teardownSocket(closeCode: .normalClosure, reason: "client stopped")
        audioInContinuation.finish()
        updatesContinuation.finish()
    }

    private func connect() {
        var request = URLRequest(url: URL(string:
            "wss://api.openai.com/v1/realtime?model=\(config.model)")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let task = session.webSocketTask(with: request)
        // Receive-side buffer cap. Sends are not limited by this.
        task.maximumMessageSize = config.maximumMessageSize
        task.resume()
        socket = task

        receiveTask = Task { [weak self] in await self?.receiveLoop(on: task) }
        pingTask = Task { [weak self] in await self?.pingLoop(on: task) }
        // Audio is gated on this completing, so session.update always reaches
        // the server before the first input_audio_buffer.append.
        configureTask = Task { [weak self] in await self?.sendSessionUpdate(on: task) }
    }

    /// Cancels every task bound to the current socket and closes it.
    private func teardownSocket(closeCode: URLSessionWebSocketTask.CloseCode, reason: String) {
        isSessionReady = false
        receiveTask?.cancel(); receiveTask = nil
        pingTask?.cancel(); pingTask = nil
        configureTask?.cancel(); configureTask = nil
        rolloverTask?.cancel(); rolloverTask = nil
        // Cancelling the Swift Task does NOT unblock a pending receive();
        // the socket itself has to be cancelled.
        socket?.cancel(with: closeCode, reason: Data(reason.utf8))
        socket = nil
    }

    // MARK: - Session configuration

    private func sendSessionUpdate(on task: URLSessionWebSocketTask) async {
        let event = SessionUpdate(session: .init(
            model: config.model,
            output_modalities: ["text"],            // text only; audio would double the bill
            instructions: config.instructions,
            audio: .init(input: .init(
                format: .init(),
                // The server decides when a turn ended and answers it.
                turn_detection: .serverVAD,
                noise_reduction: .init(type: "far_field"),
                transcription: .init(model: "gpt-4o-mini-transcribe"))),
            truncation: .init(
                retention_ratio: 0.8,
                token_limits: .init(post_instructions: config.postInstructionTokenLimit))))
        await send(event, on: task)
        guard socket === task else { return }
        isSessionReady = true
    }

    // MARK: - Sending

    /// Called from the audio thread. Non-blocking, non-isolated, cheap.
    nonisolated func send(pcm24kMonoInt16 chunk: Data) {
        audioInContinuation.yield(chunk)
    }

    /// Drains the audio stream onto whichever socket is current, one
    /// `input_audio_buffer.append` per chunk. Backpressure lives in the
    /// AsyncStream's buffering policy; chunks that arrive while the socket is
    /// down or unconfigured are dropped, which is right for live capture.
    private func drainAudio() async {
        for await chunk in audioIn {
            if Task.isCancelled { return }
            guard isSessionReady, let task = socket else {
                chunksDropped += 1
                continue
            }
            await send(AppendAudio(audio: chunk.base64EncodedString()), on: task)
            appendsSent += 1
            bytesSent += chunk.count
        }
    }

    /// The Realtime API speaks JSON text frames. Binary frames are not the
    /// documented transport, so everything goes out as `.string`.
    private func send<E: Encodable>(_ event: E, on task: URLSessionWebSocketTask) async {
        guard let data = try? JSONEncoder().encode(event),
              let json = String(data: data, encoding: .utf8) else { return }
        do {
            try await task.send(.string(json))
        } catch {
            log.error("send failed: \(error.localizedDescription, privacy: .public)")
            await handleTransportFailure(error, on: task)
        }
    }

    /// Replaces the session instructions on a running session.
    func updateInstructions(_ instructions: String) async {
        guard let task = socket, isSessionReady else { return }
        awaitingInstructionsAck = true
        await send(InstructionsUpdate(session: .init(instructions: instructions)), on: task)
    }

    // MARK: - Receiving

    private func receiveLoop(on task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                // receive() delivers exactly one message and must be re-armed.
                let message = try await task.receive()
                switch message {
                case .string(let text):
                    handle(text)
                case .data(let data):
                    // The API does not send binary frames today; decode anyway.
                    handle(String(decoding: data, as: UTF8.self))
                @unknown default:
                    break
                }
            } catch {
                await handleTransportFailure(error, on: task)
                return
            }
        }
    }

    private func handle(_ text: String) {
        if let raw = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
           let type = raw["type"] as? String {
            var line = type
            if type == "error", let err = raw["error"] as? [String: Any] {
                line += " → " + String(describing: err)
            }
            recentEvents.append(line)
            if recentEvents.count > 40 { recentEvents.removeFirst() }
        }
        guard let event = try? JSONDecoder().decode(ServerEvent.self, from: Data(text.utf8)) else {
            log.debug("undecodable server event")
            return
        }
        switch event {
        case .sessionCreated(let id, let expiresAt):
            attempt = 0                 // a real session resets the backoff
            scheduleRollover(before: expiresAt)
            updatesContinuation.yield(.connected(sessionID: id))
        case .textDelta(_, _, let delta):
            updatesContinuation.yield(.textDelta(delta))
        case .textDone(_, _, let text):
            updatesContinuation.yield(.textCompleted(text))
        case .inputTranscriptDelta:
            break   // only the finished transcript is shown
        case .inputTranscriptCompleted(_, let transcript):
            updatesContinuation.yield(.heardUser(transcript))
        case .error(let error):
            // An invalid key arrives here, not as an HTTP 401: the upgrade
            // succeeds and the failure is the first application event.
            // Retrying one of these just burns the backoff budget.
            let fatal: Set<String> = ["invalid_api_key", "insufficient_quota",
                                      "account_deactivated", "model_not_found"]
            if let code = error.code, fatal.contains(code) {
                isStopping = true
                updatesContinuation.yield(.failed(error.description))
                teardownSocket(closeCode: .normalClosure, reason: "auth")
            } else {
                log.error("realtime error: \(error.description, privacy: .public)")
                updatesContinuation.yield(.serverError(error.description))
            }
        case .sessionUpdated:
            if awaitingInstructionsAck {
                awaitingInstructionsAck = false
                updatesContinuation.yield(.instructionsApplied)
            }
        case .responseDone, .speechStarted, .speechStopped, .unhandled:
            break
        }
    }

    // MARK: - Keepalive

    private func pingLoop(on task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: config.pingInterval)
            if Task.isCancelled { return }
            let ok = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
                // The pong handler can fire more than once (observed as a crash when sockets
                // were torn down mid-ping); resuming a continuation twice traps.
                let gate = OneShotGate()
                task.sendPing { error in
                    if gate.claim() { k.resume(returning: error == nil) }
                }
            }
            if !ok {
                await handleTransportFailure(
                    URLError(.networkConnectionLost), on: task)
                return
            }
        }
    }

    // MARK: - Reconnect

    /// The server tells us when this session dies (`session.created.expires_at`).
    /// Trust that rather than a hardcoded 60 minutes.
    private func scheduleRollover(before expiry: Date?) {
        rolloverTask?.cancel()
        let fallback = Date().addingTimeInterval(55 * 60)
        let deadline = (expiry ?? fallback).addingTimeInterval(
            -Double(config.rolloverMargin.components.seconds))
        let delay = max(deadline.timeIntervalSinceNow, 30)
        rolloverTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            await self?.rollOverSession()
        }
    }

    /// Drops the current conversation by starting a new session.
    ///
    /// The GA API has no event that clears a conversation — the complete client-event list is 11
    /// events and contains no `conversation.clear`. `conversation.item.delete` removes one item
    /// per call by `item_id`, which this client does not track. A new socket is therefore the
    /// only reliable reset, and connections are not billed.
    func restartSession() async {
        guard !isStopping else { return }
        teardownSocket(closeCode: .normalClosure, reason: "cleared by user")
        attempt = 0
        connect()
    }

    private func rollOverSession() async {
        guard !isStopping else { return }
        log.notice("rolling session over before the 60 minute cap")
        teardownSocket(closeCode: .normalClosure, reason: "rollover")
        attempt = 0
        connect()
    }

    private func handleTransportFailure(_ error: Error, on task: URLSessionWebSocketTask) async {
        // Ignore failures from a socket we already replaced.
        guard !isStopping, socket === task else { return }

        let reason = (error as NSError).localizedDescription
        updatesContinuation.yield(.disconnected(reason: reason))
        teardownSocket(closeCode: .abnormalClosure, reason: "transport")

        guard attempt < config.maximumReconnectAttempts else {
            updatesContinuation.yield(.failed("gave up after \(attempt) reconnect attempts: \(reason)"))
            isStopping = true
            return
        }
        attempt += 1
        // Exponential backoff with full jitter: 0.5, 1, 2, 4, 8, 16 s ceilings.
        let ceiling = min(pow(2.0, Double(attempt - 1)) * 0.5, 16.0)
        let delay = Double.random(in: 0...ceiling)
        log.notice("reconnecting in \(delay, format: .fixed(precision: 2))s (attempt \(self.attempt))")
        try? await Task.sleep(for: .seconds(delay))
        guard !isStopping else { return }
        connect()
    }
}

/// Lets exactly one caller through. Thread-safe, because URLSession invokes handlers on its own
/// queue.
nonisolated final class OneShotGate: Sendable {
    private let used = OSAllocatedUnfairLock(initialState: false)

    /// True the first time it is called, false every time after.
    func claim() -> Bool {
        used.withLock { used in
            defer { used = true }
            return !used
        }
    }
}
