import { useEffect, useState } from 'react'
import { LONGEST_PAUSE_MS, SHORTEST_PAUSE_MS } from '../shared/audio.ts'
import { KeyForm } from './KeyForm.tsx'
import { NoteBox } from './NoteBox.tsx'

const PAUSE_STEP_MS = 100

export function SettingsPage({ onKeySaved }: { onKeySaved: () => void }) {
  const [memory, setMemory] = useState<string | null>(null)
  const [pauseMs, setPauseMs] = useState<number | null>(null)
  useEffect(() => {
    void window.right.readMemory().then(setMemory)
    void window.right.readPause().then(setPauseMs)
  }, [])

  const change = (text: string) => {
    setMemory(text)
    window.right.saveMemory(text)
  }

  const changePause = (ms: number) => {
    setPauseMs(ms)
    window.right.setPause(ms)
  }

  if (memory === null || pauseMs === null) return null
  return (
    <section className="settings">
      <div className="pause">
        <label htmlFor="pause">Wait this long after someone stops talking</label>
        <output htmlFor="pause">{(pauseMs / 1000).toFixed(1)} s</output>
        <input id="pause" type="range" min={SHORTEST_PAUSE_MS} max={LONGEST_PAUSE_MS} step={PAUSE_STEP_MS} value={pauseMs}
          onChange={(event) => changePause(event.target.valueAsNumber)} />
        <small>Longer lets people stop to think. Shorter answers sooner.</small>
      </div>
      <NoteBox label="Global memory: who you are and how you talk. Used in every session. Only you can change it." rows={9} text={memory} onChange={change}
        placeholder="For example: I am a designer. I talk in short, simple sentences." />
      <KeyForm onSaved={onKeySaved} />
    </section>
  )
}
