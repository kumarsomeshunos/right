export type Source = 'system' | 'microphone'

/** Dictation is the microphone too, but it fills the call context instead of joining the conversation. */
export type Sound = Source | 'dictation'

export type Settings = {
  mode: 'answer' | 'listen'
  system: boolean
  microphone: boolean
}

export type Entry = {
  id: string
  /** When it first appeared, in milliseconds. Never the same twice in a session, so it also gives the order. */
  at: number
  kind: 'them' | 'me' | 'typed' | 'answer'
  text: string
  /** Answers only: from the end of the question to the first word. */
  waitMs?: number
}

/** What the owner wrote for the AI to know: about themselves, and about this call. */
export type Background = { memory: string; context: string }

/** The most characters the memory or a call context can hold. Our own limit: longer notes make answers slower. */
export const LONGEST_NOTE = 8_000

/** One the owner added to a session. Files that are not plain text are skipped. */
export type Folder = {
  path: string
  /** Partial means it holds more than Right reads. Missing means it could not be opened. */
  state: 'reading' | 'ready' | 'partial' | 'missing'
  files: number
  skipped: number
}

export type SessionInfo = { id: string; name: string; updatedAt: number }

export type Status = 'no-key' | 'connecting' | 'ready'

/** What the main process tells the window. An entry replaces any earlier one with the same id. */
export type AppEvent =
  | { type: 'entry'; entry: Entry }
  | { type: 'remove'; id: string }
  /** Another session is open now. Sound is off until the owner turns it on again. */
  | { type: 'session'; id: string; context: string; entries: Entry[] }
  /** The open session's folders, sent again whenever one changes. */
  | { type: 'folders'; folders: Folder[] }
  /** Dictated words were added to the call context. */
  | { type: 'context'; context: string }
  /** Whether dictation can hear yet. Words from before that are lost. */
  | { type: 'dictation'; ready: boolean }
  | { type: 'status'; status: Status }
  | { type: 'error'; message: string }

/** What the window can ask of the main process. */
export type RightApi = {
  onEvent(listener: (event: AppEvent) => void): void
  /** False when it could not be saved. The reason arrives as an error event. */
  saveKey(key: string): Promise<boolean>
  setSettings(settings: Settings): void
  sendAudio(sound: Sound, pcm: Int16Array): void
  /** False when there is no connection, so the text can stay in the box. */
  ask(text: string): Promise<boolean>
  /** Answers what was heard so far, without waiting for the pause. */
  answerNow(): void
  /** Saved on every change, and used from the next answer on. */
  saveContext(context: string): void
  /** Where a dropped file or folder is on this computer. */
  pathOf(file: File): string
  /** False when it is not a folder. The reason arrives as an error event. */
  addFolder(path: string): Promise<boolean>
  removeFolder(path: string): void
  readMemory(): Promise<string>
  saveMemory(memory: string): void
  /** How long someone must be quiet before they get an answer, in milliseconds. */
  readPause(): Promise<number>
  setPause(pauseMs: number): void
  setDictating(on: boolean): void
  listSessions(): Promise<SessionInfo[]>
  /** Without an id it starts a new session. */
  openSession(id?: string): Promise<void>
  renameSession(id: string, name: string): Promise<void>
  deleteSession(id: string): Promise<void>
  /** The name of the new file in Downloads, or null when it failed. */
  exportSession(id: string): Promise<string | null>
  /** Gives the keyboard back to the app behind, after a click that needs no typing. */
  releaseKeyboard(): void
  close(): void
}
