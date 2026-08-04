import type { FileData, Correction, RecentFile } from '../shared/types'

export interface TextiikAPI {
  openFile: () => Promise<FileData | null>
  saveFile: (path: string, content: string) => Promise<void>
  saveFileAs: (content: string) => Promise<FileData | null>
  openFileByPath: (path: string) => Promise<FileData | null>
  getRecentFiles: () => Promise<RecentFile[]>
  clearRecentFiles: () => Promise<void>
  onFileChanged: (callback: (data: FileData) => void) => void
  onMenuAction: (callback: (action: string, data?: string) => void) => () => void
  getSetting: (key: string) => Promise<unknown>
  setSetting: (key: string, value: unknown) => Promise<void>
  checkText: (text: string) => Promise<Correction[]>
}

declare global {
  interface Window {
    textik: TextiikAPI
  }
}
