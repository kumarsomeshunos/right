export type Source = 'system' | 'microphone'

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

export type SessionInfo = { id: string; name: string; updatedAt: number }

export type Status = 'no-key' | 'connecting' | 'ready'

/** What the main process tells the window. An entry replaces any earlier one with the same id. */
export type AppEvent =
  | { type: 'entry'; entry: Entry }
  | { type: 'remove'; id: string }
  /** Another session is open now. Sound is off until the owner turns it on again. */
  | { type: 'session'; id: string; entries: Entry[] }
  | { type: 'status'; status: Status }
  | { type: 'error'; message: string }

/** What the window can ask of the main process. */
export type RightApi = {
  onEvent(listener: (event: AppEvent) => void): void
  /** False when it could not be saved. The reason arrives as an error event. */
  saveKey(key: string): Promise<boolean>
  setSettings(settings: Settings): void
  sendAudio(source: Source, pcm: Int16Array): void
  /** False when there is no connection, so the text can stay in the box. */
  ask(text: string): Promise<boolean>
  listSessions(): Promise<SessionInfo[]>
  /** Without an id it starts a new session. */
  openSession(id?: string): Promise<void>
  renameSession(id: string, name: string): Promise<void>
  deleteSession(id: string): Promise<void>
  /** The name of the new file in Downloads, or null when it failed. */
  exportSession(id: string): Promise<string | null>
  close(): void
}
