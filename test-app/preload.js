const { contextBridge, ipcRenderer } = require('electron')

contextBridge.exposeInMainWorld('right', {
  measure: (name, key) => ipcRenderer.invoke('measure', name, key),
  onProgress: (show) => ipcRenderer.on('measure-progress', (_event, update) => show(update))
})
