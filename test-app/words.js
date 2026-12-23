// Measures how soon spoken words are written down, and whether notes added just before a
// question slow the answer. Folder search needs both: it can only look for words it has.
const { loadQuestion, median } = require('./speed')

const URL = 'wss://api.openai.com/v1/realtime'
const RATE = 24_000
const FRAME_MS = 20
const FRAME_BYTES = (RATE * 2 * FRAME_MS) / 1000
const PAUSE_MS = 300 // the shortest pause in the real app
const LISTEN_AFTER_MS = 3_000
const LIMIT_MS = 30_000
const RUNS = 4
const NOTE_CHARACTERS = 3_000

const RECORDINGS = [['English', 'question-english.wav'], ['Hindi', 'question-hindi.wav'], ['Mixed', 'question-mixed.wav']]
const HEARD = 'conversation.item.input_audio_transcription.'
const NOTE = 'The plan for the garden project covers paths, plants, water and light. '.repeat(50).slice(0, NOTE_CHARACTERS)

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

const input = (delay) => ({
  format: { type: 'audio/pcm', rate: RATE },
  transcription: { model: 'gpt-live-transcribe', languages: ['en', 'hi'], ...(delay && { delay }) },
  turn_detection: null
})

/** Opens a connection, sets it up, and keeps every event with the time it arrived. */
async function connect({ key, url, session }) {
  const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${key}` } })
  const events = []
  let failure = null
  socket.onmessage = ({ data }) => {
    const event = JSON.parse(data)
    events.push({ at: performance.now(), event })
    if (event.type === 'error') failure = event.error.message
  }
  socket.onclose = ({ code, reason }) => { failure ??= `Connection closed (${code}) ${reason}` }
  const send = (event) => socket.send(JSON.stringify(event))
  const find = async (type, from = 0) => {
    const limit = performance.now() + LIMIT_MS
    while (performance.now() < limit) {
      const found = events.slice(from).find(({ event }) => event.type === type)
      if (found) return found
      if (failure) throw new Error(failure)
      await sleep(2)
    }
    throw new Error(`No ${type} within ${LIMIT_MS} ms`)
  }
  await find('session.created')
  send({ type: 'session.update', session })
  await find('session.updated')
  return { send, find, events, close: () => socket.close() }
}

/** Plays a recording at the speed of real speech, then the pause the app waits for. Returns when the speech ended. */
async function speak(send, pcm) {
  const sound = Buffer.concat([pcm, Buffer.alloc((RATE * 2 * PAUSE_MS) / 1000)])
  const start = performance.now()
  for (let offset = 0; offset < sound.length; offset += FRAME_BYTES) {
    const frame = sound.subarray(offset, offset + FRAME_BYTES)
    await sleep(Math.max(0, start + ((offset + frame.length) / FRAME_BYTES) * FRAME_MS - performance.now()))
    send({ type: 'input_audio_buffer.append', audio: frame.toString('base64') })
  }
  return start + (pcm.length / FRAME_BYTES) * FRAME_MS
}

const textUntil = (events, at) => events
  .filter((entry) => entry.at <= at && entry.event.type === `${HEARD}delta`)
  .map(({ event }) => event.delta).join('')

async function timeWords({ key, url, delay, report }) {
  const link = await connect({ key, url: `${url}?intent=transcription`, session: { type: 'transcription', audio: { input: input(delay) } } })
  try {
    for (const [language, file] of RECORDINGS) {
      const from = link.events.length
      const speechEnded = await speak(link.send, loadQuestion(file))
      const pauseEnded = performance.now()
      link.send({ type: 'input_audio_buffer.commit' })
      const final = await link.find(`${HEARD}completed`, from)
      await sleep(LISTEN_AFTER_MS)
      const seen = link.events.slice(from)
      const deltas = seen.filter(({ event }) => event.type === `${HEARD}delta`)
      const after = (at) => (at === undefined ? 'never' : `${Math.round(at - speechEnded)} ms`)
      report([
        `${language}, delay ${delay ?? 'not set'}`,
        `  had when the pause ended: "${textUntil(seen, pauseEnded).trim()}"`,
        `  in the end: "${final.event.transcript.trim()}"`,
        `  after the last sound: last piece ${after(deltas.at(-1)?.at)}, finished ${after(final.at)}`
      ].join('\n'))
    }
  } finally {
    link.close()
  }
}

async function timeAnswers({ key, url, report }) {
  const session = {
    type: 'realtime', output_modalities: ['text'], instructions: 'Answer in one short sentence.', audio: { input: input() }
  }
  const link = await connect({ key, url: `${url}?model=gpt-realtime-2.1-mini`, session })
  const waits = { plain: [], notes: [], written: [] }
  try {
    const question = loadQuestion()
    // The first round warms up the connection and is not counted.
    for (let run = 0; run <= RUNS * 2; run++) {
      const withNotes = run % 2 === 0
      const from = link.events.length
      const speechEnded = await speak(link.send, question)
      if (withNotes) {
        const content = [{ type: 'input_text', text: `Note ${run}: ${NOTE}` }]
        link.send({ type: 'conversation.item.create', item: { type: 'message', role: 'user', content } })
      }
      link.send({ type: 'input_audio_buffer.commit' })
      link.send({ type: 'response.create' })
      const first = await link.find('response.output_text.delta', from)
      const written = await link.find(`${HEARD}completed`, from)
      await link.find('response.done', from)
      if (run > 0) {
        waits[withNotes ? 'notes' : 'plain'].push(Math.round(first.at - speechEnded))
        waits.written.push(Math.round(written.at - speechEnded))
      }
      await sleep(500)
    }
  } finally {
    link.close()
  }
  const line = (name, all) => `  ${name}: middle ${median(all)} ms, range ${Math.min(...all)} to ${Math.max(...all)}`
  report(['Answers, from the last sound to the first word', line('without notes', waits.plain),
    line(`with ${NOTE_CHARACTERS} characters of notes`, waits.notes), line('question written down', waits.written)].join('\n'))
}

/** One setup failing, for example because a setting is not allowed, must not hide the others. */
async function measureWords(key, report, url = URL) {
  if (!key) throw new Error('No OpenAI API key given')
  const checks = [
    ['Words, delay not set', timeWords({ key, url, report })],
    ['Words, delay minimal', timeWords({ key, url, delay: 'minimal', report })],
    ['Answers', timeAnswers({ key, url, report })]
  ]
  await Promise.all(checks.map(([name, check]) => check.catch((error) => report(`${name} failed: ${error.message}`))))
  report('Done')
}

module.exports = { measureWords }
