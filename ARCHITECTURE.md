# Architecture

> **This file is maintained automatically by the AI. Do not edit manually unless correcting an error. The only field you need to fill in is the Project Description below — the AI derives or grows everything else.**

---

## Project Description

Two desktop applications, one for macOS and one for Windows. Each shows a window that stays invisible to others even while the screen is being shared. The app can use system audio, microphone audio, what is on the screen, and folders the user adds as context. Work is organised into separate sessions, like chats, each saved and exportable. Each session manages its own memory automatically; one global memory is written only by the user. The app answers based on all of it, or only listens when told to.

---

## Project

_Auto-filled by the AI from the Project Description on the first session. The AI will confirm these with you before proceeding with any work._

- **Name:** Right (v2)
- **Type:** Desktop app, for macOS and Windows
- **Purpose:** Answer from what the user hears, says, sees and has on file, in a window hidden from screen sharing.
- **Target Users:** Not confirmed (v1 was for the owner only)
- **Stage:** Design, no code yet

---

## Previous Version

v2 starts from an empty `main`. The complete first version is on the `mk-i` branch: a native macOS overlay hidden from screen capture that answers what it hears on the Mac or sees on the screen.

It is a reference, not a base. Nothing in it is a decision for v2 until it is recorded in this file.

| To see | Run |
| ------ | --- |
| v1's design decisions, known bugs and test records | `git show origin/mk-i:ARCHITECTURE.md` |
| v1's full list of conventions and pitfalls | `git show origin/mk-i:CLAUDE.md` |
| Any v1 source file | `git show origin/mk-i:Right/Right/<file>.swift` |

---

## Tech Stack

_Filled in as decisions are made._

| Layer | Choice | Version | Notes |
| ----- | ------ | ------- | ----- |
| _(not decided)_ | — | — | v1 was native Swift. That does not carry over by default. |

**Proposed on 2026-12-22.** The owner approved Electron for a small test app (`test-app/`). The stack for the real app is not approved yet:

| Layer | Proposal | Why |
| ----- | -------- | --- |
| App | Electron (45.8.2 is current) | One codebase for macOS and Windows. Hiding a window and capturing system audio are built in on both. |
| Language and UI | TypeScript, React | Same language across the whole app. |
| Storage and search | SQLite with its built-in text search | One local file for sessions, memory and folder search. No server. |
| API key | Electron `safeStorage` | Encrypts using the system's own protection on each OS. |

