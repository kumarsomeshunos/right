import { randomUUID } from 'node:crypto'
import { HeardText } from './heardText.ts'
import { RealtimeSocket, TRANSCRIBED_INPUT, type ServerEvent } from './realtimeSocket.ts'

export const ANSWER_PATH = '?model=gpt-realtime-2.1-mini'

type Options = {
  url: string
  key: string
  instructions: () => string
  onReady: () => void
  onLost: () => void
  onHeard: ConstructorParameters<typeof HeardText>[0]
  onAnswer: (answer: { id: string; text: string; waitMs: number }) => void
  onError: (message: string) => void
}

/** The live connection that hears questions and writes answers, one at a time. */
export class AnswerSession {
  private options: Options
  private socket: RealtimeSocket
  private heard: HeardText
  private answering: { id: string; askedAt: number; text: string; waitMs: number } | null = null
  /** When the newest question that came in during an answer ended. It is answered next. */
  private nextAskedAt: number | null = null
  /** Something was said that no answer has taken into account yet. */
  private hasNews = false

  constructor(options: Options) {
    this.options = options
    this.heard = new HeardText(options.onHeard)
    this.socket = new RealtimeSocket({
      url: options.url + ANSWER_PATH,
      key: options.key,
      session: () => ({
        type: 'realtime',
        output_modalities: ['text'],
        instructions: options.instructions(),
        audio: { input: TRANSCRIBED_INPUT }
      }),
      onReady: options.onReady,
      onLost: () => {
        this.answering = null
        this.nextAskedAt = null
        this.heard.finishAll()
        options.onLost()
      },
      onError: options.onError,
      onEvent: (event) => this.receive(event)
    })
  }

  get ready(): boolean {
    return this.socket.ready
  }

  updateInstructions(): void {
    this.socket.updateSession()
  }

  hear(pcm: Int16Array): void {
    this.socket.appendAudio(pcm)
  }

  forgetTurn(): void {
    this.socket.clearAudio()
  }

  /** False when there was too little sound to answer. */
  answerTurn(askedAt: number): boolean {
    if (!this.socket.commitAudio()) return false
    this.hasNews = true
    this.requestAnswer(askedAt)
    return true
  }

  /** Answers from what it already knows. An answer that is being written and already covers it is enough. */
  answerSoFar(askedAt: number): void {
    if (!this.answering || this.hasNews) this.requestAnswer(askedAt)
  }

  answerText(text: string, askedAt: number): void {
    this.addNote(text)
    this.requestAnswer(askedAt)
  }

  /** Adds something that was said, without answering it. */
  addNote(text: string): void {
    this.hasNews = true
    this.addText(text)
  }

  /** Adds something to know. It is not news: nobody said it, so on its own it needs no answer. */
  addText(text: string): void {
    this.socket.send({
      type: 'conversation.item.create',
      item: { type: 'message', role: 'user', content: [{ type: 'input_text', text }] }
    })
  }

  close(): void {
    this.socket.close()
  }

  // OpenAI allows one answer at a time and refuses a second request while one is being written.
  private requestAnswer(askedAt: number): void {
    if (this.answering) {
      this.nextAskedAt = askedAt
      return
    }
    this.hasNews = false
    const id = randomUUID()
    this.answering = { id, askedAt, text: '', waitMs: 0 }
    this.socket.send({ type: 'response.create', event_id: id })
  }

  private receive(event: ServerEvent): void {
    this.heard.handle(event)
    if (!this.answering) return
    if (event.type === 'response.output_text.delta') return this.addWords(event)
    if (event.type === 'response.done') return this.finishAnswer(event.response)
    if (event.type === 'error' && event.error.event_id === this.answering.id) this.answerNext()
  }

  private addWords(event: ServerEvent): void {
    const answer = this.answering!
    if (!answer.text) answer.waitMs = Math.round(performance.now() - answer.askedAt)
    answer.text += event.delta
    this.options.onAnswer({ id: answer.id, text: answer.text, waitMs: answer.waitMs })
  }

  private finishAnswer(response: { status: string; status_details?: any }): void {
    if (response.status !== 'completed') {
      const details = response.status_details
      this.options.onError(`The answer stopped early: ${details?.error?.message ?? details?.reason ?? response.status}`)
    }
    this.answerNext()
  }

  private answerNext(): void {
    const askedAt = this.nextAskedAt
    this.answering = null
    this.nextAskedAt = null
    if (askedAt !== null) this.requestAnswer(askedAt)
  }
}
