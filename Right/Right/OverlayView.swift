import SwiftUI

/// Callbacks the overlay needs from the window layer. Grouped into one struct rather than
/// passed as separate closures.
struct OverlayActions {
    var quit: () -> Void
    var currentSize: () -> CGSize
    var resize: (CGSize) -> Void
}

/// Content of the overlay.
///
/// Layout is a real vertical stack: a persistent top bar, then the text below it. The bar is
/// never hidden and the text never runs underneath it.
///
/// Opacity fades the backdrop and the text, but not the top bar's controls. Fading those would
/// make the slider and the click-through toggle unusable at the low end, which is exactly when
/// you most need them back.
struct OverlayView: View {

    @ObservedObject var state: OverlayState
    @ObservedObject var live: LiveAssistantController
    let actions: OverlayActions

    @State private var keyDraft = ""
    @State private var showsPromptEditor: Bool

    init(
        state: OverlayState,
        live: LiveAssistantController,
        actions: OverlayActions,
        showsPromptEditorInitially: Bool = false,
        showsKeyEditorInitially: Bool = false
    ) {
        self.state = state
        self.live = live
        self.actions = actions
        _showsPromptEditor = State(initialValue: showsPromptEditorInitially)
        _showsKeyEditor = State(initialValue: showsKeyEditorInitially)
    }

    @State private var editorField: PromptSettings.Field = .listen
    @State private var isNamingPreset = false
    @State private var presetName = ""
    @State private var showsKeyEditor = false
    /// The key editor serves two secrets: the OpenAI key, and the notes server's token.
    @State private var editsMemoryToken = false

    @State private var isHovering = false
    @State private var resizeStartSize: CGSize?

    /// The overlay is built from exactly two colours: a surface and the marks drawn on it.
    /// Inverting the theme swaps them, so every control follows without a second palette.
    private var surface: Color { state.isLightTheme ? .white : .black }
    private var ink: Color { state.isLightTheme ? .black : .white }

    /// The slider and resize grip are still hover-revealed. While click-through is on the window
    /// receives no mouse events at all, so hover can never fire and they would be unreachable.
    private var showsHoverChrome: Bool { isHovering && !state.isClickThrough }

    var body: some View {
        ZStack(alignment: .top) {
            WindowDragArea()
            backdrop
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                if showsPromptEditor {
                    promptEditor
                } else if showsKeyEditor || needsKey {
                    keyEntry
                } else if live.isListening || !live.answers.isEmpty {
                    answersView
                } else {
                    text
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            // Not while the editor is open: the slider is a bottom overlay and would cover
            // Save as… / Reset / Load file…, which are exactly what you are reaching for.
            // Opacity is not what anyone is adjusting mid-edit.
            if showsHoverChrome && !showsPromptEditor { opacityBar.padding(8) }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsHoverChrome { resizeGrip }
        }
        .animation(.easeInOut(duration: 0.12), value: showsHoverChrome)
        .animation(.easeInOut(duration: 0.12), value: state.isClickThrough)
        .onHover { isHovering = $0 }
    }

    // MARK: - Content

    /// Fades with the opacity control, so a low setting genuinely makes the overlay subtle.
    private var backdrop: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(surface.opacity(0.78))
            .opacity(state.opacity)
    }

    private var text: some View {
        Text(state.text)
            .font(.system(size: state.fontSize, weight: .medium, design: .rounded))
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .opacity(state.opacity)
            .allowsHitTesting(false)   // let drags on the idle text reach WindowDragArea
    }

    // MARK: - Top bar

    /// Always present, at full opacity. Each control carries its own dark background rather than
    /// relying on the backdrop — at a low opacity setting the desktop shows through, and white
    /// glyphs on a pale wallpaper would be unreadable.
    private var topBar: some View {
        HStack(spacing: 5) {
            listenButton
            screenshotButton
            promptButton
            if live.prompts.hasUnsavedChanges { saveButton }
            modelMenu
            clickThroughButton
            personalToggle
            Spacer(minLength: 4)
            quitButton
        }
        .padding(.horizontal, 8)
        .padding(.top, 7)
        .padding(.bottom, 7)
    }

