import type { Entry } from '../shared/types.ts'

/** The line to keep at the top: the newest one while only listening, otherwise the question behind the newest answer. */
export function topEntry(entries: Entry[], listening: boolean): string | undefined {
  const answer = listening ? -1 : entries.findLastIndex(({ kind }) => kind === 'answer')
  return answer < 0 ? entries.at(-1)?.id : entries[Math.max(0, answer - 1)].id
}
