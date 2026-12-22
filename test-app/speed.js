// Measures the wait from the end of a spoken question to the first word of the answer,
// then asks in English, Hindi and a mix of both to show how the answers sound.
const fs = require('node:fs')
const path = require('node:path')

const URL = 'wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini'
const RATE = 24_000
const CHUNK_MS = 40
const CHUNK_BYTES = (RATE * 2 * CHUNK_MS) / 1000
const SILENCE = Buffer.alloc(CHUNK_BYTES).toString('base64')
const QUIET = 300 // 16-bit sample level below which the recording counts as silence
const RUNS = 6
const RUN_LIMIT_MS = 30_000

const serverPause = (ms) => ({
  type: 'server_vad', threshold: 0.5, prefix_padding_ms: 300, silence_duration_ms: ms,
  create_response: true, interrupt_response: false
})

const SETUPS = [
  { name: 'OpenAI waits for a 500 ms pause (as in v1)', turnDetection: serverPause(500) },
  { name: 'OpenAI waits for a 200 ms pause', turnDetection: serverPause(200) },
  { name: 'App asks at once (fastest possible)', turnDetection: null }
]

// Private and not in git. Without it the answers use a plain voice.
const VOICE_FILE = path.join(__dirname, '..', '.context', 'my-voice.md')
const PLAIN_VOICE = 'Answer in the language of the question, in one or two short sentences. Write Hindi in English letters, never in Devanagari.'
const VOICE_QUESTIONS = [['English', 'question-english.wav'], ['Hindi', 'question-hindi.wav'], ['Mixed', 'question-mixed.wav']]

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

// 24 kHz mono 16-bit question, cut right after the last spoken sample.
function loadQuestion(name = 'question.wav') {
  const wav = fs.readFileSync(path.join(__dirname, name))
  const data = wav.indexOf('data', 12, 'latin1')
  const pcm = wav.subarray(data + 8, data + 8 + wav.readUInt32LE(data + 4))
  let end = pcm.length - 2
  while (end > 0 && Math.abs(pcm.readInt16LE(end)) < QUIET) end -= 2
  return pcm.subarray(0, end + 2)
}

function connect({ key, url, turnDetection, instructions }) {
  const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${key}` } })
  const waiting = new Map()
  let failure = null
  const fail = (message) => {
    failure = new Error(message)
    for (const { reject } of waiting.values()) reject(failure)
    waiting.clear()
  }
  const next = (type) => failure ? Promise.reject(failure) : new Promise((resolve, reject) => {
    const timer = setTimeout(() => { waiting.delete(type); reject(new Error(`No ${type} within ${RUN_LIMIT_MS} ms`)) }, RUN_LIMIT_MS)
    const settle = (done) => (value) => { clearTimeout(timer); done(value) }
    waiting.set(type, { resolve: settle(resolve), reject: settle(reject) })
  })
  const send = (event) => socket.send(JSON.stringify(event))
  socket.onmessage = ({ data }) => {
    const at = performance.now()
    const event = JSON.parse(data)
    if (event.type === 'error') return fail(event.error.message)
    waiting.get(event.type)?.resolve({ at, event })
    waiting.delete(event.type)
  }
  socket.onerror = () => fail('Could not connect to OpenAI. Check the key and the internet connection.')
  socket.onclose = ({ code, reason }) => fail(`Connection closed (${code}) ${reason}`)
  const ready = (async () => {
    await next('session.created')
    const updated = next('session.updated')
    send({
      type: 'session.update',
      session: {
        type: 'realtime',
        output_modalities: ['text'],
        instructions,
        audio: { input: { format: { type: 'audio/pcm', rate: RATE }, turn_detection: turnDetection } }
      }
    })
    await updated
  })()
  return { ready, next, send, close: () => socket.close() }
}

// Sends audio at the speed of real speech, as live capture would.
async function speak(send, pcm) {
  const start = performance.now()
  for (let offset = 0, n = 1; offset < pcm.length; offset += CHUNK_BYTES, n++) {
    const chunk = pcm.subarray(offset, offset + CHUNK_BYTES)
    await sleep(Math.max(0, start + (n - 1) * CHUNK_MS + (chunk.length / CHUNK_BYTES) * CHUNK_MS - performance.now()))
    send({ type: 'input_audio_buffer.append', audio: chunk.toString('base64') })
  }
  return performance.now()
}

async function askOnce(link, question, appAsks) {
  const firstWord = link.next('response.output_text.delta')
  const finished = link.next('response.done')
  finished.catch(() => {}) // reported through firstWord when the connection fails
  const speechEnded = await speak(link.send, question)
  let quiet
  if (appAsks) {
    link.send({ type: 'input_audio_buffer.commit' })
    link.send({ type: 'response.create' })
  } else {
    quiet = setInterval(() => link.send({ type: 'input_audio_buffer.append', audio: SILENCE }), CHUNK_MS)
  }
  try {
    const { at } = await firstWord
    const { event } = await finished
    if (event.response.status !== 'completed') throw new Error(`Answer ended as ${event.response.status}`)
    await sleep(700) // a clear gap before the next question
    const text = event.response.output.flatMap((item) => item.content ?? []).map((part) => part.text ?? '').join('')
    return { wait: Math.round(at - speechEnded), text }
  } finally {
    clearInterval(quiet)
  }
}

const median = (values) => {
  const sorted = [...values].sort((a, b) => a - b)
  const middle = sorted.length / 2
  return Number.isInteger(middle) ? Math.round((sorted[middle - 1] + sorted[middle]) / 2) : sorted[Math.floor(middle)]
}

async function withLink(options, use) {
  const link = connect(options)
  try {
    await link.ready
    return await use(link)
  } finally {
    link.close()
  }
}

async function measureSetup({ key, url, setup, report }) {
  const question = loadQuestion()
  const waits = await withLink({ key, url, turnDetection: setup.turnDetection, instructions: 'Answer in one short sentence.' }, async (link) => {
    const all = []
    for (let run = 0; run < RUNS; run++) all.push((await askOnce(link, question, !setup.turnDetection)).wait)
    return all
  })
  const [first, ...rest] = waits
  report(`${setup.name}\n  middle ${median(rest)} ms, range ${Math.min(...rest)} to ${Math.max(...rest)}, first ${first}`)
}

async function checkVoice({ key, url, report }) {
  const instructions = fs.existsSync(VOICE_FILE) ? fs.readFileSync(VOICE_FILE, 'utf8') : PLAIN_VOICE
  await withLink({ key, url, turnDetection: null, instructions }, async (link) => {
    for (const [language, file] of VOICE_QUESTIONS) {
      const { wait, text } = await askOnce(link, loadQuestion(file), true)
      report(`${language} (${wait} ms)\n  ${text}`)
    }
  })
}

// Each setup has its own connection, so they run side by side.
async function measureSpeed(key, report, url = URL) {
  if (!key) throw new Error('No OpenAI API key given')
  await Promise.all(SETUPS.map((setup) => measureSetup({ key, url, setup, report })))
  await checkVoice({ key, url, report })
  report('Done')
}

module.exports = { measureSpeed, loadQuestion, median }

// `npm run speed` reads OPENAI_API_KEY from the environment.
if (require.main === module) {
  measureSpeed(process.env.OPENAI_API_KEY, console.log).then(() => process.exit(0), (error) => {
    console.error(error.message)
    process.exit(1)
  })
}
