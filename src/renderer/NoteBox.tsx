import type { ReactNode } from 'react'
import { LONGEST_NOTE } from '../shared/types.ts'

type Props = { label: string; placeholder: string; rows: number; readOnly?: boolean; text: string; onChange: (text: string) => void; children?: ReactNode }

/** A box for longer text that is saved on every change. */
export function NoteBox({ label, placeholder, rows, readOnly, text, onChange, children }: Props) {
  return (
    <div className="note">
      <label>
        {label}
        <textarea rows={rows} readOnly={readOnly} maxLength={LONGEST_NOTE} placeholder={placeholder} value={text} onChange={(event) => onChange(event.target.value)} />
      </label>
      <div className="note-foot">
        {children}
        <span className="count">{text.length.toLocaleString('en-GB')} of {LONGEST_NOTE.toLocaleString('en-GB')}</span>
      </div>
    </div>
  )
}
