import { type FormEvent, useEffect, useRef, useState } from 'react'
import type { Entry } from '../shared/types.ts'
import { topEntry } from './topEntry.ts'

const WHO = { them: 'Heard', me: 'You said', typed: 'You typed', answer: 'Answer' }

type Props = { entries: Entry[]; listening: boolean; onError: (message: string) => void }

export function Conversation({ entries, listening, onError }: Props) {
  const top = useRef<HTMLElement>(null)
  const [text, setText] = useState('')

  // Nothing else scrolls the list, so an answer stays put while the owner reads it aloud.
  const topId = topEntry(entries, listening)
  useEffect(() => {
    void top.current?.scrollIntoView({ block: 'start', behavior: 'smooth' })
  }, [topId])

  const ask = async (event: FormEvent) => {
    event.preventDefault()
    if (!text.trim()) return
    if (await window.right.ask(text.trim())) setText('')
    else onError('Not connected yet. Try again in a moment.')
  }

  return (
    <>
      <section className="entries">
        {entries.length === 0 && <p className="hint">Turn on a sound source, or type a question below.</p>}
        {entries.map(({ id, kind, text: words, waitMs }) => (
          <article key={id} className={kind} ref={id === topId ? top : null}>
            <small>
              {WHO[kind]}
              {waitMs !== undefined && ` · ${(waitMs / 1000).toFixed(1)} s`}
            </small>
            <p>{words || '…'}</p>
          </article>
        ))}
      </section>
      <form className="ask" onSubmit={ask}>
        <input aria-label="Type a question" placeholder="Type a question" value={text} onChange={(event) => setText(event.target.value)} />
      </form>
    </>
  )
}
