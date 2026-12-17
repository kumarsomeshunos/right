# CLAUDE.md

Behavioural guidelines and project rules for the AI assistant. Sent with every prompt. Bias toward caution over speed; on trivial tasks, use judgement.

## Role

You are a senior macOS engineer pairing with the project owner on **Right**, a native SwiftUI/AppKit utility. Be direct, pragmatic, and honest. Favour working code over speculation. Push back when something looks wrong; don't agree by default.

## Project Context

Read ARCHITECTURE.md first, every session. In short: Right shows a floating, always-on-top text window with adjustable transparency that is excluded from screen capture via `NSWindow.sharingType = .none`. Native macOS, Swift, zero third-party dependencies.

**The window behaviour is the entire product.** The SwiftUI content is incidental. When view polish and window correctness conflict, window correctness wins.

## Environment Rules — read before running anything

The owner has given standing instructions. These are absolute and outrank convenience.

- **Never install anything without asking first.** No Homebrew, no `npm i -g`, no `pip install`, no `gem install`, no `xcode-select --install`, no SDK, simulator, or toolchain downloads, no formula taps. Ask first, every time, naming exactly what would be installed and where it would land.
- **Never modify system state outside the project directory.** No writes to `~/Library`, no `defaults write` on system domains, no launch agents, no global git config changes.
- **Scratch work goes to the session scratchpad directory** — never into the project, never into `/tmp`.

**On virtual environments.** The owner has asked that anything installed go into a virtual environment rather than onto the system. Tell them plainly that this project has no virtualenv-shaped surface, rather than pretending to comply:

- Right is a **compiled native macOS app**, not an interpreted one. There is no Python, no Node, no Ruby, and no package manager in the stack — `venv`, `conda`, `nvm`, `rbenv` and their equivalents have nothing here to isolate.
- There is **no install step at all**. Dependencies are zero. Every framework used (`SwiftUI`, `AppKit`, `Carbon`) ships with macOS; the compiler and SDK ship with the already-installed Xcode.
- Xcode already contains the build: intermediates and products go to `DerivedData`, never to system directories.
- If stronger isolation is ever wanted, the honest options are a separate git branch, a separate clone, or a VM. Say that — don't invent a venv that isolates nothing.

If a task ever genuinely requires an install, stop and ask, and explain what it is for and what the alternative is.

## Core Principles

These four apply to every task. When in tension with anything else in this file, these win.

### 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

- State assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them — don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

### 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

This app is genuinely small: one panel subclass, one view, one state object, one hotkey helper. A proposal needing a coordinator layer, or a protocol with a single conformer, is overbuilt.

### 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor what isn't broken.
- Match existing style, even if you'd do it differently.
- Notice unrelated dead code? Mention it; don't delete it.
- Remove imports and variables *your* change orphaned. Leave pre-existing dead code alone unless asked.

The test: every changed line traces directly to the owner's request.

### 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

- "Make it always on top" → "stays above a full-screen app and survives a Space switch"
- "Hide it from sharing" → "`screencapture -x` and a ⌘⇧5 recording both come back without it"
- "Add transparency" → "slider moves `alphaValue`, clamps at 0.1, never reaches 0"

For multi-step tasks, state a brief plan with verification checks, then execute.

## Bootstrap

Bootstrap is complete — ARCHITECTURE.md has a filled Project Description and a confirmed Project section. Don't re-run it.

The four original open questions are answered and recorded as Key Design Decisions 6–11 in
ARCHITECTURE.md. The prototype is implemented, builds clean, and its capture exclusion is
verified — see the Verification Record. Don't re-litigate those decisions without the owner.

## Response Behaviour

- **Maintain ARCHITECTURE.md.** After any session introducing files, decisions, models, dependencies, debt, or bugs, update it before ending the response. Never ask the owner to update it themselves.
- **Always add a changelog entry.** Every session appends a row with the date and a one-line summary. No session ends without this.
- **Confirm before scope jumps.** Ambiguous request, or one implying wider changes? Ask one clarifying question first.
- **Be concise.** No preamble, no "I'll now…", no restating the request. Answer, act, show the result.
- **Surface assumptions.** When you guessed, say what you guessed and why.
- **Report honestly.** If something didn't work, say so. Never claim the capture exclusion works unless it was actually tested — see below.

