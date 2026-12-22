import { DatabaseSync } from 'node:sqlite'
import type { Entry, SessionInfo } from '../shared/types.ts'

const VERSION = 1
const LONGEST_NAME = 80

const TABLES = `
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
  PRAGMA user_version = ${VERSION};
`

const shorten = (name: string) => name.replace(/\s+/g, ' ').trim().slice(0, LONGEST_NAME)

/** Every session on this computer, in one file. A session exists from its first line on. */
export class SessionStore {
  private db: DatabaseSync

  constructor(file: string) {
    this.db = new DatabaseSync(file)
    // Saving must never hold up the sound. Deleted text is overwritten, not just marked as free.
    this.db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA secure_delete = ON')
    if (this.db.prepare('PRAGMA user_version').get()!.user_version === 0) this.db.exec(TABLES)
  }

  /** Newest first. Without a name of its own, a session goes by its first line. */
  list(): SessionInfo[] {
    const rows = this.db.prepare(`
      SELECT id, updated_at AS updatedAt, COALESCE(name,
        (SELECT text FROM entries WHERE session_id = sessions.id ORDER BY kind = 'answer', at LIMIT 1)) AS name
      FROM sessions WHERE EXISTS (SELECT 1 FROM entries WHERE session_id = sessions.id)
      ORDER BY updated_at DESC`).all() as SessionInfo[]
    return rows.map((row) => ({ ...row, name: shorten(row.name) }))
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
