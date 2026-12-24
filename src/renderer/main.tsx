import { createRoot } from 'react-dom/client'
import type { RightApi } from '../shared/types.ts'
import { App } from './App.tsx'
import { needsKeyboard } from './keyboard.ts'
import './styles.css'

declare global {
  interface Window {
    right: RightApi
  }
}

/** A click on one of these cannot select text. */
const CONTROLS = 'button, header, input'
/** How long a second click can still turn the first into a double-click that selects a word. */
const DOUBLE_CLICK_MS = 500

let deciding: number | undefined
window.addEventListener('mousedown', () => clearTimeout(deciding), true)
window.addEventListener('mouseup', ({ target }) => {
  const onControl = target instanceof Element && target.closest(CONTROLS) !== null
  // Decided a moment later, so a box that the click opens or moves the cursor into counts. On text
  // it waits for a double-click, because once the keyboard is gone a second click does not bring it back.
  deciding = window.setTimeout(() => {
    const focused = document.activeElement as HTMLInputElement | null
    if (!needsKeyboard({ focused, onControl, selectedText: String(getSelection()) })) window.right.releaseKeyboard()
  }, onControl ? 0 : DOUBLE_CLICK_MS)
}, true)

createRoot(document.getElementById('root')!).render(<App />)
