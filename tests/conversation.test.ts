import assert from 'node:assert/strict'
import test, { type TestContext } from 'node:test'
import { Conversation } from '../src/main/conversation.ts'
import type { AppEvent, Entry, Settings, Source } from '../src/shared/types.ts'
import { startFakeOpenAI } from './fakeOpenAI.ts'
import { silence, speech } from './sounds.ts'

const WAIT_LIMIT_MS = 5_000

async function until(condition: () => boolean, what: string): Promise<void> {
  const limit = Date.now() + WAIT_LIMIT_MS
  while (!condition()) {
    if (Date.now() > limit) throw new Error(`Never happened: ${what}`)
    await new Promise((resolve) => setTimeout(resolve, 5))
  }
}

async function open(t: TestContext, settings: Partial<Settings>, thinkMs?: number) {
  const server = await startFakeOpenAI({ thinkMs })
  const events: AppEvent[] = []
  const conversation = new Conversation({ url: server.url, key: 'test', voice: null, emit: (event) => events.push(event) })
  t.after(() => {
    conversation.close()
    server.close()
  })
  const set = async (change: Partial<Settings>) => {
    conversation.setSettings({ mode: 'answer', system: false, microphone: false, ...change })
    await new Promise((resolve) => setTimeout(resolve, 60)) // lets transcript connections open
  }
  await until(() => conversation.ready, 'connected')
  await set(settings)

  const entries = () => {
    const latest = new Map<string, Entry>()
    for (const event of events) {
      if (event.type === 'entry') latest.set(event.entry.id, event.entry)
      if (event.type === 'remove') latest.delete(event.id)
    }
    return [...latest.values()]
  }
  return {
    conversation, server, set, entries,
    texts: () => entries().map(({ kind, text }) => `${kind}: ${text}`),
    errors: () => events.filter((event) => event.type === 'error'),
    answers: () => server.connections.filter(({ kind }) => kind === 'answers').at(-1)!,
    transcripts: () => server.connections.filter(({ kind }) => kind === 'transcript'),
    refused: () => server.connections.flatMap(({ refused }) => refused),
    notes: () => server.connections.flatMap((c) => c.sent('conversation.item.create')).map(({ item }) => item.content[0].text),
    say: (source: Source, ms = 600) => {
      for (const frame of [...speech(ms), ...silence(320)]) conversation.hear(source, frame)
    }
  }
}

test('a spoken question is shown and answered', async (t) => {
  const app = await open(t, { system: true })
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.deepEqual(app.texts(), ['them: spoken words 1', 'answer: Answer 1'])
  assert.ok(app.entries()[1].waitMs! >= 350, 'the wait includes the 300 ms pause')
  assert.deepEqual(app.refused(), [])
})

test('a source that is off is ignored', async (t) => {
  const app = await open(t, { system: true })
  app.say('microphone')
  await new Promise((resolve) => setTimeout(resolve, 100))
  assert.deepEqual(app.texts(), [])
})

test('questions asked during an answer wait for it to finish', async (t) => {
  const app = await open(t, { system: true }, 150)
  app.say('system')
  app.say('system')
  assert.ok(app.conversation.ask('Shorter please'))
  await until(() => app.texts().includes('answer: Answer 2'), 'the second answer')
  await new Promise((resolve) => setTimeout(resolve, 250))
  assert.equal(app.answers().sent('response.create').length, 2)
  assert.deepEqual(app.refused(), [])
})

test('with both sources on, the owner is written down but not answered', async (t) => {
  const app = await open(t, { system: true, microphone: true })
  app.say('microphone')
  await until(() => app.notes().includes('Me: spoken words 1'), 'the note')
  assert.equal(app.answers().sent('response.create').length, 0)
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.deepEqual(app.texts(), ['me: spoken words 1', 'them: spoken words 1', 'answer: Answer 1'])
  assert.deepEqual(app.refused(), [])
})

test('with only the microphone on, the owner is answered', async (t) => {
  const app = await open(t, { microphone: true })
  app.say('microphone')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.equal(app.texts()[0], 'me: spoken words 1')
})

