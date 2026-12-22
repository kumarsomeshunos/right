import { FRAME_MS } from '../shared/audio.ts'

/** How long someone must be quiet before their turn counts as over. Shorter is faster but cuts people off. */
export const PAUSE_MS = 300
/** Sound kept from just before speech was noticed, so the first word is not clipped. */
const PRE_ROLL_MS = 300
const START_MS = 60
/** Anything shorter is a click or a cough, not a question. */
const MIN_SPEECH_MS = 200

/** Loudness runs from 0 to 1. Quieter than this is never speech. */
const MIN_LEVEL = 0.006
const NOISE_RATIO = 3
/** Lets the background level climb about 10% a second, and drop at once. */
const NOISE_RISE = 1.002

const frames = (ms: number) => Math.round(ms / FRAME_MS)

export type SpeechEvent = { type: 'audio'; pcm: Int16Array } | { type: 'end' } | { type: 'discard' }

function loudness(pcm: Int16Array): number {
  let sum = 0
  for (const sample of pcm) sum += sample * sample
  return Math.sqrt(sum / pcm.length) / 32_768
}

/** Turns a steady stream of sound into turns of speech. Silence between turns is never passed on. */
export class PauseDetector {
  private noise = MIN_LEVEL / NOISE_RATIO
  private recent: Int16Array[] = []
  private speaking = false
  private loudRun = 0
  private loudTotal = 0
  private quietRun = 0

  push(pcm: Int16Array): SpeechEvent[] {
    const level = loudness(pcm)
    const loud = level > Math.max(MIN_LEVEL, this.noise * NOISE_RATIO)
    this.noise = Math.max(MIN_LEVEL / NOISE_RATIO, Math.min(level, this.noise * NOISE_RISE))
    return this.speaking ? this.continueTurn(pcm, loud) : this.waitForSpeech(pcm, loud)
  }

  /** Ends a turn that is still open, for when the source is switched off. */
  flush(): SpeechEvent[] {
    const wasSpeaking = this.speaking
    this.recent = []
    this.loudRun = 0
    return wasSpeaking ? [this.endTurn()] : []
  }

  private waitForSpeech(pcm: Int16Array, loud: boolean): SpeechEvent[] {
    this.recent.push(pcm)
    if (this.recent.length > frames(PRE_ROLL_MS)) this.recent.shift()
    this.loudRun = loud ? this.loudRun + 1 : 0
    if (this.loudRun < frames(START_MS)) return []

    const start = this.recent.map((frame): SpeechEvent => ({ type: 'audio', pcm: frame }))
    this.speaking = true
    this.loudTotal = this.loudRun
    this.quietRun = 0
    this.recent = []
    this.loudRun = 0
    return start
  }

  private continueTurn(pcm: Int16Array, loud: boolean): SpeechEvent[] {
    if (loud) this.loudTotal++
    this.quietRun = loud ? 0 : this.quietRun + 1
    const events: SpeechEvent[] = [{ type: 'audio', pcm }]
    if (this.quietRun >= frames(PAUSE_MS)) events.push(this.endTurn())
    return events
  }

  private endTurn(): SpeechEvent {
    this.speaking = false
    return { type: this.loudTotal >= frames(MIN_SPEECH_MS) ? 'end' : 'discard' }
  }
}
