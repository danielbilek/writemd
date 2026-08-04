import type {
  BackdropMode,
  BackgroundMedia,
  Correction,
  FileData,
  RecentFile,
  Settings,
  SettingsMutation
} from '../shared/types'

export interface TextiikAPI {
  openFile: () => Promise<FileData | null>
  saveFile: (path: string, content: string) => Promise<void>
  saveFileAs: (content: string) => Promise<FileData | null>
  openFileByPath: (path: string) => Promise<FileData | null>
  getRecentFiles: () => Promise<RecentFile[]>
  clearRecentFiles: () => Promise<void>
  onFileChanged: (callback: (data: FileData) => void) => void
  onMenuAction: (callback: (action: string, data?: string) => void) => () => void
  getSettings: () => Promise<Settings>
  mutateSettings: (mutation: SettingsMutation) => Promise<Settings>
  setBackdropMode: (mode: BackdropMode) => Promise<void>
  onSettingsChanged: (callback: (settings: Settings) => void) => () => void
  pickBackgroundMedia: () => Promise<BackgroundMedia | null>
  checkText: (text: string) => Promise<Correction[]>
}

declare global {
  interface LocalFontData {
    family: string
    fullName: string
    postscriptName: string
    style: string
  }

  interface Window {
    textik: TextiikAPI
    queryLocalFonts?: () => Promise<LocalFontData[]>
  }
}
