import { app, type BrowserWindow, ipcMain, Menu, session } from 'electron'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import type { AppEvent, Settings, Source } from '../shared/types.ts'
import { Conversation } from './conversation.ts'
import { readKey, saveKey } from './keyStore.ts'
import { createHiddenWindow } from './window.ts'

const OPENAI_URL = 'wss://api.openai.com/v1/realtime'

// For checks only. The test server never gets the real key.
const testServer = app.isPackaged ? '' : app.commandLine.getSwitchValue('test-server')
const showInCaptures = !app.isPackaged && app.commandLine.hasSwitch('show-in-captures')

let win: BrowserWindow | null = null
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

function startConversation(key: string): void {
  conversation?.close()
  conversation = new Conversation({ url: testServer || OPENAI_URL, key, voice: readVoice(), emit })
  conversation.setSettings(settings)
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
  ipcMain.handle('save-key', async (_event, key: string) => {
    try {
      await saveKey(key)
      startConversation(key)
      return true
    } catch (error) {
      emit({ type: 'error', message: (error as Error).message })
      return false
    }
  })
  ipcMain.handle('ask', (_event, text: string) => conversation?.ask(text) ?? false)
  ipcMain.on('set-settings', (_event, changed: Settings) => {
    settings = changed
    conversation?.setSettings(settings)
  })
  ipcMain.on('audio', (_event, source: Source, pcm: Int16Array) => conversation?.hear(source, pcm))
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
  const key = testServer ? 'test' : await readSavedKey()
  if (key) startConversation(key)
  else emit({ type: 'status', status: 'no-key' })
  win = createHiddenWindow({ showInCaptures })
}

if (process.platform === 'darwin') app.setActivationPolicy('accessory') // no Dock icon to give it away
app.on('window-all-closed', () => app.quit())
app.on('second-instance', () => win?.show())

// Two running copies would fight over the system audio.
if (!app.requestSingleInstanceLock()) app.quit()
else start().catch((error) => {
  console.error(error)
  app.exit(1)
})
