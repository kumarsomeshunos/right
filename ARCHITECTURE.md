# Architecture

> **This file is maintained automatically by the AI. Do not edit manually unless correcting an error. The only field you need to fill in is the Project Description below — the AI derives or grows everything else.**

---

## Project Description

A macOS utility that displays a floating always-on-top window containing text, with user-adjustable transparency. The window is excluded from screen capture: it stays fully visible on the owner's physical display while being absent from anything a screen-sharing or recording app transmits. Placeholder text for now; the window behaviour is the product.

---

## Project

- **Name:** Right
- **Type:** Native macOS desktop app (SwiftUI + AppKit)
- **Purpose:** Show an always-visible, transparency-adjustable text window that screen-sharing software cannot capture.
- **Target Users:** Single user — the project owner. Personal utility, not distributed.
- **Stage:** Working prototype — implemented, builds clean, 16 tests passing, capture exclusion verified against ScreenCaptureKit.

---

## Tech Stack

| Layer | Choice | Version | Notes |
| ----- | ------ | ------- | ----- |
| Language | Swift | 6.4 toolchain; `SWIFT_VERSION = 5.0` | Build setting is on Swift 5 language mode. See Technical Debt. |
| UI | SwiftUI | macOS 26 SDK | View content only. |
| Mic capture | AVFoundation (`AVAudioEngine`) | — | Input tap → AAC. |
| System audio | CoreAudio (`AudioHardwareCreateProcessTap`) | macOS 14.2+ | Process tap + private aggregate device. |
| Live transcript | OpenAI Realtime API over `URLSessionWebSocketTask` | GA | Transcription-only session. No SDK. |
| Key storage | Security framework (Keychain) | — | `kSecClassGenericPassword`. |
| Window layer | AppKit (`NSPanel`) | — | Mandatory. SwiftUI scenes cannot set `sharingType`, window level, or non-activating style. |
| Build | Xcode | 27.0 (27A266a) | `objectVersion = 110` |
| Min OS | macOS | 26.6 | Owner runs macOS 26.6.2 |
| Tests | Swift Testing + XCUITest | — | Both targets scaffolded, both empty |
| Sandbox | App Sandbox ON, Hardened Runtime ON | — | No extra entitlements required by this design |
| Signing | Automatic, Team `6Z8GB9PYLF` | — | Local development signing |

**Nothing is installed to build this.** No package manager, no third-party dependencies, no runtime to provision — a compiled native app built by the Xcode toolchain already on the machine. See the Environment Rules section of CLAUDE.md.

---

## Dependencies

_None. Zero third-party dependencies, and there is no reason for that to change._

| Package | Purpose | Added |
| ------- | ------- | ----- |
| _(none)_ | — | — |

First-party Apple frameworks used: `SwiftUI`, `AppKit`, `Carbon.HIToolbox`, `AVFoundation`,
`CoreAudio`, `Combine`, `Security`, `OSLog`. Still **zero third-party dependencies** — the
Realtime client is hand-written against `URLSessionWebSocketTask`.

---

## File Structure

```
right/                              ← working directory, docs live here
├── ARCHITECTURE.md
├── CLAUDE.md
└── Right/                          ← Xcode project root
    ├── Right.xcodeproj/
    ├── Right/
    │   ├── RightApp.swift          ← @main, accessory app, opens no SwiftUI window
    │   ├── AppDelegate.swift       ← panel lifecycle, hotkey wiring, screen observers
    │   ├── OverlayPanel.swift      ← NSPanel subclass — the capture-excluded window
    │   ├── OverlayView.swift       ← persistent top bar + content + hover chrome
    │   ├── OverlayState.swift      ← ObservableObject, persists to UserDefaults
    │   ├── HotkeyManager.swift     ← Carbon global hotkeys
    │   ├── ScreenPositioner.swift  ← pure frame maths
    │   ├── SystemAudioTap.swift    ← Core Audio process tap, capture only
    │   ├── AudioDevices.swift      ← output device enumeration and resolution
    │   ├── AudioTapError.swift     ← tap failure cases
    │   ├── OpenAIKeychain.swift    ← API key in the login keychain
    │   ├── PCM24kEncoder.swift     ← 48kHz Float32 → 24kHz mono Int16
    │   ├── RealtimeEvents.swift    ← Codable client/server event shapes
    │   ├── RealtimeClient.swift    ← websocket actor, reconnect, keepalive
    │   ├── AudioQueue.swift        ← lock-protected buffer between audio thread and socket
    │   ├── LiveAssistantController.swift ← session lifecycle, answers, API key, model choice
    │   ├── ScreenshotAnswer.swift  ← ScreenCaptureKit capture → Responses API
    │   ├── PersonalMemory.swift    ← MCP client (Streamable HTTP) for the owner's notes server
    │   ├── PersonalAnswer.swift    ← query refine + compose, via the Responses API
    │   ├── ModelChoice.swift       ← the selectable models, their costs and tier wording
    │   ├── PromptSettings.swift    ← prompt/context drafts, Save gate, named presets
    │   └── Assets.xcassets/
    ├── Info.plist                  ← audio-capture usage description; wired via INFOPLIST_FILE
    ├── RightTests/                 ← 95 Swift Testing tests + gated live diagnostics
    │   ├── RightTests.swift        ← positioner maths, state invariants, model honesty
    │   ├── PresetTests.swift       ← preset naming, overwrite, delete, apply
    │   ├── BufferListGuardTests.swift ← the `describes(_:_:)` audio-thread crash guard
    │   ├── APIKeyTests.swift       ← key hint masking (never touches the real keychain)
    │   ├── RenderHarness.swift     ← ImageRenderer seam for a window that cannot be shot
    │   └── *Diagnostics.swift      ← live-API checks, gated on TEST_RUNNER_* env vars
    └── RightUITests/
        └── RightUITests.swift      ← 2 default launch stubs, untouched
```

The target uses `PBXFileSystemSynchronizedRootGroup` (Xcode 16+ format), so files added to the
folder join the target automatically — no `project.pbxproj` editing when adding source files.

The stock `ContentView.swift` was deleted; it was the unmodified Xcode globe/"Hello, world!"
template and is fully replaced by `OverlayView.swift`.

---

## Architecture Overview

One borderless, floating, capture-excluded `NSPanel` hosting a SwiftUI view. A small observable state object holds the text and opacity. Input arrives via global hotkeys, on-window controls, or both — pending the Open Questions below.

```
┌─────────── Physical display — what the owner sees ───────────┐
│                                                               │
│                                    ┌────────────────────────┐ │
│                                    │  Overlay Panel         │ │
│                                    │  level = .floating     │ │
│   ┌──────────────────┐             │  sharingType = .none   │ │
│   │ OverlayState     │──observed──▶│  alphaValue = 0.1…1.0  │ │
│   │  text: String    │             │                        │ │
│   │  opacity: Double │             │  "placeholder text"    │ │
│   │  isVisible: Bool │             └────────────────────────┘ │
│   └────────▲─────────┘                                        │
│            │                                                  │
│      hotkeys / controls                                       │
│                                                               │
│   [ Zoom · Meet · Teams · QuickTime capture the display ]     │
└───────────────────────┬───────────────────────────────────────┘
                        ▼
          ┌─────────────────────────────────┐
          │  What the remote viewer sees    │
          │                                 │
          │  Desktop and apps only.         │
          │  The panel is absent — the      │
          │  compositor omits it from the   │
          │  capture stream entirely.       │
          └─────────────────────────────────┘
```

### How the capture exclusion works

`NSWindow.sharingType = .none` (`NSWindowSharingNone`) tells the WindowServer that this window's backing store may not be read by another process. Enforcement happens in the compositor, below the application layer, so a single property covers every capture path at once:

- **ScreenCaptureKit** (`SCStream`) — modern Zoom, Google Meet, Teams, macOS Screen Sharing
- **`CGWindowListCreateImage` / `CGDisplayStream`** — legacy capture tools
- **`screencapture`, ⌘⇧3 / ⌘⇧4 / ⌘⇧5** — system screenshots and recordings

**Verified against this machine's SDK:** `NSWindowSharingType.none` exists and is **not deprecated** in `MacOSX27.0.sdk` → `AppKit.framework/Headers/NSWindow.h:87`, declared `API_AVAILABLE(macos(10.5))`. Only `NSWindowSharingReadWrite` was deprecated (10.5–15.0). The SDK header carries this caveat, which is acceptable here since the app wants no system-service integration:

> "If you set your window sharing type to `NSWindowSharingNone`, so that the content cannot be captured, your window will also not be able to participate in a number of system services, so this setting should be used with caution."

### Transparency — two distinct mechanisms

These are different and the difference matters:

| Mechanism | Effect | Use |
| --------- | ------ | --- |
| `isOpaque = false` + `backgroundColor = .clear` | Window background is see-through; text stays fully solid | Set once, at creation — the base look |
| `alphaValue` (0.0–1.0) | Fades the *entire* window, text included | The user-adjustable control |

Plan: clear background as the permanent base, `alphaValue` as the adjustable knob, clamped to a `0.1` floor so the window can never become invisible and unrecoverable on the owner's own screen.

### What this does NOT defend against

- **A camera pointed at the monitor.** No software approach can prevent this.
- **Hardware capture** — an HDMI capture card or display mirroring downstream of the compositor.
- **Anyone physically present.** The window is, by design, plainly visible on the real display.
- **Accessibility-API scrapers** that read the view hierarchy rather than pixels.

The threat model is "screen-sharing software must not transmit this window," not "this content is secret."

---

## Data Models

### `OverlayState` — `ObservableObject`

Injected into the SwiftUI view and read by `AppDelegate`. Persists through an injected
`UserDefaults`, so tests run against a volatile suite rather than the real domain.

| Field | Type | Purpose | Invariant |
| ----- | ---- | ------- | --------- |
| `text` | `String` | Content rendered in the panel. A random placeholder chosen at launch. | Never empty at init |
| `opacity` | `Double` (private setter) | Content opacity, changed via `setOpacity(_:)` / `adjustOpacity(by:)` | Clamped `0.1...1.0` |
| `isClickThrough` | `Bool` (private setter) | When on, the overlay ignores all mouse events | Window-wide; see decision 12 |
| `hotkeyWarning` | `String?` | Set when a hotkey failed to register; shown in the hover controls | `nil` when all five registered |

Persisted keys: `overlay.opacity`, `overlay.originX`, `overlay.originY`, `overlay.width`,
`overlay.height`, `overlay.clickThrough`.

Persistence goes through `OverlayStore`, a three-member protocol that `UserDefaults` satisfies
without any implementation. Production injects `UserDefaults.standard`; tests inject an
in-memory store.

Visibility is deliberately *not* state — it is the panel's own `isVisible`, toggled by ordering
the window in and out. Duplicating it in the model would allow the two to disagree.

