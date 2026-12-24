import { app, BrowserWindow, screen } from 'electron'
import path from 'node:path'

const WIDTH = 460
const HEIGHT = 620
const isMac = process.platform === 'darwin'
/** A press and the keyboard arrive within a few milliseconds of each other, in either order. */
const PRESS_REACHES_PAGE_MS = 150

/** Every window must come from here, so none can appear in a screen share. */
export function createHiddenWindow({ showInCaptures }: { showInCaptures: boolean }): BrowserWindow {
  const { workArea } = screen.getPrimaryDisplay()
  const devUrl = app.isPackaged ? undefined : process.env.ELECTRON_RENDERER_URL
  const win = new BrowserWindow({
    // Mac: floats over full-screen apps. It does not keep clicks from taking the keyboard,
    // which is what releaseKeyboard is for.
    // Windows: a tool window, which share menus and Alt+Tab leave out.
    type: isMac ? 'panel' : 'toolbar',
    title: '', // hiding covers the picture only, and share menus skip windows without a name
    x: workArea.x + workArea.width - WIDTH - 24,
    y: workArea.y + 24,
    width: WIDTH,
    height: HEIGHT,
    minWidth: 340,
    minHeight: 320,
    show: false,
    frame: false,
    transparent: true,
    hasShadow: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    maximizable: false,
    fullscreenable: false,
    webPreferences: {
      preload: path.join(import.meta.dirname, '../preload/index.cjs'),
      backgroundThrottling: false, // keeps listening while another app is in front
      spellcheck: false,
      devTools: Boolean(devUrl) // developer tools open in a window that is not hidden
    }
  })
  win.setContentProtection(!showInCaptures) // before the first show, so it is never captured
  win.setAlwaysOnTop(true, 'screen-saver')
  if (isMac) win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true, skipTransformProcessType: true })
  win.on('page-title-updated', (event) => event.preventDefault())
  win.once('ready-to-show', () => showWindow(win))
  if (isMac) releaseAfterFramePresses(win)

  if (devUrl) win.loadURL(devUrl)
  else win.loadFile(path.join(import.meta.dirname, '../renderer/index.html'))
  return win
}

/** On a Mac it opens without taking the keyboard from the app in front. */
export function showWindow(win: BrowserWindow): void {
  if (isMac) win.showInactive()
  else win.show()
}

/** Gives the keyboard back to the app behind. Mac only so far. */
export function releaseKeyboard(win: BrowserWindow): void {
  if (isMac && !win.isDestroyed() && win.isFocused()) win.blur()
}

/**
 * A press on the title bar or on an edge of the window gives it the keyboard but never reaches
 * the page, so the page cannot give it back. Dragging goes on after the keyboard is gone.
 */
function releaseAfterFramePresses(win: BrowserWindow): void {
  let pagePressedAt = 0
  win.webContents.on('before-mouse-event', (_event, mouse) => {
    if (mouse.type === 'mouseDown') pagePressedAt = Date.now()
  })
  // The window's own focus event is no use here: it stays away when the keyboard comes back
  // after the owner clicked into another app.
  win.webContents.on('focus', () => {
    const focusedAt = Date.now()
    setTimeout(() => {
      if (pagePressedAt < focusedAt - PRESS_REACHES_PAGE_MS) releaseKeyboard(win)
    }, PRESS_REACHES_PAGE_MS)
  })
}
