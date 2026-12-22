# Architecture

> **This file is maintained automatically by the AI. Do not edit manually unless correcting an error. The only field you need to fill in is the Project Description below — the AI derives or grows everything else.**

---

## Project Description

<!--
Paste a one-line or one-paragraph description of what you're building.
Example: "A Slack bot that summarises unread messages on demand, for small engineering teams."
The AI reads this on the first session and fills in the Project section below automatically.
-->

[PASTE PROJECT DESCRIPTION HERE]

---

## Project

_Auto-filled by the AI from the Project Description on the first session. The AI will confirm these with you before proceeding with any work._

- **Name:** Right (v2)
- **Type:** [Auto] [e.g. web app, CLI tool, mobile app, API service, library, desktop app]
- **Purpose:** [Auto — one line]
- **Target Users:** [Auto]
- **Stage:** [Auto] [e.g. prototype, MVP, beta, production]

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

---

## Dependencies

_Tracked as packages are added. Keep in sync with the lockfile._

| Package | Purpose | Added |
| ------- | ------- | ----- |

---

## File Structure

_Updated as files and directories are added._

```
right/
├── ARCHITECTURE.md   ← project facts (this file)
├── CLAUDE.md         ← rules for the AI assistant
└── .gitignore
```

---

## Architecture Overview

_Filled in as the system takes shape. Describe the components, how they communicate, and the request/data flow. A simple ASCII or mermaid diagram is welcome once there's enough to show._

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
