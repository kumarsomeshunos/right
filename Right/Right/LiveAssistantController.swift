import AVFoundation
import Combine
import Foundation

/// Drives the OpenAI Realtime session: listens to system audio and shows the model's replies in
/// the overlay.
///
/// System audio only, and the microphone is never captured at all. On a call that means it
/// answers the other party and never reacts to the owner's own voice.
@MainActor
final class LiveAssistantController: ObservableObject {

    @Published private(set) var isListening = false

    /// One reply, from whichever path produced it.
    struct Answer: Identifiable {
        let id = UUID()
        let source: Source
        var text: String
        /// What the other party said, when the server transcribed it. Nil for screenshots, and
        /// briefly for a listen reply whose transcript has not arrived yet.
        var question: String?
        /// False while deltas are still arriving, so the next delta extends this reply rather
        /// than starting a new one.
        var isComplete: Bool

        enum Source {
            case listen, screenshot, personal

            var label: String {
                switch self {
                case .listen: return "heard"
                case .screenshot: return "screen"
                case .personal: return "personal"
                }
            }
        }
    }

    /// Replies in order, oldest first. Separate entries rather than one string, so the overlay
    /// can show where each reply ended and which path produced it.
    @Published private(set) var entries: [Answer] = []

    /// Transcripts that arrived before their reply began. Transcripts and replies both come in
    /// turn order, so they are paired first-in first-out.
    private var unpairedQuestions: [String] = []

    /// Flat text. Retained because the diagnostics poll its length to know when a reply landed.
    var answers: String {
        entries.map(\.text).joined(separator: "\n\n")
    }

    @Published private(set) var status: String?
    @Published private(set) var hasKey = false
    @Published private(set) var isAskingAboutScreen = false

    /// Which model answers audio. Changing it mid-session rebuilds the session — the model is
    /// fixed in the connection URL and cannot be changed by `session.update`.
    @Published private(set) var realtimeModel: RealtimeModel
    /// Which model answers screenshots. Takes effect on the next capture.
    @Published private(set) var visionModel: VisionModel

    /// Which output device to listen to. `nil` follows the system default.
    @Published private(set) var outputDeviceUID: String?

    /// Whether a heard question also triggers the slower lookup in the owner's notes.
    @Published private(set) var personalEnabled: Bool
    /// Whether the question is first rewritten into search queries. Better matches, but one more
    /// model call before the search starts.
    @Published private(set) var refinesQuery: Bool
    @Published private(set) var hasMemoryToken = false
    @Published private(set) var memoryHint: String?

    private var memory: MemoryClient?
    private var personalTasks: [UUID: Task<Void, Never>] = [:]
    private static let lookingUpStatus = "Checking your notes…"

    private var client: RealtimeClient?
    private var pump: Task<Void, Never>?
    private var sendTimer: Task<Void, Never>?
    private var instructionPush: Task<Void, Never>?
    private var silenceWatchdog: Task<Void, Never>?
    private var diagnosticsHeartbeat: Task<Void, Never>?

    private let tap = SystemAudioTap()
    private let queue = AudioQueue()

    private let defaults: OverlayStore
    let prompts: PromptSettings

    init(defaults: OverlayStore = UserDefaults.standard, prompts: PromptSettings? = nil) {
        self.defaults = defaults
        self.prompts = prompts ?? PromptSettings(defaults: defaults)

        let storedRealtime = defaults.object(forKey: Key.realtimeModel) as? String
        self.realtimeModel = storedRealtime.flatMap(RealtimeModel.init) ?? .fallback

        let storedVision = defaults.object(forKey: Key.visionModel) as? String
        self.visionModel = storedVision.flatMap(VisionModel.init) ?? .fallback

        self.outputDeviceUID = defaults.object(forKey: Key.outputDevice) as? String
        self.personalEnabled = defaults.object(forKey: Key.personalEnabled) as? Bool ?? true
        self.refinesQuery = defaults.object(forKey: Key.refinesQuery) as? Bool ?? true

        let storedMemoryToken = (try? OpenAIKeychain.read(account: OpenAIKeychain.memoryAccount)) ?? nil
        hasMemoryToken = storedMemoryToken != nil
        memoryHint = storedMemoryToken.flatMap(Self.hint(for:))

        let storedKey = (try? OpenAIKeychain.read()) ?? nil
        hasKey = storedKey != nil
        keyHint = storedKey.flatMap(Self.hint(for:))
    }

