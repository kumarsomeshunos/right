const { app, BrowserWindow, desktopCapturer, ipcMain, screen, session } = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const { measureSpeed } = require('./speed')
const { measureWords } = require('./words')

// `--auto=hide` and `--auto=audio` run without clicks, print JSON lines and quit.
// `--show-hidden` turns hiding off, to prove the hidden windows really are on screen.
const autoTest = app.commandLine.getSwitchValue('auto')
const showHidden = app.commandLine.hasSwitch('show-hidden')
const AUTO_LIMIT_MS = 25_000

const print = (data) => process.stdout.write(JSON.stringify(data) + '\n')

function createWindow({ hidden, ...options }) {
  const win = new BrowserWindow({
    show: false,
    frame: false,
    hasShadow: false,
    ...options,
    webPreferences: { preload: path.join(__dirname, 'preload.js'), autoplayPolicy: 'no-user-gesture-required' }
  })
  win.setContentProtection(hidden && !showHidden) // before the first show, so it is never captured
  return win
}

const HIDDEN_OVERLAY = { hidden: true, transparent: true, alwaysOnTop: true }

// Sound needs no screen source, so our own page stands in for the video. That way macOS
// asks for system audio only, not for screen recording as well.
function allowCapture() {
  session.defaultSession.setDisplayMediaRequestHandler(async (request, callback) => {
    if (request.audioRequested) return callback({ video: request.frame, audio: 'loopback' })
    try {
      const [source] = await desktopCapturer.getSources({ types: ['screen'], thumbnailSize: { width: 0, height: 0 } })
      callback({ video: source })
    } catch (error) {
      print({ error: `Screen capture refused: ${error.message}` })
      callback()
    }
  })
}

async function openApp() {
  const { x, y } = screen.getPrimaryDisplay().workArea
  const visible = createWindow({ hidden: false, frame: true, x: x + 60, y: y + 60, width: 380, height: 200 })
  const overlay = createWindow({ ...HIDDEN_OVERLAY, x: x + 480, y: y + 60, width: 460, height: 560 })
  await visible.loadFile('page.html', { hash: 'visible' })
  await overlay.loadFile('page.html', { hash: 'app' })
  visible.show()
  overlay.show()
}

// The normal window lies behind both hidden ones. A capture that shows its colour in their
// place proves they are hidden, and seeing it at all proves the capture itself works.
async function autoHide() {
  const area = screen.getPrimaryDisplay().workArea
  const at = (left, width) => ({ x: area.x + 200 + left, y: area.y + 200, width, height: 160 })
  const windows = [
    ['normal', createWindow({ hidden: false, alwaysOnTop: true, ...at(0, 600) }), 100],
    ['hidden', createWindow({ hidden: true, alwaysOnTop: true, ...at(200, 200) }), 100],
    ['hidden see-through', createWindow({ ...HIDDEN_OVERLAY, ...at(400, 200) }), 100]
  ]
  for (const [name, win] of windows) {
    await win.loadFile('page.html', { hash: name.replace(' ', '-') })
    win.showInactive()
  }
  await new Promise((resolve) => setTimeout(resolve, 1500))
  const points = windows.map(([name, win, offset]) => {
    const b = win.getBounds()
    return { name, id: Number(win.getMediaSourceId().split(':')[1]), x: b.x + offset, y: b.y + 80, protected: win.isContentProtected() }
  })
  const display = screen.getPrimaryDisplay().bounds
  const seen = await windows[0][1].webContents.executeJavaScript(`captureColours(${JSON.stringify({ points, display })})`, true)
  print({ test: 'hide', area: { x: area.x + 200, y: area.y + 200, width: 600, height: 160 }, points, seenByElectron: seen })
  // Stays open until the watchdog so outside capture tools can look too.
}

async function autoAudio() {
  const win = createWindow({ ...HIDDEN_OVERLAY, width: 300, height: 200 })
  await win.loadFile('page.html', { hash: 'hidden' })
  print({ test: 'audio', ...(await win.webContents.executeJavaScript('listen(6000)', true)) })
  app.quit()
}

// The window cannot be captured, so results are also saved to the private notes folder.
const NOTES_FOLDER = path.join(__dirname, '..', '.context')

const CHECKS = { speed: measureSpeed, words: measureWords }

ipcMain.handle('measure', async (event, name, key) => {
  const lines = [new Date().toISOString()]
  await CHECKS[name](key || process.env.OPENAI_API_KEY, (update) => {
    lines.push(update)
    event.sender.send('measure-progress', update)
  })
  if (fs.existsSync(NOTES_FOLDER)) fs.writeFileSync(path.join(NOTES_FOLDER, `${name}-results.txt`), lines.join('\n') + '\n')
})

app.on('window-all-closed', () => app.quit())

app.whenReady().then(async () => {
  allowCapture()
  if (!autoTest) return openApp()
  setTimeout(() => app.quit(), AUTO_LIMIT_MS)
  if (autoTest === 'hide') return autoHide()
  if (autoTest === 'audio') return autoAudio()
  throw new Error(`Unknown test: ${autoTest}`)
}).catch((error) => {
  print({ error: error.message })
  app.exit(1)
})