---

## API Surface

No network API, no HTTP server, no CLI. The only external surface is local user input.

| Interface | Signature | Purpose | Auth |
| --------- | --------- | ------- | ---- |
| Global hotkey | `⌥⌘=` | Opacity up one step (0.1) | n/a — local |
| Global hotkey | `⌥⌘-` | Opacity down one step | n/a — local |
| Global hotkey | `⌥⌘\` | Show / hide the overlay | n/a — local |
| Global hotkey | `⌥⌘T` | Toggle click-through | n/a — local |
| Global hotkey | `⌥⌘G` | Request a transcript (on-demand mode) | n/a — local |
| Global hotkey | `⌥⌘S` | Screenshot the screen and answer what's on it | OpenAI key |
| Global hotkey | `⌥⌘]` / `⌥⌘[` | Larger / smaller text | n/a — local |
| Global hotkey | `⌥⌘K` | Clear the answers and the conversation | n/a — local |
| Global hotkey | `⌥⌘Q` | Quit | n/a — local |
| Top bar (always visible) | Interactive / Pass-through button | Toggle click-through; renders the `⌥⌘T` hint inline while pass-through is on | n/a — local |
| Top bar (always visible) | Live button | Cycle streaming source: off → mic → system → off | OpenAI key |
| Top bar (always visible) | Mode button | Continuous vs on-demand transcription | n/a — local |
| Top bar (always visible) | Camera button | Screenshot + answer | OpenAI key |
| Top bar (always visible) | Settings menu | Pick the models, and which output device to listen to | n/a — local |
| Top bar (always visible) | Prompt button | Show/hide the prompt and context editor | n/a — local |
| Top bar (when unsaved) | Save button | Commit edited prompts and context | n/a — local |
| Prompt editor | Listen / Screenshot / Context tabs | Edit either prompt, or paste/load context | n/a — local |
| Prompt editor | Revert | Discard every unsaved edit | n/a — local |
| Answers header | Clear | Clear answers + forget the conversation | n/a — local |
| Prompt editor | Load file… | Read a text file into the context | n/a — local |
| Prompt editor | Preset chips | Click to make a saved value live; ✕ deletes it | n/a — local |
| Prompt editor | Save as… | Name the current draft and save it as a preset | n/a — local |
| Top bar (always visible) | `✕` button | Quit | n/a — local |
| Bottom bar (hover) | Text size buttons | Adjust overlay text size (10–32 pt) | n/a — local |
| Bottom bar (hover) | Theme button | Invert between light and dark | n/a — local |
| Bottom bar (hover) | Slider | Set opacity directly | n/a — local |
| Corner grip (hover) | Drag | Resize; size is remembered | n/a — local |
| Drag | Anywhere on the overlay | Move it; position is remembered | n/a — local |

Hotkeys are registered with the Carbon signature `'RGHT'` and modifiers `option + command`.

---

## Key Design Decisions

### 1. `NSWindowSharingType.none` for capture exclusion
- **Decided:** Set `sharingType = .none` on the panel.
- **Alternatives:** Render through a private capture stream (far more complex, same result); use a second physical display (defeats the purpose); hope capture apps honour a hint (no such hint exists).
- **Why this won:** One property, enforced by the WindowServer, covering every capture API simultaneously rather than blacklisting them one by one. Works under App Sandbox with no entitlement and no permission prompt.

### 2. `NSPanel` with `.nonactivatingPanel`, not `NSWindow`
- **Decided:** An `NSPanel` subclass with `.nonactivatingPanel` in the style mask, `isFloatingPanel = true`.
- **Alternatives:** A plain `NSWindow` at `.floating` level.
- **Why this won:** A normal window takes key focus when clicked, which visibly deactivates whatever app is being demonstrated — precisely the tell this app exists to avoid. A non-activating panel allows interaction without changing the frontmost app.

### 3. AppKit windows, SwiftUI content
- **Decided:** Build the panel in AppKit, host a SwiftUI view inside it via `NSHostingView`.
- **Alternatives:** Pure SwiftUI `Window` / `WindowGroup` scenes.
- **Why this won:** SwiftUI's scene API exposes no way to set `sharingType`, window level, collection behaviour, or non-activating style — which is the entire product. SwiftUI remains perfectly good for the view content.

### 4. Configure the panel once; toggle by ordering, not by recreating
- **Decided:** `orderOut(nil)` / `orderFront(nil)` rather than creating and destroying windows.
- **Why:** Recreating a window re-runs positioning and re-applies `sharingType`. A bug on that path could briefly present a capturable window. Configure once, then only change ordering.

### 5. Opacity floor of 0.1
- **Decided:** Clamp `alphaValue` to `0.1...1.0`.
- **Why:** A window at `alphaValue = 0` is invisible to the owner too, with no Dock icon and possibly no way to find it again. The floor keeps the control from producing an unrecoverable state.

### 6. Both on-window controls and global hotkeys
- **Decided:** A permanent top bar carrying the click-through toggle and quit button, a hover-revealed opacity slider and resize grip, plus five global hotkeys.
- **Why:** Because the whole window is capture-excluded, controls drawn on it are excluded too — a control surface costs nothing in visibility. The slider is discoverable and precise; the hotkeys are fast and work while the pointer is elsewhere.

### 7. Draggable, opening top-right
- **Decided:** Open in the top-right corner on first launch; draggable anywhere via `isMovableByWindowBackground`; position saved to `UserDefaults` and re-clamped on relaunch.
- **Why:** A superset of a fixed corner. Clamping on restore handles the case where the display the overlay was left on is no longer attached.

### 8. Interactive, not click-through
- **Decided:** The overlay receives mouse events (`ignoresMouseEvents` left at `false`).
- **Alternatives:** Click-through, so it never intercepts clicks.
- **Why this won:** Required for both the slider and dragging. The non-activating panel style means interacting with it still does not disturb the frontmost app, which was the real concern behind click-through.

### 9. No Dock icon and no menu bar item
- **Decided:** `NSApp.setActivationPolicy(.accessory)` in `applicationWillFinishLaunching`.
- **Alternatives:** A `MenuBarExtra`, or a regular app with a Dock icon.
- **Why this won:** A Dock icon and the menu bar are captured normally. Either would reveal the app during a full-screen share even though the overlay itself stays hidden. Setting the policy in `willFinishLaunching` rather than `didFinishLaunching` means no icon appears even briefly.
- **Trade-off:** There is no conventional way to quit. The `✕` button in the top bar and `⌥⌘Q` are the only routes, which is why a failed hotkey registration is surfaced rather than swallowed.

### 10. Opacity fades the content, not the window
- **Decided:** Apply `.opacity()` to the SwiftUI content; leave the window's `alphaValue` at 1.0.
- **Alternatives:** Set `NSWindow.alphaValue`, the literal reading of "window transparency".
- **Why this won:** `alphaValue` fades the whole window including the controls. At the 0.1 floor the slider needed to undo the change would itself be nearly invisible. Fading only the content keeps the controls readable at every setting, with an identical result for the text.

### 11. `NSHostingView.sizingOptions = []`
- **Decided:** Disable SwiftUI's window-sizing propagation and set the hosting view's frame explicitly.
- **Why:** Without it the view's `maxHeight: .infinity` propagated outward and the panel adopted the view's fitting height — the window opened 280×684 instead of 280×120. Found by reading the window server's reported bounds during verification, not by looking at the screen.

### 12. Click-through is window-wide, with a keyboard escape hatch
- **Decided:** `ignoresMouseEvents` toggled by the top-bar button and by `⌥⌘T`. While it is on, the toggle button renders the `⌥⌘T` shortcut inline on its own label.
- **The problem:** AppKit has no way to keep part of a window live while the rest passes events through. The moment click-through is on, the overlay ignores *every* mouse event — including clicks on the button that turns it off. A button-only toggle is a one-way door.
- **Why this won:** The hotkey is the only mechanism that still works in that mode, so it is mandatory rather than a convenience. The inline hint exists because the two modes are otherwise visually identical, and a user who forgot the shortcut would have no way back short of Activity Monitor.

### 13. A top bar on the overlay, not a settings window
- **Decided:** Settings live on the overlay itself — the click-through toggle and quit button in a permanent top bar, the opacity slider and resize grip revealed on hover.
- **Alternatives:** A separate settings window, also capture-excluded.
- **Why this won:** There is one setting. A window for it would be more code, more window configuration to keep in sync, and another surface where a missing `sharingType` could leak. Because the overlay is already capture-excluded, chrome drawn on it is excluded too — a control surface costs nothing in visibility. Revisit if settings outgrow a single bar.

### 14. Resizable via both edges and a visible grip
- **Decided:** `.resizable` in the style mask plus a drag handle in the bottom-right corner, with size clamped between `180×90` and the screen's visible frame.
- **Why:** A borderless window gives no visual cue that its edges are draggable. The grip is discoverable; the edges are there for anyone who tries them. Resizing keeps the top-left corner fixed, which is what a bottom-right handle should do — in Cocoa's bottom-left coordinate space that means moving the origin as the height changes.

### 15. `OverlayStore` protocol instead of `UserDefaults` directly
- **Decided:** A three-member protocol that `UserDefaults` conforms to with an empty extension.
- **Why:** Tests were creating a real `UserDefaults(suiteName:)` per test, which writes a plist into the app container. `removePersistentDomain` races with `cfprefsd` rewriting the file, so runs leaked roughly 90 stray plists. An in-memory store in tests removes the problem at the source and makes them faster.

### 16. The top bar is permanent and in the layout flow
- **Decided:** `OverlayView` is a `ZStack` holding a backdrop plus `VStack { topBar; text }`. The top bar is never hidden, sits at full opacity, and the text is laid out *below* it rather than underneath it.
- **Previously:** all chrome was hover-revealed and drawn as an overlay *on top of* the text, so text long enough to reach the top of the window ran under the buttons.
- **Why:** the owner asked for it directly — "the top interactive and the cross button should never disappear… Everything should come below that." Putting the bar in the layout flow makes the overlap structurally impossible rather than something to tune padding around.
- **Note:** the opacity slider and resize grip remain hover-revealed overlays at the *bottom*. They can still draw over the last line of a very full window. That is a deliberate scope boundary, not an oversight: bottom chrome appears only while the pointer is over the overlay, and reserving permanent space for it would cost vertical room at every size.
- **Consequence:** the top bar consumes ~32pt of every window, including at the 180×90 minimum. Verified to still leave room for two wrapped lines of text at that size.

### 17. Core Audio process tap for system audio, not ScreenCaptureKit
- **Decided:** `AudioHardwareCreateProcessTap` + a private aggregate device.
- **Alternatives:** `SCStreamConfiguration.capturesAudio`, which is far less code.
- **Why this won:** an audio-only `SCStream` still requires **Screen Recording** permission — verified at runtime: a stream with `capturesAudio = true` and no video output delivered 129 audio buffers while `replayd` made four `kTCCServiceScreenCapture` requests. While it runs, macOS shows the large purple screen-recording badge in the menu bar, and the menu bar IS captured during a screen share. A process tap uses the separate `kTCCServiceAudioCapture` ("System Audio Recording Only") service instead.
- **Correction on the record:** the tap route was described during planning as lighting "no indicator." That was wrong. Measured on this machine, system-audio recording adds a **small purple dot (~371 changed pixels) to the Control Center icon**, and that dot IS captured. What the tap avoids is the *large* screen-recording badge, not all visible trace.

### 18. One file per source, never mixed
- **Decided:** mic and system audio write separate `.m4a` files; either can run without the other.
- **Why:** a transcript of a mixed track cannot tell the owner's voice from the call's. Separate files give speaker attribution for free downstream, and allow transcribing one without the other.

### 19. AAC in `.m4a`, written to the app container
- **Decided:** `kAudioFormatMPEG4AAC` at 96 kbps, into `Documents/Recordings` inside the sandbox container, reachable via a "reveal in Finder" button.
- **Alternatives:** raw PCM16 (what realtime APIs ingest directly), or a user-selected folder via a security-scoped bookmark.
- **Why this won:** the owner sends files to a transcription service by hand, so small files matter more than avoiding a transcode. A user-selected folder would need a broader entitlement for no real gain when Finder can just be opened at the container path. Revisit if streaming to a realtime API becomes the workflow — that would want PCM.

### 20. Audio permissions — supersedes decisions 1 and 9 in part
- **Decided:** ship `com.apple.security.device.audio-input` (via `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`), `NSMicrophoneUsageDescription`, and `NSAudioCaptureUsageDescription`.
- **What this costs:** the app now appears permanently in System Settings → Privacy & Security, from the moment it *asks* rather than when granted, with no way to remove the row from the UI. Decision 1 ("no entitlement, no permission prompt") and decision 9's "zero trace" no longer hold in full.
- **Why accepted:** the owner weighed this explicitly and chose to proceed. The overlay itself remains capture-excluded; what changed is that *recording* is now observable.
- **Note:** `INFOPLIST_KEY_NSAudioCaptureUsageDescription` does not exist as a build setting — setting it produces no Info.plist entry at all, silently. That key requires a real `Info.plist`, wired via `INFOPLIST_FILE`.

### 21. Network access — supersedes the "everything stays local" scope rule
- **Decided:** add `com.apple.security.network.client` (via `ENABLE_OUTGOING_NETWORK_CONNECTIONS`) and stream one audio source to OpenAI when the user turns Live on.
- **What this costs:** CLAUDE.md said "No network calls. No telemetry. Not now, not incidentally," and ARCHITECTURE.md listed networking as out of scope. Both are now partly false and are marked as such. Unlike the audio entitlements this adds **no TCC prompt and no System Settings row** — a sandbox capability is not a privacy service.
- **Bounded:** the socket opens only while Live is on, to exactly one host, and closes when it is off.

### 22. A conversational realtime session — the model answers what it hears
- **Decided:** `session.type: "realtime"` on `gpt-realtime-2.1-mini` with `output_modalities: ["text"]`, replies arriving as `response.output_text.delta`.
- **History:** this was briefly built as a transcription-only session (`gpt-live-transcribe`). The owner clarified they want it to *respond*, not transcribe, so the transcription path was removed rather than left as dead code.
- **Turn handling:** continuous mode uses server VAD with `create_response: true`, so the model answers every pause it detects. On-demand sends no `turn_detection` at all and the client issues `input_audio_buffer.commit` + `response.create` itself.
- **Cost:** audio bills at 1 token per 100 ms, and *the whole conversation is re-sent on every response*. Continuous is roughly **$0.36/hour and rising per turn** on the mini; on-demand is about **$0.006 per question**. On-demand is the sane default for meetings — continuous will also answer things you did not ask.

### 23a. The assistant listens to system audio only
- **Decided:** `Listen` feeds **only** the system-audio tap to the model. The microphone is never attached, and the handler is explicitly cleared on every start rather than merely left unset.
- **Why:** the owner uses this on calls. Feeding the mic would make the model answer their own voice mid-sentence. The 🎙 toggle still records the mic to a file — what the assistant *hears* and what gets *recorded* are separate concerns.
- **Verified:** starting Listen leaves `isRecording(.microphone) == false`, and a question played through system audio was answered ("What is the largest planet…" → "Jupiter is the largest planet in our solar system…").
- **Trade-off the owner accepted knowingly:** the model answers *every* pause it detects, not only questions — noisy on a live call, and billed per turn since the whole conversation is re-sent.

### 23. One streaming source at a time
- **Decided:** the Live control cycles off → mic → system → off.
- **Why:** a Realtime session has exactly one input audio buffer. Feeding both sources would mean downmixing, which destroys the speaker separation decision 18 exists to preserve. Cycling makes the one-at-a-time rule visible rather than a hidden constraint. Turning a source live also starts its recording, so the `.m4a` is still written.

### 24. API key in the Keychain, entered in the overlay
- **Decided:** `kSecClassGenericPassword` under `com.kumarsomesh.Right.openai`, accessible after first unlock, entered through a `SecureField` that appears until a key is stored. The "entered once" part of this decision is superseded by decision 36 — it can now be replaced or removed at any time.
- **Why:** never in the repo, never in a file, never in an environment variable an app launched from Finder could not read anyway. `kSecAttrAccessibleAfterFirstUnlock` is the weakest class that lets the overlay reconnect after a reboot.
- **Note:** OpenAI's own guidance is to proxy keys through a server rather than ship them client-side. That applies to distributed apps; this is a single-user tool and the key sits on the owner's own machine. Anyone with the unlocked login can read it.

### 25. Screenshot answering uses the Responses API, not the Realtime session
- **Decided:** `⌥⌘S` / the camera button captures the main display with ScreenCaptureKit and POSTs it to `POST /v1/responses` on `gpt-5.6-sol` as an `input_image`.
- **Why a separate call:** a Realtime session carries audio over a websocket and cannot accept images at all. This is a one-shot HTTPS request, independent of whether Listen is on.
- **Why `gpt-5.6-sol` ($4/$20 per 1M):** it is answering a question being put to the owner, so accuracy matters more than the ~1c per shot. `gpt-5.6-luna` ($0.20/$1.20) is the cheap alternative if that changes.
- **The overlay is never in the shot.** `sharingType = .none` already excludes it; the filter also excludes the app explicitly, so no future change can start feeding the overlay's own answers back to the model.
- **Cost accepted:** this requires **Screen Recording** permission — the very thing the Core Audio tap was chosen to avoid (decision 17). Capturing the screen is the feature, so there is no way around it. It adds a permanent System Settings row and may show the screen-recording indicator during capture.

### 26. Both models are selectable, with costs shown inline
- **Decided:** one top-bar menu with two sections — the Realtime model that answers audio, and the vision model that answers screenshots. Each row shows an estimated running cost alongside the per-1M rate. Choices persist.
- **Why one menu and not two pickers:** the top bar is already at its width limit; two controls would push the minimum window size up again for little gain.
- **Why costs are in the menu:** they span two orders of magnitude (`gpt-5.6-luna` at ≈$0.001/shot against `gpt-6-astra` at ≈$0.03; realtime mini at ≈$0.40/hr against ≈$1.30/hr). A list of bare model names would hide the only thing that really separates them.
- **Estimates are documented, not magic:** audio bills 1 token per 100 ms (36,000/hour); a full-screen `detail: "high"` capture is on the order of 2,000 input tokens. Both are floors — the whole conversation is re-sent per response, so a talkative call costs more.
- **Changing the audio model restarts the session,** because the model is fixed in the websocket URL and `session.update` cannot change it. An unrecognised stored model falls back rather than sending something the API will reject.

### 27. Model quality is shown as OpenAI's tier wording, never a score
- **Decided:** each menu row carries a short tier label quoted from OpenAI's own docs, plus a disabled footer reading "Tiers are OpenAI's own wording, not measured accuracy."
- **Why not a number:** OpenAI publishes **no benchmark for any of the six models this app offers**. Verified by grepping their entire docs corpus (4.7 MB / 120,191 lines) for MMLU, GPQA, MMMU, SWE-bench, DocVQA and others — 11 corpus-wide hits, every one about GPT-4.1 or generic eval methodology. Their compare page has only context window, max output and endpoints; the Realtime models are not on it at all. A percentage or star rating would be invented.
- **Why a tier is still honest:** the vision ordering is documented three independent ways — each GPT-5.6 page states its legacy tier (Sol = unsuffixed, Terra = mini, Luna = nano), the Astra guide says it is "more intelligent and capable than prior models like GPT-5.6 Sol", and the deprecations table maps gpt-5 → sol, gpt-5-mini → terra, gpt-5-nano → luna. That is an ordering with no magnitude, and the UI presents it as exactly that.
- **The Realtime pair is deliberately not ranked.** OpenAI ships both with the identical one-liner, "Reasoning model with tool use", so any "better"/"worse" between them would be fabrication. Their labels state facts — "Full model", "Distilled · faster".
- **Rejected:** a GPQA Diamond 96.0% figure for Astra surfaced via a search summary. The primary page returns HTTP 403, so it was never confirmed — and it measures text science questions, not screenshot reading. Not shipped.
- **Guarded by tests:** `ModelTierHonestyTests` fails if any tier label ever contains a percentage, score, star, superlative, the "≈" cost notation, or a comparative between the two Realtime models.

### 28. The theme is a two-colour swap, not a second palette
- **Decided:** the overlay is built from exactly two colours — a *surface* and the *ink* drawn on it. Inverting swaps them, so every control follows automatically. Defaults to **light** (white surface, black text), which is what the owner asked for; the moon/sun button in the hover bar switches back. Persisted.
- **Why not a full palette:** every surface in the overlay was already black and every mark white, so a straight swap is both correct and impossible to get partially wrong. A second hand-built palette would drift the moment a control was added.
- **Exception:** the recording-error banner keeps white text on red in both themes — red is dark enough that black text on it would fail.
- **Verified:** rendered at 90% and 15% opacity in both themes, over white, black and coloured desktops. Chrome stays at full opacity and remains legible at the 0.1 floor in both.

### 29. Audio recording removed entirely
- **Decided:** the microphone and system-audio recording toggles, the `.m4a` writing, and everything supporting them are gone. `LiveAssistantController` owns the system tap directly.
- **Why:** the owner asked what those two buttons were for, and the honest answer was "nothing the assistant uses". They wrote files nothing read: Listen manages the system tap itself, and the microphone is deliberately never fed to the model (decision 23a), so the mic recording had no consumer at all. They also occupied two slots in a top bar whose width had twice forced the minimum window size up.
- **What went:** `MicRecorder`, `SystemAudioRecorder`, `RecordingController`, `RecordingStore`, `AudioSource`, `AudioMixer`, the recording error banner, the reveal-in-Finder button, and their tests — roughly 600 lines.
- **What stayed and why:** the Core Audio tap itself, rewritten as `SystemAudioTap` with the file writing stripped out. Listen depends on it. The multi-source mixing in `AudioMixer` became dead with one source, so it is now `AudioQueue` — a plain pacing buffer.
- **Consequence:** the minimum window dropped from 320×140 to 300×130, and the app no longer writes anything to disk.
- **Verified after the refactor:** a spoken question through system audio was still answered — "What is the boiling point of water in Celsius?" → "At standard atmospheric pressure, water boils at about 100°C."

### 30. Prompts are editable and context is loadable
- **Decided:** both prompts — the Realtime instructions and the screenshot prompt — move out of the code into `PromptSettings`, editable in an overlay panel behind the prompt button and persisted. A third tab holds free context, typed or read from a file.
- **Defaults are the previously hardcoded strings,** so editing is opt-in and Reset recovers them without a rebuild.
- **Context is appended under a heading,** not concatenated, so the model can distinguish the standing instruction from supplied material.
- **Capped at 40,000 characters.** Context is re-sent on every realtime turn and billed each time; an enormous paste would otherwise become a silent recurring cost. A loaded file is trimmed and the UI says so.
- **File loading uses `NSOpenPanel`,** which is the only way a sandboxed app reaches a file the user did not place in its container. Note it briefly activates the app — a thing to do before a call, not during one.
- **Editing is a draft; Save commits it.** Typing changes only an in-memory draft — nothing is persisted and nothing reaches the model until the Save button is pressed. An amber Save button appears in the top bar whenever anything is unsaved, the prompt button's dot turns amber to match, and Revert discards every draft. Loading a file is an edit like any other: it lands in the draft and needs saving.
- **Why explicit rather than automatic:** these prompts are what the model is told on a live call. Auto-saving meant a half-typed instruction was briefly the real one, and made a stray keystroke indistinguishable from an intentional change.
- **Saved edits apply to a running session.** An earlier note here claimed instructions were fixed at session setup — that was wrong. The reference says "The client may send this event at any time to update any field except for `voice` and `model`", so a minimal `session.update` carrying only `instructions` replaces them live. Edits are debounced 800 ms so per-keystroke typing does not spam the socket.
- **Confirmation comes from the server, not from hope.** The reply to that update is a `session.updated` event, which the overlay reports as "Context applied — N chars live". A green dot on the prompt button shows context is loaded even when the editor is closed.
- **Verified end to end:** with a custom instruction ("begin every reply with BANANA") and context ("codename is Kestrel"), a spoken question returned "BANANA The internal codename for the Q3 release is Kestrel." Kestrel appears nowhere but the context, so both reached the model.
- **Mid-session change verified:** context "the mascot is a PENGUIN" answered "The project mascot is a penguin."; changing it to OTTER *without restarting* was acknowledged, and the same question then answered "The project mascot is an otter."
- **The save gate is verified as a real gate:** with MARCH saved and NOVEMBER typed but unsaved, the model answered "The launch is in March." Pressing Save returned "Context applied — 28 chars live", and the same question then answered "The launch date is November." An unsaved edit demonstrably does not reach the model.
### 31. Clear is narrow, and clearing means a new socket
- **Decided:** the Clear button empties the on-screen answers and the model's memory of the
  conversation, and touches nothing else.
- **What it does not touch:** prompts, loaded context, the API key, model choices, output device,
  font size, theme, opacity. Each is either expensive to recreate — a 40,000-character context
  loaded through a file panel — or has its own control. Sweeping them into a button labelled
  "clear" would be a nasty surprise mid-call, and none of it has an undo.
- **How the model's memory is cleared:** by closing the socket and opening a new one. The GA
  Realtime API has exactly 11 client events and none of them clears a conversation;
  `conversation.clear` does not exist. Two plausible-sounding event names were implemented on this
  project before that was checked, and both failed silently — the socket stayed healthy and the
  history stayed put.
- **When not listening** it is a local array clear and nothing goes over the wire.

### 32. Screenshot calls are stateless; Listen accumulates
- **Decided:** the two answer paths have deliberately different memory. Listen carries the whole
  session's history; each screenshot is a fresh, self-contained request.
- **Listen accumulates** because it is one Realtime session — verified by telling it "remember
  forty two", then asking later in the same session what the number was, and getting "42."
- **Screenshots do not** because `ScreenshotAnswer` posts to the Responses API with
  `store: false` and no `previous_response_id`. Nothing is retained server-side and nothing is
  carried forward.
- **Why not unify them:** they are different APIs with different billing and different latency,
  and threading screenshots into the audio session would put a large image in the context of every
  subsequent spoken turn. The two share only the Context tab, the overlay view, and Clear.

### 33. Each reply is a separate labelled entry, not one string
- **Decided:** `entries: [Answer]` with a `source` of `.listen` or `.screenshot`, rendered with a
  divider and a small label ("heard" / "screen") per reply.
- **Why:** the owner asked to be able to tell where one answer ended and the next began. With
  answers concatenated into one string, a long reply followed by a short one read as a single
  rambling paragraph.
- **Why the labels stay:** because decision 32 makes the two paths genuinely different — one
  remembers, one does not. Dropping the label hides which kind of answer is on screen.
- **Streaming detail:** deltas extend the trailing entry only while `isComplete` is false *and*
  the source matches, so a screenshot answer arriving mid-stream cannot be appended onto a spoken
  reply.

### 34. The output device is chosen, not inherited
- **Decided:** a menu lists the attached output devices and the chosen one is tapped by UID;
  `nil` follows the system default.
- **Why:** the tap is built against a specific device at start. Following the system default meant
  the app listened to whatever macOS considered current, which on a call with a headset connected
  was frequently not the device the audio was actually playing through — a silent failure that
  looked identical to a broken tap.
- **Stored by UID, not by index or name.** Device IDs are reassigned across reboots and
  reconnections; the UID survives. `AudioDevices.resolve(_:)` falls back to the default when a
  stored UID is no longer attached, so unplugging a headset degrades rather than breaks.
- **Changing it rebuilds the session,** because the device is baked into the private aggregate
  device at start.

### 35. Named presets per prompt field
- **Decided:** the listen prompt, screenshot prompt, and context each get their own named,
  savable presets, stored in `UserDefaults` alongside the current values.
- **Why per-field rather than one global profile:** the owner switches these independently — a
  different context with the same listen prompt is the common case. One combined profile would
  force re-picking all three to change one.
- **A preset click applies immediately; a typed edit does not.** This asymmetry is deliberate and
  should not be "fixed". The draft/Save split exists to stop a half-typed instruction going live
  mid-call; a named preset is already a complete, deliberate value, so it bypasses the gate.
- **`activePreset(for:)` is derived, not stored** — it matches the current text against the saved
  ones. There is no "which preset is selected" state to fall out of sync with the text.

### 36. The API key is editable, and is never read back onto the screen
- **Decided:** the key can be replaced or removed from the settings menu at any time, not only on
  first run. The editor shows the last four characters of the stored key and an empty
  `SecureField`; it never populates the field with the stored value.
- **Why a hint at all:** with several OpenAI keys in circulation, "a key is stored" is not enough
  to tell whether it is the right one. Four characters distinguish them without putting the secret
  on screen. This is safe here in a way it would not be elsewhere — the overlay is excluded from
  screen capture — but it is still only four characters.
- **Saving restarts a running session.** The key is the `Authorization` header, set when the
  socket opens, so a live session keeps using the old key until it is rebuilt. Saving without the
  restart looked like it worked and silently did not.
- **Removing stops listening first.** Without a key there is nothing to reconnect with, and a
  session left running would be using a credential the owner had just revoked.
- **`forgetKey()` is the first caller of `OpenAIKeychain.delete()`,** which had been dead code
  since the Keychain wrapper was written.
- **Not covered by tests:** only `hint(for:)` is tested. `OpenAIKeychain` writes to the real login
  keychain, so exercising save or remove in a test run would overwrite or delete the owner's live
  key. `APIKeyTests` says so in a header comment.

---


### 37. Personal answers: a second reply from the owner's notes, in parallel
- **Decided:** when a heard question's transcript arrives, a background task builds a second reply
  from the owner's MCP knowledge graph and inserts it as a `personal` entry directly under the
  fast reply. The fast reply is never replaced or delayed.
- **Pipeline:** (optional) rewrite the question into at most 2 search queries with the cheapest
  model → call the server's `search` for each in parallel → one Responses API call writes the
  answer from the notes. Either model step may answer `NONE` (nothing personal to look up /
  nothing relevant in the notes); then no entry is added.
- **New network host — the second ever:** `allofme.kumarsomesh.com/mcp`, over HTTPS, owner-approved
  2026-11-19. Supersedes the "one destination" rule in CLAUDE.md. The notes server receives only
  the heard question (as rewritten queries). OpenAI receives the question, the saved prompt and
  context, and the notes returned.
- **Direct from the app, not via OpenAI's hosted MCP tool:** one `search` call is about a second;
  a model-driven tool loop is slower and would need the server reachable by OpenAI and the token
  handed to them.
- **Token:** pasted once into the settings editor, stored in the Keychain (account
  `memory-mcp-token`), never in source, build settings or the repo. The owner first asked for it
  to live in the app itself; the Keychain was proposed instead and accepted.
- **Settings:** "Add a personal answer" (on/off) and "Refine the search first" (on/off, default
  on). Refinement is a model call on the critical path, so turning it off is the fast mode.
- **Measured (one run, cheapest model, Xcode test host):** session handshake 0.9–1.2 s (done ahead
  of time when Listen starts), refine ≈ 2.0–2.6 s, search ≈ 0.9 s, compose ≈ 1.9–2.6 s. So about
  5.5 s with refinement and about 3.5 s without it — **not** the 2–3 s hoped for; the final
  model call is the largest piece.
- **Search replies are condensed** (`MemoryClient.condensed`): the server leads with ~15 KB of
  hub summaries, which pushed the actual nodes and facts past the input cap and made the model
  answer `NONE` to a question the notes did answer.
- **Lookups are skipped for fragments under 3 words** — continuous system audio produces many,
  and each lookup costs two or three model calls.
- **Pairing caveat:** the personal entry is placed under the reply whose question text matches; if
  none matches it goes at the end.
- **The answer model is the "Screenshot" model choice** (`visionModel`), reused rather than adding
  a third picker. Say if it should be separate.

## Environment Variables

None. A sandboxed local GUI app with no network calls, no secrets, and no external services has nothing to configure this way.

| Variable | Purpose | Required | Default |
| -------- | ------- | -------- | ------- |
| _(none)_ | — | — | — |

---

## External Integrations

**No longer none.** The app now talks to `wss://api.openai.com/v1/realtime`, and only when the
user turns the Live control on. Nothing is sent otherwise; there is no telemetry and no other
endpoint.

| Service | Purpose | Auth | Failure Mode |
| ------- | ------- | ---- | ------------ |
| OpenAI Realtime API | Live transcription of one audio source | API key in Keychain, `Authorization: Bearer` | Fatal errors (bad key, no quota) stop the session and surface in the overlay; transport failures retry with exponential backoff and full jitter, six attempts |

---

## Testing Strategy

**`RightTests`** — Swift Testing (`@Test`, `#expect`). Cover the pure logic:
- `ScreenPositioner` frame maths: correct anchoring given a `visibleFrame` and panel size, including a notched display, a non-zero Dock, and secondary screens with negative origins.
- `OverlayState` invariants: opacity clamping at both bounds.

**`RightUITests`** — XCUITest. Low value here; an app with non-activating panels and no Dock icon is awkward to drive via `XCUIApplication`. Keep the launch tests, don't over-invest.

**Manual verification is mandatory for the core feature.** No automated test can assert "invisible in a screen share." Acceptance checklist:

1. Panel visible on the physical display, at the chosen position.
2. `screencapture -x /tmp/check.png` → open it → panel absent.
3. ⌘⇧5 record the full screen → play back → panel absent.
4. A real Zoom/Meet full-screen share, confirmed on a second device → panel absent.
5. Opacity control moves `alphaValue` and never reaches 0.
6. Clicking the panel does not change the frontmost app.

Checks 1–3 are runnable by the AI. Check 4 requires the owner. Never report the feature as
working on the strength of the code alone.

**Current status:** 26 Swift Testing tests plus a render harness, all passing.

**`RenderHarness.swift` is a diagnostic, not an assertion.** It rasterises `OverlayView` into
PNGs under the app container's `tmp/render/`. It exists because a capture-excluded window cannot
be screenshotted, so this is the only way to inspect the layout. Delete it if the PNG side
effect becomes a nuisance.

**A `#expect` pitfall, learned the hard way.** Three positioner tests failed while the production
code was correct. `#expect` splits a comparison's operands apart to capture them for its failure
output, and a literal *arithmetic* expression is then type-checked on its own — it defaults to
`Int` rather than picking up `CGFloat` from context, and the comparison fails despite the values
matching. A bare literal is fine; `1440 - 280 - 16` is not. Always give expected numeric values an
explicitly typed constant.

---

## Deployment & Infrastructure

No deployment. Personal tool, run locally from Xcode.

- **Build:** `⌘R` in Xcode, or `xcodebuild -project Right/Right.xcodeproj -scheme Right build`
- **Distribution:** None. No notarization, no App Store, no DMG, no updater.
- **Signing:** Automatic, Team `6Z8GB9PYLF`, Hardened Runtime on.
- **Launch at login:** Not configured. `SMAppService.mainApp` is the modern API if wanted later.
- **Rollback:** Git history — **once a repository exists.** See Technical Debt.

---

## Technical Debt

- [ ] **Not under version control.** `/Users/somesh/Developer/right` is not a git repository. No history, no rollback, no safety net before code changes begin. Needs `git init` plus a `.gitignore` covering `xcuserdata/`, `*.xcuserstate`, `DerivedData/`, `.DS_Store`.
- [ ] **Swift 6 language mode is blocked by `HotkeyManager`.** With the isolation fixes above,
  building at `SWIFT_VERSION=6` now fails with 6 errors, all in that one file: Carbon's
  `EventHotKeyRef` / `EventHandlerRef` are non-Sendable `OpaquePointer`s touched from a
  nonisolated `deinit`, and the `userData` round-trip through the C callback trips region
  isolation. Everything else in the project compiles clean in Swift 6 mode. Tested by passing
  `SWIFT_VERSION=6` on the command line; the project setting was not changed.
- [ ] **`SWIFT_VERSION = 5.0`** against a Swift 6.4 toolchain. Swift 6 language mode would enforce strict concurrency, which is genuinely useful for code touching AppKit. Bump deliberately — it will surface real actor-isolation errors needing real fixes.
- [ ] **Deployment target macOS 26.6** is unusually high and excludes every earlier macOS. Fine for a personal tool, but it is an inherited default rather than a considered choice.
- [ ] **`RightUITests` is still stock.** Two default launch stubs. Low value for an accessory app with non-activating panels — left deliberately rather than deleted.
- [ ] **Hotkeys are hard-coded.** `⌥⌘= - \\ Q` cannot be changed without a rebuild. Fine for one user; worth revisiting only if a shortcut turns out to clash.
- [ ] **No app icon.** `AppIcon.appiconset` is empty. Cosmetic.
- [ ] **No handling of `AVAudioEngineConfigurationChange`.** If the input device changes *while*
  recording — unplugging headphones, Bluetooth switching profile — the tap's format goes stale
  and the engine is not restarted. Not the cause of the 16 kHz bug, but the next thing in this
  area likely to bite.
- [ ] **Recording has no hotkeys.** Every other control has one; the two audio toggles are click-only, so they are unreachable while click-through is on.
- [ ] **No recording time limit or disk guard.** A forgotten recording will fill the container. AAC at 96 kbps is ~43 MB/hour per source.
- [ ] **Stale `NSWindow Frame Right.ContentView-1-AppWindow-1`** left in app preferences by the original Xcode template's `WindowGroup`. Harmless, but dead.

---

## Known Bugs

- [ ] **Listen and Screenshot both silently do nothing without Screen Recording consent.**
  Diagnosed 2026-09-17 on the installed app. The Core Audio process tap is gated on
  `kTCCServiceScreenCapture`, not just `kTCCServiceAudioCapture`: `coreaudiod` preflights the
  screen-capture service on every tap cycle (measured: 7 preflights in 40s), and a **preflight
  never prompts**. So the tap starts cleanly, `RealtimeClient` connects, status reads
  "Listening…", and the audio is silently empty. Screenshot fails the same way through
  ScreenCaptureKit. The overlay, keychain, network and view layers are all fine — nothing
  surfaces an error, which is what made this expensive to find.
  **Recovery:** enable Right under Privacy & Security → Screen & System Audio Recording, then
  relaunch. **Still open:** the app should detect a denied/undetermined screen-capture grant at
  `start()` and say so, rather than presenting an empty answers view indefinitely. `callbackCount`
  already distinguishes "no permission" from "writing is broken" — it is simply not surfaced.

- [ ] **The ✕ button quits the app rather than hiding it.** `AppDelegate.swift:86` wires it to
  `NSApp.terminate(nil)` and it is drawn as a standard-looking circular close button. With
  `.accessory` policy there is no Dock icon and no menu bar item, so once it terminates nothing
  on screen brings it back — only relaunching from /Applications. `⌥⌘\` is the control that
  actually hides and shows. Not yet decided whether ✕ should hide instead.

- [ ] **`RightUITests.testExample` fails.** The stock Xcode UITest launches the app and asserts
  nothing; XCUITest then cannot terminate it and times out after 60s. The app itself is fine —
  a normally-launched instance quits cleanly on an Apple Event, confirmed separately. The cause
  is XCUITest attaching `debugserver` to an accessory-policy app: the traced process ignores
  even `SIGKILL` until the tracer is killed. The stubs test nothing and are a poor fit for this
  app's design; recommend deleting them, pending the owner's confirmation.

Fixed during implementation:

- [x] **The opacity slider covered the editor's buttons.** It is a bottom `.overlay`, and using
  the editor requires hovering — so Save as… / Reset / Load file… sat underneath it, unreachable.
  The same class of bug as the top bar running over the text (decision 16). Fixed by suppressing
  the slider while the editor is open (opacity is not what anyone adjusts mid-edit) and adding
  trailing padding so the resize grip clears the row. A second pass was needed: the buttons still
  truncated to "Save a…" at narrow widths because the status text competed for space —
  `.layoutPriority(0)` did nothing, since 0 is already the default, and `.fixedSize()` on the
  buttons was the actual fix.

- [x] **The installed app aborted the instant Listen was pressed (SIGABRT).**
  `AVAudioPCMBuffer(pcmFormat:bufferListNoCopy:)` **raises an Objective-C exception** when the
  buffer list does not match the format — it does not return `nil`. Swift cannot catch an
  NSException, so the process died on the Core Audio thread. The `guard let` around it was
  decorative and could never have fired. Three crash reports, identical signature:
  `-[AVAudioPCMBuffer initWithPCMFormat:bufferListNoCopy:] ← SystemAudioTap.deliver(_:)`.
  Fixed by validating the buffer list *before* constructing — buffer count, non-null data,
  non-zero size, channel count, and whole frames — and counting skips in `mismatchCount`.
  **Not a Debug/Release difference**, despite appearing to be one: the owner's default output
  device had changed between testing and use, and Core Audio legitimately delivers empty or
  differently-shaped lists when a tap has nothing playing or an aggregate device is
  reconfiguring. Six regression tests cover the shapes that used to abort.

- [x] **Six build diagnostics that Xcode shows as errors, plus two warnings.** Root cause was a
  single build setting: `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (Xcode's default for new
  projects) made every type without explicit isolation main-actor isolated — including the
  Realtime wire-format structs, which `RealtimeClient` (an `actor`) encodes and decodes off the
  main actor. Each produced "main actor-isolated conformance … cannot be used in actor-isolated
  context; this is an error in the Swift 6 language mode". Fixed by marking the wire types
  `nonisolated`, which is what they always were in practice.
  **More than a warning fix:** the same setting had silently made `AudioQueue`, `PCM24kEncoder`
  and `SystemAudioTap` main-actor isolated while they genuinely run on Core Audio threads — the
  same shape as the `MainActor.assumeIsolated` crash fixed earlier. They are now `nonisolated`,
  matching where they actually execute. Two `await`s on non-async expressions were removed.

- [x] **Screenshots were being downscaled before the model read them.** The Responses request sent
  `detail: "high"`, which caps the image at 2048×2048 on the GPT-5.6 models. This Mac captures
  2940×1912, so every screenshot was shrunk — degrading exactly the small on-screen text the
  feature exists to read. Changed to `detail: "original"`, which OpenAI's vision guide recommends
  for OCR-like work. Found while researching model quality, not by testing the feature.

- [x] **Crash whenever audio was captured for the assistant.** The ingest path used
  `MainActor.assumeIsolated`, which *traps* when called off the main thread — and capture
  callbacks run on audio threads. The session connected, then died the moment audio arrived.
  Fixed by giving the capture closure its own `PCM24kEncoder` and never reaching back into the
  main actor; `AudioMixer` is lock-protected and safe from any thread.

- [x] **Live transcription connected, accepted audio, and returned nothing.**
  `gpt-live-transcribe` rejects `turn_detection` outright ("Turn detection is not supported for
  this transcription model"), and **one invalid field rejects the entire `session.update`** — so
  the transcription model was never configured either. The socket stayed healthy, the server ran
  its own VAD, `conversation.item.added` events arrived, and nothing was ever transcribed. The
  failure was invisible because non-fatal server `error` events only went to OSLog. Fixed by
  never sending `turn_detection` in a transcription session, and by surfacing server errors in
  the overlay status.

- [x] **Microphone recording failed outright on any 16 kHz input device.**
  `RecordingStore.settings` hardcoded `AVEncoderBitRateKey: 96_000`. That is a valid AAC rate at
  48 kHz but not at 16 kHz mono — which is what a Bluetooth headset reports once macOS switches
  it to the headset profile. `AVAudioFile(forWriting:)` failed with
  `AudioConverterSetProperty(kAudioConverterEncodeBitRate)` / OSStatus **560226676** (`'!dat'`,
  unsupported data format) before a single frame was recorded, surfacing in the overlay as
  "Microphone: The operation couldn't be completed…". Every earlier test passed because the
  built-in microphone is 48 kHz. Fixed by not specifying a bit rate at all and letting the
  encoder choose one valid for the format. Regression test covers 16/24/44.1/48 kHz at 1 and 2
  channels.

- [x] **Overlay opened 280×684 instead of 280×120.** `NSHostingView` propagated the SwiftUI
  view's `maxHeight: .infinity` outward and resized the window. Fixed with
  `sizingOptions = []` plus an explicit hosting-view frame. Caught by reading the window
  server's reported bounds during verification — it is not obvious from looking at the app.

---

## Out of Scope

- [ ] **Defeating camera or hardware capture.** Beyond any software approach.
- [ ] **Cross-platform support.** `sharingType` is macOS-only; Windows' nearest equivalent (`SetWindowDisplayAffinity` / `WDA_EXCLUDEFROMCAPTURE`) is a different API and a different app.
- [ ] ~~**Networking, sync, accounts, cloud.**~~ — superseded by decision 21. Audio now leaves the machine when Live is on. Everything else stays local.
- [ ] **Telemetry or analytics.** None, ever.
- [ ] **Distribution to other users.** Single-user tool — no installer, no updater, no notarization.
- [ ] **Persistence beyond `UserDefaults`.** Three fields of state need no database.
- [ ] **Any use intended to deceive an interviewer, examiner, or counterparty.** The documented purpose is private notes and reference material during the owner's own screen shares and recordings.

---

## Verification Record

Capture exclusion cannot be unit-tested, so it was verified empirically on 2026-09-15 against
macOS 26.6.2. Each check used a **control window** — an ordinary `NSPanel` identical in kind to
the overlay, differing only in `sharingType` — so that a negative result could be distinguished
from a measurement that simply detects nothing.

| Check | Control | Overlay (`sharingType = .none`) |
| ----- | ------- | ------------------------------- |
| `screencapture -x` full screen, pixel sampled | red panel read RGB (234, 51, 35) — captured | region read the desktop behind it — absent |
| **ScreenCaptureKit** `SCScreenshotManager`, single-window filter | 400×240 px, mean RGB (63,143,247), **100% non-empty** | 280×120 px, mean RGB (0,0,0), **0.0% non-empty** |

The ScreenCaptureKit result is the meaningful one: that is the API Zoom, Google Meet, Teams and
macOS Screen Sharing use. The overlay is still *enumerable* — it appears in
`SCShareableContent.windows` — but its pixels come back empty. Window geometry is public;
window content is what `sharingType` protects.

Independently, `CGWindowListCopyWindowInfo` confirmed the overlay was genuinely on screen at
280×120 throughout, so the blank capture reflects exclusion rather than an absent window.

### Click-through (2026-09-15, re-verified after the style mask changed)

Checked functionally with `NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`, which asks
the window server which window a click at a point would hit. Each run first hit-tests a control
window and aborts unless it finds it, so a broken measurement cannot masquerade as a result.

| `overlay.clickThrough` | Control check | Hit-test at overlay centre | Meaning |
| ---------------------- | ------------- | -------------------------- | ------- |
| `false` | valid | returned the overlay's own window number | overlay receives clicks |
| `true`  | valid | returned a window beneath it | clicks pass through |

ScreenCaptureKit still reported **0.0% non-empty pixels** in both modes, confirming that adding
`.resizable` to the style mask did not weaken the exclusion.

### Layout (2026-09-15)

The overlay cannot be screenshotted — `sharingType = .none` means a screen capture of it comes
back empty, which is the whole point of the app. Layout is therefore verified by rasterising
`OverlayView` directly with `ImageRenderer` (`RightTests/RenderHarness.swift`), which bypasses
the window server entirely. Rendered states: default, pass-through, 180×90 minimum, minimum in
pass-through, 10% opacity over a white desktop, long wrapping text, and 420×260.

Confirmed from the rendered images: the text sits below the top bar at every size with no
overlap, including long text that wraps to four lines; the top bar's controls fit within the
180pt minimum width even in the widest "Pass-through ⌥⌘T" state; and at 10% opacity the content
all but disappears while the controls stay fully legible against a white desktop.

A 122-agent review workflow examined this change across layout, click-through UX, opacity
readability, regression risk and test/doc accuracy, with three adversarial verifiers per
finding. Every code-level finding was refuted — several by verifiers that measured the real
views with `NSHostingController.sizeThatFits` rather than estimating. The single confirmed
finding was documentation drift, fixed in this session.

### Live transcription (2026-09-15) — PARTIALLY VERIFIED

| Check | Result |
| ----- | ------ |
| Sandbox network egress, TLS, websocket upgrade, auth header, JSON decode | **verified** — a sandboxed hardened-runtime build reached `api.openai.com` and got back a clean `invalid_request_error [invalid_api_key]`, proving the whole transport path |
| 48kHz → 24kHz mono Int16 conversion, both source layouts | **verified** — mic (1ch deinterleaved) and system tap (2ch interleaved) both converted, `status=1 err=nil peak=16384` |
| Capture exclusion after adding the network entitlement | **verified** — control 100% non-empty, overlay 0.0% |
| Layout at the 320×140 minimum with the full top bar | **verified** by render harness |
| **The model answering spoken audio** | **verified** — "What is the capital city of Japan?" through the system tap returned "The capital of Japan is Tokyo." |
| **Audio accepted at 24kHz** | **verified** — 1,651 appends / 845 KB accepted, 0 dropped |
| **The transcription-session connection URL** | **verified** — `?intent=transcription` is correct; `session.created` returns a session id |
| **On-demand mode keeps audio local** | **verified** — 0 appends and 0 bytes before the request, then one 229 KB append; "What is two plus two?" answered "It's 4." |
| **Microphone as the live source** | **partially verified** — connects, records, and 1,632 appends reach the socket, but transcription of mic audio was not confirmed because nobody was speaking during the test. The pipeline is shared with the system path, which is verified. |
| **Reconnect after a genuine mid-session drop** | **NOT VERIFIED** |
| **Screenshot answering** | **NOT VERIFIED** — Screen Recording permission was declined for Right.app, so capture returns "The user declined TCCs for application, window, display capture". The error path is verified; the success path is not. |
| **Whether a one-shot screenshot lights the capture indicator** | **MEASURED — it does not.** See below. |
| **The model menu opening** | **NOT VERIFIED by interaction.** It builds and every symbol resolves, but a SwiftUI `Menu` inside a non-activating `NSPanel` is an awkward combination and could not be clicked in a test. `ImageRenderer` cannot rasterise a `Menu`, so the render harness shows a placeholder there — that is the renderer, not a broken icon. |

**Later turns are slower.** A second turn carries the whole prior conversation, so it answers
noticeably later than the first. A fixed-wait test mistook this for "no answer" twice; the
diagnostics now poll until the answer text grows.

**Diagnostics are pinned to the cheapest models** — `gpt-5.6-luna` and `gpt-realtime-2.1-mini` —
because they verify that a path works rather than how good an answer is. `DiagnosticCostTests`
fails the build if an expensive model ever appears in a file that calls the live API.

**Two instances of the app conflict.** A second running copy competes for the same Core Audio
tap; the symptom is `input_audio_buffer.speech_started` with no `speech_stopped` and no answer —
the socket stays healthy and silent. Encountered while testing: the app was running while a test
opened its own tap. Quit one before debugging the other.

**Known behaviour, not a bug:** continuous mode drops roughly the first second of audio
(measured: 91 chunks of ~2,000) because capture starts before `session.update` is acknowledged
and `isSessionReady` gates the drain. On-demand drops none, since audio is buffered locally.

### The two paths share nothing (2026-09-15)

Asked directly, since a single overlay showing both replies invites the assumption that they are
one conversation.

- **The screenshot request carries no history.** Its body is exactly `model`, `store: false`, and
  one message holding the prompt and the image. `askAboutScreen` never touches the websocket
  client.
- **Measured the contamination-free direction:** with a Listen conversation running, a screenshot
  was taken, then Listen was asked by voice what it had just seen. It answered **"I can't see your
  screen."**
- **And Listen's own memory survived it:** asked afterwards what word it had been given, it
  answered **"Marmalade."** — so a screenshot neither joins nor disturbs the Listen conversation.
- **Shared between them:** only the Context tab, the overlay text area, and Clear.

### Audio capture (2026-09-15)

Both paths verified end to end in the app test host, so capture is attributed to Right.app with
its real entitlements.

| Check | Result |
| ----- | ------ |
| System audio: play a 440 Hz tone, record, read back | 331 IOProc callbacks, 73 KB file, **peak amplitude 0.36** — tone captured |
| Microphone: record 2.5 s | 1 ch 48 kHz input, 93 KB file, **120,000 frames** — exactly 2.5 s |

Run them deliberately; they make noise and touch TCC:

```
TEST_RUNNER_RIGHT_AUDIO_TESTS=1 xcodebuild -project Right.xcodeproj -scheme Right \
  -destination 'platform=macOS' -only-testing:RightTests/AudioCaptureIntegrationTests test
```

**A bug this caught.** The first run started cleanly, logged 307 IOProc callbacks and 157,184
frames, and still produced a 557-byte file — an m4a header with no audio. The tap delivers
**interleaved** Float32; `AVAudioFile`'s default processing format is **deinterleaved**, and
`ExtAudioFileWrite` rejects the mismatch with `OSStatus -50`. A `try?` on the write had been
swallowing it. Fixed by constructing the file with `commonFormat:interleaved:` matching the tap.
Had the error stayed swallowed, this would have shipped as "recording works, files are empty."

### Privacy indicators, measured (2026-09-15)

Menu bar captured with `screencapture` before and during recording, synchronised by a marker
file the test writes when both recorders are live, then diffed by x position.

| Recording | Changed pixels in the captured menu bar | What it is |
| --------- | -------------------------------------- | ---------- |
| Nothing | — | baseline |
| System audio only | ~371 px at the Control Center icon | a small **purple dot** |
| Mic + system | ~3,370 px at x 2040–2119, rgb (241,162,76) | a large **orange microphone pill** |

Both are captured, and neither can be suppressed — the APIs that hide them need private Apple
entitlements. The practical consequence: **turning on the microphone is plainly visible to anyone
you are screen-sharing with.** System audio alone is far subtler but not invisible.

### Screenshot visibility (2026-09-15)

Measured on this machine, not reasoned about. The terminal already holds Screen Recording
permission, so the experiment ran there rather than waiting on Right.app's grant.

Method: capture the menu bar, run a capture workload, capture it again, diff the **full** menu
bar (1920 × 48 — an earlier pass used a hardcoded x-offset from a previous screen resolution and
sampled only a sliver at the right edge, which invalidated it).

| Workload | Menu-bar pixels changed |
| -------- | ----------------------- |
| **43 one-shot `SCScreenshotManager.captureImage` calls over 16 s** | **0** |
| Continuous `SCStream` (control) | **10,674** — visible purple recording badge plus a green dot by Control Center |

The control proves the method detects an indicator; the screenshot run shows none appears. A
one-shot screenshot leaves no menu-bar trace, unlike a continuous stream.

**On programmatic detection:** macOS has no public equivalent of iOS's
`UIApplication.userDidTakeScreenshotNotification` — grep of the AppKit headers returns nothing —
and ScreenCaptureKit exposes no API for observing another process's capture. A conferencing app
therefore has no supported way to learn that another process took a screenshot. This is a strong
negative, not a proof: it covers the public SDK, not private or undocumented mechanisms.

### Resize clamping (2026-09-15)

Seeded the persisted size and read the resulting window bounds back from the window server:

| Requested | Actual | |
| --------- | ------ | - |
| 9999 × 9999 | 1470 × 838 | clamped to the screen's visible frame |
| 10 × 10 | 180 × 90 | clamped up to the minimum |
| 340 × 260 | 340 × 260 | left alone |

**Not verified, and requiring the owner:** a live Zoom/Meet/Teams share confirmed on a second
device. The API-level evidence is strong but is not the same as watching a real call.

**Note on `CGWindowListCreateImage`:** obsoleted in macOS 15. Any future verification must use
ScreenCaptureKit.

---

## Changelog

| Date | Change |
| ---- | ------ |
| 2026-12-22 | Added README screenshots in `docs/screenshots/`, rendered in-process from `OverlayView` with demo text (the overlay itself cannot be captured). Archived this version as the `mk-i` branch; `main` is emptied for v2. |
| 2026-12-17 | Added `README.md` (requirements, signing, build, install, permissions, shortcuts, troubleshooting) and `.gitignore`; initialised the git repo and pushed one commit to `kumarsomeshunos/right` (`main`). Verified the README's Terminal build command from a fresh clone (BUILD SUCCEEDED, with the author's team ID). **Not verified:** the Xcode-GUI steps, and a build under a different Apple ID. The notes endpoint is still hardcoded to the author's server. |
| 2026-11-19 | Fixed top-anchored scrolling drifting with a longer history: the answers column was a `LazyVStack`, and `scrollTo` positions unrealised rows from estimated heights, so by the fourth question the newest reply stopped 109 pt below the top. Now a plain `VStack` (history is only text). Installed (cdhash ece65851…) and verified in the real app by spoken questions: personal ON gives fast reply plus separate `personal` entry; OFF gives no personal entry; history survives a Listen stop/start; after eight entries the newest question sits exactly at the viewport top (y=82 = 82). **Not verified:** screen-recording grant after this reinstall was not re-checked in System Settings (Listen worked); fast replies in this run drifted to a coaching voice ("you built it"). Cause: the saved Context told the model to "act as my interviewer and coach". Replaced that sentence in the saved Context (via the app's own editor, Save) with an instruction to answer in first person; verified live — replies now read "I fixed…". The fast reply still invents detail the context lacks (it called a bug "Discord-style"). |
| 2026-11-19 | (1) Top-bar toggle for personal answers (icon `person.text.rectangle`, filled when on), the same setting as the settings-menu switch. (2) Scrolling no longer jumps to the bottom or follows streaming text: when a new reply begins its first line is scrolled to the top of the window, earlier replies stay above it, and a personal continuation does not move the view; blank room below the newest reply lets a short one reach the top. (3) Starting Listen no longer clears the answers — only Clear does; replies left half-streamed by a previous session are closed so a new session starts its own. Installed (hashes matched). **Tested in the app:** the toggle flips on/off/on; the newest reply's first line sat exactly at the viewport top (y=128) with older replies above it (y=-90…). **Not tested:** my own two questions — Google Chrome was playing audio (confirmed via power assertions), so the app transcribed that instead; personal-off behaviour with a real question; history across a Listen restart. |
| 2026-11-19 | Asked three interviewer-style spoken questions in the installed app, one at a time. All three got a heard line and a fast answer; **none got a personal reply**. Replaying the same questions and the real fast answers through the personal path in a live run produced a personal sentence each time, so the path itself works; the likely cause is that the owner's saved context (sent in the same instructions) already covers what the notes would add, so the model answers `NONE`. Unproven. Added a status line for the silent cases ("Notes had nothing to add." / "Nothing personal to look up.") so the outcome is visible; built, **not installed**. Also: my first test loop mis-indexed a zsh array (1-based) and skipped a question — re-asked. |
| 2026-11-19 | Installed the tightened-continuation build and tested it in the app (installed and built code-signature hashes matched; no other audio; one foreground voice; silent baseline first). Spoken question → heard line (transcribed "Samesh"), hedged fast reply, `heard` divider, then "Actually, Somesh currently uses VS Code as his daily driver, with GitHub Copilot." and a `personal` divider. Screen Recording survived the install. |
| 2026-11-19 | Tightened the continuation prompt: when the fast reply hedged or said it lacked information (it is written without the notes, so it often does), the personal reply now opens with a short connective ("Actually,") and states the fact plainly; when it did not hedge, it carries straight on with none. Still never announces a second answer. Restored the divider between the fast and personal replies and the `personal` label (reverses the no-divider layout from earlier today). Live runs against the real server: hedged reply → "Actually, Somesh currently uses VS Code as his daily driver." (twice); non-hedged → "He currently uses VS Code as his daily driver." Unit suite passes; Release build succeeds. **Not installed and not tested in the app.** |
| 2026-11-19 | Fixed the `RealtimeClient.pingLoop` crash: the `sendPing` handler can fire more than once and the second `CheckedContinuation.resume` trapped. A thread-safe `OneShotGate` now lets only the first call resume (unit-tested). Re-ran the stress that reproduced it (every live diagnostic at once): 0 crashes, no new crash report, versus 7 before. Installed the continuation build to `/Applications` and tested it in the app: a spoken question about the editor and Tokyo gave the fast reply, then a `heard + notes` continuation ("Somesh uses VS Code as his daily-driver editor, with GitHub Copilot.") with no rule between them. Screen Recording survived this install. Note: stray system audio was also transcribed during the test. |
| 2026-11-19 | The personal reply is now a continuation of the fast one: the model is given the fast reply (waiting up to 6 s for it to finish streaming) and told to write only what comes next, with no repetition and no announcing phrase; `NONE` still means add nothing. In the overlay the rule between the two is removed, the gap tightened, and the label reads `heard + notes`. Verified in a live run against the real server (cheapest model, Xcode host): earlier reply "…can't say which editor… two plus two is four." → continuation "He currently uses VS Code as his daily driver." Unit suite passes. **Not installed, so not tested in the app.** Also found, not fixed: a crash in `RealtimeClient.pingLoop` (`CheckedContinuation` resumed twice from `sendPing`'s handler, seen 7× when every live diagnostic ran at once). |
| 2026-11-19 | End-to-end test of the installed `/Applications/Right.app` (Screen Recording granted, notes token pasted by the owner), driven by hotkeys and spoken questions through system audio, read back through the Accessibility tree. **Verified:** Listen heard two questions; each showed the heard question, a fast answer, then a `personal` answer beneath it; the second question's personal answer used the notes ("VS Code with GitHub Copilot") where the fast answer said it was not in context; the view was scrolled to the bottom with 533 pt of content in a 220 pt viewport; `⌥⌘S` returned a `screen` entry; `⌥⌘K` emptied the answers and left Listening; `⌥⌘L` stopped. No crash reports. **Not measured:** per-stage latency inside the app, and the refine-off setting. Testing method: `System Events` can read the overlay's text even though it cannot be screenshotted. |
| 2026-11-19 | Tested the installed `/Applications/Right.app`: runs stably, no crash reports, and a synthesized drag from the body moved the window by the dragged distance with its size unchanged. A drag that started 3 px from the top edge resized the window instead — that is the `.resizable` edge zone, not a drag bug. **Not tested:** Listen, the heard-question line, auto-scroll and personal answers on the installed app — these need Screen Recording re-granted and the notes token pasted by the owner, which I will not enter on their behalf. |
| 2026-11-19 | Rebuilt Release and replaced `/Applications/Right.app` with the personal-answers build. New cdhash: Screen Recording must be re-granted, then Right relaunched; the notes token still has to be pasted via settings → Add notes token. Launched once to confirm it starts. |
| 2026-11-19 | Added personal answers (decision 37): after each heard question, a parallel lookup in the owner's MCP notes server adds a labelled `personal` reply beneath the fast one. Settings: on/off and refine-query on/off; token in the Keychain via the key editor. Live run against the real server and OpenAI succeeded and returned a correct answer; measured ≈5.5 s with refinement, ≈3.5 s without. Found and fixed two bugs on the way: CRLF line endings defeated SSE parsing (`split(separator: "\n")` never matches "\r\n"), and the unfiltered search reply drowned the facts. 11 new unit tests. **Not verified:** the settings UI and the real in-app Listen flow end to end (needs the token pasted into the installed app and Screen Recording re-granted); not yet installed. |
| 2026-11-19 | Rebuilt Release and replaced `/Applications/Right.app` (old copy deleted), carrying the drag fix and the heard-question/auto-scroll change. New cdhash, so Screen Recording must be re-granted to Right, then the app relaunched, before Listen or Screenshot will work. Launched once to confirm it starts. |
| 2026-11-19 | Listen replies now show what was heard above each answer, and the answers view follows the newest reply. Enabled input transcription (`audio.input.transcription`, `gpt-4o-mini-transcribe`) on the conversational session — answering is unchanged, the transcript is display only and adds a small input-transcription charge. Transcripts pair with replies first-in first-out (`unpairedQuestions`), so a turn the server transcribes but never answers would shift the pairing by one. Auto-scroll uses a bottom anchor driven by entry count, streamed text and question arrival. Verified: `ListenDiagnostics` (run under Xcode, so it borrows Xcode's TCC grants) passed with a transcript of the spoken question reaching the entry; the session was not rejected. **Not verified:** the scrolling itself and the on-screen layout (the overlay cannot be screenshotted) and the installed `/Applications` app. |
| 2026-11-19 | Fixed the overlay not being draggable. `isMovableByWindowBackground = true` was already set but had no effect: `NSHostingView` reports `mouseDownCanMoveWindow == false`, so SwiftUI-drawn areas never count as window background. Added a private `WindowDragArea` (`NSViewRepresentable`, `mouseDownCanMoveWindow == true`) behind the content in `OverlayView`, and made the backdrop and idle text non-hit-testable so drags reach it. Builds clean. **Not verified at runtime** — drag needs trying by hand; answers, editors and scroll views still capture their own mouse-downs, so drag from the top-bar gaps or margins. |
| 2026-09-17 | Fixed Listen never showing an answer. Root cause: `interrupt_response: true` in the server-VAD config. The app streams continuous system audio, so the server cancelled every in-flight response the moment it detected the next turn (`response.done` / `status: cancelled` / `reason: turn_detected` / empty output) — socket healthy, audio flowing, zero text, indefinitely. Proved by streaming identical recorded speech to the live API with only that flag changed: `true` → cancelled with no output, `false` → "The capital of France is Paris." Three regression tests added, one asserting on the encoded JSON rather than the struct. Not caused by any of today's edits; the file is unchanged since 2026-09-15, and the bug only bites with sustained audio, which is why earlier single-utterance testing missed it. Also added a nil-`procID` guard and a 4s silence watchdog so a tap that starts cleanly and delivers nothing reports itself, and a temporary `diag.listen` UserDefaults heartbeat carrying tap/socket counters. |
| 2026-09-17 | Diagnosed "Listen and Screenshot show nothing" on the installed app: the Core Audio tap is gated on Screen Recording consent, and because `coreaudiod` only *preflights* that service the owner is never prompted — the tap runs and delivers silence. Logged as a Known Bug with the recovery steps. Also corrected two flaws in how this project has been verifying: `xcodebuild` test hosts inherit Xcode's TCC grants, so every "Listen works" claim made from a test run was structurally unable to catch this; and `log` is a zsh builtin here, so bare `log show` exits 1 and prints nothing, which was misread three times as "no evidence found". Both recorded in CLAUDE.md. No source changes. |
| 2026-09-17 | Made the API key editable (decision 36): replace or remove it from the settings menu at any time, with a last-four hint so one key can be told from another, and a restart of any running session since the key is the connect-time `Authorization` header. `forgetKey()` is the first caller of the previously-dead `OpenAIKeychain.delete()`. Repaired structural drift in this document — decisions 21–30 had been appended after `## Out of Scope` instead of into `## Key Design Decisions`, the verification sections had lost their parent heading, and decisions 31–35 had been reported as documented but never written. All six are now present and the File Structure block matches the 19 source files actually on disk. 95 tests pass. |
| 2026-09-15 | Read the Xcode scaffold. Verified `NSWindowSharingType.none` is current and non-deprecated in the macOS 27 SDK. Authored ARCHITECTURE.md and CLAUDE.md from the initai Single Application template. Four open questions raised; no application code written. |
| 2026-09-15 | Implemented the overlay: 7 source files replacing the Xcode template, 14 tests. Resolved all four open questions (decisions 6–11). Fixed an `NSHostingView` window-sizing bug. Verified capture exclusion against ScreenCaptureKit with a control window — control captures 100% of its pixels, overlay captures 0.0%. |
| 2026-09-15 | Added click-through (top-bar toggle + `⌥⌘T`), window resizing with clamping, and a hover top bar as the settings surface. Introduced `OverlayStore` to stop tests leaking plists into the app container. 26 unit tests. Verified click-through functionally in both directions and re-verified capture exclusion after the style-mask change. |
| 2026-09-15 | Fixed the opacity slider covering the prompt editor's buttons, and the buttons truncating at narrow widths. Added a render-harness seam so the editor can be rasterised and this class of overlap is visible in testing rather than only in use. |
| 2026-09-15 | Added named presets for the listen prompt, screenshot prompt and context — save the current draft under a name, click a chip to make it live, ✕ to delete. Switching applies immediately and pushes to a running session. Verified by swapping contradictory context presets mid-call and seeing the answer follow. 18 edge-case tests. |
| 2026-09-15 | Fixed the installed app aborting on Listen: `AVAudioPCMBuffer(pcmFormat:bufferListNoCopy:)` raises an ObjC exception rather than returning nil, so a mismatched buffer list killed the process on the audio thread. Now validated before construction, with six regression tests. Added an output-device picker so the tap no longer silently follows the system default. Rebuilt Release and reinstalled to /Applications. |
| 2026-09-15 | Replies are now separate entries with a rule and a `heard`/`screen` label beneath each, instead of one accumulating string. Confirmed by measurement that the Listen conversation and the screenshot path share no state in either direction. |
| 2026-09-15 | Added a Clear control (and `⌥⌘K`) that empties the answers and gives the model a fresh conversation, scoped to leave prompts, context, key, models and appearance alone. Implemented as a reconnect because the GA API has no conversation-clear event. Also set `"store": false` on screenshot requests, which were otherwise retained by OpenAI for 30 days. |
| 2026-09-15 | Cleared all six build diagnostics Xcode was reporting as errors, plus two warnings. Root cause was `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` making pure data and audio-thread types main-actor isolated; marked them `nonisolated`. Also corrected a latent runtime issue where the audio classes were nominally main-actor while running on Core Audio threads. Swift 6 mode now fails only in `HotkeyManager`. |
| 2026-09-15 | Replaced auto-save with an explicit Save button in the top bar: edits are drafts until committed, with amber indicators while unsaved and a Revert action. Verified the gate holds — an unsaved edit did not reach the model, and saving applied it live mid-session. |
| 2026-09-15 | Made prompt and context edits apply to a running session via a minimal `session.update`, debounced, with the server's `session.updated` surfaced as confirmation and a green dot marking loaded context. Corrects an earlier claim that instructions were fixed at session setup. Verified by swapping context mid-session and seeing the answer change. |
| 2026-09-15 | Made both prompts editable and added loadable context (typed or from a file, capped at 40k chars), behind a prompt button in the top bar. Verified the custom prompt and context actually reach the model, not just persist. Documented that two running instances conflict over the audio tap. |
| 2026-09-15 | Removed audio recording entirely — mic and system toggles, `.m4a` writing, and ~600 lines of supporting code. The tap survives as `SystemAudioTap` because Listen needs it; the mixer became a plain pacing queue. Minimum window shrank to 300×130. Listen re-verified end to end after the refactor. |
| 2026-09-15 | Added an invertible theme, defaulting to light (white surface, black text). Implemented as a swap of two colours rather than a second palette, so every control follows. Rendered in both themes at high and low opacity over light, dark and coloured backgrounds. |
| 2026-09-15 | Measured whether the screenshot feature is visible during a screen share: 43 one-shot captures changed 0 menu-bar pixels, against 10,674 for a continuous stream control. Closes a previously unmeasured unknown. Also corrected a diff that had been sampling a sliver of the menu bar after a resolution change. |
| 2026-09-15 | Added OpenAI's tier wording to each model row plus a footer disclaiming it as unmeasured, after confirming OpenAI publishes no accuracy benchmark for any of the six models. Fixed screenshots being downscaled to 2048px by `detail: "high"`. Added tests that fail if a tier label ever implies a measurement. |
| 2026-09-15 | Added a top-bar model menu covering both the audio and screenshot models, each row showing an estimated cost (≈$0.40–1.30/hr for listening, ≈$0.001–0.03 per screenshot) next to the per-1M rate. Choices persist and fall back if a stored model is unrecognised. |
| 2026-09-15 | Added screenshot answering (`⌥⌘S`, Responses API on `gpt-5.6-sol`) and adjustable overlay text size (10–32 pt, `⌥⌘[` / `⌥⌘]`, persisted). Screenshot success path unverified: Screen Recording is currently denied to Right.app. |
| 2026-09-15 | Replaced on-demand mode and source cycling with a single Listen control fed by system audio only, so the assistant answers the call and never the owner's own voice. Added `AudioMixer` as the pacing/summing queue. Fixed a crash where `MainActor.assumeIsolated` trapped on the audio thread. Verified end to end: spoken question answered, microphone confirmed out of the path. |
| 2026-09-15 | Switched from a transcription-only session to a conversational one: the model now answers what it hears in text rather than transcribing it, per the owner's clarification. Removed the transcription session shape. Both modes verified against the live API — continuous answered a spoken question unprompted, on-demand sent nothing until asked and then answered. |
| 2026-09-15 | Fixed live transcription returning nothing: `turn_detection` is rejected by the transcription model and one bad field voids the whole `session.update`, silently leaving the session with no transcription model. Server errors are now surfaced instead of logged. Reworked on-demand mode to buffer audio locally — the transcription model always runs server VAD, so "audio stays local" had to be enforced client-side. Both modes verified end to end against the live API. |
| 2026-09-15 | Fixed microphone recording failing on any 16 kHz input device (Bluetooth headsets): a hardcoded AAC bit rate was invalid at that sample rate, so file creation failed before recording started. Added a regression test across five device formats. |
| 2026-09-15 | Added live transcription through the OpenAI Realtime API: a hand-written `URLSessionWebSocketTask` client (no SDK), 48→24kHz conversion, Keychain key storage, and a top-bar control that streams one source at a time. Uses a transcription-only session so no response tokens are billed (decision 22). Breaks the "no network" rule (decision 21). Transport verified end to end against the live API; transcript delivery is unverified pending a key. |
| 2026-09-15 | Added independent microphone and system-audio recording, each writing its own `.m4a`, toggled from the top bar. System audio uses a Core Audio process tap rather than ScreenCaptureKit to avoid the screen-recording badge (decision 17). Fixed an interleaved/deinterleaved mismatch that silently produced empty files. Measured the privacy indicators: mic shows a large orange pill in the captured menu bar, system audio a small purple dot — correcting a planning claim that the tap route showed nothing. |
| 2026-09-15 | Made the top bar permanent and moved it into the layout flow, so text can no longer run under the controls (decision 16). Folded the standalone pass-through badge into the toggle button as an inline `⌥⌘T` hint. Added `RenderHarness` to inspect a window that cannot be screenshotted. Reviewed by a 122-agent workflow; all code findings refuted, doc drift fixed. |
