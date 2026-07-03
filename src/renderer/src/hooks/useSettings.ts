import { useState, useEffect, useCallback } from 'react'
import { defaultSettings, type Settings } from '../../../shared/types'

/**
 * Persisted settings via electron-store (through IPC).
 */
export function useSettings(): {
  settings: Settings
  update: <K extends keyof Settings>(key: K, value: Settings[K]) => void
  loaded: boolean
} {
  const [settings, setSettings] = useState<Settings>(defaultSettings)
  const [loaded, setLoaded] = useState(false)

  useEffect(() => {
    const load = async (): Promise<void> => {
      const stored = (await window.textiik.getSetting('settings')) as Partial<Settings> | null
      if (stored) {
        setSettings({ ...defaultSettings, ...stored })
      }
      setLoaded(true)
    }
    void load()
  }, [])

  const update = useCallback(
    <K extends keyof Settings>(key: K, value: Settings[K]): void => {
      setSettings((prev) => {
        const next = { ...prev, [key]: value }
        void window.textiik.setSetting('settings', next)
        return next
      })
    },
    []
  )

  return { settings, update, loaded }
}
