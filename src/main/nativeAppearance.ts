import { nativeTheme } from 'electron'
import { getActiveAppearanceProfile, type Settings, type ThemeMode } from '../shared/types'

/** Resolve the native material appearance from the active appearance profile. */
export function resolveNativeThemeSource(settings: Settings): ThemeMode {
  return getActiveAppearanceProfile(settings).theme
}

/** Keep native window material aligned with the renderer's selected base appearance. */
export function applyNativeAppearance(settings: Settings): void {
  const themeSource = resolveNativeThemeSource(settings)
  if (nativeTheme.themeSource !== themeSource) {
    nativeTheme.themeSource = themeSource
  }
}
