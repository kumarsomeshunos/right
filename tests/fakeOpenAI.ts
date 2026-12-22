import { createHash } from 'node:crypto'
import { createServer, type IncomingMessage } from 'node:http'
import type { AddressInfo } from 'node:net'
import type { Duplex } from 'node:stream'

const ALLOWED_SESSION_FIELDS = {
  realtime: ['type', 'output_modalities', 'instructions', 'audio'],
  transcription: ['type', 'audio']
}
const BYTES_PER_MS = 48
const MIN_COMMIT_MS = 100
const OPCODE_CLOSE = 8

export type Received = { type: string; [field: string]: any }

/** One client connection, with everything it sent. */
export class FakeConnection {
  readonly kind: 'answers' | 'transcript'
  readonly received: Received[] = []
  readonly refused: string[] = []
  private socket: Duplex
  private incoming = Buffer.alloc(0)
  private configured = false
  private answering = false
  private bufferedMs = 0
  private items = 0
  private answers = 0
  private thinkMs: number

  constructor(socket: Duplex, url: string, thinkMs: number, rejectKey: boolean) {
    this.socket = socket
    this.thinkMs = thinkMs
    this.kind = url.includes('intent=transcription') ? 'transcript' : 'answers'
    socket.on('data', (data: Buffer) => this.read(data))
    socket.on('error', () => {})
    if (rejectKey) {
      this.send({ type: 'error', error: { message: 'Incorrect API key provided' } })
      socket.end()
    } else {
      this.send({ type: 'session.created' })
    }
  }

  sent(type: string): Received[] {
    return this.received.filter((event) => event.type === type)
  }

  drop(): void {
    this.socket.destroy()
  }

  private send(event: object): void {
    if (this.socket.destroyed) return
    const body = Buffer.from(JSON.stringify(event))
    const head = body.length < 126 ? Buffer.from([0x81, body.length]) : Buffer.from([0x81, 126, body.length >> 8, body.length & 255])
    this.socket.write(Buffer.concat([head, body]))
  }

  private refuse(message: string, event: Received): void {
    this.refused.push(message)
    this.send({ type: 'error', error: { message, event_id: event.event_id } })
  }

  private read(data: Buffer): void {
    this.incoming = Buffer.concat([this.incoming, data])
    while (this.incoming.length >= 6) {
      let length = this.incoming[1] & 127
      let start = 2
      if (length === 126) {
        if (this.incoming.length < 8) return
        length = this.incoming.readUInt16BE(2)
        start = 4
      }
      const end = start + 4 + length
      if (this.incoming.length < end) return
      const mask = this.incoming.subarray(start, start + 4)
      const body = Buffer.from(this.incoming.subarray(start + 4, end)).map((byte, i) => byte ^ mask[i % 4])
      const opcode = this.incoming[0] & 15
      this.incoming = this.incoming.subarray(end)
      if (opcode === OPCODE_CLOSE) return void this.socket.end()
      this.handle(JSON.parse(Buffer.from(body).toString()))
    }
  }

  private handle(event: Received): void {
    this.received.push(event)
    if (event.type === 'session.update') return this.configure(event)
    if (!this.configured) return this.refuse('Sent before the session was set up', event)
    if (event.type === 'input_audio_buffer.append') this.bufferedMs += Buffer.from(event.audio, 'base64').length / BYTES_PER_MS
    if (event.type === 'input_audio_buffer.clear') this.bufferedMs = 0
    if (event.type === 'input_audio_buffer.commit') this.commit(event)
    if (event.type === 'response.create') this.answer(event)
  }

  private configure(event: Received): void {
    const type = this.kind === 'answers' ? 'realtime' : 'transcription'
    const unknown = Object.keys(event.session).filter((field) => !ALLOWED_SESSION_FIELDS[type].includes(field))
    if (event.session.type !== type || unknown.length > 0) return this.refuse(`Bad session: ${event.session.type} ${unknown}`, event)
    if (event.session.audio.input.turn_detection !== null) return this.refuse('This model needs turn_detection null', event)
    this.configured = true
    this.send({ type: 'session.updated' })
  }

  private commit(event: Received): void {
    if (this.bufferedMs < MIN_COMMIT_MS) return this.refuse('buffer too small', event)
    this.bufferedMs = 0
    const item_id = `${this.kind}-item-${++this.items}`
    this.send({ type: 'input_audio_buffer.committed', item_id })
    const type = 'conversation.item.input_audio_transcription'
    this.send({ type: `${type}.delta`, item_id, delta: 'spoken ' })
    this.send({ type: `${type}.completed`, item_id, transcript: `spoken words ${this.items}` })
  }

  private answer(event: Received): void {
    if (this.kind !== 'answers') return this.refuse('A transcription session cannot answer', event)
    if (this.answering) return this.refuse('Conversation already has an active response', event)
    this.answering = true
    const response_id = `response-${++this.answers}`
    this.send({ type: 'response.created', response: { id: response_id } })
    setTimeout(() => {
      this.send({ type: 'response.output_text.delta', response_id, delta: 'Answer ' })
      this.send({ type: 'response.output_text.delta', response_id, delta: String(this.answers) })
      this.answering = false
      this.send({ type: 'response.done', response: { id: response_id, status: 'completed' } })
    }, this.thinkMs)
  }
}

/** A local stand-in for OpenAI that refuses what the real one refuses. */
export async function startFakeOpenAI({ thinkMs = 50, rejectKey = false } = {}) {
  const connections: FakeConnection[] = []
  const server = createServer()
  server.on('upgrade', (request: IncomingMessage, socket: Duplex) => {
    const accept = createHash('sha1')
      .update(`${request.headers['sec-websocket-key']}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`)
      .digest('base64')
    socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`)
    connections.push(new FakeConnection(socket, request.url ?? '', thinkMs, rejectKey))
  })
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  return {
    url: `ws://127.0.0.1:${(server.address() as AddressInfo).port}`,
    connections,
    close: () => {
      for (const connection of connections) connection.drop()
      server.close()
    }
  }
}