    /// Commits the edited prompts and, if a session is running, sends the new instructions to it.
    /// Nothing reaches the model until this is called — typing alone changes nothing.
    func savePrompts() {
        guard prompts.save() else { return }
        pushInstructions()
    }

    /// Switches a field to a saved preset and makes it live immediately — a preset is a complete,
    /// deliberate value, unlike a half-typed draft, so it does not wait for Save.
    func apply(_ preset: PromptSettings.Preset, to field: PromptSettings.Field) {
        prompts.apply(preset, to: field)
        pushInstructions()
    }

    /// Sends the current instructions to a running session. No-op when not listening.
    private func pushInstructions() {
        guard isListening, let client else { return }

        status = "Applying…"
        instructionPush?.cancel()
        instructionPush = Task { [weak self] in
            guard let self else { return }
            await client.updateInstructions(self.prompts.listenInstructions)
        }
    }

    private enum Key {
        static let realtimeModel = "assistant.realtimeModel"
        static let visionModel = "assistant.visionModel"
        static let outputDevice = "assistant.outputDevice"
        static let personalEnabled = "assistant.personalEnabled"
        static let refinesQuery = "assistant.refinesQuery"
    }

    // MARK: - Model choice

    func select(_ model: RealtimeModel) {
        guard model != realtimeModel else { return }
        realtimeModel = model
        defaults.set(model.rawValue, forKey: Key.realtimeModel)

        // The model lives in the websocket URL, so a running session has to be rebuilt.
        if isListening {
            stop()
            start()
        }
    }

    /// Picks the output device to tap. `nil` means follow the system default.
    ///
    /// The device is baked into the aggregate device at start, so a running session is rebuilt.
    func selectOutputDevice(_ uid: String?) {
        guard uid != outputDeviceUID else { return }
        outputDeviceUID = uid
        defaults.set(uid, forKey: Key.outputDevice)

        if isListening {
            stop()
            start()
        }
    }

    /// Output devices attached right now, for the menu.
    var availableOutputDevices: [AudioOutputDevice] { AudioDevices.outputs() }

    func select(_ model: VisionModel) {
        guard model != visionModel else { return }
        visionModel = model
        defaults.set(model.rawValue, forKey: Key.visionModel)
    }

    // MARK: - API key

    /// Last four characters of the stored key, or `nil` when none is stored.
    ///
    /// Enough to tell one key from another without putting the secret on screen. Safe here in a
    /// way it would not be elsewhere: the overlay is excluded from screen capture.
    @Published private(set) var keyHint: String?

