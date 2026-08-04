import { useState, useEffect, useCallback, useRef } from 'react'
import {
  defaultSettings,
  getActiveAppearanceProfile,
  getDefaultCustomTheme,
  normalizeProfileName,
  normalizeSettings,
  type CustomTheme,
  type ResolvedTheme,
  type Settings,
  type SettingsMutation,
  type ThemeMode
} from '../../../shared/types'

type OptimisticSettingsUpdate = (settings: Settings) => Settings

/**
 * Settings are mutated in the main process and synchronized from canonical events.
 */
export function useSettings(): {
  settings: Settings
  update: <K extends keyof Settings>(key: K, value: Settings[K]) => void
  updateTheme: (theme: ThemeMode) => void
  updateCustomTheme: (patch: Partial<CustomTheme>) => void
  switchAppearanceProfile: (profileId: string) => void
  createAppearanceProfile: (name: string, resolvedTheme: ResolvedTheme) => void
  renameAppearanceProfile: (profileId: string, name: string) => void
  duplicateAppearanceProfile: (profileId?: string) => void
  deleteAppearanceProfile: (profileId: string) => void
  loaded: boolean
} {
  const [settings, setSettings] = useState<Settings>(() => normalizeSettings(defaultSettings))
  const [loaded, setLoaded] = useState(false)
  const mutationSequenceRef = useRef(0)
  const settingsRef = useRef(settings)
  settingsRef.current = settings

  useEffect(() => {
    const unsubscribe = window.textik.onSettingsChanged((canonicalSettings) => {
      setSettings(normalizeSettings(canonicalSettings))
    })

    const load = async (): Promise<void> => {
      try {
        const stored = await window.textik.getSettings()
        setSettings(normalizeSettings(stored))
      } catch (error: unknown) {
        console.error(error)
      } finally {
        setLoaded(true)
      }
    }
    void load()

    return unsubscribe
  }, [])

  const commitMutation = useCallback((mutation: SettingsMutation, optimisticUpdate: OptimisticSettingsUpdate): void => {
    const sequence = mutationSequenceRef.current + 1
    mutationSequenceRef.current = sequence
    setSettings((current) => optimisticUpdate(current))

    void window.textik.mutateSettings(mutation)
      .catch(async (error: unknown) => {
        console.error(error)
        if (sequence !== mutationSequenceRef.current) return
        try {
          setSettings(normalizeSettings(await window.textik.getSettings()))
        } catch (loadError: unknown) {
          console.error(loadError)
        }
      })
  }, [])

  const update = useCallback(
    <K extends keyof Settings>(key: K, value: Settings[K]): void => {
      if (key === 'viewMode' || key === 'vimMode' || key === 'correctionsEnabled' || key === 'ignoredRules') {
        commitMutation(
          { type: 'updateGlobal', key, value } as SettingsMutation,
          (current) => normalizeSettings({ ...current, [key]: value })
        )
      }
    },
    [commitMutation]
  )

  const updateTheme = useCallback((theme: ThemeMode): void => {
    const profileId = getActiveAppearanceProfile(settingsRef.current).id
    commitMutation(
      { type: 'updateActiveProfileTheme', profileId, theme },
      (current) => normalizeSettings({
        ...current,
        appearanceProfiles: current.appearanceProfiles.map((profile) => (
          profile.id === profileId ? { ...profile, theme } : profile
        ))
      })
    )
  }, [commitMutation])

  const updateCustomTheme = useCallback((patch: Partial<CustomTheme>): void => {
    const profileId = getActiveAppearanceProfile(settingsRef.current).id
    commitMutation(
      { type: 'updateActiveProfileCustomTheme', profileId, patch },
      (current) => normalizeSettings({
        ...current,
        appearanceProfiles: current.appearanceProfiles.map((profile) => (
          profile.id === profileId
            ? { ...profile, customTheme: { ...profile.customTheme, ...patch } }
            : profile
        ))
      })
    )
  }, [commitMutation])

  const switchAppearanceProfile = useCallback((profileId: string): void => {
    commitMutation(
      { type: 'switchProfile', profileId },
      (current) => normalizeSettings({ ...current, activeAppearanceProfileId: profileId })
    )
  }, [commitMutation])

  const createAppearanceProfile = useCallback((name: string, resolvedTheme: ResolvedTheme): void => {
    const optimisticId = crypto.randomUUID()
    commitMutation(
      { type: 'createProfile', profileId: optimisticId, name, resolvedTheme },
      (current) => normalizeSettings({
        ...current,
        appearanceProfiles: [
          ...current.appearanceProfiles,
          {
            id: optimisticId,
            name: normalizeProfileName(name, 'New Profile'),
            theme: 'system',
            customTheme: getDefaultCustomTheme(resolvedTheme)
          }
        ],
        activeAppearanceProfileId: optimisticId
      })
    )
  }, [commitMutation])

  const renameAppearanceProfile = useCallback((profileId: string, name: string): void => {
    commitMutation(
      { type: 'renameProfile', profileId, name },
      (current) => normalizeSettings({
        ...current,
        appearanceProfiles: current.appearanceProfiles.map((profile) => (
          profile.id === profileId
            ? { ...profile, name: normalizeProfileName(name, profile.name) }
            : profile
        ))
      })
    )
  }, [commitMutation])

  const duplicateAppearanceProfile = useCallback((profileId?: string): void => {
    const sourceProfileId = profileId ?? getActiveAppearanceProfile(settingsRef.current).id
    const optimisticId = crypto.randomUUID()
    commitMutation(
      { type: 'duplicateProfile', profileId: sourceProfileId, newProfileId: optimisticId },
      (current) => {
        const source = current.appearanceProfiles.find((profile) => profile.id === sourceProfileId)
        return source
          ? normalizeSettings({
              ...current,
              appearanceProfiles: [
                ...current.appearanceProfiles,
                {
                  ...source,
                  id: optimisticId,
                  name: normalizeProfileName(`${source.name} Copy`, 'Profile Copy'),
                  customTheme: {
                    ...source.customTheme,
                    backgroundMedia: source.customTheme.backgroundMedia
                      ? { ...source.customTheme.backgroundMedia }
                      : null
                  }
                }
              ],
              activeAppearanceProfileId: optimisticId
            })
          : current
      }
    )
  }, [commitMutation])

  const deleteAppearanceProfile = useCallback((profileId: string): void => {
    commitMutation(
      { type: 'deleteProfile', profileId },
      (current) => {
        if (current.appearanceProfiles.length <= 1) return current
        const index = current.appearanceProfiles.findIndex((profile) => profile.id === profileId)
        if (index < 0) return current
        const appearanceProfiles = current.appearanceProfiles.filter((profile) => profile.id !== profileId)
        const activeAppearanceProfileId = current.activeAppearanceProfileId === profileId
          ? appearanceProfiles[Math.min(index, appearanceProfiles.length - 1)].id
          : current.activeAppearanceProfileId
        return normalizeSettings({ ...current, appearanceProfiles, activeAppearanceProfileId })
      }
    )
  }, [commitMutation])

  return {
    settings,
    update,
    updateTheme,
    updateCustomTheme,
    switchAppearanceProfile,
    createAppearanceProfile,
    renameAppearanceProfile,
    duplicateAppearanceProfile,
    deleteAppearanceProfile,
    loaded
  }
}
