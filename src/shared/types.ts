export interface FileData {
  path: string | null
  content: string
  name: string
}

export interface RecentFile {
  path: string
  name: string
}

export type CorrectionType = 'spelling' | 'grammar' | 'style'

export interface Correction {
  id: string
  from: number
  to: number
  message: string
  suggestions: string[]
  type: CorrectionType
  ruleId: string
}

export type ViewMode = 'unified' | 'split' | 'preview'

export type ThemeMode = 'dark' | 'light'

export interface Settings {
  theme: ThemeMode
  viewMode: ViewMode
  vimMode: boolean
  correctionsEnabled: boolean
  ignoredRules: string[]
}

export const defaultSettings: Settings = {
  theme: 'dark',
  viewMode: 'unified',
  vimMode: false,
  correctionsEnabled: true,
  ignoredRules: []
}
