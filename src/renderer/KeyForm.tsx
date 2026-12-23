import { type FormEvent, useState } from 'react'

export function KeyForm({ autoFocus, onSaved }: { autoFocus?: boolean; onSaved: () => void }) {
  const [key, setKey] = useState('')

  const save = async (event: FormEvent) => {
    event.preventDefault()
    if (await window.right.saveKey(key.trim())) onSaved()
  }

  return (
    <form className="key" onSubmit={save}>
      <label htmlFor="key">Paste your OpenAI key. It is encrypted and stays on this computer.</label>
      <input id="key" type="password" autoFocus={autoFocus} value={key} onChange={(event) => setKey(event.target.value)} />
      <button disabled={!key.trim()}>Save</button>
    </form>
  )
}
