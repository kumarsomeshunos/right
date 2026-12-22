import { useEffect, useRef, useState } from 'react'
import type { AppEvent, Entry, Settings, Source, Status } from '../shared/types.ts'
import { startCapture } from './capture.ts'
import { Conversation } from './Conversation.tsx'
import { KeyForm } from './KeyForm.tsx'

const STATUS_TEXT: Record<Status, string> = { 'no-key': 'Needs a key', connecting: 'Connecting', ready: 'Ready' }

const upsert = (entries: Entry[], entry: Entry) =>
  entries.some(({ id }) => id === entry.id)
    ? entries.map((old) => (old.id === entry.id ? entry : old))
    : [...entries, entry]

export function App() {
  const [status, setStatus] = useState<Status>('connecting')
  const [entries, setEntries] = useState<Entry[]>([])
  const [error, setError] = useState('')
  const [changingKey, setChangingKey] = useState(false)
  const [settings, setSettings] = useState<Settings>({ mode: 'answer', system: false, microphone: false })
  const stops = useRef<Partial<Record<Source, () => void>>>({})

  useEffect(() => {
    window.right.onEvent((event: AppEvent) => {
      if (event.type === 'status') setStatus(event.status)
      if (event.type === 'error') setError(event.message)
      if (event.type === 'entry') setEntries((old) => upsert(old, event.entry))
      if (event.type === 'remove') setEntries((old) => old.filter(({ id }) => id !== event.id))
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

  return (
    <main>
      <header>
        <span className={`dot ${status}`} />
        <span className="name">Right</span>
        <span className="status">{STATUS_TEXT[status]}</span>
        {status !== 'no-key' && (
          <button className="change-key" onClick={() => setChangingKey(!changingKey)}>{changingKey ? 'Cancel' : 'Change key'}</button>
        )}
        <button className="close" aria-label="Quit Right" onClick={() => window.right.close()}>×</button>
      </header>
      {status === 'no-key' || changingKey ? (
        <KeyForm onSaved={() => {
          setChangingKey(false)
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

function Toggle({ label, on, onClick }: { label: string; on: boolean; onClick: () => void }) {
  return <button className="toggle" aria-pressed={on} onClick={onClick}>{label}</button>
}
