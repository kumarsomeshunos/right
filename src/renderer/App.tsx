import { type DragEvent, useEffect, useRef, useState } from 'react'
import type { AppEvent, Entry, Folder, Settings, Sound, Source, Status } from '../shared/types.ts'
import { CallContext, type DictationState } from './CallContext.tsx'
import { startCapture } from './capture.ts'
import { Conversation } from './Conversation.tsx'
import { KeyForm } from './KeyForm.tsx'
import { Sessions } from './Sessions.tsx'
import { SettingsPage } from './SettingsPage.tsx'

const STATUS_TEXT: Record<Status, string> = { 'no-key': 'Needs a key', connecting: 'Connecting', ready: 'Ready' }

const upsert = (entries: Entry[], entry: Entry) =>
  entries.some(({ id }) => id === entry.id)
    ? entries.map((old) => (old.id === entry.id ? entry : old))
    : [...entries, entry]

export function App() {
  const [status, setStatus] = useState<Status>('connecting')
  const [entries, setEntries] = useState<Entry[]>([])
  const [error, setError] = useState('')
  const [view, setView] = useState<'conversation' | 'sessions' | 'settings'>('conversation')
  const [sessionId, setSessionId] = useState('')
  const [context, setContext] = useState('')
  const [folders, setFolders] = useState<Folder[]>([])
  const [dictation, setDictation] = useState<DictationState>('off')
  const [settings, setSettings] = useState<Settings>({ mode: 'answer', system: false, microphone: false })
  const stops = useRef<Partial<Record<Sound, () => void>>>({})
  /** Changes whenever dictation starts or stops, so a microphone that opens too late can tell it is no longer wanted. */
  const dictationRun = useRef(0)

  useEffect(() => {
    window.right.onEvent((event: AppEvent) => {
      if (event.type === 'status') setStatus(event.status)
      if (event.type === 'error') setError(event.message)
      if (event.type === 'entry') setEntries((old) => upsert(old, event.entry))
      if (event.type === 'remove') setEntries((old) => old.filter(({ id }) => id !== event.id))
      if (event.type === 'context') setContext(event.context)
      if (event.type === 'folders') setFolders(event.folders)
      // Dictation may have been stopped while this was on its way.
      if (event.type === 'dictation') setDictation((old) => (old === 'off' ? 'off' : event.ready ? 'listening' : 'starting'))
      if (event.type === 'session') {
        for (const stop of Object.values(stops.current)) stop()
        stops.current = {}
        dictationRun.current++
        setSettings((old) => ({ ...old, system: false, microphone: false }))
        setDictation('off')
        setSessionId(event.id)
        setContext(event.context)
        setFolders([]) // the ones it has follow in an event of their own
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

  const stopDictating = () => {
    dictationRun.current++
    stops.current.dictation?.()
    delete stops.current.dictation
    window.right.setDictating(false)
    setDictation('off')
  }

  const toggleDictation = async () => {
    setError('')
    if (dictation !== 'off') return stopDictating()
    if (status === 'no-key') return setError('Dictation needs your OpenAI key. Add it in Settings.')
    const run = ++dictationRun.current
    setDictation('starting')
    window.right.setDictating(true)
    try {
      const stop = await startCapture('dictation', (reason) => {
        stopDictating()
        setError(reason)
      })
      if (run !== dictationRun.current) return stop()
      stops.current.dictation = stop
    } catch (failure) {
      if (run !== dictationRun.current) return
      stopDictating()
      setError((failure as Error).message)
    }
  }

  const changeContext = (text: string) => {
    setContext(text)
    window.right.saveContext(text)
  }

  const isEmpty = entries.length === 0 && !context && folders.length === 0
  const switchView = (next: 'sessions' | 'settings') => {
    if (dictation !== 'off') stopDictating()
    setView(view === next ? 'conversation' : next)
  }

  const showConversation = () => {
    setError('')
    setView('conversation')
  }

  const addFolder = (path: string) => {
    setError('')
    return window.right.addFolder(path)
  }

  /** Without this, the window would open a dropped file in place of the app. */
  const allowDrop = (event: DragEvent) => {
    if (event.dataTransfer.types.includes('Files')) event.preventDefault()
  }

  const dropFolders = async (event: DragEvent) => {
    if (!event.dataTransfer.types.includes('Files')) return
    event.preventDefault()
    const paths = [...event.dataTransfer.files].map((file) => window.right.pathOf(file))
    showConversation()
    for (const path of paths) await window.right.addFolder(path)
  }

  const openSession = (id?: string) => {
    // Staying in the same session, or going from one empty session to another, must not turn the sound off.
    const alreadyThere = id ? id === sessionId : isEmpty
    if (!alreadyThere) void window.right.openSession(id)
    showConversation()
  }

  return (
    <main onDragOver={allowDrop} onDrop={dropFolders}>
      <header>
        <span className={`dot ${status}`} />
        <span className="name">Right</span>
        <span className="status">{STATUS_TEXT[status]}</span>
        <HeaderButton label="New" onClick={() => openSession()} />
        <HeaderButton label="Sessions" pressed={view === 'sessions'} onClick={() => switchView('sessions')} />
        <HeaderButton label="Settings" pressed={view === 'settings'} onClick={() => switchView('settings')} />
        <button className="close" aria-label="Quit Right" onClick={() => window.right.close()}>×</button>
      </header>
      {view === 'sessions' ? (
        <Sessions openId={sessionId} onOpen={openSession} />
      ) : view === 'settings' ? (
        <SettingsPage onKeySaved={showConversation} />
      ) : status === 'no-key' && isEmpty ? (
        <KeyForm autoFocus onSaved={showConversation} />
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
          <CallContext key={sessionId} text={context} onChange={changeContext} dictation={dictation} onDictate={toggleDictation}
            folders={folders} onAddFolder={addFolder} />
          <Conversation entries={entries} listening={settings.mode === 'listen'} ready={status === 'ready'} onError={setError} />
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
