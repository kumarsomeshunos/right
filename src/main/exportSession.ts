import { writeFileSync } from 'node:fs'
import path from 'node:path'
import { WHO } from '../shared/labels.ts'
import type { Entry } from '../shared/types.ts'

const LONGEST_FILE_NAME = 60
/** Not allowed in file names on Windows. A Mac only minds the slash. */
const FORBIDDEN = /[<>:"/\\|?*\p{Cc}]/gu

const when = (at: number, style: Intl.DateTimeFormatOptions) => new Date(at).toLocaleString('en-GB', style)

export function toMarkdown(name: string, entries: Entry[]): string {
  const lines = entries.map(({ at, kind, text }) => `**${WHO[kind]}** (${when(at, { timeStyle: 'short' })})\n\n${text}\n`)
  return [`# ${name}\n`, `${when(entries[0].at, { dateStyle: 'long' })}\n`, ...lines].join('\n')
}

/** Saves next to any earlier export instead of replacing it. Returns the file name. */
export function writeExport(folder: string, name: string, entries: Entry[]): string {
  const base = `Right - ${name.replace(FORBIDDEN, ' ').slice(0, LONGEST_FILE_NAME)}`.replace(/\s+/g, ' ').replace(/[. ]+$/, '')
  for (let copy = 1; ; copy++) {
    const file = `${base}${copy > 1 ? ` (${copy})` : ''}.md`
    try {
      writeFileSync(path.join(folder, file), toMarkdown(name, entries), { flag: 'wx' })
      return file
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error
    }
  }
}
