import { useState } from 'react'
import { NoteBox } from './NoteBox.tsx'

export type DictationState = 'off' | 'starting' | 'listening'

type Props = { text: string; onChange: (text: string) => void; dictation: DictationState; onDictate: () => void }

const HINT: Record<DictationState, string> = { off: '', starting: 'Wait a moment…', listening: 'Listening. Speak now.' }

export function CallContext({ text, onChange, dictation, onDictate }: Props) {
  const [opened, setOpened] = useState(false)
  const open = opened || dictation !== 'off' // the microphone must never be on out of sight
  return (
    <section className="context">
      <button className="context-bar" aria-expanded={open} onClick={() => setOpened(!opened)}>
        {open ? '▾' : '▸'} {text && !open ? `Call context: ${text}` : 'Call context'}
      </button>
      {open && (
        <NoteBox label="Only for this session. Used from the next answer on." rows={5} readOnly={dictation !== 'off'} text={text} onChange={onChange}
          placeholder="Who the call is with, what it is about, what you want from it">
          <button className="toggle" aria-pressed={dictation !== 'off'} onClick={onDictate}>{dictation === 'off' ? 'Dictate' : 'Stop'}</button>
          <span role="status">{HINT[dictation]}</span>
        </NoteBox>
      )}
    </section>
  )
}
