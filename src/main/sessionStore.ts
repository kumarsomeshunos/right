import { DatabaseSync } from 'node:sqlite'
import type { Entry, SessionInfo } from '../shared/types.ts'

const LONGEST_NAME = 80

/** Each step brings the file one version further. Never change a step that was released, only add one. */
const STEPS = [`
  CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT, updated_at INTEGER NOT NULL) STRICT;
  CREATE TABLE entries (
    id TEXT PRIMARY KEY,
    session_id TEXT NOT NULL REFERENCES sessions (id) ON DELETE CASCADE,
    at INTEGER NOT NULL,
    kind TEXT NOT NULL,
    text TEXT NOT NULL,
    wait_ms INTEGER
  ) STRICT;
  CREATE INDEX entries_in_order ON entries (session_id, at);
`, `
  ALTER TABLE sessions ADD COLUMN context TEXT NOT NULL DEFAULT '';
  CREATE TABLE memory (id INTEGER PRIMARY KEY CHECK (id = 1), text TEXT NOT NULL) STRICT;
`, `
  CREATE TABLE settings (name TEXT PRIMARY KEY, value ANY NOT NULL) STRICT;
`, `
  CREATE TABLE folders (
    session_id TEXT NOT NULL REFERENCES sessions (id) ON DELETE CASCADE,
    path TEXT NOT NULL,
    PRIMARY KEY (session_id, path)
  ) STRICT;
`]

const shorten = (name: string) => name.replace(/\s+/g, ' ').trim().slice(0, LONGEST_NAME)

/** Every session on this computer, in one file, with the global memory and the settings. A session exists from its first line, call context or folder on. */
export class SessionStore {
  private db: DatabaseSync

  constructor(file: string) {
    this.db = new DatabaseSync(file)
    // Saving must never hold up the sound. Deleted text is overwritten, not just marked as free.
    this.db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA secure_delete = ON')
    this.upgrade()
  }

  private upgrade(): void {
    const version = this.db.prepare('PRAGMA user_version').get()!.user_version as number
    for (let next = version; next < STEPS.length; next++) {
      this.db.exec(`BEGIN; ${STEPS[next]} PRAGMA user_version = ${next + 1}; COMMIT`)
    }
  }

  /** Newest first. Without a name of its own, a session goes by its first line, call context or folder. */
  list(): SessionInfo[] {
    const rows = this.db.prepare(`
      SELECT id, updated_at AS updatedAt, COALESCE(name,
        (SELECT text FROM entries WHERE session_id = sessions.id ORDER BY kind = 'answer', at LIMIT 1), NULLIF(context, ''),
        (SELECT path FROM folders WHERE session_id = sessions.id ORDER BY rowid LIMIT 1)) AS name
      FROM sessions ORDER BY updated_at DESC`).all() as (Omit<SessionInfo, 'name'> & { name: string | null })[]
    return rows.flatMap(({ name, ...row }) => (name === null ? [] : [{ ...row, name: shorten(name) }])) // no name means it is empty
  }

  entries(sessionId: string): Entry[] {
    const rows = this.db.prepare('SELECT id, at, kind, text, wait_ms FROM entries WHERE session_id = ? ORDER BY at').all(sessionId)
    return rows.map(({ wait_ms, ...entry }) => ({ ...entry, ...(wait_ms !== null && { waitMs: wait_ms }) }) as Entry)
  }

  save(sessionId: string, { id, at, kind, text, waitMs }: Entry): void {
    if (!text) return
    this.db.prepare(`INSERT INTO sessions (id, updated_at) VALUES (?, ?)
      ON CONFLICT (id) DO UPDATE SET updated_at = excluded.updated_at`).run(sessionId, Date.now())
    this.db.prepare(`INSERT INTO entries (id, session_id, at, kind, text, wait_ms) VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET text = excluded.text, wait_ms = excluded.wait_ms`).run(id, sessionId, at, kind, text, waitMs ?? null)
  }

  context(sessionId: string): string {
    return (this.db.prepare('SELECT context FROM sessions WHERE id = ?').get(sessionId)?.context as string) ?? ''
  }

  /** Only spaces count as nothing, or the list would show a session without a name. */
  saveContext(sessionId: string, context: string): void {
    this.db.prepare(`INSERT INTO sessions (id, updated_at, context) VALUES (?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET updated_at = excluded.updated_at, context = excluded.context`).run(sessionId, Date.now(), context.trim() ? context : '')
  }

  /** In the order they were added. */
  folders(sessionId: string): string[] {
    return this.db.prepare('SELECT path FROM folders WHERE session_id = ? ORDER BY rowid').all(sessionId).map(({ path }) => path as string)
  }

  /** Only where it is. The files themselves are never copied. */
  addFolder(sessionId: string, path: string): void {
    this.db.prepare(`INSERT INTO sessions (id, updated_at) VALUES (?, ?)
      ON CONFLICT (id) DO UPDATE SET updated_at = excluded.updated_at`).run(sessionId, Date.now())
    this.db.prepare('INSERT INTO folders VALUES (?, ?) ON CONFLICT DO NOTHING').run(sessionId, path)
  }

  removeFolder(sessionId: string, path: string): void {
    this.db.prepare('DELETE FROM folders WHERE session_id = ? AND path = ?').run(sessionId, path)
  }

  /** Null until the owner writes one. */
  memory(): string | null {
    return (this.db.prepare('SELECT text FROM memory').get()?.text as string) ?? null
  }

  saveMemory(text: string): void {
    this.db.prepare('INSERT INTO memory (id, text) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET text = excluded.text').run(text)
  }

  /** Null until the owner changes it. */
  pauseMs(): number | null {
    return (this.db.prepare("SELECT value FROM settings WHERE name = 'pauseMs'").get()?.value as number) ?? null
  }

  savePauseMs(pauseMs: number): void {
    this.db.prepare("INSERT INTO settings VALUES ('pauseMs', ?) ON CONFLICT (name) DO UPDATE SET value = excluded.value").run(pauseMs)
  }

  removeEntry(id: string): void {
    this.db.prepare('DELETE FROM entries WHERE id = ?').run(id)
  }

  /** An empty name goes back to the first line. */
  rename(sessionId: string, name: string): void {
    this.db.prepare('UPDATE sessions SET name = ? WHERE id = ?').run(shorten(name) || null, sessionId)
  }

  delete(sessionId: string): void {
    this.db.prepare('DELETE FROM sessions WHERE id = ?').run(sessionId)
    this.db.exec('PRAGMA wal_checkpoint(TRUNCATE)') // the change log would still hold the deleted text
  }

  close(): void {
    this.db.close()
  }
}
