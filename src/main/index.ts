import { app, type BrowserWindow, ipcMain, Menu, session } from 'electron'
import { randomUUID } from 'node:crypto'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import type { AppEvent, Settings, Source } from '../shared/types.ts'
import { Conversation } from './conversation.ts'
import { writeExport } from './exportSession.ts'
import { readKey, saveKey } from './keyStore.ts'
import { SessionStore } from './sessionStore.ts'
import { createHiddenWindow } from './window.ts'

const OPENAI_URL = 'wss://api.openai.com/v1/realtime'

// For checks only. The test server never gets the real key.
const testServer = app.isPackaged ? '' : app.commandLine.getSwitchValue('test-server')
const showInCaptures = !app.isPackaged && app.commandLine.hasSwitch('show-in-captures')

let win: BrowserWindow | null = null
let store: SessionStore
let key: string | null = null
let sessionId = randomUUID() as string
let conversation: Conversation | null = null
let settings: Settings = { mode: 'answer', system: false, microphone: false }
/** Events from before the window was listening. Null once it is. */
let early: AppEvent[] | null = []

function emit(event: AppEvent): void {
  if (early) early.push(event)
  else if (win && !win.isDestroyed()) win.webContents.send('event', event)
}

/** Private notes on how the owner talks. They are not in git, so most copies of the app have none. */
function readVoice(): string | null {
  const file = path.join(app.getAppPath(), '.context', 'my-voice.md')
  return existsSync(file) ? readFileSync(file, 'utf8') : null
}

const report = (error: unknown) => emit({ type: 'error', message: (error as Error).message })

/** Connects the open session to OpenAI, with what was already said in it. */
function startConversation(): void {
  conversation?.close()
  conversation = null
  if (!key) return emit({ type: 'status', status: 'no-key' })
  const id = sessionId
  conversation = new Conversation({
    url: testServer || OPENAI_URL, key, voice: readVoice(), history: store.entries(id),
    emit: (event) => {
      emit(event)
      try {
        if (event.type === 'entry') store.save(id, event.entry)
        if (event.type === 'remove') store.removeEntry(event.id)
      } catch (error) {
        emit({ type: 'error', message: `This is not being saved: ${(error as Error).message}` })
      }
    }
  })
  conversation.setSettings(settings)
}

/** Sound goes off first, so a call never ends up in the wrong session. */
function openSession(id: string): void {
  settings = { ...settings, system: false, microphone: false }
  sessionId = id
  emit({ type: 'session', id, entries: store.entries(id) })
  startConversation()
}

function deleteSession(id: string): void {
  if (id === sessionId) openSession(randomUUID()) // stops it from being written to first
  store.delete(id)
}

// A save panel would be visible in a screen share, so files go straight to Downloads.
function exportSession(id: string): string {
  const { name } = store.list().find((info) => info.id === id)!
  return writeExport(app.getPath('downloads'), name, store.entries(id))
}

/** Saved sessions that cannot be opened must not stop the app, but the owner has to know. */
function openStore(): SessionStore {
  try {
    return new SessionStore(path.join(app.getPath('userData'), 'sessions.db'))
  } catch (error) {
    emit({ type: 'error', message: `Saved sessions could not be opened, so nothing is being saved: ${(error as Error).message}` })
    return new SessionStore(':memory:')
  }
}

/** A key that cannot be read, after moving computers for example, must not stop the app from opening. */
async function readSavedKey(): Promise<string | null> {
  try {
    return await readKey()
  } catch {
    emit({ type: 'error', message: 'The saved key could not be read. Paste it again.' })
    return null
  }
}

function handleWindowRequests(): void {
  ipcMain.on('listening', () => {
    const missed = early ?? []
    early = null
    missed.forEach(emit)
  })
  ipcMain.handle('save-key', async (_event, newKey: string) => {
    try {
      await saveKey(newKey)
    } catch (error) {
      report(error)
      return false
    }
    key = newKey
    startConversation()
    return true
  })
  ipcMain.handle('ask', (_event, text: string) => conversation?.ask(text) ?? false)
  ipcMain.on('set-settings', (_event, changed: Settings) => {
    settings = changed
    conversation?.setSettings(settings)
  })
  ipcMain.on('audio', (_event, source: Source, pcm: Int16Array) => conversation?.hear(source, pcm))
  ipcMain.handle('list-sessions', () => store.list())
  ipcMain.handle('open-session', (_event, id?: string) => openSession(id ?? randomUUID()))
  ipcMain.handle('rename-session', (_event, id: string, name: string) => store.rename(id, name))
  ipcMain.handle('delete-session', (_event, id: string) => deleteSession(id))
  ipcMain.handle('export-session', (_event, id: string) => {
    try {
      return exportSession(id)
    } catch (error) {
      report(error)
      return null
    }
  })
  ipcMain.on('close', () => app.quit())
}

// Sound needs no screen source, so our own page stands in for the video. That way macOS asks
// for system audio only, not for screen recording as well.
function allowSystemAudio(): void {
  session.defaultSession.setDisplayMediaRequestHandler((request, callback) => {
    callback({ video: request.frame!, audio: 'loopback' })
  })
}

// The usual menu can open windows that are not hidden, such as About. Copy and paste need the Edit menu on a Mac.
function setMenu(): void {
  const isMac = process.platform === 'darwin'
  Menu.setApplicationMenu(isMac ? Menu.buildFromTemplate([{ label: 'Right', submenu: [{ role: 'quit' }] }, { role: 'editMenu' }]) : null)
}

async function start(): Promise<void> {
  await app.whenReady()
  allowSystemAudio()
  setMenu()
  handleWindowRequests()
  store = openStore()
  key = testServer ? 'test' : await readSavedKey()
  openSession(sessionId)
  win = createHiddenWindow({ showInCaptures })
}

// Electron would show unexpected errors in a window of its own, which is not hidden.
process.on('uncaughtException', (error) => {
  console.error(error)
  report(error)
})

if (process.platform === 'darwin') app.setActivationPolicy('accessory') // no Dock icon to give it away
app.on('window-all-closed', () => app.quit())
app.on('second-instance', () => win?.show())

// Two running copies would fight over the system audio.
if (!app.requestSingleInstanceLock()) app.quit()
else start().catch((error) => {
  console.error(error)
  app.exit(1)
})
