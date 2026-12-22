import { useEffect, useRef, useState } from 'react'
import type { AppEvent, Entry, Settings, Source, Status } from '../shared/types.ts'
import { startCapture } from './capture.ts'
import { Conversation } from './Conversation.tsx'
import { KeyForm } from './KeyForm.tsx'
import { Sessions } from './Sessions.tsx'

const STATUS_TEXT: Record<Status, string> = { 'no-key': 'Needs a key', connecting: 'Connecting', ready: 'Ready' }

const upsert = (entries: Entry[], entry: Entry) =>
  entries.some(({ id }) => id === entry.id)
    ? entries.map((old) => (old.id === entry.id ? entry : old))
    : [...entries, entry]

export function App() {
  const [status, setStatus] = useState<Status>('connecting')
  const [entries, setEntries] = useState<Entry[]>([])
  const [error, setError] = useState('')
  const [view, setView] = useState<'conversation' | 'sessions' | 'key'>('conversation')
  const [sessionId, setSessionId] = useState('')
  const [settings, setSettings] = useState<Settings>({ mode: 'answer', system: false, microphone: false })
  const stops = useRef<Partial<Record<Source, () => void>>>({})

  useEffect(() => {
    window.right.onEvent((event: AppEvent) => {
      if (event.type === 'status') setStatus(event.status)
      if (event.type === 'error') setError(event.message)
      if (event.type === 'entry') setEntries((old) => upsert(old, event.entry))
      if (event.type === 'remove') setEntries((old) => old.filter(({ id }) => id !== event.id))
      if (event.type === 'session') {
        for (const stop of Object.values(stops.current)) stop()
        stops.current = {}
        setSettings((old) => ({ ...old, system: false, microphone: false }))
        setSessionId(event.id)
        setEntries(event.entries)
      }
    })
  }, [])

  useEffect(() => {
    window.right.setSettings(settings)
  }, [settings])

  const switchOff = (source: Source) => {
    delete stops.current[source]
    setSettings((old) => ({ ...old, [source]: false }))
  }

  const toggle = async (source: Source) => {
    setError('')
    if (settings[source]) {
      stops.current[source]?.()
      return switchOff(source)
    }
    try {
      stops.current[source] = await startCapture(source, (reason) => {
        switchOff(source)
        setError(reason)
      })
      setSettings((old) => ({ ...old, [source]: true }))
    } catch (failure) {
      setError((failure as Error).message)
    }
  }

  const switchView = (next: 'sessions' | 'key') => setView(view === next ? 'conversation' : next)

  const openSession = (id?: string) => {
    // Staying in the same session, or going from one empty session to another, must not turn the sound off.
    const alreadyThere = id ? id === sessionId : entries.length === 0
    if (!alreadyThere) void window.right.openSession(id)
    setError('')
    setView('conversation')
  }

  return (
    <main>
      <header>
        <span className={`dot ${status}`} />
        <span className="name">Right</span>
        <span className="status">{STATUS_TEXT[status]}</span>
        <HeaderButton label="New" onClick={() => openSession()} />
        <HeaderButton label="Sessions" pressed={view === 'sessions'} onClick={() => switchView('sessions')} />
        <HeaderButton label="Key" pressed={view === 'key'} onClick={() => switchView('key')} />
        <button className="close" aria-label="Quit Right" onClick={() => window.right.close()}>×</button>
      </header>
      {view === 'sessions' ? (
        <Sessions openId={sessionId} onOpen={openSession} />
      ) : view === 'key' || (status === 'no-key' && entries.length === 0) ? (
        <KeyForm onSaved={() => {
          setView('conversation')
          setError('')
        }} />
      ) : (
        <>
          <nav>
            <Toggle label="System audio" on={settings.system} onClick={() => toggle('system')} />
            <Toggle label="Microphone" on={settings.microphone} onClick={() => toggle('microphone')} />
            <span className="modes">
              <Toggle label="Answer" on={settings.mode === 'answer'} onClick={() => setSettings({ ...settings, mode: 'answer' })} />
              <Toggle label="Listen only" on={settings.mode === 'listen'} onClick={() => setSettings({ ...settings, mode: 'listen' })} />
            </span>
          </nav>
          <Conversation entries={entries} listening={settings.mode === 'listen'} onError={setError} />
        </>
      )}
      {error && (
        <p className="error" role="alert">
          <span>{error}</span>
          <button aria-label="Dismiss" onClick={() => setError('')}>×</button>
        </p>
      )}
    </main>
  )
}

function HeaderButton({ label, pressed, onClick }: { label: string; pressed?: boolean; onClick: () => void }) {
  return <button className="header-button" aria-pressed={pressed} onClick={onClick}>{label}</button>
}

function Toggle({ label, on, onClick }: { label: string; on: boolean; onClick: () => void }) {
  return <button className="toggle" aria-pressed={on} onClick={onClick}>{label}</button>
}
