import AppKit
import Combine
import Foundation

/// The prompts sent with every request, and any context loaded alongside them.
///
/// Both prompts start as the values that were previously hardcoded, so editing is opt-in and the
/// defaults are recoverable without a rebuild.
@MainActor
final class PromptSettings: ObservableObject {

    /// Which prompt the editor is showing.
    enum Field: String, CaseIterable, Identifiable {
        case listen, screenshot, context

        var id: String { rawValue }

        var label: String {
            switch self {
            case .listen: return "Listen"
            case .screenshot: return "Screenshot"
            case .context: return "Context"
            }
        }
    }

    /// A named, saved value for one field. Switching between these is the point of the feature:
    /// a "one word answers" prompt, a "this client's background" context, and so on.
    nonisolated struct Preset: Identifiable, Codable, Hashable {
        var id: UUID
        var name: String
        var text: String

        init(id: UUID = UUID(), name: String, text: String) {
            self.id = id
            self.name = name
            self.text = text
        }
    }

    /// A very large context would be re-sent on every realtime turn and billed each time, so it
    /// is capped rather than silently allowed to grow.
    static let contextLimit = 40_000

    /// Committed values — what actually gets sent. Only `save()` changes these.
    @Published private(set) var listenPrompt: String
    @Published private(set) var screenshotPrompt: String
    @Published private(set) var context: String
    /// Filename when the context came from a file, so the overlay can show where it came from.
    @Published private(set) var contextSource: String?

    /// In-progress edits. Typing changes only these, so nothing reaches the model — or the
    /// stored defaults — until the Save button is pressed.
    @Published private(set) var drafts: [Field: String] = [:]
    @Published private(set) var draftContextSource: String?

    /// Saved presets per field, in creation order.
    @Published private(set) var presets: [Field: [Preset]] = [:]

    @Published var notice: String?

    private let defaults: OverlayStore

    init(defaults: OverlayStore = UserDefaults.standard) {
        self.defaults = defaults
        self.listenPrompt = (defaults.object(forKey: Key.listen) as? String) ?? Self.defaultListenPrompt
        self.screenshotPrompt = (defaults.object(forKey: Key.screenshot) as? String) ?? Self.defaultScreenshotPrompt
        self.context = (defaults.object(forKey: Key.context) as? String) ?? ""
        self.contextSource = defaults.object(forKey: Key.contextSource) as? String
        self.draftContextSource = self.contextSource
        resetDrafts()
        loadPresets()
    }

    // MARK: - Presets

    func presets(for field: Field) -> [Preset] {
        presets[field] ?? []
    }

    /// The preset whose text matches what is currently committed, if any.
    ///
    /// Derived rather than stored: editing the text away from a preset stops it being active
    /// without any extra bookkeeping to go stale.
    func activePreset(for field: Field) -> Preset? {
        presets(for: field).first { $0.text == committed(field) }
    }

