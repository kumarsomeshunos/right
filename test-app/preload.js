const { contextBridge, ipcRenderer } = require('electron')

contextBridge.exposeInMainWorld('right', {
  measureSpeed: (key) => ipcRenderer.invoke('speed', key),
  onSpeedProgress: (show) => ipcRenderer.on('speed-progress', (_event, update) => show(update))
})
