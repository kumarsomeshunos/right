import assert from 'node:assert/strict'
import test from 'node:test'
import { topEntry } from '../src/renderer/topEntry.ts'
import type { Entry } from '../src/shared/types.ts'

const list = (...kinds: Entry['kind'][]): Entry[] => kinds.map((kind, i) => ({ id: `${kind}-${i}`, at: i, kind, text: 'words' }))

test('a new answer moves its question to the top', () => {
  assert.equal(topEntry(list('them', 'answer', 'them', 'answer'), false), 'them-2')
})

test('reading an answer aloud does not move it away', () => {
  assert.equal(topEntry(list('them', 'answer', 'me'), false), 'them-0')
})

test('Listen only follows the newest line', () => {
  assert.equal(topEntry(list('them', 'me', 'them'), true), 'them-2')
})

test('Listen only leaves an answer in place for a few lines, then follows again', () => {
  assert.equal(topEntry(list('them', 'answer', 'me', 'them', 'me', 'them'), true), 'them-0')
  assert.equal(topEntry(list('them', 'answer', 'me', 'them', 'me', 'them', 'me'), true), 'me-6')
})

test('an empty list has no top line', () => {
  assert.equal(topEntry([], false), undefined)
})
