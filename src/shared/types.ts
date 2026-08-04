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

export type ThemeMode = 'system' | 'dark' | 'light'
export type ResolvedTheme = 'dark' | 'light'
export const CURATED_FONT_PRESET_IDS = [
  'system',
  'avenir',
  'humanist',
  'serif',
  'book',
  'contemporary-serif',
  'mono',
  'typewriter'
] as const
export type CuratedFontPresetId = typeof CURATED_FONT_PRESET_IDS[number]
export type LocalFontFamily = `local:${string}`
export type FontFamily = CuratedFontPresetId | LocalFontFamily
export type BackgroundMode = 'unified' | 'regions'
export type BackdropMode = 'clear' | 'glass'
export type BackgroundMediaKind = 'image' | 'video'

export interface BackgroundMedia {
  id: string
  name: string
  path: string
  kind: BackgroundMediaKind
}

export interface CustomTheme {
  textColor: string
  backgroundMode: BackgroundMode
  backdropMode: BackdropMode
  windowBorderVisible: boolean
  windowBorderColor: string
  windowBorderWidth: number
  backgroundColor: string
  headerBackgroundColor: string
  footerBackgroundColor: string
  accentColor: string
  backgroundOpacity: number
  headerBackgroundOpacity: number
  footerBackgroundOpacity: number
  backgroundMedia: BackgroundMedia | null
  fontFamily: FontFamily
  fontSize: number
  lineHeight: number
  contentWidth: number
}

export interface AppearanceProfile {
  id: string
  name: string
  theme: ThemeMode
  customTheme: CustomTheme
}

export interface Settings {
  appearanceProfiles: AppearanceProfile[]
  activeAppearanceProfileId: string
  viewMode: ViewMode
  vimMode: boolean
  correctionsEnabled: boolean
  ignoredRules: string[]
}

export type SettingsMutation =
  | { type: 'updateGlobal'; key: 'viewMode'; value: ViewMode }
  | { type: 'updateGlobal'; key: 'vimMode'; value: boolean }
  | { type: 'updateGlobal'; key: 'correctionsEnabled'; value: boolean }
  | { type: 'updateGlobal'; key: 'ignoredRules'; value: string[] }
  | { type: 'updateActiveProfileTheme'; profileId: string; theme: ThemeMode }
  | { type: 'updateActiveProfileCustomTheme'; profileId: string; patch: Partial<CustomTheme> }
  | { type: 'switchProfile'; profileId: string }
  | { type: 'createProfile'; profileId: string; name: string; resolvedTheme: ResolvedTheme }
  | { type: 'renameProfile'; profileId: string; name: string }
  | { type: 'duplicateProfile'; profileId: string; newProfileId: string }
  | { type: 'deleteProfile'; profileId: string }

const darkCustomTheme: CustomTheme = {
  textColor: '#ebebf5',
  backgroundMode: 'unified',
  backdropMode: 'glass',
  windowBorderVisible: false,
  windowBorderColor: '#7a7a80',
  windowBorderWidth: 1,
  backgroundColor: '#1e1e26',
  headerBackgroundColor: '#1e1e26',
  footerBackgroundColor: '#1e1e26',
  accentColor: '#7c83ff',
  backgroundOpacity: 0,
  headerBackgroundOpacity: 0,
  footerBackgroundOpacity: 0,
  backgroundMedia: null,
  fontFamily: 'system',
  fontSize: 16,
  lineHeight: 1.75,
  contentWidth: 720
}

const lightCustomTheme: CustomTheme = {
  textColor: '#1c1c1e',
  backgroundMode: 'unified',
  backdropMode: 'glass',
  windowBorderVisible: false,
  windowBorderColor: '#8e8e93',
  windowBorderWidth: 1,
  backgroundColor: '#ffffff',
  headerBackgroundColor: '#ffffff',
  footerBackgroundColor: '#ffffff',
  accentColor: '#4f46e5',
  backgroundOpacity: 0,
  headerBackgroundOpacity: 0,
  footerBackgroundOpacity: 0,
  backgroundMedia: null,
  fontFamily: 'system',
  fontSize: 16,
  lineHeight: 1.75,
  contentWidth: 720
}

export const defaultCustomThemes: Record<ResolvedTheme, CustomTheme> = {
  dark: darkCustomTheme,
  light: lightCustomTheme
}

export function getDefaultCustomTheme(theme: ResolvedTheme): CustomTheme {
  return { ...defaultCustomThemes[theme] }
}

const HEX_COLOR = /^#[0-9a-fA-F]{6}$/
const BACKGROUND_MEDIA_ID = /^[a-z0-9_-]{1,128}$/
const APPEARANCE_PROFILE_ID = /^[A-Za-z0-9_-]{1,128}$/
const APPEARANCE_PROFILE_NAME_MAX_LENGTH = 64

