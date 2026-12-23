import assert from 'node:assert/strict'
import test from 'node:test'
import { PauseDetector } from '../src/main/pauseDetector.ts'
import { silence, sound, speech } from './sounds.ts'

const run = (detector: PauseDetector, frames: Int16Array[]) => frames.flatMap((frame) => detector.push(frame))
const ends = (events: { type: string }[]) => events.filter(({ type }) => type !== 'audio').map(({ type }) => type)

test('silence is never passed on', () => {
  assert.deepEqual(run(new PauseDetector(), silence(5_000)), [])
})

test('a turn ends 300 ms after the last word', () => {
  const detector = new PauseDetector()
  run(detector, [...silence(1_000), ...speech(1_000)])
  assert.deepEqual(ends(run(detector, silence(280))), [])
  assert.deepEqual(ends(run(detector, silence(20))), ['end'])
})

test('a turn keeps the sound from just before speech was noticed', () => {
  const events = run(new PauseDetector(), [...silence(1_000), ...speech(1_000), ...silence(300)])
  const passedOnMs = events.filter(({ type }) => type === 'audio').length * 20
  assert.equal(passedOnMs, 240 + 1_000 + 300)
})

test('a short gap between words does not end the turn', () => {
  const events = run(new PauseDetector(), [...speech(500), ...silence(200), ...speech(500), ...silence(400)])
  assert.deepEqual(ends(events), ['end'])
})

test('a click is thrown away', () => {
  assert.deepEqual(ends(run(new PauseDetector(), [...silence(500), ...speech(80), ...silence(400)])), ['discard'])
})

test('steady background noise stops counting as speech', () => {
  const detector = new PauseDetector()
  run(detector, sound(20_000, 0.02))
  assert.deepEqual(run(detector, sound(2_000, 0.02)), [])
  assert.deepEqual(ends(run(detector, [...speech(1_000), ...sound(400, 0.02)])), ['end'])
})

test('switching off mid-sentence ends the turn once', () => {
  const detector = new PauseDetector()
  run(detector, speech(1_000))
  assert.deepEqual(ends(detector.flush()), ['end'])
  assert.deepEqual(detector.flush(), [])
})

test('with a longer pause, someone who stops to think is not cut off', () => {
  const detector = new PauseDetector()
  detector.pauseMs = 1_500
  assert.deepEqual(ends(run(detector, [...speech(1_000), ...silence(1_000), ...speech(1_000), ...silence(1_480)])), [])
  assert.deepEqual(ends(run(detector, silence(20))), ['end'])
})

test('the pause can change while someone is talking', () => {
  const detector = new PauseDetector()
  detector.pauseMs = 3_000
  run(detector, [...speech(1_000), ...silence(1_000)])
  detector.pauseMs = 300
  assert.deepEqual(ends(run(detector, silence(20))), ['end'])
})
