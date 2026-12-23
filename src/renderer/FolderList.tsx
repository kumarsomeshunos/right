import { type FormEvent, useState } from 'react'
import type { Folder } from '../shared/types.ts'

type Props = { folders: Folder[]; onAdd: (path: string) => Promise<boolean> }

const nameOf = (path: string) => path.split(/[\\/]/).filter(Boolean).at(-1) ?? path
const count = (number: number, thing: string) => `${number.toLocaleString('en-GB')} ${thing}${number === 1 ? '' : 's'}`

function describe({ state, files, skipped }: Folder): string {
  if (state === 'reading') return 'Reading…'
  if (state === 'missing') return 'Could not be opened'
  const read = state === 'partial' ? `Too big, only ${count(files, 'file')} read` : `${count(files, 'file')} read`
  return skipped > 0 ? `${read}, ${skipped.toLocaleString('en-GB')} skipped` : read
}

/** A folder picker would be visible in a screen share, so folders are dropped on the window or pasted as a path. */
export function FolderList({ folders, onAdd }: Props) {
  const [path, setPath] = useState('')

  const add = async (event: FormEvent) => {
    event.preventDefault()
    if (path.trim() && (await onAdd(path))) setPath('')
  }

  return (
    <div className="folders">
      <span>Folders to answer from. Plain text files only, not PDF or Word.</span>
      <ul>
        {folders.map((folder) => (
          <li key={folder.path}>
            <span className="folder-name">{nameOf(folder.path)}</span>
            <small>{describe(folder)}</small>
            <button aria-label={`Remove ${nameOf(folder.path)}`} onClick={() => window.right.removeFolder(folder.path)}>×</button>
          </li>
        ))}
      </ul>
      <form onSubmit={add}>
        <input aria-label="Folder path" placeholder="Drop a folder here, or paste its path" value={path} onChange={(event) => setPath(event.target.value)} />
        <button className="toggle" disabled={!path.trim()}>Add</button>
      </form>
    </div>
  )
}
