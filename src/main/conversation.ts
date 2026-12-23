import { randomUUID } from 'node:crypto'
import type { AppEvent, Background, Entry, Settings, Source } from '../shared/types.ts'
import { AnswerSession } from './answerSession.ts'
import type { Match } from './folders.ts'
import { buildInstructions } from './instructions.ts'
import { PauseDetector } from './pauseDetector.ts'
import { TranscriptStream } from './transcriptStream.ts'

const SOURCES: Source[] = ['system', 'microphone']
const LABELS = { them: 'Them', me: 'Me', typed: 'Typed', answer: 'You answered' }
/** Enough to pick up where a dropped connection left off without slowing the next answer. */
const REPLAY_CHARACTERS = 12_000
/** How much of what was said since the last answer is searched for in the folders. */
const SEARCHED_CHARACTERS = 500

type Options = {
  url: string
  key: string
  background: () => Background
  /** Looks for words in the session's folders. */
  search: (words: string) => Match[]
  history?: Entry[]
  emit: (event: AppEvent) => void
}

/** Other people get the answers. The owner's own voice is only answered when it is the one source. */
function destination(source: Source, settings: Settings): 'off' | 'answers' | 'transcript' {
  if (!settings[source]) return 'off'
  return settings.mode === 'answer' && (source === 'system' || !settings.system) ? 'answers' : 'transcript'
}

/** Decides where each sound goes, and keeps everything said so far. */
export class Conversation {
  private options: Options
  private settings: Settings = { mode: 'answer', system: false, microphone: false }
  private entries: Map<string, Entry>
  private lastAt: number
  /** The owner changed the background since OpenAI was last told. */
  private backgroundIsOld = false
  /** When the owner asked for an answer while words were still being written down. */
  private askedEarlyAt: number | null = null
  private detectors = { system: new PauseDetector(), microphone: new PauseDetector() }
  private transcripts: Partial<Record<Source, TranscriptStream>> = {}
  /** What the open connection was already told from the folders. */
  private knownMatches = new Set<string>()
  private answers: AnswerSession

  constructor(options: Options) {
    this.options = options
    this.entries = new Map(options.history?.map((entry) => [entry.id, entry]))
    this.lastAt = options.history?.at(-1)?.at ?? 0
    options.emit({ type: 'status', status: 'connecting' })
    this.answers = new AnswerSession({
      url: options.url,
      key: options.key,
      instructions: () => buildInstructions(this.settings, options.background()),
      onReady: () => {
        this.knownMatches.clear()
        this.replay()
        options.emit({ type: 'status', status: 'ready' })
      },
      onLost: () => options.emit({ type: 'status', status: 'connecting' }),
      onHeard: ({ id, text, done }) => {
        // Text can arrive after a switch, so the speaker is decided once, when the turn first shows up.
        const kind = this.entries.get(id)?.kind ?? (this.settings.system ? 'them' : 'me')
        this.show({ id, kind, text }, done)
      },
      onAnswer: (answer) => this.show({ ...answer, kind: 'answer' }, false),
      onError: (message) => options.emit({ type: 'error', message })
    })
  }

  get ready(): boolean {
    return this.answers.ready
  }

  setSettings(settings: Settings): void {
    for (const source of SOURCES) {
      // Anyone whose sound still goes to the same place keeps talking undisturbed.
      if (destination(source, settings) !== destination(source, this.settings)) this.finishTurn(source)
    }
    this.settings = settings
    for (const source of SOURCES) {
      if (destination(source, settings) === 'transcript') this.transcripts[source] ??= this.openTranscript(source)
    }
    this.updateInstructions()
  }

  setPause(pauseMs: number): void {
    for (const source of SOURCES) this.detectors[source].pauseMs = pauseMs
  }

  /** Told to OpenAI just before the next answer, not on every letter the owner types. */
  backgroundChanged(): void {
    this.backgroundIsOld = true
  }

  hear(source: Source, pcm: Int16Array): void {
    if (!this.settings[source]) return
    for (const event of this.detectors[source].push(pcm)) {
      if (event.type === 'audio') this.target(source).hear(event.pcm)
      else this.endTurn(source, event.type, performance.now() - this.detectors[source].pauseMs)
    }
  }

