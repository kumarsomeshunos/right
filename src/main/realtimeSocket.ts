import { FRAME_MS, SAMPLE_RATE } from '../shared/audio.ts'

const FIRST_RETRY_MS = 1_000
const LONGEST_RETRY_MS = 30_000
/** OpenAI refuses to commit less audio than this. */
const MIN_COMMIT_MS = 100

const AUDIO_FORMAT = { type: 'audio/pcm', rate: SAMPLE_RATE }
/** Writes down English and Hindi speech. It has no pause detection of its own, so that must be null. */
export const TRANSCRIBED_INPUT = {
  format: AUDIO_FORMAT,
  transcription: { model: 'gpt-live-transcribe', languages: ['en', 'hi'] },
  turn_detection: null
}

export type ServerEvent = { type: string; [field: string]: any }

type Options = {
  url: string
  key: string
  session: () => object
  onReady: () => void
  onLost: () => void
  onEvent: (event: ServerEvent) => void
  onError: (message: string) => void
}

/** One connection to OpenAI that sets itself up and reconnects when it drops. */
export class RealtimeSocket {
  ready = false
  private options: Options
  private socket: WebSocket | null = null
  private retry: NodeJS.Timeout | undefined
  private retryMs = FIRST_RETRY_MS
  private closed = false
  /** OpenAI already said what is wrong, so a vaguer message must not replace it. */
  private explained = false
  private bufferedMs = 0

  constructor(options: Options) {
    this.options = options
    this.connect()
  }

  send(event: object): boolean {
    if (!this.ready) return false
    this.socket!.send(JSON.stringify(event))
    return true
  }

  /** Sends the session settings again after they change. Before the connection is ready they go out anyway. */
  updateSession(): void {
    this.send({ type: 'session.update', session: this.options.session() })
  }

  appendAudio(pcm: Int16Array): void {
    const audio = Buffer.from(pcm.buffer, pcm.byteOffset, pcm.byteLength).toString('base64')
    if (this.send({ type: 'input_audio_buffer.append', audio })) this.bufferedMs += FRAME_MS
  }

  /** False when there is too little audio, which happens if the connection dropped during the turn. */
  commitAudio(): boolean {
    if (this.bufferedMs < MIN_COMMIT_MS) {
      this.clearAudio()
      return false
    }
    this.bufferedMs = 0
    return this.send({ type: 'input_audio_buffer.commit' })
  }

  clearAudio(): void {
    if (this.bufferedMs > 0) this.send({ type: 'input_audio_buffer.clear' })
    this.bufferedMs = 0
  }

  close(): void {
    this.closed = true
    this.ready = false
    clearTimeout(this.retry)
    this.socket?.close()
  }

  private connect(): void {
    const socket = new WebSocket(this.options.url, { headers: { Authorization: `Bearer ${this.options.key}` } })
    this.socket = socket
    this.explained = false
    socket.onmessage = ({ data }) => {
      if (!this.closed) this.receive(JSON.parse(String(data)))
    }
    socket.onclose = () => this.lost()
  }

  private receive(event: ServerEvent): void {
    if (event.type === 'session.created') {
      this.socket!.send(JSON.stringify({ type: 'session.update', session: this.options.session() }))
    } else if (event.type === 'session.updated' && !this.ready) {
      this.ready = true
      this.retryMs = FIRST_RETRY_MS
      this.options.onReady()
    } else if (event.type === 'error' || event.type.endsWith('input_audio_transcription.failed')) {
      this.explained = true
      this.options.onError(event.error.message)
    }
    this.options.onEvent(event)
  }

  private lost(): void {
    if (this.closed) return
    if (!this.ready && !this.explained && this.retryMs === FIRST_RETRY_MS) {
      this.options.onError('Could not connect to OpenAI. Check the internet connection and the key. Still trying.')
    }
    this.ready = false
    this.bufferedMs = 0
    this.options.onLost()
    this.retry = setTimeout(() => this.connect(), this.retryMs)
    this.retryMs = Math.min(this.retryMs * 2, LONGEST_RETRY_MS)
  }
}
