import { contextBridge, ipcRenderer } from 'electron'
import type { FileData, Correction, RecentFile } from '../shared/types'

const menuChannels = [
  'menu:open', 'menu:save', 'menu:saveAs',
  'menu:toggleView', 'menu:togglePreview', 'menu:toggleVim', 'menu:toggleCorrections',
  'menu:openByPath'
]

type MenuActionCallback = (action: string, data?: string) => void
interface PendingMenuAction {
  action: string
  data?: string
}

let menuActionCallback: MenuActionCallback | null = null
const pendingMenuActions: PendingMenuAction[] = []

menuChannels.forEach((channel) => {
  ipcRenderer.on(channel, (_event, value: unknown) => {
    const action = { channel, data: typeof value === 'string' ? value : undefined }
    if (menuActionCallback) {
      menuActionCallback(action.channel, action.data)
    } else {
      pendingMenuActions.push({ action: action.channel, data: action.data })
    }
  })
})

const api = {
  // File operations
  openFile: (): Promise<FileData | null> => ipcRenderer.invoke('file:open'),
  saveFile: (path: string, content: string): Promise<void> =>
    ipcRenderer.invoke('file:save', path, content),
  saveFileAs: (content: string): Promise<FileData | null> =>
    ipcRenderer.invoke('file:saveAs', content),
  openFileByPath: (path: string): Promise<FileData | null> =>
    ipcRenderer.invoke('file:openByPath', path),
  getRecentFiles: (): Promise<RecentFile[]> => ipcRenderer.invoke('file:getRecent'),
  clearRecentFiles: (): Promise<void> => ipcRenderer.invoke('file:clearRecent'),
  onFileChanged: (callback: (data: FileData) => void): void =>
    void ipcRenderer.on('file:changed', (_e, data) => callback(data)),
  onMenuAction: (callback: MenuActionCallback): (() => void) => {
    menuActionCallback = callback
    pendingMenuActions.splice(0).forEach(({ action, data }) => callback(action, data))

    return () => {
      if (menuActionCallback === callback) menuActionCallback = null
    }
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
  contextBridge.exposeInMainWorld('textik', api)
} catch (error) {
  console.error(error)
}
