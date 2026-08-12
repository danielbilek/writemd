import { BrowserWindow, ipcMain } from 'electron'
import Store from 'electron-store'
import {
  getActiveAppearanceProfile,
  getDefaultCustomTheme,
  isValidAppearanceProfileId,
  normalizeProfileName,
  normalizeSettings,
  type BackdropMode,
  type CustomTheme,
  type ResolvedTheme,
  type Settings,
  type SettingsMutation,
  type ThemeMode,
  type ViewMode
} from '../../shared/types'
import { syncBackgroundMediaAuthorizations } from '../media'
import { applyNativeAppearance } from '../nativeAppearance'

const store = new Store()
let settingsChangedCallback: ((settings: Settings) => void) | undefined
let settingsMutationQueue: Promise<void> = Promise.resolve()

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null
}

function isThemeMode(value: unknown): value is ThemeMode {
  return value === 'system' || value === 'light' || value === 'dark'
}

function isResolvedTheme(value: unknown): value is ResolvedTheme {
  return value === 'light' || value === 'dark'
}

function isViewMode(value: unknown): value is ViewMode {
  return value === 'split' || value === 'preview' || value === 'unified'
}

function parseSettingsMutation(value: unknown): SettingsMutation | null {
  if (!isRecord(value) || typeof value.type !== 'string') return null

  switch (value.type) {
    case 'updateGlobal':
      if (value.key === 'viewMode' && isViewMode(value.value)) {
        return { type: 'updateGlobal', key: 'viewMode', value: value.value }
      }
      if (value.key === 'vimMode' && typeof value.value === 'boolean') {
        return { type: 'updateGlobal', key: 'vimMode', value: value.value }
      }
      if (value.key === 'correctionsEnabled' && typeof value.value === 'boolean') {
        return { type: 'updateGlobal', key: 'correctionsEnabled', value: value.value }
      }
      if (
        value.key === 'ignoredRules' &&
        Array.isArray(value.value) &&
        value.value.every((rule): rule is string => typeof rule === 'string')
      ) {
        return { type: 'updateGlobal', key: 'ignoredRules', value: value.value }
      }
      return null
    case 'updateActiveProfileTheme':
      return isValidAppearanceProfileId(value.profileId) && isThemeMode(value.theme)
        ? { type: value.type, profileId: value.profileId, theme: value.theme }
        : null
    case 'updateActiveProfileCustomTheme':
      return isValidAppearanceProfileId(value.profileId) && isRecord(value.patch)
        ? { type: value.type, profileId: value.profileId, patch: value.patch as Partial<CustomTheme> }
        : null
    case 'switchProfile':
      return isValidAppearanceProfileId(value.profileId)
        ? { type: value.type, profileId: value.profileId }
        : null
    case 'createProfile':
      return isValidAppearanceProfileId(value.profileId) && typeof value.name === 'string' && isResolvedTheme(value.resolvedTheme)
        ? { type: value.type, profileId: value.profileId, name: value.name, resolvedTheme: value.resolvedTheme }
        : null
    case 'renameProfile':
      return isValidAppearanceProfileId(value.profileId) && typeof value.name === 'string'
        ? { type: value.type, profileId: value.profileId, name: value.name }
        : null
    case 'duplicateProfile':
      return isValidAppearanceProfileId(value.profileId) && isValidAppearanceProfileId(value.newProfileId)
        ? { type: value.type, profileId: value.profileId, newProfileId: value.newProfileId }
        : null
    case 'deleteProfile':
      return isValidAppearanceProfileId(value.profileId) ? { type: value.type, profileId: value.profileId } : null
    default:
      return null
  }
}

export function getStoredSettings(): Settings {
  const settings = normalizeSettings(store.get('settings'))
  store.set('settings', settings)
  return settings
}

export function getStoredBackdropMode(): BackdropMode {
  return getActiveAppearanceProfile(getStoredSettings()).customTheme.backdropMode
}

