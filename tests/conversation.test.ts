import assert from 'node:assert/strict'
import test, { type TestContext } from 'node:test'
import { Conversation } from '../src/main/conversation.ts'
import { Dictation } from '../src/main/dictation.ts'
import type { Match } from '../src/main/folders.ts'
import type { AppEvent, Background, Entry, Settings, Source } from '../src/shared/types.ts'
import { startFakeOpenAI } from './fakeOpenAI.ts'
import { silence, speech } from './sounds.ts'

const WAIT_LIMIT_MS = 5_000
const NOTHING_WRITTEN = () => ({ memory: '', context: '' })
const NO_FOLDERS = () => []

async function until(condition: () => boolean, what: string): Promise<void> {
  const limit = Date.now() + WAIT_LIMIT_MS
  while (!condition()) {
    if (Date.now() > limit) throw new Error(`Never happened: ${what}`)
    await new Promise((resolve) => setTimeout(resolve, 5))
  }
}

async function open(t: TestContext, settings: Partial<Settings>, thinkMs?: number, background: () => Background = NOTHING_WRITTEN, search: (words: string) => Match[] = NO_FOLDERS) {
  const server = await startFakeOpenAI({ thinkMs })
  const events: AppEvent[] = []
  const conversation = new Conversation({ url: server.url, key: 'test', background, search, emit: (event) => events.push(event) })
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
    url: server.url, key: 'wrong', background: NOTHING_WRITTEN, search: NO_FOLDERS,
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
    url: server.url, key: 'test', background: NOTHING_WRITTEN, search: NO_FOLDERS, history,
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

test('new notes are used from the next answer on, without sending every letter', async (t) => {
  const written = { memory: 'I am Asha', context: '' }
  const app = await open(t, { system: true }, 50, () => written)
  const updates = () => app.answers().sent('session.update').map(({ session }) => session.instructions)
  const before = updates().length
  for (const context of ['A', 'A call', 'A call with Ravi']) {
    written.context = context
    app.conversation.backgroundChanged()
  }
  assert.equal(updates().length, before)
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.equal(updates().length, before + 1)
  assert.match(updates().at(-1), /I am Asha[\s\S]*A call with Ravi/)
  const order = app.answers().received.map(({ type }) => type)
  assert.ok(order.lastIndexOf('session.update') < order.indexOf('response.create'))
  assert.ok(app.conversation.ask('And now?'))
  await until(() => app.texts().includes('answer: Answer 2'), 'the second answer')
  assert.equal(updates().length, before + 1)
})

test('the notes come before the part that changes with the switches', async (t) => {
  const app = await open(t, { system: true }, 50, () => ({ memory: 'I am Asha', context: 'A call with Ravi' }))
  await app.set({ microphone: true })
  const [first, second] = app.answers().sent('session.update').slice(-2).map(({ session }) => session.instructions)
  assert.notEqual(first, second)
  const same = [...first].findIndex((letter, i) => letter !== second[i])
  assert.ok(same > first.indexOf('A call with Ravi'))
})

test('dictation writes down every word, the last ones too, and asks nothing', async (t) => {
  const server = await startFakeOpenAI()
  t.after(() => server.close())
  const words: string[] = []
  let ready = false
  const dictation = new Dictation({
    url: server.url, key: 'test',
    onReady: (now) => { ready = now }, onWords: (text) => words.push(text), onError: assert.fail
  })
  await until(() => ready, 'dictation ready')
  for (const frame of [...speech(600), ...silence(320), ...speech(600)]) dictation.hear(frame)
  dictation.stop()
  await until(() => words.length === 2, 'both sentences')
  for (const frame of [...speech(600), ...silence(320)]) dictation.hear(frame)
  const [connection] = server.connections
  assert.deepEqual(words, ['spoken words 1', 'spoken words 2'])
  assert.equal(connection.kind, 'transcript')
  assert.equal(connection.sent('input_audio_buffer.commit').length, 2)
  assert.deepEqual(connection.refused, [])
})

test('a longer pause turns two halves of a question into one, and counts in the wait', async (t) => {
  const app = await open(t, { system: true })
  app.conversation.setPause(1_000)
  for (const frame of [...speech(600), ...silence(800), ...speech(600), ...silence(980)]) app.conversation.hear('system', frame)
  assert.equal(app.answers().sent('response.create').length, 0)
  for (const frame of silence(20)) app.conversation.hear('system', frame)
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.equal(app.answers().sent('response.create').length, 1)
  assert.ok(app.entries()[1].waitMs! >= 1_050)
})

test('Answer now does not wait for the pause', async (t) => {
  const app = await open(t, { system: true })
  app.conversation.setPause(3_000)
  for (const frame of [...speech(600), ...silence(500)]) app.conversation.hear('system', frame)
  assert.equal(app.answers().sent('response.create').length, 0)
  app.conversation.answerNow()
  app.conversation.answerNow() // a second click while it is being answered adds nothing
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  assert.deepEqual(app.texts(), ['them: spoken words 1', 'answer: Answer 1'])
  assert.ok(app.entries()[1].waitMs! < 1_000)
  for (const frame of silence(3_000)) app.conversation.hear('system', frame)
  assert.equal(app.answers().sent('response.create').length, 1)
  assert.deepEqual(app.refused(), [])
})

test('Answer now in the middle of a sentence keeps the rest for the next answer', async (t) => {
  const app = await open(t, { system: true })
  for (const frame of speech(600)) app.conversation.hear('system', frame)
  app.conversation.answerNow()
  app.say('system')
  await until(() => app.texts().includes('answer: Answer 2'), 'the second answer')
  assert.equal(app.answers().sent('input_audio_buffer.commit').length, 2)
  assert.deepEqual(app.refused(), [])
})

test('Answer now in Listen only waits for the words, then answers once', async (t) => {
  const app = await open(t, { mode: 'listen', system: true })
  for (const frame of speech(600)) app.conversation.hear('system', frame)
  app.conversation.answerNow()
  assert.equal(app.answers().sent('response.create').length, 0)
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  const order = app.answers().received.map(({ type }) => type)
  assert.ok(order.indexOf('conversation.item.create') < order.indexOf('response.create'))
  app.say('system')
  await until(() => app.notes().length === 2, 'the next note')
  assert.equal(app.answers().sent('response.create').length, 1)
  assert.deepEqual(app.refused(), [])
})

test('Answer now with nothing heard says so', async (t) => {
  const app = await open(t, { system: true })
  app.conversation.answerNow()
  assert.deepEqual(app.errors(), [{ type: 'error', message: 'Nothing has been heard yet.' }])
  assert.equal(app.answers().sent('response.create').length, 0)
})

test('a typed question brings what the folders have on it, once per connection', async (t) => {
  const search = (words: string) => (words.includes('budget') ? [{ file: 'garden/budget.md', text: 'The budget is 400.' }] : [])
  const app = await open(t, {}, 50, NOTHING_WRITTEN, search)
  app.conversation.ask('What is the budget?')
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  app.conversation.ask('Is that budget final?')
  await until(() => app.texts().includes('answer: Answer 2'), 'the second answer')
  const match = 'From my files, garden/budget.md:\nThe budget is 400.'
  assert.deepEqual(app.notes(), [match, 'Typed: What is the budget?', 'Typed: Is that budget final?'])
  assert.ok(!app.texts().some((text) => text.includes('400')), 'the window does not show them')

  app.answers().drop()
  await until(() => !app.conversation.ready, 'the drop')
  await until(() => app.conversation.ready, 'reconnected')
  app.conversation.ask('And the budget now?')
  await until(() => app.answers().sent('response.create').length === 1, 'the third question')
  assert.equal(app.notes().filter((note) => note === match).length, 2)
  assert.deepEqual(app.refused(), [])
})

test('Answer now in Listen only looks up what was said since the last answer', async (t) => {
  const searched: string[] = []
  const search = (words: string) => {
    searched.push(words)
    return [{ file: 'garden/budget.md', text: 'The budget is 400.' }]
  }
  const app = await open(t, { mode: 'listen', system: true }, 50, NOTHING_WRITTEN, search)
  app.say('system')
  app.conversation.answerNow()
  await until(() => app.texts().includes('answer: Answer 1'), 'an answer')
  app.say('system')
  app.conversation.answerNow()
  await until(() => app.texts().includes('answer: Answer 2'), 'the second answer')
  assert.deepEqual(searched, ['spoken words 1', 'spoken words 2'])
})
