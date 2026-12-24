import { contextBridge, ipcRenderer, webUtils } from 'electron'
import type { RightApi } from '../shared/types.ts'

const api: RightApi = {
  onEvent: (listener) => {
    ipcRenderer.on('event', (_event, data) => listener(data))
    ipcRenderer.send('listening')
  },
  saveKey: (key) => ipcRenderer.invoke('save-key', key),
  setSettings: (settings) => ipcRenderer.send('set-settings', settings),
  sendAudio: (source, pcm) => ipcRenderer.send('audio', source, pcm),
  ask: (text) => ipcRenderer.invoke('ask', text),
  answerNow: () => ipcRenderer.send('answer-now'),
  saveContext: (context) => ipcRenderer.send('save-context', context),
  pathOf: (file) => webUtils.getPathForFile(file),
  addFolder: (path) => ipcRenderer.invoke('add-folder', path),
  removeFolder: (path) => ipcRenderer.send('remove-folder', path),
  readMemory: () => ipcRenderer.invoke('read-memory'),
  saveMemory: (memory) => ipcRenderer.send('save-memory', memory),
  readPause: () => ipcRenderer.invoke('read-pause'),
  setPause: (pauseMs) => ipcRenderer.send('set-pause', pauseMs),
  setDictating: (on) => ipcRenderer.send('set-dictating', on),
  listSessions: () => ipcRenderer.invoke('list-sessions'),
  openSession: (id) => ipcRenderer.invoke('open-session', id),
  renameSession: (id, name) => ipcRenderer.invoke('rename-session', id, name),
  deleteSession: (id) => ipcRenderer.invoke('delete-session', id),
  exportSession: (id) => ipcRenderer.invoke('export-session', id),
  releaseKeyboard: () => ipcRenderer.send('release-keyboard'),
  close: () => ipcRenderer.send('close')
}

contextBridge.exposeInMainWorld('right', api)
