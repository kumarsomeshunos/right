# Right

Right is a small macOS app that shows a floating, always-on-top text window (the **overlay**) with adjustable transparency. The overlay is excluded from screen capture and screen sharing (`NSWindow.sharingType = .none`), so it is on your display but not in a recording or a shared screen.

On top of that window it can listen to the audio playing on your Mac (a call, a meeting) and show short answers to what it hears, or take a screenshot and answer what is on it. Answers come from OpenAI, using **your own API key**.

Native SwiftUI/AppKit, no third-party dependencies, no Dock icon, no telemetry.

## Screenshots

| Listen | Screenshot answer | Prompt editor |
| --- | --- | --- |
| ![Overlay answering a question it heard](docs/screenshots/listen.png) | ![Overlay answering what is on screen](docs/screenshots/screenshot.png) | ![Prompt editor with presets](docs/screenshots/prompts.png) |

A normal screenshot of the overlay comes back without it, because it is hidden from capture. These images were rendered directly from the app's own view, with demo text on a plain background.

## Requirements

| What | Version |
| --- | --- |
| macOS | 26.6 or later (the project's deployment target) |
| Xcode | 27 or later, with the macOS SDK (free from the Mac App Store) |
| Apple ID | any, added to Xcode, for code signing (free account is fine) |
| OpenAI API key | only needed for Listen and Screenshot. Create one at <https://platform.openai.com/api-keys>. Usage is billed to you |

You do not need Homebrew, npm, Python or anything else. Everything the app uses ships with macOS and Xcode.

## Install

### 1. Get the code

```bash
git clone git@github.com:kumarsomeshunos/right.git
cd right/Right
```

(HTTPS works too: `git clone https://github.com/kumarsomeshunos/right.git`.)

### 2. Pick your signing team

The project is configured with the author's Apple developer team, which will not work for you. Use your own:

1. Open `Right.xcodeproj` in Xcode (`open Right.xcodeproj`).
2. Click the **Right** project in the sidebar, select the **Right** target, open **Signing & Capabilities**.
3. Under **Team**, choose your own team (add your Apple ID first in **Xcode → Settings → Accounts** if the list is empty).
4. If Xcode complains the bundle identifier is taken, change `com.kumarsomesh.Right` to something unique, such as `com.yourname.Right`.

Leave **App Sandbox** and **Hardened Runtime** on.

### 3. Build and install

**Option A: from Xcode.** Press **⌘R** to build and run it straight away (good for trying it out). To keep the app, use **Product → Show Build Folder in Finder** and take `Products/Debug/Right.app`, or use Option B for an optimised Release build.

**Option B: from Terminal.** Replace `YOURTEAMID` with your 10-character Team ID (Xcode → Settings → Accounts → select your team, or <https://developer.apple.com/account> → Membership):

```bash
xcodebuild -project Right.xcodeproj -scheme Right -configuration Release \
  -derivedDataPath build DEVELOPMENT_TEAM=YOURTEAMID build
```

Then copy the app into Applications and open it:

```bash
cp -R build/Build/Products/Release/Right.app /Applications/
open /Applications/Right.app
```

If you changed the bundle identifier in step 2, add `PRODUCT_BUNDLE_IDENTIFIER=com.yourname.Right` to the `xcodebuild` command as well.

### 4. First launch

Right has no Dock icon and no menu bar item. After `open`, a small overlay window appears in the top-right corner of your screen. That window is the whole app.

1. Click the **settings menu** in the overlay's top bar (the one that lets you choose models and the output device).
2. Choose **Add key…** and paste your OpenAI API key. It is stored in your macOS Keychain and nowhere else.
3. Press **⌥⌘L** (or the Listen button) to start listening, **⌥⌘S** to answer what is on screen.

### 5. Grant the permissions it asks for

Open **System Settings → Privacy & Security → Screen & System Audio Recording**, then:

- Turn **Right** on. This is required for Listen (system audio) and Screenshot.
- **Quit and reopen Right afterwards** (⌥⌘Q, then launch it again). A running app is never told that its permission changed, so granting while it is open does nothing.

macOS ties this permission to the app's code signature, so **every time you rebuild and replace the app you must grant it again**. If Listen says "Connected, but no system audio is arriving", this is almost always why.

Right does **not** capture your microphone.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌥⌘L | Start / stop listening to system audio |
| ⌥⌘S | Screenshot the screen and answer what is on it |
| ⌥⌘\\ | Show / hide the overlay |
| ⌥⌘= / ⌥⌘- | More / less opaque (never fully invisible) |
| ⌥⌘] / ⌥⌘[ | Larger / smaller text |
| ⌥⌘T | Toggle click-through (clicks pass to the app underneath) |
| ⌥⌘K | Clear answers and the conversation (prompts, context and key are kept) |
| ⌥⌘Q | Quit |

Drag the overlay by its empty areas and resize it from the bottom-right corner. If a shortcut is already taken by another app, the overlay shows which one is unavailable.

## Optional: personal answers from your own notes

Right can add a second, more personal answer after the fast generic one, built from a notes server that speaks the MCP protocol. The server address is set in `Right/Right/PersonalMemory.swift` (the `endpoint` constant) and points at the author's server, so **for you this feature stays off unless you point it at your own server and add its token**. Use the person-icon button in the top bar to turn it off in one click, or ignore it: nothing is sent to any notes server without a token.

## Privacy and network

Right talks to exactly these hosts, and only when you use the matching feature:

- `api.openai.com` for answers (Realtime WebSocket while Listen is on, plus the Responses API).
- the notes server above, only if you added a token.

No analytics, no telemetry. Your window text, prompts and context stay in the app's `UserDefaults`; the API key and notes token stay in the Keychain. Right writes no audio or screenshots to disk.

Recording is not invisible: macOS shows its own orange microphone pill or purple audio dot while capture is active, and those indicators *are* captured by screen sharing.

## How well does the hiding work?

The overlay is excluded using the supported `sharingType = .none` window flag. It was checked with `screencapture` and ScreenCaptureKit, but **video-call apps differ**. Before relying on it, start a share in your own meeting app and confirm on a second device that the overlay is not visible.

## Run the tests

```bash
cd Right
xcodebuild test -project Right.xcodeproj -scheme Right -only-testing:RightTests \
  DEVELOPMENT_TEAM=YOURTEAMID
```

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| "No such team" / signing error | Do step 2: pick your own team, or pass `DEVELOPMENT_TEAM=YOURTEAMID` |
| "Connected, but no system audio is arriving" | Grant Screen & System Audio Recording, then quit and reopen Right |
| No answers although Listen is on | Check the API key (settings menu → Replace key…). Answers need audio actually playing on the Mac |
| Overlay is missing | Press ⌥⌘\\ (hidden) or ⌥⌘= (too transparent) |
| A shortcut does nothing | Another app owns it; the overlay lists unavailable shortcuts |
| Can't tell which copy is running | `pgrep -x Right`; quit extras. Two copies fight over the audio tap |

## More documentation

- [ARCHITECTURE.md](ARCHITECTURE.md): design decisions, verification record and changelog.
- [CLAUDE.md](CLAUDE.md): working rules for the AI assistant that helps build this project.