    @discardableResult
    func saveKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            status = "Paste a key first."
            return false
        }

        do {
            try OpenAIKeychain.save(trimmed)
            hasKey = true
            keyHint = Self.hint(for: trimmed)
            status = "Key saved."
        } catch {
            status = "Could not save key: \(error)"
            return false
        }

        // The key is sent as the Authorization header when the socket opens, so a running
        // session is still using the old one until it is rebuilt.
        if isListening {
            stop()
            start()
        }
        return true
    }

    /// Removes the stored key. Stops listening first — without a key there is nothing to reconnect
    /// with, and a session left running would be using a credential the owner just revoked.
    func forgetKey() {
        if isListening { stop() }

        do {
            try OpenAIKeychain.delete()
            hasKey = false
            keyHint = nil
            status = "Key removed."
        } catch {
            status = "Could not remove key: \(error)"
        }
    }

    /// Internal rather than private so the masking can be tested without touching the Keychain.
    static func hint(for key: String) -> String? {
        guard key.count >= 4 else { return nil }
        return String(key.suffix(4))
    }

    // MARK: - Personal notes

    func setPersonalEnabled(_ enabled: Bool) {
        personalEnabled = enabled
        defaults.set(enabled, forKey: Key.personalEnabled)
        if enabled { warmUpMemory() }
    }

    func setRefinesQuery(_ enabled: Bool) {
        refinesQuery = enabled
        defaults.set(enabled, forKey: Key.refinesQuery)
    }

    @discardableResult
    func saveMemoryToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            status = "Paste a token first."
            return false
        }
        do {
            try OpenAIKeychain.save(trimmed, account: OpenAIKeychain.memoryAccount)
        } catch {
            status = "Could not save token: \(error)"
            return false
        }
        hasMemoryToken = true
        memoryHint = Self.hint(for: trimmed)
        memory = nil            // rebuilt with the new token on next use
        status = "Notes token saved."
        warmUpMemory()
        return true
    }

    func forgetMemoryToken() {
        cancelPersonalLookups()
        do {
            try OpenAIKeychain.delete(account: OpenAIKeychain.memoryAccount)
            hasMemoryToken = false
            memoryHint = nil
            memory = nil
            status = "Notes token removed."
        } catch {
            status = "Could not remove token: \(error)"
        }
    }

    private func memoryClient() -> MemoryClient? {
        if let memory { return memory }
        guard let token = (try? OpenAIKeychain.read(account: OpenAIKeychain.memoryAccount)) ?? nil
        else { return nil }
        let client = MemoryClient(token: token)
        memory = client
        return client
    }

    /// Opens the notes session before the first question, so that question does not pay for
    /// the handshake. A failure here is reported rather than discovered mid-call.
    private func warmUpMemory() {
        guard personalEnabled, let memory = memoryClient() else { return }
        Task {
            do { try await memory.warmUp() } catch {
                status = "Notes unreachable: \(error.localizedDescription)"
            }
        }
    }

    private func cancelPersonalLookups() {
        personalTasks.values.forEach { $0.cancel() }
        personalTasks.removeAll()
        if status == Self.lookingUpStatus { status = nil }
    }

    /// Runs in parallel with the fast reply and adds a second, personalised one beneath it.
    /// The fast reply is never touched.
    private func startPersonalLookup(for question: String) {
        // Continuous system audio produces plenty of fragments; a lookup costs real money.
        guard personalEnabled, question.split(separator: " ").count >= 3,
              let apiKey = (try? OpenAIKeychain.read()) ?? nil,
              let memory = memoryClient() else { return }

        let id = UUID()
        let refine = refinesQuery
        let model = visionModel.rawValue
        let instructions = prompts.listenInstructions
        status = Self.lookingUpStatus

        personalTasks[id] = Task { [weak self] in
            defer {
                self?.personalTasks[id] = nil
                if self?.personalTasks.isEmpty == true, self?.status == Self.lookingUpStatus {
                    self?.status = nil
                }
            }
            do {
                let queries = refine
                    ? try await PersonalAnswer.queries(for: question, apiKey: apiKey)
                    : [question]
                guard !queries.isEmpty else {
                    self?.status = "Nothing personal to look up."
                    return
                }

                let notes = try await withThrowingTaskGroup(of: String.self) { group in
                    for query in queries {
                        group.addTask { "Search “\(query)”:\n" + (try await memory.search(query)) }
                    }
                    var all: [String] = []
                    for try await result in group { all.append(result) }
                    return all.joined(separator: "\n\n")
                }

                let earlier = await self?.settledFastAnswer(for: question) ?? ""
                let answer = try await PersonalAnswer.compose(
                    question: question, earlier: earlier, notes: String(notes.prefix(8_000)),
                    apiKey: apiKey, model: model, instructions: instructions)
                guard !Task.isCancelled else { return }
                guard let answer else {
                    // Say so: silence here is indistinguishable from a lookup that never ran.
                    self?.status = "Notes had nothing to add."
                    return
                }
                self?.insertPersonal(answer, for: question)
            } catch is CancellationError {
                return
            } catch {
                self?.status = "Notes lookup failed: \(error.localizedDescription)"
            }
        }
    }

    /// The fast reply to `question` once it has finished streaming, so the personal part can
    /// continue it rather than repeat it. Gives up after a few seconds and uses what is there.
    private func settledFastAnswer(for question: String) async -> String {
        for _ in 0..<24 {
            guard let reply = entries.last(where: { $0.source == .listen && $0.question == question })
            else { return "" }
            if reply.isComplete { return reply.text }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return entries.last(where: { $0.source == .listen && $0.question == question })?.text ?? ""
    }

    /// Places the personal reply directly under the reply to the same question, falling back to
    /// the end if that reply is not there.
    private func insertPersonal(_ text: String, for question: String) {
        let entry = Answer(source: .personal, text: text, isComplete: true)
        if let i = entries.lastIndex(where: { $0.question == question }) {
            entries.insert(entry, at: i + 1)
        } else {
            entries.append(entry)
        }
    }

    // MARK: - Listening

    func toggle() {
        isListening ? stop() : start()
    }

    func start() {
        guard !isListening else { return }

        guard let key = (try? OpenAIKeychain.read()) ?? nil else {
            status = "Add an OpenAI API key first."
            return
        }

        queue.reset()
        cancelPersonalLookups()
        // Earlier replies stay: only Clear removes history. A reply left half-streamed by the
        // last session is closed so the new session starts its own rather than extending it.
        for i in entries.indices { entries[i].isComplete = true }
        unpairedQuestions.removeAll()
        warmUpMemory()
        status = "Connecting…"
        isListening = true

        var configuration = RealtimeClient.Configuration()
        configuration.model = realtimeModel.rawValue
        configuration.instructions = prompts.listenInstructions
        let client = RealtimeClient(apiKey: key, configuration: configuration)
        self.client = client

        do {
            try startTap()
        } catch {
            status = error.localizedDescription
            isListening = false
            self.client = nil
            return
        }

        // `updates` is an immutable `let` on the actor, so reading it needs no hop; and this
        // Task already runs on the main actor, where `apply` lives.
        pump = Task { [weak self] in
            for await update in client.updates {
                self?.apply(update)
            }
        }
        Task { await client.start() }

        startSending(to: client)
        startSilenceWatchdog()
        startDiagnosticsHeartbeat(for: client)
    }

    /// Writes live counters into `UserDefaults` once a second while listening.
    ///
    /// TEMPORARY DIAGNOSTIC. A session can connect and answer nothing for several unrelated
    /// reasons and none of them surface anywhere: no callbacks, callbacks with unusable buffer
    /// shapes, audio never reaching the socket, or the server rejecting the session. Every
    /// counter needed to tell those apart already exists; this just makes them readable.
    private func startDiagnosticsHeartbeat(for client: RealtimeClient) {
        diagnosticsHeartbeat?.cancel()
        diagnosticsHeartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.isListening else { return }
                let snapshot: [String: Any] = [
                    "tapCallbacks": self.tap.callbackCount,
                    "tapMismatches": self.tap.mismatchCount,
                    "appendsSent": await client.appendsSent,
                    "bytesSent": await client.bytesSent,
                    "chunksDropped": await client.chunksDropped,
                    "events": await client.recentEvents.suffix(20).joined(separator: " | "),
                    "status": self.status ?? "",
                    "entries": self.entries.count,
                ]
                self.defaults.set(snapshot, forKey: "diag.listen")
            }
        }
    }

    /// Reports a tap that started cleanly but is delivering nothing.
    ///
    /// Without this the overlay sits on "Listening…" forever while no audio is captured, which is
    /// indistinguishable from a quiet room. `callbackCount` is the only thing that separates "no
    /// permission" from "nobody is talking" — see the note on it in `SystemAudioTap`.
    private func startSilenceWatchdog() {
        silenceWatchdog?.cancel()
        silenceWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, self.isListening, self.tap.callbackCount == 0 else { return }
            self.status = AudioTapError.noAudioDelivered.localizedDescription
        }
    }

    func stop() {
        silenceWatchdog?.cancel(); silenceWatchdog = nil
        diagnosticsHeartbeat?.cancel(); diagnosticsHeartbeat = nil
        instructionPush?.cancel(); instructionPush = nil
        sendTimer?.cancel(); sendTimer = nil
        pump?.cancel(); pump = nil
        if let client { Task { await client.stop() } }
        client = nil

        tap.onAudio = nil
        tap.stop()
        queue.reset()
        cancelPersonalLookups()
        isListening = false
        status = nil
    }

    /// Raw server event types from the current session. A rejected `session.update` leaves the
    /// socket healthy and silent, which is indistinguishable from "nobody spoke" without this.
    func debugEvents() async -> [String] {
        guard let client else { return [] }
        return await client.recentEvents
    }

    /// Clears the answers on screen and the model's memory of the session.
    ///
    /// Deliberately narrow: prompts, loaded context, the API key, model choices and every
    /// appearance setting are untouched. Each of those is either expensive to recreate (a 40k
    /// context loaded through a file panel) or has its own control; sweeping them up in a button
    /// labelled "clear" would be a nasty surprise mid-call.
    func clearConversation() {
        cancelPersonalLookups()
        entries.removeAll()
        unpairedQuestions.removeAll()
        queue.reset()

        guard isListening, let client else {
            status = nil
            return
        }

        status = "Clearing…"
        Task { await client.restartSession() }
    }

    // MARK: - Screenshot

    /// Captures the screen and asks the model about it. Independent of the audio session — it
    /// works whether or not Listen is on, and needs only the API key.
    func askAboutScreen() {
        guard !isAskingAboutScreen else { return }
        guard let key = (try? OpenAIKeychain.read()) ?? nil else {
            status = "Add an OpenAI API key first."
            return
        }

        isAskingAboutScreen = true
        status = "Reading the screen…"

        Task {
            defer { isAskingAboutScreen = false }
            do {
                let jpeg = try await ScreenshotAnswer.capture()
                status = "Thinking…"
                let answer = try await ScreenshotAnswer.ask(
                    about: jpeg, apiKey: key, model: visionModel.rawValue,
                    prompt: prompts.screenshotInstructions)
                entries.append(Answer(source: .screenshot, text: answer, isComplete: true))
                status = nil
            } catch {
                status = error.localizedDescription
            }
        }
    }

    // MARK: - Audio

    /// Starts the tap and converts each buffer into the session's format.
    ///
    /// The encoder is owned by the closure, not the controller. `AVAudioConverter` is stateful
    /// and must persist across buffers, but only the one capture thread touches it — and that
    /// thread must never reach back into the main actor, which traps.
    private func startTap() throws {
        var encoder: PCM24kEncoder?
        let queue = self.queue

        tap.onAudio = { buffer, format in
            if encoder == nil { encoder = PCM24kEncoder(source: format) }
            guard let data = encoder?.encode(buffer) else { return }
            queue.append(data)
        }

        try tap.start(outputDeviceUID: outputDeviceUID)
    }

    /// Drains on a fixed cadence rather than per capture callback, so the socket sees steady
    /// chunks regardless of Core Audio's delivery schedule.
    private func startSending(to client: RealtimeClient) {
        sendTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let chunk = self.queue.drain() else { continue }
                client.send(pcm24kMonoInt16: chunk)
            }
        }
    }

    private func nextUnpairedQuestion() -> String? {
        unpairedQuestions.isEmpty ? nil : unpairedQuestions.removeFirst()
    }

    private func apply(_ update: RealtimeUpdate) {
        switch update {
        case .connected:
            status = "Listening…"
        case .textDelta(let delta):
            // Extend the reply in progress, or begin one.
            if let last = entries.lastIndex(where: { $0.source == .listen }),
               !entries[last].isComplete {
                entries[last].text += delta
            } else {
                entries.append(Answer(source: .listen, text: delta,
                                      question: nextUnpairedQuestion(), isComplete: false))
            }
            status = nil
        case .textCompleted(let text):
            // Deltas usually built the reply already; `done` repeats it whole. Only use it when
            // no deltas arrived.
            if let last = entries.lastIndex(where: { $0.source == .listen }),
               !entries[last].isComplete {
                if entries[last].text.isEmpty { entries[last].text = text }
                entries[last].isComplete = true
            } else if !text.isEmpty {
                entries.append(Answer(source: .listen, text: text,
                                      question: nextUnpairedQuestion(), isComplete: true))
            }
            status = nil
        case .heardUser(let transcript):
            let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty else { break }
            // The reply may already be streaming, since transcription finishes independently.
            if let i = entries.firstIndex(where: { $0.source == .listen && $0.question == nil }) {
                entries[i].question = heard
            } else {
                unpairedQuestions.append(heard)
            }
            startPersonalLookup(for: heard)
        case .instructionsApplied:
            let chars = prompts.context.count
            status = chars > 0
                ? "Context applied — \(chars) chars live"
                : "Prompt applied."
        case .serverError(let message):
            status = message
        case .disconnected(let reason):
            status = "Reconnecting — \(reason)"
        case .failed(let message):
            status = message
            stop()
        }
    }
}