export function isValidAppearanceProfileId(value: unknown): value is string {
  return typeof value === 'string' && APPEARANCE_PROFILE_ID.test(value)
}
const BACKGROUND_MEDIA_EXTENSIONS = new Set(['.jpg', '.jpeg', '.png', '.gif', '.mp4'])
const LOCAL_FONT_PREFIX = 'local:'
const LOCAL_FONT_NAME_MAX_LENGTH = 128
const LOCAL_FONT_CONTROL_CHARACTERS = /[\u0000-\u001F\u007F-\u009F]/

export function isCuratedFontPresetId(value: unknown): value is CuratedFontPresetId {
  return typeof value === 'string' && (CURATED_FONT_PRESET_IDS as readonly string[]).includes(value)
}

export function normalizeLocalFontFamily(value: unknown): LocalFontFamily | null {
  if (typeof value !== 'string' || !value.startsWith(LOCAL_FONT_PREFIX)) return null

  const family = value.slice(LOCAL_FONT_PREFIX.length).trim()
  if (
    family.length < 1 ||
    family.length > LOCAL_FONT_NAME_MAX_LENGTH ||
    LOCAL_FONT_CONTROL_CHARACTERS.test(family)
  ) {
    return null
  }
  return `${LOCAL_FONT_PREFIX}${family}`
}

export function isValidLocalFontFamily(value: unknown): value is LocalFontFamily {
  return normalizeLocalFontFamily(value) === value
}

export function isValidFontFamily(value: unknown): value is FontFamily {
  return isCuratedFontPresetId(value) || isValidLocalFontFamily(value)
}

export function normalizeFontFamily(value: unknown, fallback: FontFamily = 'system'): FontFamily {
  if (isCuratedFontPresetId(value)) return value
  return normalizeLocalFontFamily(value) ?? (isValidFontFamily(fallback) ? fallback : 'system')
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value))
}

function numberOrDefault(value: unknown, fallback: number, min: number, max: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? clamp(value, min, max) : fallback
}

function normalizeBackgroundMedia(value: unknown): BackgroundMedia | null {
  if (!isRecord(value)) return null

  const id = typeof value.id === 'string' && BACKGROUND_MEDIA_ID.test(value.id) ? value.id : null
  const name = typeof value.name === 'string' && value.name.trim().length > 0 && value.name.length <= 255
    ? value.name.trim()
    : null
  const sourcePath = typeof value.path === 'string' && value.path.length > 0 && value.path.length <= 4096 && !value.path.includes(String.fromCharCode(0))
    ? value.path
    : null
  const fileName = sourcePath ? sourcePath.slice(Math.max(sourcePath.lastIndexOf('/'), sourcePath.lastIndexOf('\\')) + 1) : ''
  const extension = fileName.slice(fileName.lastIndexOf('.')).toLowerCase()
  const kind: BackgroundMediaKind | null = value.kind === 'image' || value.kind === 'video' ? value.kind : null
  const expectedKind: BackgroundMediaKind | null = extension === '.mp4'
    ? 'video'
    : BACKGROUND_MEDIA_EXTENSIONS.has(extension)
      ? 'image'
      : null

  if (!id || !name || !sourcePath || !kind || kind !== expectedKind) return null
  return { id, name, path: sourcePath, kind }
}

export function normalizeCustomTheme(value: unknown, fallbackTheme: ResolvedTheme = 'dark'): CustomTheme {
  const source = isRecord(value) ? value : {}
  const fallback = defaultCustomThemes[fallbackTheme]
  const backgroundMode: BackgroundMode = source.backgroundMode === 'regions' || source.backgroundMode === 'unified'
    ? source.backgroundMode
    : fallback.backgroundMode
  const backdropMode: BackdropMode = source.backdropMode === 'clear' || source.backdropMode === 'glass'
    ? source.backdropMode
    : 'glass'
  const windowBorderVisible = typeof source.windowBorderVisible === 'boolean'
    ? source.windowBorderVisible
    : fallback.windowBorderVisible
  const windowBorderColor = typeof source.windowBorderColor === 'string' && HEX_COLOR.test(source.windowBorderColor)
    ? source.windowBorderColor.toLowerCase()
    : fallback.windowBorderColor
  const windowBorderWidth = numberOrDefault(source.windowBorderWidth, fallback.windowBorderWidth, 0.5, 4)
  const fontFamily = normalizeFontFamily(source.fontFamily, fallback.fontFamily)
  const backgroundColor = typeof source.backgroundColor === 'string' && HEX_COLOR.test(source.backgroundColor)
    ? source.backgroundColor.toLowerCase()
    : fallback.backgroundColor
  const backgroundOpacity = numberOrDefault(source.backgroundOpacity, fallback.backgroundOpacity, 0, 1)
  const colorOrBackground = (value: unknown): string => (
    typeof value === 'string' && HEX_COLOR.test(value) ? value.toLowerCase() : backgroundColor
  )
  const opacityOrBackground = (value: unknown): number => (
    typeof value === 'number' && Number.isFinite(value) ? clamp(value, 0, 1) : backgroundOpacity
  )

  return {
    textColor: typeof source.textColor === 'string' && HEX_COLOR.test(source.textColor)
      ? source.textColor.toLowerCase()
      : fallback.textColor,
    backgroundMode,
    backdropMode,
    windowBorderVisible,
    windowBorderColor,
    windowBorderWidth,
    backgroundColor,
    headerBackgroundColor: colorOrBackground(source.headerBackgroundColor),
    footerBackgroundColor: colorOrBackground(source.footerBackgroundColor),
    accentColor: typeof source.accentColor === 'string' && HEX_COLOR.test(source.accentColor)
      ? source.accentColor.toLowerCase()
      : fallback.accentColor,
    backgroundOpacity,
    headerBackgroundOpacity: opacityOrBackground(source.headerBackgroundOpacity),
    footerBackgroundOpacity: opacityOrBackground(source.footerBackgroundOpacity),
    backgroundMedia: normalizeBackgroundMedia(source.backgroundMedia),
    fontFamily,
    fontSize: numberOrDefault(source.fontSize, fallback.fontSize, 12, 24),
    lineHeight: numberOrDefault(source.lineHeight, fallback.lineHeight, 1.2, 2.4),
    contentWidth: numberOrDefault(source.contentWidth, fallback.contentWidth, 480, 1200)
  }
}

