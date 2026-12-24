import { app, type BrowserWindow, ipcMain, Menu, session } from 'electron'
import { randomUUID } from 'node:crypto'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { DEFAULT_PAUSE_MS, LONGEST_PAUSE_MS, SHORTEST_PAUSE_MS } from '../shared/audio.ts'
import { type AppEvent, LONGEST_NOTE, type Settings, type Sound } from '../shared/types.ts'
import { Conversation } from './conversation.ts'
import { Dictation } from './dictation.ts'
import { writeExport } from './exportSession.ts'
import { findFolder, Folders } from './folders.ts'
import { readKey, saveKey } from './keyStore.ts'
import { SessionStore } from './sessionStore.ts'
import { createHiddenWindow, releaseKeyboard, showWindow } from './window.ts'

const OPENAI_URL = 'wss://api.openai.com/v1/realtime'

// For checks only. The test server never gets the real key.
const testServer = app.isPackaged ? '' : app.commandLine.getSwitchValue('test-server')
const showInCaptures = !app.isPackaged && app.commandLine.hasSwitch('show-in-captures')

let win: BrowserWindow | null = null
let store: SessionStore
let key: string | null = null
let sessionId = randomUUID() as string
let conversation: Conversation | null = null
let folders: Folders | null = null
let settings: Settings = { mode: 'answer', system: false, microphone: false }
/** Writes into the session it was started in, even after another one is opened. */
let dictation: Dictation | null = null
/** Words can still arrive for a session that was just deleted, and must not bring it back. */
const deleted = new Set<string>()
/** Events from before the window was listening. Null once it is. */
let early: AppEvent[] | null = []

function emit(event: AppEvent): void {
  if (early) early.push(event)
  else if (win && !win.isDestroyed()) win.webContents.send('event', event)
}

/** Until the owner writes a memory, their private notes on how they talk stand in. Those are not in git, so most copies have none. */
function readMemory(): string {
  const file = path.join(app.getAppPath(), '.context', 'my-voice.md')
  return store.memory() ?? (existsSync(file) ? readFileSync(file, 'utf8').slice(0, LONGEST_NOTE) : '')
}

const report = (error: unknown) => emit({ type: 'error', message: (error as Error).message })

/** Connects the open session to OpenAI, with what was already said in it. */
function startConversation(): void {
  conversation?.close()
  conversation = null
  if (!key) return emit({ type: 'status', status: 'no-key' })
  const id = sessionId
  conversation = new Conversation({
    url: testServer || OPENAI_URL, key, history: store.entries(id),
    background: () => ({ memory: readMemory(), context: store.context(id) }),
    search: (words) => folders?.search(words) ?? [],
    emit: (event) => {
      emit(event)
      trySaving(() => {
        if (event.type === 'entry') store.save(id, event.entry)
        if (event.type === 'remove') store.removeEntry(event.id)
      })
    }
  })
  conversation.setPause(store.pauseMs() ?? DEFAULT_PAUSE_MS)
  applySettings()
}

/** Works at once, in the middle of a call too. */
function changePause(pauseMs: number): void {
  const allowed = Math.min(Math.max(pauseMs, SHORTEST_PAUSE_MS), LONGEST_PAUSE_MS)
  conversation?.setPause(allowed)
  trySaving(() => store.savePauseMs(allowed))
}

/** The microphone leaves the conversation while the owner dictates. */
function applySettings(): void {
  conversation?.setSettings({ ...settings, microphone: settings.microphone && !dictation })
}

/** Sound goes off first, so a call never ends up in the wrong session. */
function openSession(id: string): void {
  stopDictation()
  settings = { ...settings, system: false, microphone: false }
  sessionId = id
  emit({ type: 'session', id, context: store.context(id), entries: store.entries(id) })
  readFolders(id)
  startConversation()
}

/** Reads them again each time a session opens, so changed files are never out of date. */
function readFolders(id: string): void {
  folders?.close()
  const opened = new Folders((list) => emit({ type: 'folders', folders: list }))
  folders = opened
  for (const folder of store.folders(id)) opened.add(folder).catch(report)
}