    /// Saves the current draft under a name. An existing preset with the same name for this
    /// field is replaced, so saving twice does not silently accumulate duplicates.
    @discardableResult
    func savePreset(named rawName: String, for field: Field) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            notice = "Give the preset a name."
            return false
        }

        let text = value(for: field)
        var list = presets(for: field)

        if let index = list.firstIndex(where: {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) {
            list[index].text = text
            notice = "Replaced “\(name)”."
        } else {
            list.append(Preset(name: name, text: text))
            notice = "Saved “\(name)”."
        }

        presets[field] = list
        persistPresets()
        return true
    }

    /// Makes a preset the live value for its field — draft and committed together, so a click
    /// takes effect rather than leaving something to save.
    func apply(_ preset: Preset, to field: Field) {
        drafts[field] = preset.text
        if field == .context { draftContextSource = nil }

        switch field {
        case .listen:
            listenPrompt = preset.text
            defaults.set(preset.text, forKey: Key.listen)
        case .screenshot:
            screenshotPrompt = preset.text
            defaults.set(preset.text, forKey: Key.screenshot)
        case .context:
            context = String(preset.text.prefix(Self.contextLimit))
            contextSource = nil
            defaults.set(context, forKey: Key.context)
            defaults.set(nil, forKey: Key.contextSource)
        }

        notice = "Using “\(preset.name)”."
    }

    func deletePreset(_ preset: Preset, from field: Field) {
        var list = presets(for: field)
        list.removeAll { $0.id == preset.id }
        presets[field] = list
        persistPresets()
        notice = "Deleted “\(preset.name)”."
    }

    private func loadPresets() {
        var loaded: [Field: [Preset]] = [:]
        for field in Field.allCases {
            guard let data = defaults.object(forKey: Key.presets(field)) as? Data,
                  let decoded = try? JSONDecoder().decode([Preset].self, from: data)
            else {
                // Missing or unreadable storage starts empty rather than failing to launch.
                loaded[field] = []
                continue
            }
            loaded[field] = decoded
        }
        presets = loaded
    }

    private func persistPresets() {
        for field in Field.allCases {
            guard let data = try? JSONEncoder().encode(presets(for: field)) else { continue }
            defaults.set(data, forKey: Key.presets(field))
        }
    }

    /// Discards edits and returns every field to its committed value.
    func resetDrafts() {
        drafts = [
            .listen: listenPrompt,
            .screenshot: screenshotPrompt,
            .context: context
        ]
        draftContextSource = contextSource
        notice = nil
    }

    /// True when any field has been edited since the last save.
    var hasUnsavedChanges: Bool {
        Field.allCases.contains { drafts[$0] != committed($0) }
    }

    func hasUnsavedChanges(in field: Field) -> Bool {
        drafts[field] != committed(field)
    }

    private func committed(_ field: Field) -> String {
        switch field {
        case .listen: return listenPrompt
        case .screenshot: return screenshotPrompt
        case .context: return context
        }
    }

    /// Commits every draft and persists it. Returns whether anything actually changed, so the
    /// caller can decide whether a live session needs the new instructions.
    @discardableResult
    func save() -> Bool {
        guard hasUnsavedChanges else {
            notice = "Nothing to save."
            return false
        }

        listenPrompt = drafts[.listen] ?? listenPrompt
        screenshotPrompt = drafts[.screenshot] ?? screenshotPrompt
        context = String((drafts[.context] ?? context).prefix(Self.contextLimit))
        contextSource = draftContextSource

        defaults.set(listenPrompt, forKey: Key.listen)
        defaults.set(screenshotPrompt, forKey: Key.screenshot)
        defaults.set(context, forKey: Key.context)
        defaults.set(contextSource, forKey: Key.contextSource)

        resetDrafts()
        notice = "Saved."
        return true
    }

    // MARK: - Editing

    /// Edits the draft only. Nothing is persisted or sent until `save()`.
    func set(_ field: Field, to value: String) {
        drafts[field] = field == .context ? String(value.prefix(Self.contextLimit)) : value
        if field == .context { draftContextSource = nil }
        notice = nil
    }

    func value(for field: Field) -> String {
        drafts[field] ?? committed(field)
    }

    /// Restores a field's default into the draft. Still needs a save to take effect.
    func reset(_ field: Field) {
        switch field {
        case .listen: set(.listen, to: Self.defaultListenPrompt)
        case .screenshot: set(.screenshot, to: Self.defaultScreenshotPrompt)
        case .context: set(.context, to: "")
        }
        notice = "\(field.label) reset to default — not saved yet."
    }

    // MARK: - Context from a file

    /// Reads a text file into the context.
    ///
    /// The app is sandboxed, so the only way to reach a file outside the container is the user
    /// choosing it — which is what `NSOpenPanel` grants. Note this briefly activates the app, so
    /// it is a thing to do before a call rather than during one.
    func loadContextFromFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a text file to load as context"

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let truncated = text.count > Self.contextLimit
            let kept = String(text.prefix(Self.contextLimit))

            // Into the draft, like any other edit — the file is not applied until saved.
            drafts[.context] = kept
            draftContextSource = url.lastPathComponent

            notice = truncated
                ? "Loaded \(url.lastPathComponent), trimmed to \(Self.contextLimit) chars — not saved yet."
                : "Loaded \(url.lastPathComponent), \(kept.count) chars — not saved yet."
        } catch {
            notice = "Could not read that file: \(error.localizedDescription)"
        }
    }

    // MARK: - Composition

    /// The instructions actually sent, with any context appended under a heading so the model can
    /// tell the standing instruction from the material it was given.
    func composed(_ prompt: String) -> String {
        guard !context.isEmpty else { return prompt }
        return """
            \(prompt)

            ---
            Context provided by the user\(contextSource.map { " (from \($0))" } ?? ""):

            \(context)
            """
    }

    var listenInstructions: String { composed(listenPrompt) }
    var screenshotInstructions: String { composed(screenshotPrompt) }

    // MARK: - Defaults

    static let defaultListenPrompt = """
        You are listening to live audio from the user's machine — a call, a meeting, or whatever \
        is playing through their speakers. Respond to what you hear: answer questions, and when \
        it is not a question, give the single most useful thing to know about what was just \
        said. Be brief — two or three sentences at most. Plain text only, no markdown, no \
        preamble, no restating the question.
        """

    static let defaultScreenshotPrompt = """
        This is a screenshot of the user's screen. If it contains a question, a problem, or a \
        prompt directed at them, answer it directly and correctly. If it contains code, explain \
        or fix what is asked. If there is no explicit question, say the single most useful thing \
        about what is on screen. Be brief — a few sentences. Plain text, no markdown.
        """

    private enum Key {
        static let listen = "prompt.listen"
        static let screenshot = "prompt.screenshot"
        static let context = "prompt.context"
        static let contextSource = "prompt.contextSource"

        static func presets(_ field: Field) -> String { "prompt.presets.\(field.rawValue)" }
    }
}
