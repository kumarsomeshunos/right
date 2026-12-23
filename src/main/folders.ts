import { readdir, readFile, stat } from 'node:fs/promises'
import { homedir } from 'node:os'
import path from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import type { Folder } from '../shared/types.ts'
import { COMMON_WORDS } from './commonWords.ts'

/** A whole disk added by mistake must not fill up the computer's memory. */
const MOST_FILES = 2_000
const MOST_CHARACTERS = 20_000_000
/** Anything bigger is data, not something a person wrote. */
const LARGEST_FILE = 1_000_000
const LONGEST_PIECE = 1_000
const MOST_MATCHES = 3
/** The newest words say best what the question is about. */
const MOST_WORDS = 30
/** A file's name says more about its subject than a word somewhere inside it. */
const NAME_WEIGHT = 2

/** Their text would be sent to OpenAI. Hidden files, such as .env and .ssh, are left out as well. */
const SECRETS = /\.(pem|key|p12|pfx)$/i
const NOT_WRITTEN_BY_PEOPLE = 'node_modules'

/** Understands a path as people paste it: with quotes around it, or starting with ~. */
export async function findFolder(pasted: string): Promise<string> {
  const plain = pasted.trim().replace(/^(['"])(.*)\1$/, '$2').replace(/^~(?=$|[\\/])/, homedir())
  const found = path.isAbsolute(plain) && (await stat(plain).catch(() => null))
  if (!found || !found.isDirectory()) throw new Error(`Not a folder on this computer: ${plain}`)
  return path.resolve(plain)
}

export type Match = { file: string; text: string }

/** Every file, those closest to the top first. Links are not followed, because they can lead outside the folder. */
async function* listFiles(folder: string): AsyncGenerator<string> {
  const waiting = [folder]
  for (let current = waiting.shift(); current; current = waiting.shift()) {
    const inside = await readdir(current, { withFileTypes: true }).catch((error) => {
      if (current === folder) throw error
      return null
    })
    if (!inside) yield current // counts as one that could not be read
    for (const item of inside ?? []) {
      if (item.name.startsWith('.') || item.name === NOT_WRITTEN_BY_PEOPLE) continue
      if (item.isDirectory()) waiting.push(path.join(current, item.name))
      if (item.isFile()) yield path.join(current, item.name)
    }
  }
}

/** Null when it is not plain text, or cannot be read. */
async function readText(file: string): Promise<string | null> {
  if (SECRETS.test(file)) return null
  try {
    if ((await stat(file)).size > LARGEST_FILE) return null
    const text = new TextDecoder('utf-8', { fatal: true }).decode(await readFile(file))
    return text.includes('\0') ? null : text
  } catch {
    return null
  }
}

const HALF = LONGEST_PIECE / 2
/** The rest of the text, or up to the end of a line, or of a word, or just as much as fits. */
const PIECE = new RegExp(`[^]{1,${LONGEST_PIECE}}$|[^]{${HALF},${LONGEST_PIECE}}\\n|[^]{${HALF},${LONGEST_PIECE}}(?=\\s)|[^]{1,${LONGEST_PIECE}}`, 'gu')

export function cutIntoPieces(text: string): string[] {
  return (text.match(PIECE) ?? []).map((piece) => piece.trim()).filter(Boolean)
}

/**
 * The folders of one session, ready to be searched while someone is talking.
 * The files' text is only kept in memory, so no copy of it is left behind.
 */
export class Folders {
  private list: Folder[] = []
  private onChange: (folders: Folder[]) => void
  private closed = false
  private db = new DatabaseSync(':memory:')

  constructor(onChange: (folders: Folder[]) => void) {
    this.onChange = onChange
    // Hindi vowel signs count as letters, or words would be cut apart at each one.
    this.db.exec(`CREATE VIRTUAL TABLE pieces USING fts5 (folder UNINDEXED, file, text, tokenize = "porter unicode61 categories 'L* M* N* Co'")`)
  }

  /** Finishes when everything in it has been read. What was read so far can be searched already. */
  async add(folder: string): Promise<void> {
    if (this.list.some(({ path }) => path === folder)) return
    const info: Folder = { path: folder, state: 'reading', files: 0, skipped: 0 }
    this.list.push(info)
    this.changed()
    let state: Folder['state']
    try {
      state = (await this.read(info)) ? 'ready' : 'partial'
    } catch {
      state = 'missing'
    }
    info.state = state
    if (this.has(info)) this.changed()
  }

  remove(folder: string): void {
    this.list = this.list.filter(({ path }) => path !== folder)
    this.db.prepare('DELETE FROM pieces WHERE folder = ?').run(folder)
    this.changed()
  }

  /** The few pieces that fit these words best. */
  search(words: string): Match[] {
    const all = words.toLowerCase().match(/[\p{L}\p{M}\p{N}]+/gu) ?? []
    const useful = [...new Set(all)].filter((word) => word.length > 1 && !COMMON_WORDS.has(word)).slice(-MOST_WORDS)
    if (useful.length === 0) return []
    const query = useful.map((word) => `"${word}"`).join(' OR ')
    return this.db.prepare(`SELECT file, text FROM pieces WHERE pieces MATCH ? ORDER BY bm25(pieces, 0, ${NAME_WEIGHT}, 1) LIMIT ${MOST_MATCHES}`)
      .all(query) as Match[]
  }

  close(): void {
    this.closed = true
    this.db.close()
  }

  private has(info: Folder): boolean {
    return !this.closed && this.list.includes(info)
  }

  private changed(): void {
    this.onChange(this.list.map((folder) => ({ ...folder })))
  }

  /** False when there was more than it may hold. */
  private async read(info: Folder): Promise<boolean> {
    let characters = 0
    for await (const file of listFiles(info.path)) {
      if (info.files + info.skipped >= MOST_FILES || characters >= MOST_CHARACTERS) return false
      const text = await readText(file)
      if (!this.has(info)) return true // removed, or another session was opened
      if (text === null) {
        info.skipped++
        continue
      }
      this.keep(info.path, path.relative(path.dirname(info.path), file), text)
      info.files++
      characters += text.length
    }
    return true
  }

  private keep(folder: string, file: string, text: string): void {
    const insert = this.db.prepare('INSERT INTO pieces VALUES (?, ?, ?)')
    this.db.exec('BEGIN')
    for (const piece of cutIntoPieces(text)) insert.run(folder, file, piece)
    this.db.exec('COMMIT')
  }
}