Alternatives: **Tauri** makes a smaller app but needs Rust, and system audio relies on third-party plugins or our own native code. **Two native apps** (Swift and C#) give the most control but mean building everything twice.

---

## Dependencies

_Tracked as packages are added. Keep in sync with the lockfile._

| Package | Purpose | Added |
| ------- | ------- | ----- |
| `electron` 45.8.2 (dev, `test-app/` only) | Test hidden window, system audio and speed before choosing the stack | 2026-12-22 |

---

## File Structure

_Updated as files and directories are added._

```
right/
├── ARCHITECTURE.md   ← project facts (this file)
├── CLAUDE.md         ← rules for the AI assistant
├── CONTEXT.md        ← current state between sessions (private, not in git)
├── .context/         ← helper scripts (private, not in git)
├── docs/
│   └── diagrams/     ← architecture and user flow diagrams
├── test-app/         ← small Electron test, not the real app. `npm install`, then `npm start`
└── .gitignore
```

---

## Architecture Overview

Both apps follow the same design. Diagrams are in `docs/diagrams/`.

![How Right works](docs/diagrams/1-how-it-works.png)

### Speed comes first

The owner's top requirement is a very fast answer. **Proposed, not yet approved or measured:**

- **Live connection.** In Answer mode one AI session stays open and hears audio as it is spoken.
- **Search while they talk.** A live transcript drives a local search of the session and its folders. Matches are added before the question ends, and the app asks for the answer itself at the pause. If the model answered on its own, it could start before the matches arrived.
- **Background work stays out of the way.** Reading folders, updating session memory and saving never sit between a question and its answer.
- **Text only, streamed.** Words show as they arrive.

![Where the time goes](docs/diagrams/2-where-the-time-goes.png)

### Sessions, memory and context

![Sessions and memory](docs/diagrams/3-sessions-and-memory.png)
![How context is managed](docs/diagrams/4-what-the-ai-gets.png)

Global memory and the call context are loaded at the start of a session and left unchanged while it runs, because editing earlier content stops the AI service from reusing (caching) it. New material is added at the end. A change to global memory applies the next time a session is started or opened.

### Input and modes

![Ways to give input](docs/diagrams/5-ways-to-give-input.png)
![Answer or listen only](docs/diagrams/6-answer-or-listen-only.png)
![Window sketch](docs/diagrams/7-window-sketch.png)

### User flows

![First-time setup](docs/diagrams/8-first-time-setup.png)
![Before a call](docs/diagrams/9-before-a-call.png)
![Using a session](docs/diagrams/10-using-a-session.png)

### Settings

![Settings](docs/diagrams/11-settings.png)

### AI model: proposed, not decided

Checked against OpenAI's docs on 2026-12-22.

| Option | Fit |
| ------ | --- |
| Realtime API, `gpt-realtime-2.1-mini` (v1's Listen model) | **Proposed** for Answer mode. Takes audio, text and images, can reply in text only, and lets the app decide when to answer. |
| GPT-Live, `gpt-live-1.2` | Built to talk back. It speaks its replies, decides itself when to speak, and hands harder work to a second model. No text-only setting found in the docs. $0.05 per minute plus the second model. |
| `gpt-live-transcribe` | **Proposed** for the live transcript (it accepts a list of expected languages, so English and Hindi together), and the only live connection in Listen-only mode. It writes down speech as it arrives and does not answer. $0.017 per minute. |

### Not decided yet

- The tech stack (Electron proposed, see Tech Stack).
- The AI model, as above.
- With system sound and microphone both on, whose speech gets an answer (proposed: other people's; the user's own voice is context. With only the microphone on, the user gets the answers).
- When automatic screenshots are taken (proposed: when the screen changes noticeably, not on a timer).
- Whether folders belong to one session or all (proposed: picked per session).
- Export format.
- Whether sessions are stored only on the user's computer (proposed: yes).
- Windows: hiding the window and capturing system audio are both untested.

---

## Data Models

_Added as models are defined. One entry per model with fields, relationships, and invariants._

---

## API Surface

_Added as endpoints, commands, or public interfaces are defined. Works for HTTP routes, CLI commands, library exports, RPC methods — whatever this project exposes._

| Interface | Method/Signature | Purpose | Auth |
| --------- | ---------------- | ------- | ---- |

---

## Key Design Decisions

_Added as decisions are made. Each entry: what was decided, alternatives considered, why this won._

All of these were set by the owner on 2026-12-22.

1. **Audio sources are switches.** System audio, microphone, or both.
2. **Multiple sessions.** The user can create many and move between them, like chats in ChatGPT or Claude Code.
3. **Memory is per session; global memory is manual.** Session memory updates itself and stays in that session. The one global memory is changed only by the user, never by the app. This replaces an earlier draft where the app updated one shared memory.
4. **Every session is saved and exportable,** including transcript and chat.
5. **Screenshots come in two ways.** Taken automatically by the app, or dragged onto the window by the user and used at once.
6. **Typing works alongside voice.** The window has a message box.
7. **Listen-only mode.** The app keeps taking in audio from the chosen sources and does not respond.
8. **Call context before a session.** The user can type it or say it into the microphone before starting. It belongs to that session.
9. **Behaviour is configurable.** Opening the window in the centre, auto-scroll and similar features are settings, never forced.
10. **Several languages, mainly English and Hindi.** This includes speech that mixes the two. Hindi answers are written in English letters, not Devanagari.
11. **Answers sound like the user.** First person, in their own way of speaking, using true facts about them. The profile is private and never goes in the repo.

---

## Environment Variables

_Added as vars are introduced. Never commit actual values._

| Variable | Purpose | Required | Default |
| -------- | ------- | -------- | ------- |

---

## External Integrations

_Added as services are connected. Include auth mechanism and failure mode._

| Service | Purpose | Auth | Failure Mode |
| ------- | ------- | ---- | ------------ |

---

## Testing Strategy

_Filled in as test infrastructure is set up. Capture test framework, coverage expectations, and how to run tests locally and in CI._

### Hidden window check, 2026-12-22, macOS 27.2.1

Electron's docs say macOS apps using ScreenCaptureKit can see a window even when its `sharingType` is `.none`. That did not happen on this Mac. A small native test showed a normal window and a hidden one side by side, twice, with the same result:

| Capture method | Normal window | Hidden window |
| -------------- | ------------- | ------------- |
| ScreenCaptureKit still, whole display | seen | not seen |
| ScreenCaptureKit live stream, whole display | seen | not seen |
| ScreenCaptureKit, single window | seen | empty |
| `screencapture` | seen | not seen |

The same day the Electron test app passed too, for a solid window and a see-through, always-on-top one. It was also hidden from Electron's own screen capture, a fifth method. With hiding switched off, the same windows were visible in all five, so the test can tell the difference.

Not covered: real calls in Zoom, Meet or Teams, other macOS versions (Electron's bug report is about macOS 15), and Windows.

### System audio check, 2026-12-22, macOS 27.2.1

Electron captured a 1,234 Hz test tone played by another program (measured 1,236 Hz), with the Mac's output muted. Two things to carry into the real app:

- macOS gives the permission to whatever started the program. Started by a tool that may not ask, the audio track arrives already ended, with no error. The app has to be opened as its own app, and has to check for an ended track.
- Asking for sound with the app's own page as the video source needs only the system audio permission. Asking with a screen source needs screen recording as well.

Not covered: a packaged app, the microphone, and Windows.

### Speed check

`test-app/speed.js` times the wait from the last spoken sound to the first word of the answer. Checked against a fake server with known delays. **No real result yet**, because it needs the owner's OpenAI key.

---

## Deployment & Infrastructure

_Filled in as deployment takes shape. Hosting target, build pipeline, environments, secrets management, rollback plan._

---

## Technical Debt

_Added as shortcuts are taken. Note the trade-off and when to revisit._

- [ ]

---

## Known Bugs

_Added as bugs are discovered. Move items to the changelog when fixed._

- [ ]

---

## Out of Scope

_Added as things are explicitly deferred. Keeps "we're not building that" decisions visible._

- [ ]

---

## Changelog

_Updated every session with a one-line summary of what changed._

| Date | Change |
| ---- | ------ |
| 2026-12-22 | Started v2 on an empty `main`; v1 archived on `mk-i`. Added ARCHITECTURE.md and CLAUDE.md from the initai Single Application templates, plus `.gitignore`. Project Description still to be written by the owner. |
| 2026-12-22 | Recorded the v2 project description and a first architecture diagram. No tech stack chosen, no code yet. |
| 2026-12-22 | Drew speed, context, memory and user flow diagrams. Compared GPT-Live with the Realtime API and proposed the Realtime API; nothing approved yet. |
| 2026-12-22 | Recorded the owner's seven decisions on audio sources, sessions, memory, export, screenshots, typing and Listen-only mode. Redrew the full set as nine diagrams. |
| 2026-12-22 | Added call context and configurable settings (now eleven diagrams). Proposed Electron as the stack. Tested window hiding on macOS 27.2.1: hidden from all four capture methods tried. |
| 2026-12-22 | Added CONTEXT.md, a private file that carries the current state between logins, and the CLAUDE.md rules to read and update it. |
| 2026-12-22 | Built a small Electron test app. The hidden window and system audio both work on this Mac. The speed test is ready but not run against OpenAI. Added two decisions: English and Hindi (Hindi written in English letters), and answers that sound like the user. |
