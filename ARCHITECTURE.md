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
- **Stage:** Step 1 of the build plan works on macOS and Windows. Step 2, sessions, and the first part of step 3, call context and global memory, work on macOS. Folders are being built: typed questions and Answer now in Listen only use them, spoken questions in Answer mode do not yet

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

Approved by the owner on 2026-12-22, after the test app results.

| Layer | Choice | Version | Notes |
| ----- | ------ | ------- | ----- |
| App | Electron | 45.8.2 | One codebase for macOS and Windows. Hiding a window and capturing system audio are built in on both. |
| Language and UI | TypeScript, React | 7.1.2, 19.3.1 | Same language across the whole app. |
| Storage and search | SQLite, through Electron's own `node:sqlite` | 3.54.1 | Nothing to install. Its text search (FTS5) was tested with English and Hindi on 50,000 rows and answered in under 1 ms. |
| API key | Electron `safeStorage` | with Electron | Encrypts using the system's own protection on each OS. |

Alternatives considered: **Tauri** makes a smaller app but needs Rust, and system audio relies on third-party plugins or our own native code. **Two native apps** (Swift and C#) give the most control but mean building everything twice.

---

## Dependencies

_Tracked as packages are added. Keep in sync with the lockfile._

| Package | Purpose | Added |
| ------- | ------- | ----- |
| `electron` 45.8.2 (dev, also in `test-app/`) | Runs the app on macOS and Windows | 2026-12-22 |
| `typescript` 7.1.2, `@types/react` 19.3.4, `@types/react-dom` 19.3.0 (dev) | Type checks | 2026-12-22 |
| `react`, `react-dom` 19.3.1 (dev, bundled into the app) | The window's interface | 2026-12-22 |
| `vite` 8.4.5, `@vitejs/plugin-react` 6.4.0, `electron-vite` 6.0.0 (dev) | Build the app's three parts | 2026-12-22 |

Tests use Node.js's own test runner, and the connection uses the WebSocket built into Electron, so neither needs a package.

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
├── src/
│   ├── main/         ← everything that matters: pause detection, OpenAI, routing, key, window
│   ├── preload/      ← the only bridge between the window and the main process
│   ├── renderer/     ← the window, and capturing sound
│   └── shared/       ← types and audio constants used by all three
├── tests/            ← tests and a strict fake OpenAI server
├── scripts/start.js  ← opens the app as its own app, so macOS can ask for permissions
├── test-app/         ← the first Electron test, not the real app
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

Global memory and the call context are sent before the conversation starts and only sent again when the owner edits them, because a change to earlier content stops the AI service from reusing (caching) what follows it. An edit is used from the next answer on. New material is added at the end.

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

### How step 1 works

1. The window captures each source as 20 ms pieces of 24 kHz mono sound and sends them to the main process.
2. `pauseDetector.ts` drops silence and ends a turn after a pause. The owner sets its length in Settings, from 0.3 to 3 seconds, and it starts at 0.3. Sound is sent to OpenAI while the person is still talking, so nothing waits at the end.
3. `conversation.ts` decides where each source goes:

| Mode | System audio | Microphone |
| ---- | ------------ | ---------- |
| Answer, one source on | answered | answered |
| Answer, both on | answered | written down as context |
| Listen only | written down as context | written down as context |

4. `answerSession.ts` asks for one answer at a time. A question that comes in during an answer is answered next, and a running answer is never cancelled.
5. A dropped connection reconnects by itself and is told what was said before. OpenAI ends every connection after 60 minutes, so this also covers long calls.

Rules to keep:
- Hiding covers a window's picture, not its name, so windows must have no name.
- Every window comes from `createHiddenWindow`. Developer tools, the About panel, tooltips (`title`), drop-down lists and right-click menus open separate windows that are not hidden, so the app uses none of them.
- The key is encrypted with `safeStorage` and never reaches the window.
- In Answer mode only a new answer scrolls the list, so an answer stays put while the owner reads it aloud.
- On a Mac, Right never becomes the app in front (`app.setActivationPolicy('prohibited')`), and it opens with `showWindow`, never `win.show()`. It holds the keyboard only while the owner types or has text selected. The page decides after every click (`needsKeyboard` in `src/renderer/keyboard.ts`) and asks the main process to give the keyboard back (`releaseKeyboard` in `window.ts`). Presses on the title bar or an edge never reach the page, so `releaseAfterFramePresses` gives the keyboard back for those. It listens to the page's `focus` event, because the window's own one is not sent every time. Once the keyboard is gone, code cannot take it back (`win.focus()` does nothing while the app may not activate), only a click can. That is why a click on text waits for a double-click before giving the keyboard back. A new text box needs no extra code. Anything else that should keep the keyboard has to be added to `needsKeyboard`.

### How step 2 works

- `sessionStore.ts` keeps every session in one SQLite file, `sessions.db`, in the app's own data folder. Each line is saved every time it changes, so a crash loses only words that had not arrived.
- A session is created by its first line, so opening the app does not add empty ones. It goes by its first question until it is renamed.
- Opening or starting a session turns both sound sources off, so a call never ends up in the wrong session.
- A reopened session shows everything, and the last 12,000 characters are sent to the model so it can carry on.
- Exports are Markdown files in Downloads. They never replace an earlier file.
- Lines have ids made by the app. OpenAI's ids belong to one connection, so they must not be used for saving.
- Save panels, `confirm` and `prompt` open windows that are not hidden. Renaming, deleting and errors all stay inside the app's window.

### How step 3 works so far

- `instructions.ts` puts together what the model is told first: fixed rules, global memory, call context, and last the one line that depends on the sound switches. What changes most often comes last, so the rest can be reused.
- Both notes are saved on every change, but OpenAI is only told just before the next answer. Typing sends nothing.
- Each note holds up to 8,000 characters. OpenAI documents no limit for Realtime instructions, only the 128,000-token window, so this is our own.
- `dictation.ts` fills the call context by voice. It has its own connection, is never answered, and takes the microphone out of the conversation while it runs. Its words go to the session it was started in, even when they arrive after another one is opened.
- Leaving the page stops dictation, so the microphone is never on out of sight.

**Answer now** sends what was heard so far without waiting for the pause.

- A turn that is still open ends at once and is answered. Whatever is said after the click becomes the next turn.
- When the words only go to a transcript, as in Listen only, it waits for them to be written down first, so the answer does not miss them.
- With no open turn it answers from the conversation so far. A second click during an answer that already covers everything does nothing.
- In Listen only, the answer stays in place until five more lines have come in, then the window follows the newest line again.

**Folders** belong to one session. They are dropped on the window or added by pasting a path, because a folder picker would be visible in a screen share.

- `folders.ts` reads them when the session opens and keeps the text in an SQLite search table in memory. `sessions.db` only holds the paths. A file changed during a session is read again the next time that session opens.
- Only plain text (UTF-8) up to 1 MB per file. PDF and Word files are skipped and counted in the window. Hidden files, `node_modules`, links, and key files (`.pem`, `.key`, `.p12`, `.pfx`) are never read, because what is found is sent to OpenAI. A folder is read up to 2,000 files or 20 million characters.
- A question is searched by its words, without common English and Hindi ones. At most three pieces of 1,000 characters are added just before the question, and never twice on one connection.
- Removing a folder stops it from being searched. Pieces already sent stay in that connection's conversation.
- **Not connected yet: spoken questions in Answer mode.** Their words only arrive after the question was sent. The plan is a second live transcript, only when a session has folders, at about $0.017 a minute. OpenAI's docs do not say how far such a transcript lags behind, so `test-app/words.js` measures it first.

### AI model: approved with step 1

Checked against OpenAI's docs on 2026-12-22.

| Option | Fit |
| ------ | --- |
| Realtime API, `gpt-realtime-2.1-mini` (v1's Listen model) | **Used** in Answer mode. Takes audio, text and images, can reply in text only, and lets the app decide when to answer. |
| GPT-Live, `gpt-live-1.2` | Built to talk back. It speaks its replies, decides itself when to speak, and hands harder work to a second model. No text-only setting found in the docs. $0.05 per minute plus the second model. |
| `gpt-live-transcribe` | **Used** for the live transcript (it accepts a list of expected languages, so English and Hindi together), and the only live connection in Listen-only mode. It writes down speech as it arrives and does not answer. $0.017 per minute. |

### Build plan

Each step ends with something the owner can use and check.

1. **Live answers: built, works with a real key on macOS.** Hidden window, system audio and microphone switches, the app spotting the pause itself, streamed answers, typing, Listen-only mode.
2. **Sessions: built, works on macOS.** Session list, everything saved, reopen, rename, delete, export.
3. **Context.** In three parts: call context and global memory (**done on macOS**), then folders (**in progress**), then session memory.
4. **Screenshots and settings.** Automatic and dropped screenshots, every behaviour configurable.
5. **Windows, then installers.** The owner chose on 2026-12-22 to finish on macOS first. Step 1 has already passed on Windows, so nothing should be built that only works on a Mac.

### Not decided yet

- When automatic screenshots are taken (proposed: when the screen changes noticeably, not on a timer).
- How spoken questions in Answer mode get matches from folders, waiting for the owner to run the words check.

---

## Data Models

_Added as models are defined. One entry per model with fields, relationships, and invariants._

**`sessions`:** `id`, `name` (empty until renamed), `updated_at`, `context` (the call context, empty when there is none).

**`entries`:** `id`, `session_id`, `at`, `kind` (`them`, `me`, `typed` or `answer`), `text`, `wait_ms` (answers only). One line of a session each.

- `at` is when the line first appeared. It is never the same twice in a session, so it also gives the order, even when text arrives late.
- Lines without text are never saved. A session without a name, lines, call context or folders is not listed.
- Deleting a session deletes its lines and overwrites their text in the file.
- `PRAGMA user_version` holds the version of the tables, now 4. To change them, add a step to `STEPS` in `sessionStore.ts`. Never edit an old step.

**`folders`:** `session_id` and `path`, in the order they were added. Deleted with their session. The files' text is never stored.

**`memory`:** one row with `text`, the global memory. No row until the owner writes one, and an emptied memory stays empty.

**`settings`:** `name` and `value`. So far only `pauseMs`, which has no row until the owner changes it.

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
12. **Sessions stay on the user's computer,** and export as Markdown. The owner approved the step 2 plan on 2026-12-22.
13. **The user controls how long a pause ends a question.** The owner asked for this on 2026-12-22, because people who stop to think were answered halfway. Every extra second is added to the wait, so the shortest pause stays the default.
14. **Answer now is always on the main screen.** The owner asked for this on 2026-12-22, so a long pause can be cut short when the question is clearly over.
15. **Folders belong to one session,** so one call's files never end up in another. The owner approved this on 2026-12-23, with text files first and no new package.
16. **Right takes the keyboard only for typing and copying.** A click anywhere else leaves the keyboard with the app the owner was using, and Right never becomes the app in front. The owner approved this on 2026-12-23. Electron has no setting for it: its panel window type did not stop clicks from taking the focus, and switching the window between focusable and not stopped working once it had held the keyboard. So the app is set to never activate, and the window gives the keyboard back after each click that needs no typing. A native helper was not needed.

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
| OpenAI Realtime API | Answers (`gpt-realtime-2.1-mini`) and transcripts (`gpt-live-transcribe`) | The owner's key, encrypted on their computer | Shows the error, then reconnects by itself, waiting longer each time up to 30 seconds |

---

## Testing Strategy

_Filled in as test infrastructure is set up. Capture test framework, coverage expectations, and how to run tests locally and in CI._

- `npm test` runs the logic against a fake OpenAI server that refuses what the real one refuses, such as a second answer request or too little audio.
- `npm run typecheck` checks types. The build does not.
- Without Node.js installed, the Node.js inside Electron runs the tests, the type check and the build: set `ELECTRON_RUN_AS_NODE=1` and use `node_modules/electron/dist/Electron.app/Contents/MacOS/Electron` in place of `node`. Checked on macOS on 2026-12-23. Adding a package still needs `npm`.
- `npm start -- --test-server=ws://127.0.0.1:PORT` runs the app without the real key. `--show-in-captures` turns hiding off, as the control for hiding checks.

### Focus check, 2026-12-23, macOS 27.2.1, Electron 45.8.2

Run with real clicks while a TextEdit note had the keyboard, then typing to see where the letters land. No project code was changed.

- **A click anywhere on Right makes its app the front app, and the typing that follows is lost.** Opening Right takes the keyboard too.
- **`type: 'panel'` does not prevent this,** so the comment in `window.ts` is wrong. In a test app, a plain panel, a frameless one, a see-through one and one with Right's exact options all took the focus, even from a click on the title bar. `focusable: false` made no difference while the app could be activated. Electron's docs say the panel flag is added "at runtime" and offer no other option.
- **The test can tell the difference:** a native macOS panel clicked the same way kept the keyboard in TextEdit, and a normal native window beside it took it.
- **Dead end:** switching the window between focusable and not. It stops holding once the window has really had the keyboard.
- **Works in the test app:** `app.setActivationPolicy('prohibited')`, the window left focusable, and `win.blur()` right after a click that is not on a text box. The keyboard is back in the other app a few milliseconds after the mouse is let go, a click on the text box keeps the keyboard in the window, and the other app stays in front throughout.

### Focus fix check, 2026-12-23, macOS 27.2.1, Electron 45.8.2

Run on Right itself with a test profile, real clicks and a TextEdit note beside it. After each click a letter was typed to see where it lands.

- **Opening Right** leaves the other app in front and the keyboard with it.
- **The keyboard goes back to the other app** after a click on a button, an empty part, Call context or Sessions, and after a click on the title bar, a drag of the title bar and a press on an edge of the window. The drag goes on after the keyboard is gone.
- **The keyboard stays in Right** after a click in the question box or the key box, after Rename, and after selecting text by dragging or by double-click. The other app stays in front the whole time. A button click after that gives the keyboard back, even with text still selected.
- **The everyday order works too:** click a text box in Right, click back into the other app, then click or drag Right's title bar. The keyboard stays in the other app, and the next click in a text box takes it again. This failed at first, because Electron's window `focus` event stays away when the keyboard comes back after a click into another app. The page's `focus` event (`webContents`) does arrive, so the rule uses that.
- **Double-click to select failed at first.** The first click gave the keyboard back, and the second click selected the word without bringing the keyboard back, so Cmd+C would have copied from the other app. Now a click on text waits half a second before giving the keyboard back.
- **How fast it is:** after a click on a button, the title bar or an edge, a letter typed 0.15 seconds later landed in the other app. After a click on text or an empty part it takes half a second, because of the wait for a double-click.
- **System audio works** with the app set to `prohibited`: macOS showed its permission prompt, and a played recording reached the app and got an answer from the fake server.
- **The window is still hidden** from ScreenCaptureKit stills, ScreenCaptureKit streams and the `screencapture` tool, before and after clicks. Sharing just the window gave a black picture. The control run with `--show-in-captures` showed it.
- **The owner put a key into the key box by hand** and it was saved, so the key box takes the keyboard.

**Not covered:** typing a question and Cmd+C on a selected answer, which the owner has to try by hand because Claude's typing tool refuses to type while Right holds the keyboard. The microphone prompt. Windows, where nothing was changed.

### End-to-end check, 2026-12-23 and 24, macOS 27.2.1, Electron 45.8.2

Every built feature, run in the real app on the focus-fix build, from the second Mac login. All of it against the fake server, so no paid calls: real answers, their speed, Hindi and the owner's voice were not checked.

**Passed:**

- 65 unit tests, both type checks and the build.
- **Sessions:** saving, a force-quit and reopening, continuing (OpenAI is told what was said so far), a second session, rename, export to Downloads, delete with "Keep" first, and reading old sessions without a key.
- **Call context and global memory:** nothing is sent while typing, both reach the next answer, a new session gets the memory but not the old context, both survive a force-quit, the export holds the context, and deleted text is gone from the file.
- **Folders:** a pasted path, a wrong path, a typed question that matched and one that did not, a new session getting nothing from the old folders, a force-quit, removing a folder, and 400 files read in under 2 seconds. The files' text is not in `sessions.db`.
- **Settings:** the pause slider and its limits (0.3 to 3 s), the memory box, and a made-up key (saved encrypted, not readable on disk, box empty afterwards). The pause and the memory survive a restart and a force-quit.
- **Typing a question** in Answer and in Listen only.
- **System audio:** English and Hindi recordings were heard and answered, and sound reached Right about 15 ms after it played. A pause of 0.3 s gave two answers for two questions with a 1 s gap, and 1.8 s gave one. Answer now answered at once with a 3 s pause and in Listen only, with no second answer later.
- **Microphone** (a recording stood in for it): alone, Listen only, switching to Answer, both sources at once, and dictation into the context box, which keeps the sound out of the conversation while it runs.
- **Quitting** by the × button.
- **Focus, with real clicks beside a TextEdit note:** the context box, the folder box and the memory box keep the keyboard while TextEdit stays in front. Call context, Settings and the pause slider give it back.

**Failed: a real folder drag from Finder.** Two drags made with Claude's click tool, one fast and one slow. Neither added a folder or showed an error. The drop went through Right to the Finder window behind it: the first only moved the icon inside that window, the second moved the made-up test folder on disk, into the folder under the cursor in Finder's path bar. So a drag onto Right can move the owner's folder into whatever is behind. Not checked: whether the page gets any drag event, and whether the build before the focus fix does the same (the owner saw "does nothing" there).

**A macOS folder dialog would show in a screen share.** Opened from Right as a test (`dialog.showOpenDialog`), its window reports that it can be captured (sharing state 1, while Right's is 0). That is read from the window list, no capture was taken. It also pushed Right's window sideways. A macOS prompt came up at that step. Claude could not read it and did not press it, and it was gone after the test copy closed.

**Hiding** was only read from the window list this time (sharing state 0 on a normal start). The full capture check with its control passed on this same build on 2026-12-23.

**Notes for running the checks:**

- With the pretend microphone, the recording also reaches the system audio, so the "both sources" run shows "Heard" lines that are not real.
- A macOS prompt came up when Microphone was first pressed without the pretend microphone. Claude did not press it. Later the button was on, but macOS still reported the microphone permission as not decided, so the real microphone is not confirmed on this login. While that prompt was open, System audio would not turn on in the same copy. It worked in the next one.
- The helpers need two changes on a login without Node.js. They are listed in `CONTEXT.md`.

**Not covered:** real answers, a real call, typing and Cmd+C by hand, folders macOS protects such as Documents, and Windows. Not built yet, so not tested: session memory, screenshots, and folders for spoken questions in Answer mode.

### Folders check so far, 2026-12-23, macOS 27.2.1

Run in the real app against the fake server: a pasted path in quotes, a wrong path, a dropped folder, a dropped file, a typed question that matched, one that did not, a new session (gets nothing from the old one's folders), a force-quit, reopening and removing. The file text was not in `sessions.db`. A made-up folder of 1,900 files and 17 million characters was read in 1 second, never held up the main process for more than 21 ms, and a search took about 10 ms. The window stayed hidden, and system audio, the pause and Answer now still work.

**Not covered:** the real model, spoken questions in Answer mode, folders macOS protects such as Documents and Desktop, and Windows.

### Step 3 check, call context and memory, 2026-12-22, macOS 27.2.1

Run in the real app against the fake server, on a copy of a profile saved by step 2. Old sessions survived the upgrade. Context and memory reached the model with the next answer, nothing was sent while typing, and both survived a force-quit. A new session did not get the old context. Export includes it and deleting removes it from the file. With a pretend microphone, dictation wrote down the last words after Stop, sent no sound afterwards and none to the conversation. The step 1 and 2 checks still pass, sound still reaches the main process in 13 to 22 ms, and the window stayed hidden.

The pause was tested with real system audio and one recording that has a one second gap in it: 0.3 s gave two answers, 1.8 s gave one, and back at 0.3 s it gave two again. It worked without turning the sound off. With the pause at 3 s, an answer took 3.3 s on its own and 0.3 s after Answer now, against the fake server's 0.3 s.

A test script that uses Chromium's pretend microphone gets pretend system audio too, so never use it to check system audio.

**Not covered:** answer times and quality with the real model and long notes, dictation with a real voice, and Windows.

### Step 2 check, 2026-12-22, macOS 27.2.1

Run in the real app against the fake server: force-quit during an answer, reopen, continue an old session, rename, export, delete, and the list without a key. All worked. Sound still reached the main process in about 35 ms with saving on, and the window stayed hidden with the list open.

The owner then tried it and confirmed it works. They did not say which parts they tried.

**Not confirmed:** a very long session, the permission macOS may ask for before the first export to Downloads, and Windows.

### Step 1 check, 2026-12-22, macOS 27.2.1

Run in the real app against the fake server, with recorded questions played quietly by another program:

- Hidden from a ScreenCaptureKit still, a live stream and `screencapture`, and black when shared alone. With hiding switched off, all four showed it.
- Four recorded questions (English, Hindi, mixed) each came out as exactly one turn.
- Sound reached the main process in about 35 ms. Right added almost nothing to the wait beyond its 300 ms pause.
- System audio, typing, a failed connection and the quit button work.
- Saving, reopening, changing and damaging the key work, checked with a made-up key and a mock Keychain. OpenAI rejected it with a clear message.

The owner then ran it with their real key and confirmed it works. They did not say which parts they tried.

The microphone alone, both sources together, Listen only, and switching from Listen only to Answer were then checked in the real app, with a recording standing in for the microphone. This found one bug, now fixed: switching the microphone on cut off the person speaking on the call.

**Not confirmed:** answer times in real use.

### Step 1 check, 2026-12-22, Windows 11 26H2

Run on the owner's PC by Claude and the owner, on commit `389777b`:

- The window was hidden from a GDI screenshot, Electron's own still capture and a 5 second recording. With hiding switched off, all three showed it. The owner also checked a Win+Shift+R recording.
- No taskbar button, and not listed in Alt+Tab.
- All 22 tests pass. Saving and reloading the key works.
- The owner reports that system audio, the microphone, both sources, Listen only, typing, copy and paste, and a real call with the whole screen shared all work. The call app was not named.

**Found:** Right's name was offered in the list of windows to share. Changed afterwards: the window has no name, and on Windows it is a tool window. **This change has not been checked on Windows yet.**

**Not confirmed:** Win+Tab, and answer times.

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

`test-app/speed.js` times the wait from the last spoken sound to the first word of the answer. Checked against a fake server with known delays, then run by the owner against OpenAI on 2026-12-22 with `gpt-realtime-2.1-mini`. One short question, almost no context, five timed runs each after a first one:

| Who decides the question is over | Middle | Range |
| -------------------------------- | ------ | ----- |
| The app, at the exact end (fastest possible) | 483 ms | 454 to 719 |
| OpenAI, after a 200 ms pause | 928 ms | 924 to 952 |
| OpenAI, after a 500 ms pause (as in v1) | 1,098 ms | 1,081 to 1,181 |

- OpenAI's own pause detection costs more than the pause itself: about 445 ms extra for a 200 ms pause.
- So the app should spot the pause itself and ask at once, as already proposed. With a 200 to 300 ms pause that should give roughly 700 to 800 ms. **This is an estimate, not a measurement.**
- With a voice profile loaded and longer questions, single runs took 676 ms (English), 711 ms (Hindi) and 857 ms (mixed). Spoken Hindi and mixed questions were understood, and answers came back in English letters as asked.

Not covered: real call audio, long sessions, screenshots, folder matches, other networks. A short pause can also cut in while someone is still thinking, so the length is a setting and still needs testing with real speech.

---

## Deployment & Infrastructure

_Filled in as deployment takes shape. Hosting target, build pipeline, environments, secrets management, rollback plan._

---

## Technical Debt

_Added as shortcuts are taken. Note the trade-off and when to revisit._

- [ ] Speech is told apart from noise by loudness only. Loud music or background talk can count as speech. Revisit after real calls.
- [ ] Saved sessions are not encrypted. Anyone who can use this computer login can read them, the call context and the global memory. Exports are plain text too.
- [ ] Until the owner edits the global memory, `.context/my-voice.md` is used in its place. Remove that from `index.ts` once they have saved their own.
- [ ] The focus fix is Mac only. On Windows `releaseKeyboard` does nothing and the window opens the old way, so a click on Right may still take the focus there. It needs its own way and a check on the PC.
- [ ] Handing the keyboard back uses Electron's `win.blur()`, which on a Mac takes the window off screen and puts it back at once. The window stayed visible, on top and hidden from capture in every check, but an Electron update could change this. Run the focus and hiding checks again after any Electron update.

---

## Known Limits

- [ ] Folder search matches words, not meaning. A Hindi question does not find an English file unless they share a word written the same way.

---

## Known Bugs

_Added as bugs are discovered. Move items to the changelog when fixed._

Reported by the owner on 2026-12-23, on macOS. Not looked into yet.

- [ ] Dropping a folder on the window does nothing. Our check passed with a drop simulated inside the app, so it did not prove that a real drag from Finder works. Pasting a path is the way around it for now. **Confirmed with real drags on 2026-12-24, and it is worse than nothing:** the drop goes through Right to the window behind and can move the folder there (see "End-to-end check"). The owner asked on 2026-12-24 for a "Select a folder" option in the app in place of drag and drop. Not built yet.
- [ ] Clicking on Right takes the focus away from the window the owner was using. That must not happen. Fixed on macOS on 2026-12-23 and checked with real clicks (see "Focus fix check" under Testing Strategy). Still open until the owner has tried typing and copying by hand, and on Windows.
- [ ] Dropping a screenshot on the window does nothing. This is not built yet and belongs to step 4.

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
| 2026-12-22 | Built a small Electron test app. The hidden window and system audio both work on this Mac. First real speed numbers: 483 ms at best, 1,098 ms with v1's setup. Added two decisions: English and Hindi (Hindi written in English letters), and answers that sound like the user. |
| 2026-12-22 | Stack approved: Electron, TypeScript, React and SQLite. SQLite comes with Electron, so it needs no package. Proposed a five-step build plan. |
| 2026-12-22 | Built step 1: hidden window, system audio and microphone switches, own pause detection, live answers, typing and Listen only. 21 tests pass. The owner confirmed it works with a real key on macOS. |
| 2026-12-22 | macOS comes first, Windows moves to step 5. Tested the microphone and Listen only in the app. Fixed a switch cutting off whoever was speaking. 22 tests pass. |
| 2026-12-22 | Step 1 passed on Windows. Removed the window's name so share menus skip it, moved to Electron's newer key encryption, and added Windows help for system audio. |
| 2026-12-22 | Built step 2: sessions are saved as they happen and can be reopened, renamed, exported and deleted. 30 tests pass. The owner confirmed it works on macOS. |
| 2026-12-22 | Built the first part of step 3: call context, typed or dictated, and a global memory in Settings. Added a setting for the pause that ends a question, and an Answer now button that skips it. 45 tests pass. |
| 2026-12-23 | The owner tried call context, global memory, the pause setting and Answer now on macOS and confirmed they work. |
| 2026-12-23 | Built the first half of folders: adding, reading and searching them, used by typed questions and by Answer now in Listen only. The owner found that a real folder drop does not work and that clicking Right takes the focus; both are in the backlog. Added a check to the test app that times how fast speech is written down. 60 tests pass. |
| 2026-12-23 | Checked the project from the second Mac login. 60 tests, both type checks and the build pass using the Node.js inside Electron, with nothing installed. Reproduced the focus problem with real clicks: Electron's panel type does not stop a click from taking the focus. Found a way that works in a test app. No code changed. |
| 2026-12-23 | Fixed the focus problem on macOS: Right never becomes the app in front, opens without taking the keyboard, and gives the keyboard back after every click that is not for typing or copying. Checked with real clicks in the app, with system audio and with the hiding check. Two gaps found by those checks were fixed: the title bar after a click into another app, and double-click to select. 65 tests pass. Windows is unchanged. |
| 2026-12-24 | Tested every built feature end to end in the real app against the fake server. All pass except a real folder drag from Finder: the drop goes through Right to the window behind. A macOS folder dialog would show in a screen share. The owner asked for a "Select a folder" option in the app in place of drag and drop. No code changed. |