function applySettingsMutation(settings: Settings, mutation: SettingsMutation): Settings {
  switch (mutation.type) {
    case 'updateGlobal':
      return normalizeSettings({ ...settings, [mutation.key]: mutation.value })
    case 'updateActiveProfileTheme':
      return normalizeSettings({
        ...settings,
        appearanceProfiles: settings.appearanceProfiles.map((profile) => (
          profile.id === mutation.profileId ? { ...profile, theme: mutation.theme } : profile
        ))
      })
    case 'updateActiveProfileCustomTheme':
      return normalizeSettings({
        ...settings,
        appearanceProfiles: settings.appearanceProfiles.map((profile) => (
          profile.id === mutation.profileId
            ? { ...profile, customTheme: { ...profile.customTheme, ...mutation.patch } }
            : profile
        ))
      })
    case 'switchProfile':
      return settings.appearanceProfiles.some((profile) => profile.id === mutation.profileId)
        ? normalizeSettings({ ...settings, activeAppearanceProfileId: mutation.profileId })
        : settings
    case 'createProfile': {
      if (settings.appearanceProfiles.some((profile) => profile.id === mutation.profileId)) {
        throw new Error('Appearance profile ID is already in use')
      }
      return normalizeSettings({
        ...settings,
        appearanceProfiles: [
          ...settings.appearanceProfiles,
          {
            id: mutation.profileId,
            name: normalizeProfileName(mutation.name, 'New Profile'),
            theme: 'system',
            customTheme: getDefaultCustomTheme(mutation.resolvedTheme)
          }
        ],
        activeAppearanceProfileId: mutation.profileId
      })
    }
    case 'renameProfile':
      return normalizeSettings({
        ...settings,
        appearanceProfiles: settings.appearanceProfiles.map((profile) => (
          profile.id === mutation.profileId
            ? { ...profile, name: normalizeProfileName(mutation.name, profile.name) }
            : profile
        ))
      })
    case 'duplicateProfile': {
      const source = settings.appearanceProfiles.find((profile) => profile.id === mutation.profileId)
      if (!source) return settings
      if (settings.appearanceProfiles.some((profile) => profile.id === mutation.newProfileId)) {
        throw new Error('Appearance profile ID is already in use')
      }
      return normalizeSettings({
        ...settings,
        appearanceProfiles: [
          ...settings.appearanceProfiles,
          {
            ...source,
            id: mutation.newProfileId,
            name: normalizeProfileName(`${source.name} Copy`, 'Profile Copy'),
            customTheme: {
              ...source.customTheme,
              backgroundMedia: source.customTheme.backgroundMedia
                ? { ...source.customTheme.backgroundMedia }
                : null
            }
          }
        ],
        activeAppearanceProfileId: mutation.newProfileId
      })
    }
    case 'deleteProfile': {
      if (settings.appearanceProfiles.length <= 1) return settings
      const index = settings.appearanceProfiles.findIndex((profile) => profile.id === mutation.profileId)
      if (index < 0) return settings
      const appearanceProfiles = settings.appearanceProfiles.filter((profile) => profile.id !== mutation.profileId)
      const activeAppearanceProfileId = settings.activeAppearanceProfileId === mutation.profileId
        ? appearanceProfiles[Math.min(index, appearanceProfiles.length - 1)].id
        : settings.activeAppearanceProfileId
      return normalizeSettings({ ...settings, appearanceProfiles, activeAppearanceProfileId })
    }
  }
}

function broadcastSettings(settings: Settings): void {
  BrowserWindow.getAllWindows().forEach((win) => {
    if (!win.isDestroyed()) win.webContents.send('settings:changed', settings)
  })
}

function commitSettingsMutation(mutation: SettingsMutation): Settings {
  const settings = applySettingsMutation(getStoredSettings(), mutation)
  store.set('settings', settings)
  syncBackgroundMediaAuthorizations(settings.appearanceProfiles.flatMap((profile) => (
    profile.customTheme.backgroundMedia ? [profile.customTheme.backgroundMedia.id] : []
  )))
  applyNativeAppearance(settings)
  broadcastSettings(settings)
  settingsChangedCallback?.(settings)
  return settings
}

export function applyStoredSettingsMutation(mutation: SettingsMutation): Promise<Settings> {
  const operation = settingsMutationQueue.then(() => commitSettingsMutation(mutation))
  settingsMutationQueue = operation.then(() => undefined, () => undefined)
  return operation
}

export interface SettingsHandlerOptions {
  onSettingsChanged?: (settings: Settings) => void
}

export function registerSettingsHandlers(options: SettingsHandlerOptions = {}): void {
  settingsChangedCallback = options.onSettingsChanged

  ipcMain.handle('window:setBackdropMode', async (event, mode: unknown): Promise<void> => {
    if (mode !== 'clear' && mode !== 'glass') {
      throw new Error('Invalid backdrop mode')
    }

    const win = BrowserWindow.fromWebContents(event.sender)
    if (!win || win.isDestroyed()) {
      throw new Error('Window is unavailable')
    }

    win.setBackgroundColor('#00000000')
    win.setVibrancy(mode === 'clear' ? null : 'under-window', { animationDuration: 150 })
  })

  ipcMain.handle('settings:get', async (): Promise<Settings> => getStoredSettings())
  ipcMain.handle('settings:mutate', async (_event, value: unknown): Promise<Settings> => {
    const mutation = parseSettingsMutation(value)
    if (!mutation) throw new Error('Invalid settings mutation')
    return applyStoredSettingsMutation(mutation)
  })
}