export function normalizeProfileName(value: unknown, fallback = 'Profile'): string {
  const name = typeof value === 'string' ? value.trim().slice(0, APPEARANCE_PROFILE_NAME_MAX_LENGTH) : ''
  return name || fallback.slice(0, APPEARANCE_PROFILE_NAME_MAX_LENGTH)
}

function normalizeAppearanceProfile(value: unknown, index: number, usedIds: Set<string>): AppearanceProfile {
  const source = isRecord(value) ? value : {}
  const sourceTheme: ThemeMode = source.theme === 'system' || source.theme === 'light' || source.theme === 'dark'
    ? source.theme
    : 'system'
  const fallbackTheme: ResolvedTheme = sourceTheme === 'light' ? 'light' : 'dark'
  const sourceId = isValidAppearanceProfileId(source.id) ? source.id : ''
  let id = sourceId || `profile-${index + 1}`
  let suffix = 2
  while (usedIds.has(id)) {
    id = `${sourceId || `profile-${index + 1}`}-${suffix}`
    suffix += 1
  }
  usedIds.add(id)

  return {
    id,
    name: normalizeProfileName(source.name, `Profile ${index + 1}`),
    theme: sourceTheme,
    customTheme: normalizeCustomTheme(source.customTheme, fallbackTheme)
  }
}

export function getActiveAppearanceProfile(settings: Settings): AppearanceProfile {
  const fallback = settings.appearanceProfiles[0] ?? {
    id: 'default',
    name: 'Default',
    theme: 'system' as const,
    customTheme: getDefaultCustomTheme('dark')
  }
  return settings.appearanceProfiles.find((profile) => profile.id === settings.activeAppearanceProfileId) ?? fallback
}

export function normalizeSettings(value: unknown): Settings {
  const source = isRecord(value) ? value : {}
  const viewMode: ViewMode = source.viewMode === 'split' || source.viewMode === 'preview' || source.viewMode === 'unified'
    ? source.viewMode
    : defaultSettings.viewMode
  const usedIds = new Set<string>()
  const profiles = Array.isArray(source.appearanceProfiles)
    ? source.appearanceProfiles.map((profile, index) => normalizeAppearanceProfile(profile, index, usedIds))
    : []
  const legacyTheme: ThemeMode = source.theme === 'system' || source.theme === 'light' || source.theme === 'dark'
    ? source.theme
    : 'dark'
  const legacyFallbackTheme: ResolvedTheme = legacyTheme === 'light' ? 'light' : 'dark'
  const normalizedProfiles = profiles.length > 0
    ? profiles
    : [{
        id: 'default',
        name: 'Default',
        theme: legacyTheme,
        customTheme: normalizeCustomTheme(source.customTheme, legacyFallbackTheme)
      }]
  const requestedActiveId = typeof source.activeAppearanceProfileId === 'string'
    ? source.activeAppearanceProfileId
    : ''
  const activeAppearanceProfileId = normalizedProfiles.some((profile) => profile.id === requestedActiveId)
    ? requestedActiveId
    : normalizedProfiles[0].id

  return {
    appearanceProfiles: normalizedProfiles,
    activeAppearanceProfileId,
    viewMode,
    vimMode: typeof source.vimMode === 'boolean' ? source.vimMode : defaultSettings.vimMode,
    correctionsEnabled: typeof source.correctionsEnabled === 'boolean'
      ? source.correctionsEnabled
      : defaultSettings.correctionsEnabled,
    ignoredRules: Array.isArray(source.ignoredRules)
      ? source.ignoredRules.filter((rule): rule is string => typeof rule === 'string')
      : []
  }
}

export const defaultSettings: Settings = {
  appearanceProfiles: [{
    id: 'default',
    name: 'Default',
    theme: 'dark',
    customTheme: getDefaultCustomTheme('dark')
  }],
  activeAppearanceProfileId: 'default',
  viewMode: 'unified',
  vimMode: false,
  correctionsEnabled: true,
  ignoredRules: []
}