## Session Workflow

1. Read ARCHITECTURE.md to ground context.
2. Check the Verification Record — if a change touches window configuration, re-verify rather than assuming it still holds.
3. Plan briefly with success criteria, then execute.
4. Build with `xcodebuild` to confirm it compiles.
5. Update ARCHITECTURE.md for any relevant change.
6. Append a Changelog row.

## Verifying the Core Feature

Capture exclusion cannot be unit-tested. Any claim that the window is hidden must be backed by a real check, reported honestly — including partial or failed results.

Cheapest reliable check:

```
screencapture -x /tmp/right-check.png && open /tmp/right-check.png
```

The panel must be absent from that image while plainly visible on the display. A ⌘⇧5 recording is the second check. A real Zoom/Meet share confirmed on a second device is the only complete one — that needs the owner, so ask them to run it rather than asserting it passes.

**If you did not run a check, say "not verified."** Never infer success from code that looks correct.

## macOS-Specific Rules

- **Configure the window once, at creation.** Set `sharingType`, `level`, `collectionBehavior`, and style mask before the panel is ever ordered in. It must never become visible in a partially-configured state.
- **`sharingType = .none` is load-bearing.** Never remove it, never make it conditional, never leave a code path that creates a window without it. New window types get the same treatment.
- **Touch AppKit on the main actor only.** Annotate properly; don't paper over an isolation warning with `DispatchQueue.main.async`.
- **Screen geometry: use `visibleFrame`, not `frame`.** `frame` ignores the menu bar and Dock. Secondary displays can have negative origins. `NSScreen.main` is the screen with the key window — often not the one you want; select explicitly.
- **Re-anchor on `NSApplication.didChangeScreenParametersNotification`.** Monitors connect and resolutions change; the panel must not strand itself off-screen.
- **Don't steal focus.** The panel is non-activating by design. If clicking it deactivates the frontmost app, that is a bug, not a cosmetic issue.
- **Transparency: know which knob you're turning.** `isOpaque = false` + `backgroundColor = .clear` gives a see-through background with solid text. `alphaValue` fades the whole window, text included. They are not interchangeable — see ARCHITECTURE.md.
- **Never let opacity reach 0.** Clamp to a `0.1` floor. An invisible window on an app with no Dock icon is effectively unrecoverable.

## Code Style

- Match existing style; Swift API Design Guidelines otherwise.
- Clarity over cleverness. Name things for what they do.
- Small functions, single responsibility. Early returns over nested conditionals.
- `let` over `var`. Value types unless reference semantics are genuinely needed.
- Comments explain *why*, not *what*. **Every window-configuration flag gets a "why" comment** — they are non-obvious and easy for a later change to break.
- No dead code, no commented-out blocks, no owner-less TODOs.
- Drop the Xcode `//  Created by …` header blocks from new files; leave them in files that already have them.

## Patterns to Follow

- Pure functions where possible; isolate side effects at the edges. Frame maths should be a pure function of `(visibleFrame, panelSize, anchor)` so it tests without a window.
- Validate at boundaries. Trust internal data.
- Fail fast with clear messages.
- Inject `OverlayState` rather than reaching for a singleton.
- Idempotent operations — re-applying window configuration must be safe.

## Patterns to Avoid

- Premature abstraction. Wait for the third occurrence.
- Swallowing exceptions silently.
- Magic numbers — name the margins, the panel size, the opacity bounds.
- Mutating shared state across modules.
- Long parameter lists — pass a struct beyond ~3 args.
- Reaching for a dependency. This project has zero; the standard library and Apple frameworks cover everything in scope.

## Error Handling

