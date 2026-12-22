import { createRoot } from 'react-dom/client'
import type { RightApi } from '../shared/types.ts'
import { App } from './App.tsx'
import './styles.css'

declare global {
  interface Window {
    right: RightApi
  }
}

createRoot(document.getElementById('root')!).render(<App />)
