import assert from 'node:assert/strict'
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { DatabaseSync } from 'node:sqlite'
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
  const session = { name: 'Q3: plan/budget?', context: 'Budget call with Ravi', entries }
  assert.equal(writeExport(dir, session), 'Right - Q3 plan budget.md')
  assert.equal(writeExport(dir, session), 'Right - Q3 plan budget (2).md')
  const text = readFileSync(path.join(dir, 'Right - Q3 plan budget.md'), 'utf8')
  assert.match(text, /^# Q3: plan\/budget\?\n[\s\S]*\*\*Call context\*\*\n\nBudget call with Ravi\n[\s\S]*\*\*Heard\*\* \(\d\d:\d\d\)\n\nKya haal hai\?\n[\s\S]*\*\*Answer\*\*[\s\S]*Sab badhiya/)
})

test('a session with only a call context is kept, and can be exported and deleted', (t) => {
  const dir = folder(t)
  const store = new SessionStore(':memory:')
  store.saveContext('one', 'Interview with Ravi')
  assert.equal(store.list()[0].name, 'Interview with Ravi')
  store.save('one', line('a', 1, 'them', 'Tell me about you'))
  assert.equal(store.list()[0].name, 'Tell me about you')
  assert.equal(store.context('one'), 'Interview with Ravi')
  assert.equal(writeExport(dir, { name: 'Empty', context: 'Only this', entries: [] }), 'Right - Empty.md')
  store.delete('one')
  assert.equal(store.context('one'), '')
  store.saveContext('two', ' \n ')
  assert.deepEqual(store.list(), [])
})

test('an emptied memory stays empty', () => {
  const store = new SessionStore(':memory:')
  assert.equal(store.memory(), null)
  store.saveMemory('I am Asha')
  store.saveMemory('')
  assert.equal(store.memory(), '')
})

test('sessions saved by the first version survive the upgrade', (t) => {
  const file = path.join(folder(t), 'sessions.db')
  const old = new DatabaseSync(file)
  old.exec(`CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT, updated_at INTEGER NOT NULL) STRICT;
    CREATE TABLE entries (id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions (id) ON DELETE CASCADE,
      at INTEGER NOT NULL, kind TEXT NOT NULL, text TEXT NOT NULL, wait_ms INTEGER) STRICT;
    INSERT INTO sessions VALUES ('one', 'My call', 5);
    INSERT INTO entries VALUES ('a', 'one', 1, 'them', 'Hello', NULL);
    PRAGMA user_version = 1`)
  old.close()
  for (let opened = 0; opened < 2; opened++) {
    const store = new SessionStore(file)
    assert.deepEqual(store.list(), [{ id: 'one', name: 'My call', updatedAt: 5 }])
    assert.deepEqual(store.entries('one'), [line('a', 1, 'them', 'Hello')])
    assert.equal(store.context('one'), '')
    store.close()
  }
})

test('the pause is remembered', (t) => {
  const file = path.join(folder(t), 'sessions.db')
  const store = new SessionStore(file)
  assert.equal(store.pauseMs(), null)
  store.savePauseMs(900)
  store.savePauseMs(1_200)
  store.close()
  const reopened = new SessionStore(file)
  assert.equal(reopened.pauseMs(), 1_200)
  reopened.close()
})

test('folders belong to one session and go when it is deleted', (t) => {
  const file = path.join(folder(t), 'sessions.db')
  const store = new SessionStore(file)
  store.addFolder('one', '/notes/garden')
  store.addFolder('one', '/notes/budget')
  store.addFolder('one', '/notes/garden')
  assert.deepEqual(store.folders('one'), ['/notes/garden', '/notes/budget'])
  assert.deepEqual(store.folders('two'), [])
  assert.equal(store.list()[0].name, '/notes/garden')
  store.removeFolder('one', '/notes/garden')
  assert.deepEqual(store.folders('one'), ['/notes/budget'])
  store.delete('one')
  assert.deepEqual(store.folders('one'), [])
  store.addFolder('two', '/notes/plants')
  store.removeFolder('two', '/notes/plants')
  assert.deepEqual(store.list(), [])
  store.close()
})
