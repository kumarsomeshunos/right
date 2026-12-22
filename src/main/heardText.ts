import { randomUUID } from 'node:crypto'
import type { ServerEvent } from './realtimeSocket.ts'

const PREFIX = 'conversation.item.input_audio_transcription.'

type Listener = (heard: { id: string; text: string; done: boolean }) => void

/** Follows the written version of what was said, which arrives in pieces and sometimes after the answer. */
export class HeardText {
  /** By OpenAI's id. Ours is unique across connections and sessions, so saved lines never overwrite each other. */
  private lines = new Map<string, { id: string; text: string }>()
  private listener: Listener

  constructor(listener: Listener) {
    this.listener = listener
  }

  handle(event: ServerEvent): void {
    if (event.type === 'input_audio_buffer.committed') return this.add(event.item_id, '')
    if (event.type === `${PREFIX}delta`) return this.add(event.item_id, event.delta)
    if (event.type === `${PREFIX}completed`) return this.finish(event.item_id, event.transcript)
    if (event.type === `${PREFIX}failed`) return this.finish(event.item_id)
  }

  /** After a lost connection nothing more will arrive for the lines still being written. */
  finishAll(): void {
    for (const itemId of [...this.lines.keys()]) this.finish(itemId)
  }

  private line(itemId: string): { id: string; text: string } {
    const line = this.lines.get(itemId) ?? { id: randomUUID(), text: '' }
    this.lines.set(itemId, line)
    return line
  }

  private add(itemId: string, text: string): void {
    const line = this.line(itemId)
    line.text += text
    this.listener({ ...line, done: false })
  }

  private finish(itemId: string, text?: string): void {
    const line = this.line(itemId)
    this.lines.delete(itemId)
    this.listener({ id: line.id, text: (text ?? line.text).trim(), done: true })
  }
}
