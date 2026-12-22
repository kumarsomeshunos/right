import { useEffect, useState } from 'react'
import type { SessionInfo } from '../shared/types.ts'

type Props = { openId: string; onOpen: (id: string) => void }

const date = (at: number) => new Date(at).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' })

export function Sessions({ openId, onOpen }: Props) {
  const [sessions, setSessions] = useState<SessionInfo[] | null>(null)
  const [renaming, setRenaming] = useState('')
  const [deleting, setDeleting] = useState('')
  const [notice, setNotice] = useState('')

  const refresh = async () => setSessions(await window.right.listSessions())
  useEffect(() => {
    void refresh()
  }, [])

  const rename = async (id: string, name: string) => {
    await window.right.renameSession(id, name)
    setRenaming('')
    await refresh()
  }

  const remove = async (id: string) => {
    await window.right.deleteSession(id)
    setDeleting('')
    await refresh()
  }

  const save = async (id: string) => {
    const file = await window.right.exportSession(id)
    setNotice(file ? `Saved to Downloads: ${file}` : '')
  }

  if (!sessions) return null
  return (
    <ul className="sessions">
      {notice && <li className="notice" role="status">{notice}</li>}
      {sessions.length === 0 && <li className="hint">Nothing saved yet. A session appears here after its first line.</li>}
      {sessions.map(({ id, name, updatedAt }) => (
        <li key={id} aria-current={id === openId || undefined}>
          {renaming === id ? (
            <RenameBox name={name} onSave={(newName) => rename(id, newName)} onCancel={() => setRenaming('')} />
          ) : (
            <button className="open" onClick={() => onOpen(id)}>{name}</button>
          )}
          <div className="actions">
            {deleting === id ? (
              <>
                <span>Delete for good?</span>
                <button className="danger" onClick={() => remove(id)}>Yes, delete</button>
                <button onClick={() => setDeleting('')}>Keep</button>
              </>
            ) : (
              <>
                <span>{date(updatedAt)}</span>
                <button onClick={() => setRenaming(id)}>Rename</button>
                <button onClick={() => save(id)}>Export</button>
                <button onClick={() => setDeleting(id)}>Delete</button>
              </>
            )}
          </div>
        </li>
      ))}
    </ul>
  )
}

function RenameBox({ name, onSave, onCancel }: { name: string; onSave: (name: string) => void; onCancel: () => void }) {
  const [text, setText] = useState(name)
  return (
    <form onSubmit={(event) => {
      event.preventDefault()
      onSave(text)
    }}>
      <input aria-label="Session name" autoFocus value={text} onChange={(event) => setText(event.target.value)}
        onKeyDown={(event) => event.key === 'Escape' && onCancel()} />
    </form>
  )
}
