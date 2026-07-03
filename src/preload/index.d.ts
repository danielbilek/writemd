import type { FileData, Correction } from '../shared/types'

export interface TextiikAPI {
  openFile: () => Promise<FileData | null>
  saveFile: (path: string, content: string) => Promise<void>
  saveFileAs: (content: string) => Promise<FileData | null>
  onFileChanged: (callback: (data: FileData) => void) => void
  onMenuAction: (callback: (action: string) => void) => void
  getSetting: (key: string) => Promise<unknown>
  setSetting: (key: string, value: unknown) => Promise<void>
  checkText: (text: string) => Promise<Correction[]>
}

declare global {
  interface Window {
    textiik: TextiikAPI
  }
}