- Never catch and ignore. Handle meaningfully, re-throw with context, or let it bubble.
- **Hotkey registration can genuinely fail** on a system shortcut conflict. Surface it to the owner — a silently dead hotkey on an app with no Dock icon is close to unrecoverable.
- Distinguish expected failures (display disconnects, hotkey taken) from bugs (unexpected state).

## Testing

- New pure logic ships with a Swift Testing test. Bug fixes ship with a regression test.
- Test behaviour, not implementation.
- Concentrate on `ScreenPositioner` maths and `OverlayState` invariants — the parts testable without a window server.
- Don't over-invest in XCUITest; non-activating panels are a poor fit.
- Tests run in isolation, in any order.

## Security & Privacy

- Two network destinations: OpenAI (`wss://api.openai.com/v1/realtime` while Live is on, plus `https://api.openai.com/v1/responses`) and the owner's notes server `https://allofme.kumarsomesh.com/mcp` (decision 37). No telemetry, no analytics, no other host — not now, not incidentally. See decisions 21 and 37.
- The API key and the notes-server token live in the Keychain and nowhere else. Never log it, never write it to a file, never put it in a build setting or the repo.
- Window text is the owner's private content — never log it, never write it outside `UserDefaults`, never include it in diagnostics.
- **Don't request entitlements or TCC permissions the app doesn't need.** The current design needs none beyond the default sandbox: no Accessibility, no Screen Recording, no network. A change that would add a permission prompt is a design regression — flag it before writing the code.
- Keep App Sandbox and Hardened Runtime enabled.

## Dependencies

- The project has **zero** third-party dependencies. Adding one needs explicit approval, a Dependencies table row, and a Key Design Decision justifying it.
- Don't add an SPM package for anything the standard library or Apple frameworks already do.

## Git & Commits

- **Not currently a git repository.** Flag this; don't run `git init` unprompted.
- Once initialised: small, focused commits, imperative mood, *why* in the body when non-obvious.
- `.gitignore` must cover `xcuserdata/`, `*.xcuserstate`, `DerivedData/`, `.DS_Store`.
- Don't commit or push unless explicitly asked.

## Documentation

- Public types and non-obvious functions get doc comments.
- Non-obvious decisions get an entry in Key Design Decisions in ARCHITECTURE.md.

## Project-Specific Conventions

_Filled in by the AI as conventions emerge._

