import { HeardText } from './heardText.ts'
import { RealtimeSocket, TRANSCRIBED_INPUT } from './realtimeSocket.ts'

export const TRANSCRIPT_PATH = '?intent=transcription'

type Options = {
  url: string
  key: string
  onReady?: () => void
  onLost?: () => void
  onHeard: ConstructorParameters<typeof HeardText>[0]
  onError: (message: string) => void
}

/** Writes down what one source says and never answers. */
export class TranscriptStream {
  private socket: RealtimeSocket
  private unwritten = 0

  constructor(options: Options) {
    const heard = new HeardText((line) => {
      if (line.done) this.unwritten = Math.max(0, this.unwritten - 1)
      options.onHeard(line)
    })
    this.socket = new RealtimeSocket({
      url: options.url + TRANSCRIPT_PATH,
      key: options.key,
      session: () => ({ type: 'transcription', audio: { input: TRANSCRIBED_INPUT } }),
      onReady: () => options.onReady?.(),
      onLost: () => {
        this.unwritten = 0
        heard.finishAll()
        options.onLost?.()
      },
      onError: options.onError,
      onEvent: (event) => heard.handle(event)
    })
  }

  /** Whether words that were already said are still on their way. */
  get writing(): boolean {
    return this.unwritten > 0
  }

  hear(pcm: Int16Array): void {
    this.socket.appendAudio(pcm)
  }

  forgetTurn(): void {
    this.socket.clearAudio()
  }

  endTurn(): void {
    if (this.socket.commitAudio()) this.unwritten++
  }

  close(): void {
    this.socket.close()
  }
}
