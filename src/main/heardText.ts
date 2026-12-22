import type { ServerEvent } from './realtimeSocket.ts'

const PREFIX = 'conversation.item.input_audio_transcription.'

type Listener = (heard: { id: string; text: string; done: boolean }) => void

/** Follows the written version of what was said, which arrives in pieces and sometimes after the answer. */
export class HeardText {
  private texts = new Map<string, string>()
  private listener: Listener

  constructor(listener: Listener) {
    this.listener = listener
  }

  handle(event: ServerEvent): void {
    const id = event.item_id
    if (event.type === 'input_audio_buffer.committed') return this.update(id, this.texts.get(id) ?? '')
    if (event.type === `${PREFIX}delta`) return this.update(id, (this.texts.get(id) ?? '') + event.delta)
    if (event.type === `${PREFIX}completed`) return this.finish(id, event.transcript)
    if (event.type === `${PREFIX}failed`) return this.finish(id, this.texts.get(id) ?? '')
  }

  private update(id: string, text: string): void {
    this.texts.set(id, text)
    this.listener({ id, text, done: false })
  }

  private finish(id: string, text: string): void {
    this.texts.delete(id)
    this.listener({ id, text: text.trim(), done: true })
  }
}
