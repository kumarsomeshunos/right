import { HeardText } from './heardText.ts'
import { RealtimeSocket, TRANSCRIBED_INPUT } from './realtimeSocket.ts'

export const TRANSCRIPT_PATH = '?intent=transcription'

type Options = {
  url: string
  key: string
  onHeard: ConstructorParameters<typeof HeardText>[0]
  onError: (message: string) => void
}

/** Writes down what one source says and never answers. */
export class TranscriptStream {
  private socket: RealtimeSocket

  constructor(options: Options) {
    const heard = new HeardText(options.onHeard)
    this.socket = new RealtimeSocket({
      url: options.url + TRANSCRIPT_PATH,
      key: options.key,
      session: () => ({ type: 'transcription', audio: { input: TRANSCRIBED_INPUT } }),
      onReady: () => {},
      onLost: () => heard.finishAll(),
      onError: options.onError,
      onEvent: (event) => heard.handle(event)
    })
  }

  hear(pcm: Int16Array): void {
    this.socket.appendAudio(pcm)
  }

  forgetTurn(): void {
    this.socket.clearAudio()
  }

  endTurn(): void {
    this.socket.commitAudio()
  }

  close(): void {
    this.socket.close()
  }
}
