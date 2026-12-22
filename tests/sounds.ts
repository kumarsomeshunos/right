import { FRAME_MS, FRAME_SAMPLES } from '../src/shared/audio.ts'

/** A tone as loud as asked, from 0 to 1, cut into the frames the window sends. */
export function sound(ms: number, level: number): Int16Array[] {
  const peak = level * Math.SQRT2 * 32_767
  return Array.from({ length: ms / FRAME_MS }, () =>
    Int16Array.from({ length: FRAME_SAMPLES }, (_, i) => peak * Math.sin(i / 4)))
}

export const SPEECH = 0.08
export const silence = (ms: number) => sound(ms, 0)
export const speech = (ms: number) => sound(ms, SPEECH)