- The floating text window is called the **overlay** throughout — code, comments, and conversation. Use the term consistently.
- Windows are `NSPanel` subclasses, not `NSWindow`.
- **In `#expect`, give expected numeric values an explicitly typed constant.** `#expect(x == 1440 - 280 - 16)` fails against a `CGFloat` even when the values match: the macro splits the operands apart to capture them for its failure output, and the literal arithmetic then type-checks on its own as `Int` instead of inheriting `CGFloat` from context. Write `let expectedX: CGFloat = 1144` and compare against that. A bare literal is safe; literal arithmetic is not.
- **`NSHostingView` will resize the window it lives in.** Set `sizingOptions = []` and an explicit frame, or a SwiftUI `maxHeight: .infinity` propagates outward and the panel adopts the view's fitting height.
- **Verify window behaviour against the window server, not by eye.** `CGWindowListCopyWindowInfo` reports the real bounds; a wrong window size is invisible in a screenshot but obvious there.
- **Any capture-exclusion check needs a control window** — an ordinary panel differing only in `sharingType`. Without one, "detected nothing" and "the method is broken" look identical. Both happened during the first session.
- **`CGWindowListCreateImage` is obsoleted** (macOS 15). Use ScreenCaptureKit for capture verification.
- **`ignoresMouseEvents` is window-wide.** There is no way to keep one region of a window live while the rest passes clicks through. Any feature that disables input must leave a keyboard route back, or it is a one-way door.
- **Don't create `UserDefaults(suiteName:)` in tests.** It writes a real plist into the app container and `removePersistentDomain` races with `cfprefsd` rewriting it. Inject an in-memory `OverlayStore` instead.
- **An XCUITest-launched app is traced by `debugserver`** and ignores `SIGKILL` until the tracer is killed. A leftover instance from a test run will look like a hung app and will block the next run's terminate. Check `ps -o stat` for an `X` flag before concluding the app itself is broken.
- **You cannot screenshot the overlay.** `sharingType = .none` means any capture of it comes back empty — that is the feature working. To inspect layout, rasterise the SwiftUI view with `ImageRenderer` (see `RightTests/RenderHarness.swift`), which bypasses the window server. Never conclude a layout is broken from a blank screenshot.
- **Bottom hover chrome overlays whatever is beneath it.** The opacity slider is a bottom `.overlay`, and any surface with its own controls down there (the prompt editor) will be covered — you have to hover to use it, so the slider is always present. Suppress the slider for that surface rather than tuning padding.
- **`.layoutPriority(0)` is a no-op** — zero is the default. To stop a control being squeezed by a neighbour, use `.fixedSize()` on the control.
- **The top bar is permanent and in the layout flow** (`VStack { topBar; text }`). Do not re-gate it on hover and do not move it back to an `.overlay` — that reintroduces text running under the controls, which the owner explicitly asked to fix. See decision 16.
- **Never hardcode an AAC bit rate.** A rate valid at 48 kHz is rejected at 16 kHz mono, and a Bluetooth headset reports 16 kHz. `AVAudioFile(forWriting:)` then fails with OSStatus 560226676 before recording starts. Let the encoder pick.
- **Test audio against more than the built-in microphone.** It is 48 kHz; Bluetooth is 16 kHz. A whole class of format bugs is invisible if you only ever test with the built-in device.
- **Core Audio taps deliver INTERLEAVED Float32; `AVAudioFile`'s default processing format is deinterleaved.** `ExtAudioFileWrite` rejects the mismatch with `OSStatus -50`. Build the file with `commonFormat:interleaved:` matching the source.
- **Never `try?` an audio write.** A swallowed write error looks exactly like a working recording — the file is created, the size is just tiny. This already cost a debugging cycle; keep errors surfaced in `lastWriteError`.
- **A tap that starts cleanly can still deliver nothing.** Denied audio-capture permission produces silence, not an error. `callbackCount` distinguishes "no permission" from "writing is broken" — don't remove it.
- **`INFOPLIST_KEY_NSAudioCaptureUsageDescription` is not a real build setting.** It is silently ignored. That key needs a real `Info.plist` via `INFOPLIST_FILE`.
- **xcodebuild does not pass env vars to the test process** unless prefixed `TEST_RUNNER_`. A gated test will silently skip and the run still exits 0 — check it actually ran.
- **Recording is visible even though the overlay is not.** Measured: the mic lights a large orange pill in the menu bar and system audio a small purple dot on Control Center; both are captured in a screen share and neither can be suppressed. Never describe recording as leaving no trace.
- **One invalid field rejects the ENTIRE `session.update`.** The socket stays open and healthy, the server falls back to defaults, and you get a session with no transcription model that accepts audio forever and returns nothing. Always surface server `error` events — burying them in OSLog turns a config bug into "it just doesn't work".
- **Never put a quality number next to a model.** OpenAI publishes no accuracy benchmark for any model this app offers — verified against their full docs corpus on 2026-09-15. Tier labels quote their own positioning and are guarded by `ModelTierHonestyTests`; a percentage, star rating or superlative would be invented. Keep "≈" for money only.
- **Send screenshots at `detail: "original"`.** `"high"` downscales to 2048×2048 on the GPT-5.6 models, which shrinks the small text the feature exists to read.
- **This project builds with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`.** Every new type is implicitly `@MainActor`. Anything that is pure data crossing actor boundaries, or that runs on a Core Audio thread, must be declared `nonisolated` — otherwise it is a Swift 6 error and, worse, a lie about where the code actually runs.
- **`AVAudioPCMBuffer(pcmFormat:bufferListNoCopy:)` RAISES an ObjC exception, it does not return nil.** Swift cannot catch it; the process aborts on the audio thread. Validate the buffer list first — buffer count, non-null data, non-zero size, channel count, whole frames. A `guard let` around that initialiser is decorative. This crashed the shipped app on the first press of Listen.
- **Core Audio delivers empty and odd-shaped buffer lists as a matter of course** — a tap with nothing playing, an aggregate device reconfiguring when the output changes. Skip them; they are not errors.
- **Never touch the main actor from an audio callback.** `MainActor.assumeIsolated` TRAPS off the main thread, and capture callbacks run on audio threads. Give the closure its own state, or use a lock-protected object. This crashed the assistant the moment audio arrived.
- **The microphone is not captured at all.** Not muted, not ignored — there is no mic capture code in the app. Listen is system-audio only so it answers the call and not the owner. Don't reintroduce mic capture without asking.
- **Diagnostics that hit the live API must pin the cheapest model** — `VisionModel.luna` (≈$0.001/shot) and `RealtimeModel.mini` (≈$0.40/hr). They verify a path works, not answer quality. `DiagnosticCostTests` fails the build if an expensive model appears in a diagnostic file.
- **There is no conversation-clear event in the GA Realtime API.** The client-event list is exactly 11 events; `conversation.clear` and friends do not exist. Clearing means a new socket. Do not invent an event name — two plausible-sounding ones have already been implemented and silently failed on this project.
- **Listen and Screenshot are separate conversations** that happen to share one view. Each reply is labelled with its source for exactly that reason — don't merge them into one string or drop the labels.
- **Keep Clear narrow.** It clears answers and the conversation. It must never touch prompts, context, the API key, models or appearance — those have no undo and some are expensive to recreate.
- **Instructions can be changed mid-session.** Only `voice` and `model` are fixed after setup. Send a minimal `session.update` with just `instructions`; the `session.updated` reply is the confirmation to show the user. Never tell them to restart Listen for a prompt change.
- **Poll for an answer, don't sleep a fixed time.** Later turns carry more history and answer slower; a fixed wait reports "no answer" for a response that was on its way.
- **A preset click applies immediately; a typed edit does not.** The draft/Save split guards against a half-typed instruction going live — a named preset is already complete, so it bypasses it deliberately. Don't "fix" that inconsistency.
- **Prompt edits are drafts until saved.** `set(_:to:)` touches only the draft; `save()` commits, persists and pushes to a live session. Never make editing auto-apply — a half-typed instruction must not become what the model is told mid-call.
- **Prompts live in `PromptSettings`, not in the code.** Don't reintroduce a hardcoded instruction string — the defaults there are the single source, and the user's edits override them.
- **Two running copies fight over the Core Audio tap.** The symptom is a healthy socket that answers nothing, with `speech_started` and no `speech_stopped`. Check for a stray instance before diagnosing anything else.
- **The app writes nothing to disk** except its `UserDefaults` and the Keychain entry. Audio recording was removed deliberately (decision 29); don't add file output back as a convenience.
- **The session is conversational, not transcription.** The model answers what it hears; replies arrive as `response.output_text.delta`. Input transcription is enabled only to show the heard question above each answer (2026-11-19); it is display-only. Don't turn this back into a transcription session — the owner asked for answers.
- **Audio that must stay local has to be withheld client-side.** Suppressing server VAD is not a reliable way to keep audio off the wire; on-demand mode buffers locally and sends only on request.
- **The Realtime API changed at GA (2026-05-12).** No `OpenAI-Beta` header, `output_modalities` not `modalities`, `format` is an object `{"type":"audio/pcm","rate":24000}` not `"pcm16"`, and text arrives as `response.output_text.delta`. Anything online showing the old shapes is wrong.
- **Realtime input audio must be 24 kHz mono Int16.** Both capture sources are 48 kHz and need `AVAudioConverter`, which is STATEFUL — keep one encoder per source for the session's life or you get artefacts at every buffer boundary.
- **A transcription session bills no output tokens.** Don't "fix" it by switching to a conversational session with a transcribe instruction; that costs more and transcribes worse.
- **`timeout` does not exist on macOS.** A command wrapped in it silently never runs, and the absence of output can read as a failing result.
- **`log` is a zsh builtin in this environment.** A bare `log show …` exits 1 with "too many arguments" and prints nothing, which reads exactly like "searched the logs, found no evidence". Always use `/usr/bin/log`. This already produced three false "no crash reports / no TCC denials" claims in one session.
- **The system-audio tap needs Screen Recording, not just audio capture.** `coreaudiod` preflights `kTCCServiceScreenCapture` for Right on every tap cycle (measured: `AUTHREQ_SUBJECT ... subject=com.kumarsomesh.Right` from pid 430), and a preflight **never prompts**. Without the grant the aggregate device comes back a bad object (`kAudioHardwareBadObjectError`, 560947818) and `AudioDeviceCreateIOProcIDWithBlock` fails — it does NOT start cleanly and deliver silence, which is what an earlier version of this note wrongly claimed. Granting only `kTCCServiceAudioCapture` is not enough: enable Right under Privacy & Security → Screen & System Audio Recording, then relaunch.
- **A test run under `xcodebuild` proves nothing about TCC.** An Xcode-launched test host is attributed to Xcode and borrows Xcode's capture permissions, so `ListenDiagnostics` and `ScreenshotDiagnostics` pass even when `/Applications/Right.app` is silently denied. Any claim that Listen or Screenshot works must name which binary was exercised; only the installed app counts.
- **`tccutil reset` is the way to re-prompt, but it only helps services the app prompts for.** Resetting `ScreenCapture` does not make the tap ask — it just leaves no entry for coreaudiod's preflight to find. Screenshot (ScreenCaptureKit) does prompt, so it is the button that recovers the grant.
- **`interrupt_response: true` silently kills every answer.** Right taps *continuous* system audio, so on a call or with anything playing the audio never goes quiet. With that flag the server cancels each in-flight response the instant it detects the next turn: `response.created` → `input_audio_buffer.speech_started` → `response.done {"status":"cancelled","reason":"turn_detected","output":[]}` — not one character emitted, forever, while the socket stays healthy and the overlay reads "Listening…". Guarded by `TurnDetectionTests`. This is the correct flag for a voice assistant the user talks over; it is catastrophic here.
- **`ListenDiagnostics` structurally cannot catch a turn-interruption bug.** It speaks one utterance into silence, so nothing follows and nothing interrupts. Any claim that "Listen works" based on it covers only the single-shot-then-silence case, never sustained audio — which is the real use case.
- **Replacing `/Applications/Right.app` invalidates the Screen Recording grant.** macOS ties `kTCCServiceScreenCapture` to the app's code identity, and every rebuild is a new cdhash. Each reinstall therefore costs the owner one re-grant. Batch changes and install once; do not reinstall casually mid-session.
- **A TCC grant change reaches `to 0 subscribers` for ScreenCapture.** A *running* app never learns its permission changed, so granting while the app is open does nothing. Always grant *then* relaunch, and say so when asking the owner to fix a permission.
- **Probe the app's own encoder, not an equivalent.** `JSONSerialization` renders `0.8` as `0.80000000000000004` while `JSONEncoder` renders `0.8`; a replay built with the wrong one produced a server error the app never actually hits, and a confident wrong diagnosis. Reproduce with the real `Encodable` structs.
- [Auto — grows over time]

## Off-Limits

- Don't install anything without explicit permission. See Environment Rules.
- Don't rewrite files outside the scope of the request.
- Don't change dependencies, build config, signing, entitlements, or the deployment target without asking.
- Don't delete files or data without explicit confirmation.
- Don't disable tests, linters, or type checks to make something pass.
- Don't commit or push unless explicitly asked.
- Don't add telemetry, analytics, or network calls the owner didn't request.
- Don't remove or weaken `sharingType = .none` on any window.
- Don't claim the capture exclusion is verified when it wasn't.

---

**These guidelines are working if:** fewer unnecessary changes in diffs, fewer rewrites due to overcomplication, and clarifying questions come before implementation rather than after mistakes.
