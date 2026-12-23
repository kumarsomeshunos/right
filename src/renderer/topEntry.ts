import type { Entry } from '../shared/types.ts'

/** While only listening, an answer stays put until this many lines came after it. Then the newest line leads again. */
const LINES_TO_READ_AN_ANSWER = 5

/** The line to keep at the top: the question behind the newest answer, or the newest line while only listening. */
export function topEntry(entries: Entry[], listening: boolean): string | undefined {
  const answer = entries.findLastIndex(({ kind }) => kind === 'answer')
  const isOld = listening && entries.length - 1 - answer >= LINES_TO_READ_AN_ANSWER
  return answer < 0 || isOld ? entries.at(-1)?.id : entries[Math.max(0, answer - 1)].id
}
