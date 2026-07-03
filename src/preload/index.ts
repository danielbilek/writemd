import { contextBridge, ipcRenderer } from 'electron'
import type { FileData, Correction } from '../shared/types'

const api = {
  // File operations
  openFile: (): Promise<FileData | null> => ipcRenderer.invoke('file:open'),
  saveFile: (path: string, content: string): Promise<void> =>
    ipcRenderer.invoke('file:save', path, content),
  saveFileAs: (content: string): Promise<FileData | null> =>
    ipcRenderer.invoke('file:saveAs', content),
  onFileChanged: (callback: (data: FileData) => void): void =>
    void ipcRenderer.on('file:changed', (_e, data) => callback(data)),
  onMenuAction: (callback: (action: string) => void): void => {
    const channels = ['menu:open', 'menu:save', 'menu:saveAs', 'menu:toggleView', 'menu:toggleVim', 'menu:toggleCorrections']
    channels.forEach((ch) => {
      ipcRenderer.on(ch, () => callback(ch))
    })
  },

  // Settings
  getSetting: (key: string): Promise<unknown> => ipcRenderer.invoke('settings:get', key),
  setSetting: (key: string, value: unknown): Promise<void> =>
    ipcRenderer.invoke('settings:set', key, value),

  // Corrections
  checkText: (text: string): Promise<Correction[]> =>
    ipcRenderer.invoke('corrections:check', text)
}

try {
  contextBridge.exposeInMainWorld('textiik', api)
} catch (error) {
  console.error(error)
}