test('Listen only writes everything down, and Answer mode then knows it', async (t) => {
  const app = await open(t, { mode: 'listen', system: true, microphone: true })
  app.say('system')
  app.say('microphone')
  await until(() => app.notes().length === 2, 'two notes')
  assert.deepEqual(app.notes().sort(), ['Me: spoken words 1', 'Them: spoken words 1'])
  assert.equal(app.answers().sent('response.create').length, 0)
  await app.set({ mode: 'answer', system: true, microphone: true })
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.deepEqual(app.refused(), [])
})

test('switching mode mid-sentence sends the sentence where it began', async (t) => {
  const app = await open(t, { mode: 'listen', system: true })
  for (const frame of speech(600)) app.conversation.hear('system', frame)
  await app.set({ mode: 'answer', system: true })
  await until(() => app.notes().includes('Them: spoken words 1'), 'the note')
  assert.deepEqual(app.refused(), [])
})

test('switching the microphone on does not cut off the other person', async (t) => {
  const app = await open(t, { system: true })
  for (const frame of speech(600)) app.conversation.hear('system', frame)
  await app.set({ system: true, microphone: true })
  assert.equal(app.answers().sent('input_audio_buffer.commit').length, 0)
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.equal(app.answers().sent('input_audio_buffer.commit').length, 1)
})

test('a click asks nothing', async (t) => {
  const app = await open(t, { system: true })
  app.say('system', 100)
  await until(() => app.answers().sent('input_audio_buffer.clear').length === 1, 'the click thrown away')
  assert.equal(app.answers().sent('response.create').length, 0)
})

test('after a dropped connection it reconnects and remembers what was said', async (t) => {
  const app = await open(t, { system: true })
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  app.answers().drop()
  await until(() => !app.conversation.ready, 'the drop')
  assert.equal(app.conversation.ask('Anyone there?'), false)
  await until(() => app.conversation.ready, 'reconnected')
  await until(() => app.notes().length === 1, 'the replay')
  assert.equal(app.notes()[0], 'What was said so far:\nThem: spoken words 1\nYou answered: Answer 1')
  assert.ok(app.conversation.ask('Go on'))
  await until(() => app.answers().sent('response.create').length === 1, 'a new question')
  assert.deepEqual(app.errors(), [])
})

test('a rejected key shows the reason OpenAI gave', async (t) => {
  const server = await startFakeOpenAI({ rejectKey: true })
  const errors: string[] = []
  const conversation = new Conversation({
    url: server.url, key: 'wrong', voice: null,
    emit: (event) => { if (event.type === 'error') errors.push(event.message) }
  })
  t.after(() => {
    conversation.close()
    server.close()
  })
  await until(() => server.connections.length === 2, 'a second try')
  assert.deepEqual(new Set(errors), new Set(['Incorrect API key provided']))
})

test('two sources never share a line', async (t) => {
  const app = await open(t, { mode: 'listen', system: true, microphone: true })
  app.say('system')
  app.say('microphone')
  await until(() => app.notes().length === 2, 'two notes')
  assert.deepEqual(app.texts().sort(), ['me: spoken words 1', 'them: spoken words 1'])
})

test('a reopened session continues after its old lines', async (t) => {
  const server = await startFakeOpenAI()
  const added: Entry[] = []
  const later = Date.now() + 60_000 // the clock may have been set back since
  const history: Entry[] = [{ id: 'old', at: later, kind: 'them', text: 'My name is Asha' }]
  const conversation = new Conversation({
    url: server.url, key: 'test', voice: null, history,
    emit: (event) => { if (event.type === 'entry') added.push(event.entry) }
  })
  t.after(() => {
    conversation.close()
    server.close()
  })
  await until(() => conversation.ready, 'connected')
  conversation.ask('What is my name?')
  await until(() => added.at(-1)?.text === 'Answer 1', 'an answer')
  assert.equal(server.connections[0].sent('conversation.item.create')[0].item.content[0].text, 'What was said so far:\nThem: My name is Asha')
  assert.ok(added.every(({ id, at }) => id !== 'old' && at > later))
})