  ask(text: string): boolean {
    if (!this.ready) return false
    this.show({ id: randomUUID(), kind: 'typed', text }, true)
    this.useNewBackground()
    this.addMatches(text)
    this.answers.answerText(`${LABELS.typed}: ${text}`, performance.now())
    return true
  }

  /** Answers what was heard so far, without waiting for the pause. */
  answerNow(): void {
    const answered = SOURCES.map((source) => this.finishTurn(source))
    if (answered.includes(true)) return
    this.askedEarlyAt = performance.now()
    this.answerOnceWritten()
  }

  close(): void {
    this.answers.close()
    for (const source of SOURCES) this.transcripts[source]?.close()
  }

  private isAnswered(source: Source): boolean {
    return destination(source, this.settings) === 'answers'
  }

  private target(source: Source): AnswerSession | TranscriptStream {
    return this.isAnswered(source) ? this.answers : this.transcripts[source]!
  }

  /** True when it asked for an answer. */
  private endTurn(source: Source, how: 'end' | 'discard', endedAt: number): boolean {
    if (how === 'discard') this.target(source).forgetTurn()
    else if (this.isAnswered(source)) {
      this.useNewBackground()
      return this.answers.answerTurn(endedAt)
    } else this.transcripts[source]!.endTurn()
    return false
  }

  // Words that only go to a transcript must arrive first, or the answer would miss them.
  private answerOnceWritten(): void {
    if (this.askedEarlyAt === null || SOURCES.some((source) => this.transcripts[source]?.writing)) return
    const askedAt = this.askedEarlyAt
    this.askedEarlyAt = null
    if (![...this.entries.values()].some(({ text }) => text)) {
      return this.options.emit({ type: 'error', message: 'Nothing has been heard yet.' })
    }
    this.useNewBackground()
    this.addMatches(this.saidSinceAnswer())
    this.answers.answerSoFar(askedAt)
  }

  /** Tells OpenAI what the folders have on this, once per connection. */
  private addMatches(words: string): void {
    const notes = this.options.search(words).map(({ file, text }) => `From my files, ${file}:\n${text}`)
    for (const note of notes.filter((note) => !this.knownMatches.has(note))) {
      this.knownMatches.add(note)
      this.answers.addText(note)
    }
  }

  private saidSinceAnswer(): string {
    const all = [...this.entries.values()]
    const last = all.findLastIndex(({ kind }) => kind === 'answer')
    return all.slice(last + 1).map(({ text }) => text).join(' ').slice(-SEARCHED_CHARACTERS)
  }

  private useNewBackground(): void {
    if (this.backgroundIsOld) this.updateInstructions()
  }

  private updateInstructions(): void {
    this.backgroundIsOld = false
    this.answers.updateInstructions()
  }

  /** True when it asked for an answer. */
  private finishTurn(source: Source): boolean {
    const [event] = this.detectors[source].flush()
    return event !== undefined && event.type !== 'audio' && this.endTurn(source, event.type, performance.now())
  }

  // Stays open once opened, because the last words are still being written down after a switch.
  private openTranscript(source: Source): TranscriptStream {
    const kind = source === 'system' ? 'them' : 'me'
    return new TranscriptStream({
      url: this.options.url,
      key: this.options.key,
      onHeard: ({ id, text, done }) => {
        this.show({ id, kind, text }, done)
        if (done && text) this.answers.addNote(`${LABELS[kind]}: ${text}`)
        this.answerOnceWritten()
      },
      onLost: () => this.answerOnceWritten(),
      onError: (message) => this.options.emit({ type: 'error', message })
    })
  }

  private show(line: Omit<Entry, 'at'>, done: boolean): void {
    const entry = { ...line, at: this.entries.get(line.id)?.at ?? this.nextAt() }
    if (done && !entry.text) {
      this.entries.delete(entry.id)
      this.options.emit({ type: 'remove', id: entry.id })
      return
    }
    this.entries.set(entry.id, entry)
    this.options.emit({ type: 'entry', entry })
  }

  private nextAt(): number {
    this.lastAt = Math.max(Date.now(), this.lastAt + 1)
    return this.lastAt
  }

  // A new connection knows nothing, so it is told what was said before.
  private replay(): void {
    const said = [...this.entries.values()].filter(({ text }) => text).map(({ kind, text }) => `${LABELS[kind]}: ${text}`).join('\n')
    if (said) this.answers.addNote(`What was said so far:\n${said.slice(-REPLAY_CHARACTERS)}`)
  }
}
