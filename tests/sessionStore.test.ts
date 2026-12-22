import assert from 'node:assert/strict'
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import test, { type TestContext } from 'node:test'
import { writeExport } from '../src/main/exportSession.ts'
import { SessionStore } from '../src/main/sessionStore.ts'
import type { Entry } from '../src/shared/types.ts'

function folder(t: TestContext): string {
  const dir = mkdtempSync(path.join(tmpdir(), 'right-'))
  t.after(() => rmSync(dir, { recursive: true }))
  return dir
}

const line = (id: string, at: number, kind: Entry['kind'], text: string): Entry => ({ id, at, kind, text })

test('sessions are still there after reopening the file', (t) => {
  const file = path.join(folder(t), 'sessions.db')
  const store = new SessionStore(file)
  const saved: Entry[] = [line('a', 1, 'them', 'How are you?'), { ...line('b', 2, 'answer', 'Main theek hoon'), waitMs: 640 }]
  for (const entry of saved) store.save('one', entry)
  store.close()
  const reopened = new SessionStore(file)
  assert.deepEqual(reopened.entries('one'), saved)
  reopened.close()
})

test('text that arrives late stays in its place', () => {
  const store = new SessionStore(':memory:')
  store.save('one', line('question', 1, 'them', ''))
  store.save('one', line('answer', 2, 'answer', 'Four'))
  store.save('one', line('question', 1, 'them', 'Two plus two?'))
  assert.deepEqual(store.entries('one').map(({ text }) => text), ['Two plus two?', 'Four'])
})

test('nothing said means nothing saved', () => {
  const store = new SessionStore(':memory:')
  store.save('one', line('a', 1, 'them', ''))
  assert.deepEqual(store.list(), [])
})

test('a session goes by its first question until it is renamed', () => {
  const store = new SessionStore(':memory:')
  store.save('one', line('a', 1, 'answer', 'Hello'))
  store.save('one', line('b', 2, 'them', "What's  the\nplan?"))
  assert.equal(store.list()[0].name, "What's the plan?")
  store.rename('one', "Robert'); DROP TABLE sessions;--")
  assert.equal(store.list()[0].name, "Robert'); DROP TABLE sessions;--")
  store.rename('one', '  ')
  assert.equal(store.list()[0].name, "What's the plan?")
})

test('a deleted session leaves no text in the files', (t) => {
  const dir = folder(t)
  const store = new SessionStore(path.join(dir, 'sessions.db'))
  store.save('one', line('a', 1, 'them', 'forget-this-please'))
  store.save('two', line('b', 1, 'them', 'keep-this'))
  store.delete('one')
  assert.deepEqual(store.entries('one'), [])
  assert.deepEqual(store.list().map(({ id }) => id), ['two'])
  const bytes = readdirSync(dir).map((name) => readFileSync(path.join(dir, name), 'latin1')).join('')
  assert.ok(bytes.includes('keep-this'))
  assert.ok(!bytes.includes('forget-this-please'))
  store.close()
})

test('an export is readable, has a safe name and never replaces a file', (t) => {
  const dir = folder(t)
  const entries = [line('a', 0, 'them', 'Kya haal hai?'), line('b', 1, 'answer', 'Sab badhiya')]
  assert.equal(writeExport(dir, 'Q3: plan/budget?', entries), 'Right - Q3 plan budget.md')
  assert.equal(writeExport(dir, 'Q3: plan/budget?', entries), 'Right - Q3 plan budget (2).md')
  const text = readFileSync(path.join(dir, 'Right - Q3 plan budget.md'), 'utf8')
  assert.match(text, /^# Q3: plan\/budget\?\n[\s\S]*\*\*Heard\*\* \(\d\d:\d\d\)\n\nKya haal hai\?\n[\s\S]*\*\*Answer\*\*[\s\S]*Sab badhiya/)
})
