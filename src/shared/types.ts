export type Source = 'system' | 'microphone'

export type Settings = {
  mode: 'answer' | 'listen'
  system: boolean
  microphone: boolean
}

export type Entry = {
  id: string
  kind: 'them' | 'me' | 'typed' | 'answer'
  text: string
  /** Answers only: from the end of the question to the first word. */
  waitMs?: number
}

export type Status = 'no-key' | 'connecting' | 'ready'

/** What the main process tells the window. An entry replaces any earlier one with the same id. */
export type AppEvent =
  | { type: 'entry'; entry: Entry }
  | { type: 'remove'; id: string }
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
  close(): void
}
