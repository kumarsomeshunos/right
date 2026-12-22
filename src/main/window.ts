import { app, BrowserWindow, screen } from 'electron'
import path from 'node:path'

const WIDTH = 460
const HEIGHT = 620
const isMac = process.platform === 'darwin'

/** Every window must come from here, so none can appear in a screen share. */
export function createHiddenWindow({ showInCaptures }: { showInCaptures: boolean }): BrowserWindow {
  const { workArea } = screen.getPrimaryDisplay()
  const devUrl = app.isPackaged ? undefined : process.env.ELECTRON_RENDERER_URL
  const win = new BrowserWindow({
    // Mac: floats over full-screen apps and does not take focus from them.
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
  win.once('ready-to-show', () => win.show())

  if (devUrl) win.loadURL(devUrl)
  else win.loadFile(path.join(import.meta.dirname, '../renderer/index.html'))
  return win
}