async function addFolder(pasted: string): Promise<boolean> {
  const id = sessionId
  try {
    const folder = await findFolder(pasted)
    if (id !== sessionId) return false // another session was opened meanwhile
    trySaving(() => store.addFolder(id, folder))
    folders?.add(folder).catch(report)
    return true
  } catch (error) {
    report(error)
    return false
  }
}

function removeFolder(folder: string): void {
  trySaving(() => store.removeFolder(sessionId, folder))
  folders?.remove(folder)
}

function deleteSession(id: string): void {
  if (id === sessionId) openSession(randomUUID()) // stops it from being written to first
  deleted.add(id)
  store.delete(id)
}

/** Saving must never stop a call, but the owner has to know when it fails. */
function trySaving(save: () => void): void {
  try {
    save()
  } catch (error) {
    emit({ type: 'error', message: `This is not being saved: ${(error as Error).message}` })
  }
}

function saveNote(save: (text: string) => void, text: string): void {
  trySaving(() => save(text.slice(0, LONGEST_NOTE)))
  conversation?.backgroundChanged()
}

function addDictated(id: string, words: string): void {
  if (deleted.has(id)) return
  const context = [store.context(id), words].filter(Boolean).join('\n')
  if (context.length > LONGEST_NOTE) return emit({ type: 'error', message: 'The call context is full, so the last words were left out.' })
  saveNote((text) => store.saveContext(id, text), context)
  if (id === sessionId) emit({ type: 'context', context })
}

function startDictation(): void {
  stopDictation()
  if (!key) return
  const id = sessionId
  dictation = new Dictation({
    url: testServer || OPENAI_URL, key,
    onReady: (ready) => emit({ type: 'dictation', ready }),
    onWords: (words) => addDictated(id, words),
    onError: (message) => emit({ type: 'error', message })
  })
  applySettings()
}

function stopDictation(): void {
  dictation?.stop()
  dictation = null
  applySettings()
}

// A save panel would be visible in a screen share, so files go straight to Downloads.
function exportSession(id: string): string {
  const { name } = store.list().find((info) => info.id === id)!
  return writeExport(app.getPath('downloads'), { name, context: store.context(id), entries: store.entries(id) })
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
  ipcMain.on('answer-now', () => conversation?.answerNow())
  ipcMain.on('set-settings', (_event, changed: Settings) => {
    settings = changed
    applySettings()
  })
  ipcMain.on('audio', (_event, sound: Sound, pcm: Int16Array) => {
    if (sound === 'dictation') dictation?.hear(pcm)
    else conversation?.hear(sound, pcm)
  })
  ipcMain.on('save-context', (_event, context: string) => saveNote((text) => store.saveContext(sessionId, text), context))
  ipcMain.handle('add-folder', (_event, pasted: string) => addFolder(pasted))
  ipcMain.on('remove-folder', (_event, folder: string) => removeFolder(folder))
  ipcMain.handle('read-memory', () => readMemory())
  ipcMain.on('save-memory', (_event, memory: string) => saveNote((text) => store.saveMemory(text), memory))
  ipcMain.handle('read-pause', () => store.pauseMs() ?? DEFAULT_PAUSE_MS)
  ipcMain.on('set-pause', (_event, pauseMs: number) => changePause(pauseMs))
  ipcMain.on('set-dictating', (_event, on: boolean) => on ? startDictation() : stopDictation())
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
  ipcMain.on('release-keyboard', () => win && releaseKeyboard(win))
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

// No Dock icon to give it away, and it never becomes the app in front, so a click on it does not
// take the owner out of the app they are using.
if (process.platform === 'darwin') app.setActivationPolicy('prohibited')
app.on('window-all-closed', () => app.quit())
app.on('second-instance', () => win && showWindow(win))

// Two running copies would fight over the system audio.
if (!app.requestSingleInstanceLock()) app.quit()
else start().catch((error) => {
  console.error(error)
  app.exit(1)
})
