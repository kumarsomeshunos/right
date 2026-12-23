import { PauseDetector, type SpeechEvent } from './pauseDetector.ts'
import { TranscriptStream } from './transcriptStream.ts'

/** How long to wait for the last words after the owner stops. */
const LAST_WORDS_MS = 5_000

type Options = {
  url: string
  key: string
  onReady: (ready: boolean) => void
  onWords: (words: string) => void
  onError: (message: string) => void
}

/** Writes down what the owner says about a call. It is not part of the conversation and is never answered. */
export class Dictation {
  private detector = new PauseDetector()
  private stream: TranscriptStream
  private stopped = false
  private giveUp: NodeJS.Timeout | undefined

  constructor(options: Options) {
    this.stream = new TranscriptStream({
      ...options,
      onReady: () => !this.stopped && options.onReady(true),
      onLost: () => !this.stopped && options.onReady(false),
      onHeard: ({ text, done }) => {
        if (!done) return
        if (text) options.onWords(text)
        this.closeWhenWritten()
      }
    })
  }

  hear(pcm: Int16Array): void {
    if (!this.stopped) this.handle(this.detector.push(pcm))
  }

  /** Words already said still arrive after this. */
  stop(): void {
    if (this.stopped) return
    this.handle(this.detector.flush())
    this.stopped = true
    this.giveUp = setTimeout(() => this.stream.close(), LAST_WORDS_MS)
    this.closeWhenWritten()
  }

  private handle(events: SpeechEvent[]): void {
    for (const event of events) {
      if (event.type === 'audio') this.stream.hear(event.pcm)
      else if (event.type === 'discard') this.stream.forgetTurn()
      else this.stream.endTurn()
    }
  }

  private closeWhenWritten(): void {
    if (!this.stopped || this.stream.writing) return
    clearTimeout(this.giveUp)
    this.stream.close()
  }
}