    private var clickThroughButton: some View {
        Button {
            state.toggleClickThrough()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: state.isClickThrough
                      ? "hand.raised.slash.fill" : "hand.raised.fill")
                    .font(.system(size: 9))

                if state.isClickThrough {
                    Text("Pass-through")
                        .font(.system(size: 9, weight: .medium))
                }

                // While clicks pass through, this button cannot be clicked either. The shortcut
                // is the only way back, so it is shown exactly when it is needed.
                if state.isClickThrough {
                    Text("⌥⌘T")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .opacity(0.75)
                }
            }
            .foregroundStyle(ink.opacity(0.92))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(surface.opacity(0.72)))
            .overlay(Capsule().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help("Toggle click-through (⌥⌘T)")
        .fixedSize()
    }

    /// Shown unprompted when there is no key at all — without one nothing in the app works.
    private var needsKey: Bool {
        !live.hasKey && isHovering
    }

    /// Starts and stops the assistant. On means the chosen output device is tapped and the model
    /// answers what it hears. The microphone is never captured.
    private var listenButton: some View {
        Button {
            live.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: live.isListening ? "waveform.badge.mic" : "waveform")
                    .font(.system(size: 9))
                Text(live.isListening ? "Listening" : "Listen")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(ink.opacity(0.92))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(
                live.isListening ? Color.blue.opacity(0.85) : surface.opacity(0.72)))
            .overlay(Capsule().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help("Listen to system audio — the call, not your voice — and answer it (⌥⌘L)")
        .fixedSize()
    }

    /// One menu for both models. Two separate pickers would not fit the top bar at its minimum
    /// width, and the costs are what actually drive the choice — so they are shown inline rather
    /// than left for the user to look up.
    private var modelMenu: some View {
        Menu {
            Section("Listening — OpenAI's tier") {
                ForEach(RealtimeModel.allCases) { model in
                    Button {
                        live.select(model)
                    } label: {
                        Label(
                            "\(model.label)  ·  \(model.tier)  ·  \(model.estimatedCost)  ·  \(model.price)",
                            systemImage: live.realtimeModel == model ? "checkmark" : ""
                        )
                    }
                }
            }

            Section("Screenshot — OpenAI's tier") {
                ForEach(VisionModel.allCases) { model in
                    Button {
                        live.select(model)
                    } label: {
                        Label(
                            "\(model.label)  ·  \(model.tier)  ·  \(model.estimatedCost)  ·  \(model.price)",
                            systemImage: live.visionModel == model ? "checkmark" : ""
                        )
                    }
                }
            }

            Divider()

            Section("Listen to") {
                Button {
                    live.selectOutputDevice(nil)
                } label: {
                    Label(
                        "System default",
                        systemImage: live.outputDeviceUID == nil ? "checkmark" : ""
                    )
                }

                // Rebuilt each time the menu opens, so a headset plugged in mid-session appears
                // without restarting the app.
                ForEach(live.availableOutputDevices) { device in
                    Button {
                        live.selectOutputDevice(device.id)
                    } label: {
                        Label(
                            device.name,
                            systemImage: live.outputDeviceUID == device.id ? "checkmark" : ""
                        )
                    }
                }
            }

            Divider()

            Section("OpenAI key") {
                Button(live.hasKey ? "Replace key…" : "Add key…") {
                    showsPromptEditor = false
                    editsMemoryToken = false
                    showsKeyEditor = true
                    keyDraft = ""
                }

                if let hint = live.keyHint {
                    Text("Stored key ends ···\(hint)")
                }
            }

            Divider()

            Section("Personal notes") {
                Toggle("Add a personal answer", isOn: Binding(
                    get: { live.personalEnabled },
                    set: { live.setPersonalEnabled($0) }))

                Toggle("Refine the search first (better, ~2–3 s slower)", isOn: Binding(
                    get: { live.refinesQuery },
                    set: { live.setRefinesQuery($0) }))

                Button(live.hasMemoryToken ? "Replace notes token…" : "Add notes token…") {
                    showsPromptEditor = false
                    editsMemoryToken = true
                    showsKeyEditor = true
                    keyDraft = ""
                }

                if let hint = live.memoryHint {
                    Text("Stored token ends ···\(hint)")
                }
            }

            Divider()

            // Without this, a tier word sitting beside a computed "≈$0.03/shot" borrows that
            // figure's air of measurement. OpenAI publishes no accuracy benchmark for any of
            // these models; the tiers are their marketing words, quoted.
            Text("Tiers are OpenAI's own wording, not measured accuracy.")
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 9))
                .foregroundStyle(ink.opacity(0.9))
                .frame(width: 20, height: 18)
                .background(Capsule().fill(surface.opacity(0.72)))
                .overlay(Capsule().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose the models and which output device to listen to")
    }

    /// Clears the answers and the model's memory of the session. Named for its scope: it does
    /// not touch prompts, context, the API key, models or appearance, which is why it needs no
    /// confirmation.
    private var clearButton: some View {
        Button {
            live.clearConversation()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "eraser")
                    .font(.system(size: 8))
                Text("Clear")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(ink.opacity(0.7))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(ink.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(live.answers.isEmpty && !live.isListening)
        .help("Clear the answers and forget what has been heard — prompts, context and key are untouched (⌥⌘K)")
    }

    /// Commits edited prompts and context. Appears only when something is unsaved, so the top
    /// bar stays quiet the rest of the time.
    private var saveButton: some View {
        Button {
            live.savePrompts()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 9))
                Text("Save")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.orange.opacity(0.9)))
        }
        .buttonStyle(.plain)
        .help("Save the edited prompts and context")
        .fixedSize()
    }

    /// Shows the prompt and context editor. Hidden by default — it is configuration, not
    /// something to look at during a call — but always one click away.
    private var promptButton: some View {
        Button {
            showsPromptEditor.toggle()
        } label: {
            Image(systemName: showsPromptEditor ? "text.badge.checkmark" : "text.alignleft")
                .font(.system(size: 9))
                .foregroundStyle(ink.opacity(0.9))
                .frame(width: 20, height: 18)
                .background(Capsule().fill(
                    showsPromptEditor ? Color.blue.opacity(0.85) : surface.opacity(0.72)))
                .overlay(Capsule().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
                // Green when saved context is live; amber when edits are pending.
                .overlay(alignment: .topTrailing) {
                    if live.prompts.hasUnsavedChanges {
                        Circle().fill(Color.orange).frame(width: 5, height: 5).offset(x: 1, y: -1)
                    } else if !live.prompts.context.isEmpty {
                        Circle().fill(Color.green).frame(width: 5, height: 5).offset(x: 1, y: -1)
                    }
                }
        }
        .buttonStyle(.plain)
        .help("Edit the prompts and load context")
    }

    /// Editable prompts plus the context sent with them.
    ///
    /// Everything here persists as it is typed and applies to the next request — a running
    /// session keeps the instructions it started with, because the Realtime API fixes them at
    /// session setup.
    private var promptEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: $editorField) {
                ForEach(PromptSettings.Field.allCases) { field in
                    Text(field.label).tag(field)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextEditor(
                text: Binding(
                    get: { live.prompts.value(for: editorField) },
                    set: { live.prompts.set(editorField, to: $0) }
                )
            )
            .font(.system(size: max(10, state.fontSize - 2), design: .monospaced))
            .foregroundStyle(ink)
            .scrollContentBackground(.hidden)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(ink.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(ink.opacity(0.15), lineWidth: 0.5)
            )

            presetRow

            HStack(spacing: 8) {
                if editorField == .context {
                    Button("Load file…") { live.prompts.loadContextFromFile() }
                        .font(.system(size: 10))
                        .fixedSize()
                }

                Button(isNamingPreset ? "Cancel" : "Save as…") {
                    isNamingPreset.toggle()
                    presetName = ""
                }
                .font(.system(size: 10))
                // Buttons keep their full width at any window size; the status text is what
                // gives way. Without this a narrow window truncates them to "Save a…".
                .fixedSize()

                Button("Reset") { live.prompts.reset(editorField) }
                    .font(.system(size: 10))
                    .fixedSize()

                if live.prompts.hasUnsavedChanges {
                    Button("Revert") { live.prompts.resetDrafts() }
                        .font(.system(size: 10))
                        .fixedSize()
                }

                Spacer(minLength: 0)

                Text(editorStatus)
                    .font(.system(size: 9))
                    .foregroundStyle(ink.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    /// Saved presets for the field being edited. Clicking one makes it live; the ✕ deletes it.
    @ViewBuilder
    private var presetRow: some View {
        if isNamingPreset {
            HStack(spacing: 6) {
                TextField("Preset name", text: $presetName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10))
                    .onSubmit { commitPreset() }

                Button("Save") { commitPreset() }
                    .font(.system(size: 10))
                    .disabled(presetName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else if !live.prompts.presets(for: editorField).isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(live.prompts.presets(for: editorField)) { preset in
                        presetChip(preset)
                    }
                }
                .padding(.vertical, 1)
            }
            .scrollIndicators(.never)
            .frame(height: 22)
        }
    }

    private func presetChip(_ preset: PromptSettings.Preset) -> some View {
        let isActive = live.prompts.activePreset(for: editorField)?.id == preset.id

        return HStack(spacing: 3) {
            Button {
                live.apply(preset, to: editorField)
            } label: {
                Text(preset.name)
                    .font(.system(size: 9, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.white : ink.opacity(0.8))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)

            Button {
                live.prompts.deletePreset(preset, from: editorField)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 6, weight: .bold))
                    .foregroundStyle(isActive ? Color.white.opacity(0.8) : ink.opacity(0.45))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule().fill(isActive ? Color.blue.opacity(0.85) : ink.opacity(0.09)))
    }

    /// Saves the pasted key and closes the editor, clearing the field either way so the secret
    /// does not linger in view state.
    private func commitKey() {
        let saved = editsMemoryToken ? live.saveMemoryToken(keyDraft) : live.saveKey(keyDraft)
        if saved {
            showsKeyEditor = false
            editsMemoryToken = false
        }
        keyDraft = ""
    }

    private func commitPreset() {
        if live.prompts.savePreset(named: presetName, for: editorField) {
            isNamingPreset = false
            presetName = ""
        }
    }

    private var editorStatus: String {
        if let notice = live.prompts.notice { return notice }

        let count = live.prompts.value(for: editorField).count

        if live.prompts.hasUnsavedChanges(in: editorField) {
            return "\(count) chars · unsaved — press Save"
        }

        switch editorField {
        case .context:
            let source = live.prompts.draftContextSource.map { "\($0) · " } ?? ""
            return "\(source)\(count)/\(PromptSettings.contextLimit) chars · saved"
        case .listen:
            return live.isListening ? "\(count) chars · live" : "\(count) chars · saved"
        case .screenshot:
            return "\(count) chars · saved"
        }
    }

    /// One-click off switch for the notes lookup (the same setting as the settings menu). Lit
    /// while personal answers are on.
    private var personalToggle: some View {
        Button {
            live.setPersonalEnabled(!live.personalEnabled)
        } label: {
            Image(systemName: live.personalEnabled ? "person.text.rectangle.fill" : "person.text.rectangle")
                .font(.system(size: 9))
                .foregroundStyle(ink.opacity(live.personalEnabled ? 0.92 : 0.5))
                .frame(width: 20, height: 18)
                .background(Capsule().fill(surface.opacity(0.72)))
                .overlay(Capsule().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(live.personalEnabled
              ? "Personal answers from your notes: on. Click to turn off."
              : "Personal answers from your notes: off. Click to turn on.")
        .accessibilityLabel(live.personalEnabled ? "Personal answers on" : "Personal answers off")
    }

    /// Captures the screen and asks the model about it. Works independently of Listen.
    private var screenshotButton: some View {
        Button {
            live.askAboutScreen()
        } label: {
            Image(systemName: live.isAskingAboutScreen ? "hourglass" : "camera.viewfinder")
                .font(.system(size: 9))
                .foregroundStyle(ink.opacity(0.9))
                .frame(width: 20, height: 18)
                .background(Capsule().fill(
                    live.isAskingAboutScreen ? Color.blue.opacity(0.85) : surface.opacity(0.72)))
                .overlay(Capsule().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(live.isAskingAboutScreen)
        .help("Screenshot the screen and answer what is on it (⌥⌘S)")
    }

    /// The model's answers. Each new reply scrolls to the top of the window; history stays above.
    private var answersView: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Unconditional, not `if let status`: status goes nil the moment an answer arrives,
            // so anything gated on it would disappear exactly when it is wanted. Always drawing
            // the row also stops the answer text jumping as status toggles.
            HStack(spacing: 6) {
                Text(live.status ?? "")
                    .font(.system(size: 9))
                    .foregroundStyle(ink.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                clearButton
            }

            GeometryReader { viewport in
            ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: `scrollTo` places a row using estimated heights for rows it has not
                // laid out, so with a longer history the newest reply stopped short of the top
                // (measured 109 pt low on the fourth question). The history is only text.
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(live.entries) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            if let question = entry.question {
                                Text(question)
                                    .font(.system(size: max(state.fontSize - 2, 9), design: .rounded))
                                    .italic()
                                    .foregroundStyle(ink.opacity(0.55))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }

                            Text(entry.text)
                                .font(.system(size: state.fontSize, design: .rounded))
                                .foregroundStyle(ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)

                            // A rule under each reply, so a run of answers reads as separate
                            // ones rather than a wall of text. Labelled, because the Listen and
                            // screenshot paths write into the same view but are different
                            // conversations.
                            if entry.id != live.entries.last?.id || entry.isComplete {
                                HStack(spacing: 5) {
                                    Text(entry.source.label)
                                        .font(.system(size: 8, weight: .medium))
                                        .foregroundStyle(ink.opacity(0.4))
                                    Rectangle()
                                        .fill(ink.opacity(0.15))
                                        .frame(height: 0.5)
                                }
                                .padding(.top, 1)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Room below the newest reply, so that even a short one can be scrolled up until
                // its first line touches the top of the window.
                Color.clear.frame(height: viewport.size.height)
            }
            .scrollIndicators(.never)
            // When a new reply begins, put its first line at the top of the window. Earlier
            // replies stay above it, a scroll away. It does not follow the text as it streams,
            // and a personal reply (a continuation) does not move the view at all.
            .onChange(of: live.entries.last(where: { $0.source != .personal })?.id) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
            }
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .opacity(state.opacity)
    }

    /// Enter or replace the stored key. Written straight to the Keychain; the key itself is never
    /// read back into the field, so replacing means pasting a new one rather than editing in place.
    private var keyEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(editsMemoryToken ? "Notes server token" : "OpenAI API key")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(ink.opacity(0.8))

                if let hint = editsMemoryToken ? live.memoryHint : live.keyHint {
                    // Enough to tell one key from another without showing the secret.
                    Text("ending ···\(hint)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(ink.opacity(0.45))
                }

                Spacer(minLength: 0)

                if showsKeyEditor {
                    Button("Done") {
                        showsKeyEditor = false
                        keyDraft = ""
                        editsMemoryToken = false
                    }
                    .font(.system(size: 10))
                    .fixedSize()
                }
            }

            HStack(spacing: 6) {
                SecureField(
                    (editsMemoryToken ? live.hasMemoryToken : live.hasKey)
                        ? "Paste a new \(editsMemoryToken ? "token" : "key") to replace"
                        : (editsMemoryToken ? "Bearer token" : "sk-…"),
                    text: $keyDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10, design: .monospaced))
                    .onSubmit { commitKey() }

                Button("Save") { commitKey() }
                    .font(.system(size: 10))
                    .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .fixedSize()

                if editsMemoryToken ? live.hasMemoryToken : live.hasKey {
                    Button("Remove") {
                        if editsMemoryToken { live.forgetMemoryToken() } else { live.forgetKey() }
                    }
                        .font(.system(size: 10))
                        .fixedSize()
                }
            }

            if let status = live.status {
                Text(status)
                    .font(.system(size: 9))
                    .foregroundStyle(ink.opacity(0.6))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var quitButton: some View {
        Button(action: actions.quit) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(ink.opacity(0.92))
                .frame(width: 16, height: 16)
                .background(Circle().fill(surface.opacity(0.72)))
                .overlay(Circle().strokeBorder(ink.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help("Quit Right (⌥⌘Q)")
    }

    // MARK: - Hover chrome

    private var opacityBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 10))
                .foregroundStyle(ink.opacity(0.75))

            Slider(
                value: Binding(get: { state.opacity }, set: { state.setOpacity($0) }),
                in: OverlayState.minimumOpacity...OverlayState.maximumOpacity
            )
            .controlSize(.mini)
            .tint(ink.opacity(0.85))

            Text("\(Int((state.opacity * 100).rounded()))%")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(ink.opacity(0.75))
                .frame(width: 30, alignment: .trailing)

            Button {
                state.toggleTheme()
            } label: {
                Image(systemName: state.isLightTheme ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(ink.opacity(0.75))
            }
            .buttonStyle(.plain)
            .help(state.isLightTheme ? "Switch to dark" : "Switch to light")

            Button {
                state.adjustFontSize(by: -OverlayState.fontSizeStep)
            } label: {
                Image(systemName: "textformat.size.smaller")
                    .font(.system(size: 10))
                    .foregroundStyle(ink.opacity(0.75))
            }
            .buttonStyle(.plain)
            .help("Smaller text (⌥⌘[)")

            Button {
                state.adjustFontSize(by: OverlayState.fontSizeStep)
            } label: {
                Image(systemName: "textformat.size.larger")
                    .font(.system(size: 10))
                    .foregroundStyle(ink.opacity(0.75))
            }
            .buttonStyle(.plain)
            .help("Larger text (⌥⌘])")

            if let warning = state.hotkeyWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .help(warning)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(surface.opacity(0.92))
        )
    }

    /// Visible handle for resizing. The borderless panel also has `.resizable` edges, but a
    /// borderless window gives no visual cue that they are draggable.
    private var resizeGrip: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(ink.opacity(0.55))
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .gesture(
                // .global is the window's space. The window's top-left stays fixed while
                // resizing, so that space does not move under the cursor mid-drag.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = resizeStartSize ?? actions.currentSize()
                        if resizeStartSize == nil { resizeStartSize = start }
                        actions.resize(
                            CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            )
                        )
                    }
                    .onEnded { _ in resizeStartSize = nil }
            )
    }
}

/// Makes the empty parts of the overlay drag the window.
///
/// `isMovableByWindowBackground` alone does nothing here: `NSHostingView` reports
/// `mouseDownCanMoveWindow == false`, so AppKit never treats SwiftUI-drawn areas as background.
/// This view sits behind the content and is the one thing that says "a drag here moves the
/// window". Controls above it still get their clicks first.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}
