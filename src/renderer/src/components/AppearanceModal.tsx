import React, { useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  getActiveAppearanceProfile,
  getDefaultCustomTheme,
  type BackgroundMode,
  type BackdropMode,
  type CustomTheme,
  type ResolvedTheme,
  type Settings,
  type ThemeMode
} from '../../../shared/types'
import { hasDefaultColors, resolveCustomTheme } from '../hooks/useTheme'

interface AppearancePanelProps {
  settings: Settings
  resolvedTheme: ResolvedTheme
  onThemeChange: (theme: ThemeMode) => void
  onCustomThemeChange: (patch: Partial<CustomTheme>) => void
  onProfileSwitch: (profileId: string) => void
  onProfileCreate: (name: string) => void
  onProfileRename: (profileId: string, name: string) => void
  onProfileDuplicate: (profileId?: string) => void
  onProfileDelete: (profileId: string) => void
  onClose: () => void
}

const APPEARANCE_PANEL_MARGIN = 12
const APPEARANCE_PANEL_TOP_MARGIN = 50

interface PanelPosition {
  left: number
  top: number
}

interface DragState {
  pointerId: number
  offsetX: number
  offsetY: number
}

function clampAppearancePosition(left: number, top: number, width: number, height: number): PanelPosition {
  const maxLeft = Math.max(APPEARANCE_PANEL_MARGIN, window.innerWidth - width - APPEARANCE_PANEL_MARGIN)
  const maxTop = Math.max(APPEARANCE_PANEL_TOP_MARGIN, window.innerHeight - height - APPEARANCE_PANEL_MARGIN)

  return {
    left: Math.min(Math.max(left, APPEARANCE_PANEL_MARGIN), maxLeft),
    top: Math.min(Math.max(top, APPEARANCE_PANEL_TOP_MARGIN), maxTop)
  }
}

interface ColorControlProps {
  id: string
  label: string
  value: string
  onChange: (value: string) => void
}

interface RangeControlProps {
  id: string
  label: string
  value: number
  min: string
  max: string
  step: string
  displayValue: string
  onChange: (value: number) => void
}

function ColorControl({ id, label, value, onChange }: ColorControlProps): React.ReactElement {
  return (
    <label className="appearance-color-row" htmlFor={id}>
      <span className="appearance-color-label">{label}</span>
      <span className="appearance-color-value">
        <output>{value.toUpperCase()}</output>
        <input
          id={id}
          type="color"
          value={value}
          onChange={(event) => onChange(event.target.value)}
          aria-label={`${label} color`}
        />
      </span>
    </label>
  )
}

function RangeControl({
  id,
  label,
  value,
  min,
  max,
  step,
  displayValue,
  onChange
}: RangeControlProps): React.ReactElement {
  return (
    <label className="appearance-range" htmlFor={id}>
      <span className="appearance-range-label">
        <span>{label}</span>
        <output>{displayValue}</output>
      </span>
      <input
        id={id}
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        onChange={(event) => onChange(Number(event.target.value))}
      />
    </label>
  )
}

const appearanceOptions: Array<{ value: ThemeMode; label: string }> = [
  { value: 'system', label: 'System' },
  { value: 'light', label: 'Light' },
  { value: 'dark', label: 'Dark' }
]

const backgroundOptions: Array<{ value: BackgroundMode; label: string }> = [
  { value: 'unified', label: 'Unified' },
  { value: 'regions', label: 'Regions' }
]

const backdropOptions: Array<{ value: BackdropMode; label: string }> = [
  { value: 'clear', label: 'Clear' },
  { value: 'glass', label: 'Glass' }
]

const windowBorderOptions: Array<{ value: boolean; label: string }> = [
  { value: true, label: 'Show' },
  { value: false, label: 'Hide' }
]

export function AppearancePanel({
  settings,
  resolvedTheme,
  onThemeChange,
  onCustomThemeChange,
  onProfileSwitch,
  onProfileCreate,
  onProfileRename,
  onProfileDuplicate,
  onProfileDelete,
  onClose
}: AppearancePanelProps): React.ReactElement {
  const panelRef = useRef<HTMLDivElement>(null)
  const closeButtonRef = useRef<HTMLButtonElement>(null)
  const dragRef = useRef<DragState | null>(null)
  const [position, setPosition] = useState<PanelPosition>({
    left: APPEARANCE_PANEL_MARGIN,
    top: APPEARANCE_PANEL_TOP_MARGIN
  })
  const [isDragging, setIsDragging] = useState(false)
  const [profileNameMode, setProfileNameMode] = useState<'create' | 'rename' | null>(null)
  const [profileNameDraft, setProfileNameDraft] = useState('')

  useLayoutEffect(() => {
    const panel = panelRef.current
    if (!panel) return

    const { width, height } = panel.getBoundingClientRect()
    const usableHeight = window.innerHeight - APPEARANCE_PANEL_TOP_MARGIN - APPEARANCE_PANEL_MARGIN
    const centeredLeft = (window.innerWidth - width) / 2
    const centeredTop = APPEARANCE_PANEL_TOP_MARGIN + (usableHeight - height) / 2
    setPosition(clampAppearancePosition(centeredLeft, centeredTop, width, height))
  }, [])

  useEffect(() => {
    const previouslyFocused = document.activeElement instanceof HTMLElement ? document.activeElement : null
    closeButtonRef.current?.focus()

    return () => {
      if (previouslyFocused?.isConnected) previouslyFocused.focus({ preventScroll: true })
    }
  }, [])

  useEffect(() => {
    const handleResize = (): void => {
      const panel = panelRef.current
      if (!panel) return

      const { width, height } = panel.getBoundingClientRect()
      setPosition((current) => clampAppearancePosition(current.left, current.top, width, height))
    }

    window.addEventListener('resize', handleResize)
    return () => window.removeEventListener('resize', handleResize)
  }, [])

  const handleTitleBarPointerDown = (event: React.PointerEvent<HTMLElement>): void => {
    if (!event.isPrimary || event.button !== 0) return

    const target = event.target
    if (target instanceof Element && target.closest('button, a, input, select, textarea, [role="button"]')) return

    const panel = panelRef.current
    if (!panel) return

    const bounds = panel.getBoundingClientRect()
    dragRef.current = {
      pointerId: event.pointerId,
      offsetX: event.clientX - bounds.left,
      offsetY: event.clientY - bounds.top
    }
    event.currentTarget.setPointerCapture(event.pointerId)
    setIsDragging(true)
    event.preventDefault()
  }

  const handleTitleBarPointerMove = (event: React.PointerEvent<HTMLElement>): void => {
    const drag = dragRef.current
    const panel = panelRef.current
    if (!drag || !panel || event.pointerId !== drag.pointerId) return

    const { width, height } = panel.getBoundingClientRect()
    setPosition(clampAppearancePosition(
      event.clientX - drag.offsetX,
      event.clientY - drag.offsetY,
      width,
      height
    ))
  }

  const clearTitleBarDrag = (event: React.PointerEvent<HTMLElement>): void => {
    const drag = dragRef.current
    if (!drag || event.pointerId !== drag.pointerId) return

    if (event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId)
    }
    dragRef.current = null
    setIsDragging(false)
  }

  useEffect(() => {
    const handleKeyDown = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') onClose()
    }

    document.addEventListener('keydown', handleKeyDown)
    return () => document.removeEventListener('keydown', handleKeyDown)
  }, [onClose])

  const activeProfile = getActiveAppearanceProfile(settings)

  useEffect(() => {
    setProfileNameMode(null)
    setProfileNameDraft('')
  }, [activeProfile.id])

  const theme = resolveCustomTheme(settings, resolvedTheme)
  const baseTheme: ResolvedTheme = activeProfile.theme === 'light' || activeProfile.theme === 'dark'
    ? activeProfile.theme
    : resolvedTheme
  const isBaseDefault = hasDefaultColors(theme)

  const handleThemeChange = (nextTheme: ThemeMode): void => {
    onThemeChange(nextTheme)
    if (isBaseDefault) {
      const nextResolvedTheme: ResolvedTheme = nextTheme === 'system' ? resolvedTheme : nextTheme
      const nextBaseTheme = getDefaultCustomTheme(nextResolvedTheme)
      onCustomThemeChange({
        backgroundMode: nextBaseTheme.backgroundMode,
        backdropMode: nextBaseTheme.backdropMode,
        windowBorderVisible: nextBaseTheme.windowBorderVisible,
        windowBorderColor: nextBaseTheme.windowBorderColor,
        windowBorderWidth: nextBaseTheme.windowBorderWidth,
        textColor: nextBaseTheme.textColor,
        backgroundColor: nextBaseTheme.backgroundColor,
        headerBackgroundColor: nextBaseTheme.headerBackgroundColor,
        footerBackgroundColor: nextBaseTheme.footerBackgroundColor,
        accentColor: nextBaseTheme.accentColor,
        backgroundOpacity: nextBaseTheme.backgroundOpacity,
        headerBackgroundOpacity: nextBaseTheme.headerBackgroundOpacity,
        footerBackgroundOpacity: nextBaseTheme.footerBackgroundOpacity,
        backgroundMedia: nextBaseTheme.backgroundMedia
      })
    }
  }

  const handleChooseMedia = async (): Promise<void> => {
    try {
      const media = await window.textik.pickBackgroundMedia()
      if (media) onCustomThemeChange({ backgroundMedia: media })
    } catch (error: unknown) {
      console.error(error)
    }
  }

  const handleRemoveMedia = (): void => {
    onCustomThemeChange({ backgroundMedia: null })
  }

  const handleReset = (): void => {
    onCustomThemeChange(getDefaultCustomTheme(baseTheme))
  }

  const submitProfileName = (event: React.FormEvent<HTMLFormElement>): void => {
    event.preventDefault()
    const name = profileNameDraft.trim()
    if (!name) return
    if (profileNameMode === 'create') {
      onProfileCreate(name)
    } else {
      onProfileRename(activeProfile.id, name)
    }
    setProfileNameMode(null)
    setProfileNameDraft('')
  }

  const startProfileNameEdit = (mode: 'create' | 'rename'): void => {
    setProfileNameMode(mode)
    setProfileNameDraft(mode === 'rename' ? activeProfile.name : '')
  }

  const handleProfileSwitch = (profileId: string): void => {
    setProfileNameMode(null)
    setProfileNameDraft('')
    onProfileSwitch(profileId)
  }

  return (
    <div
      ref={panelRef}
      className="appearance-panel"
      role="dialog"
      aria-labelledby="appearance-title"
      style={{ left: position.left, top: position.top }}
    >
      <header
        className="appearance-header"
        data-dragging={isDragging}
        onPointerDown={handleTitleBarPointerDown}
        onPointerMove={handleTitleBarPointerMove}
        onPointerUp={clearTitleBarDrag}
        onPointerCancel={clearTitleBarDrag}
      >
        <button
          ref={closeButtonRef}
          className="appearance-close"
          type="button"
          onClick={onClose}
          aria-label="Close Appearance"
        >
          <span className="appearance-close-glyph" aria-hidden="true">&times;</span>
        </button>
        <h1 id="appearance-title">Appearance</h1>
        <span className="appearance-titlebar-spacer" aria-hidden="true" />
      </header>

      <div className="appearance-panel-scroll">
        <section className="appearance-group appearance-profiles" aria-labelledby="profiles-section-title">
          <h2 id="profiles-section-title">Profiles</h2>
          <div className="appearance-profile-selector">
            <select
              value={activeProfile.id}
              onChange={(event) => handleProfileSwitch(event.target.value)}
              aria-label="Appearance profile"
            >
              {settings.appearanceProfiles.map((profile) => (
                <option key={profile.id} value={profile.id}>{profile.name}</option>
              ))}
            </select>
            <div className="appearance-profile-actions">
              <button type="button" onClick={() => startProfileNameEdit('create')}>New</button>
              <button type="button" onClick={() => startProfileNameEdit('rename')}>Rename</button>
              <button type="button" onClick={() => onProfileDuplicate(activeProfile.id)}>Duplicate</button>
              <button
                type="button"
                disabled={settings.appearanceProfiles.length <= 1}
                onClick={() => onProfileDelete(activeProfile.id)}
              >
                Delete
              </button>
            </div>
          </div>
          {profileNameMode && (
            <form className="appearance-profile-editor" onSubmit={submitProfileName}>
              <input
                autoFocus
                value={profileNameDraft}
                maxLength={64}
                onChange={(event) => setProfileNameDraft(event.target.value)}
                aria-label={profileNameMode === 'create' ? 'New profile name' : 'Profile name'}
              />
              <button type="submit">Save</button>
              <button type="button" onClick={() => setProfileNameMode(null)}>Cancel</button>
            </form>
          )}
        </section>

        <section className="appearance-group" aria-labelledby="appearance-section-title">
          <h2 id="appearance-section-title">Appearance</h2>
          <div className="appearance-segmented appearance-segmented-three" role="group" aria-label="Base appearance">
            {appearanceOptions.map((option) => (
              <button
                key={option.value}
                type="button"
                className={activeProfile.theme === option.value ? 'is-selected' : ''}
                aria-pressed={activeProfile.theme === option.value}
                onClick={() => handleThemeChange(option.value)}
              >
                {option.label}
              </button>
            ))}
          </div>
        </section>

        <section className="appearance-group" aria-labelledby="colors-section-title">
          <h2 id="colors-section-title">Colors</h2>
          <div className="appearance-background-mode">
            <span className="appearance-control-label">Background</span>
            <div className="appearance-segmented appearance-segmented-two" role="group" aria-label="Background mode">
              {backgroundOptions.map((option) => (
                <button
                  key={option.value}
                  type="button"
                  className={theme.backgroundMode === option.value ? 'is-selected' : ''}
                  aria-pressed={theme.backgroundMode === option.value}
                  onClick={() => onCustomThemeChange({ backgroundMode: option.value })}
                >
                  {option.label}
                </button>
              ))}
            </div>
          </div>
          <p className="appearance-help">
            {theme.backgroundMode === 'unified'
              ? 'Unified uses one layer across the full window.'
              : 'Regions allow separate header and footer backgrounds.'}
          </p>
          <div className="appearance-media-row">
            <div className="appearance-media-label">
              <span className="appearance-control-label">Background media</span>
              {theme.backgroundMedia && (
                <span className="appearance-media-name" title={theme.backgroundMedia.name}>
                  {theme.backgroundMedia.name}
                </span>
              )}
            </div>
            <div className="appearance-media-actions">
              <button type="button" onClick={() => void handleChooseMedia()}>Choose</button>
              {theme.backgroundMedia && (
                <button type="button" onClick={handleRemoveMedia}>Remove</button>
              )}
            </div>
          </div>
          <div className="appearance-background-mode">
            <span className="appearance-control-label">Backdrop</span>
            <div className="appearance-segmented appearance-segmented-two" role="group" aria-label="Backdrop mode">
              {backdropOptions.map((option) => (
                <button
                  key={option.value}
                  type="button"
                  className={theme.backdropMode === option.value ? 'is-selected' : ''}
                  aria-pressed={theme.backdropMode === option.value}
                  onClick={() => onCustomThemeChange({ backdropMode: option.value })}
                >
                  {option.label}
                </button>
              ))}
            </div>
          </div>
          <p className="appearance-help">
            {theme.backdropMode === 'clear'
              ? 'Clear shows the desktop without macOS blur.'
              : 'Glass uses the native macOS vibrancy effect.'}
          </p>
          <div className="appearance-background-mode">
            <span className="appearance-control-label">Window border</span>
            <div className="appearance-segmented appearance-segmented-two" role="group" aria-label="Window border visibility">
              {windowBorderOptions.map((option) => (
                <button
                  key={option.label}
                  type="button"
                  className={theme.windowBorderVisible === option.value ? 'is-selected' : ''}
                  aria-pressed={theme.windowBorderVisible === option.value}
                  onClick={() => onCustomThemeChange({ windowBorderVisible: option.value })}
                >
                  {option.label}
                </button>
              ))}
            </div>
          </div>
          {theme.windowBorderVisible && (
            <>
              <div className="appearance-color-list">
                <ColorControl
                  id="appearance-window-border-color"
                  label="Border color"
                  value={theme.windowBorderColor}
                  onChange={(windowBorderColor) => onCustomThemeChange({ windowBorderColor })}
                />
              </div>
              <RangeControl
                id="appearance-window-border-width"
                label="Border width"
                value={theme.windowBorderWidth}
                min="0.5"
                max="4"
                step="0.5"
                displayValue={`${Number.isInteger(theme.windowBorderWidth) ? theme.windowBorderWidth : theme.windowBorderWidth.toString()}px`}
                onChange={(windowBorderWidth) => onCustomThemeChange({ windowBorderWidth })}
              />
            </>
          )}
          {theme.backgroundMode === 'unified' ? (
            <>
              <div className="appearance-color-list">
                <ColorControl
                  id="appearance-text-color"
                  label="Text"
                  value={theme.textColor}
                  onChange={(textColor) => onCustomThemeChange({ textColor })}
                />
                <ColorControl
                  id="appearance-background-color"
                  label="Background"
                  value={theme.backgroundColor}
                  onChange={(backgroundColor) => onCustomThemeChange({ backgroundColor })}
                />
                <ColorControl
                  id="appearance-accent-color"
                  label="Accent"
                  value={theme.accentColor}
                  onChange={(accentColor) => onCustomThemeChange({ accentColor })}
                />
              </div>
              <RangeControl
                id="appearance-background-opacity"
                label="Background opacity"
                value={theme.backgroundOpacity}
                min="0"
                max="1"
                step="0.01"
                displayValue={`${Math.round(theme.backgroundOpacity * 100)}%`}
                onChange={(backgroundOpacity) => onCustomThemeChange({ backgroundOpacity })}
              />
            </>
          ) : (
            <>
              <div className="appearance-color-list">
                <ColorControl
                  id="appearance-text-color"
                  label="Text"
                  value={theme.textColor}
                  onChange={(textColor) => onCustomThemeChange({ textColor })}
                />
                <ColorControl
                  id="appearance-background-color"
                  label="Editor"
                  value={theme.backgroundColor}
                  onChange={(backgroundColor) => onCustomThemeChange({ backgroundColor })}
                />
                <ColorControl
                  id="appearance-header-background-color"
                  label="Header"
                  value={theme.headerBackgroundColor}
                  onChange={(headerBackgroundColor) => onCustomThemeChange({ headerBackgroundColor })}
                />
                <ColorControl
                  id="appearance-footer-background-color"
                  label="Footer"
                  value={theme.footerBackgroundColor}
                  onChange={(footerBackgroundColor) => onCustomThemeChange({ footerBackgroundColor })}
                />
                <ColorControl
                  id="appearance-accent-color"
                  label="Accent"
                  value={theme.accentColor}
                  onChange={(accentColor) => onCustomThemeChange({ accentColor })}
                />
              </div>
              <RangeControl
                id="appearance-editor-opacity"
                label="Editor opacity"
                value={theme.backgroundOpacity}
                min="0"
                max="1"
                step="0.01"
                displayValue={`${Math.round(theme.backgroundOpacity * 100)}%`}
                onChange={(backgroundOpacity) => onCustomThemeChange({ backgroundOpacity })}
              />
              <RangeControl
                id="appearance-header-opacity"
                label="Header opacity"
                value={theme.headerBackgroundOpacity}
                min="0"
                max="1"
                step="0.01"
                displayValue={`${Math.round(theme.headerBackgroundOpacity * 100)}%`}
                onChange={(headerBackgroundOpacity) => onCustomThemeChange({ headerBackgroundOpacity })}
              />
              <RangeControl
                id="appearance-footer-opacity"
                label="Footer opacity"
                value={theme.footerBackgroundOpacity}
                min="0"
                max="1"
                step="0.01"
                displayValue={`${Math.round(theme.footerBackgroundOpacity * 100)}%`}
                onChange={(footerBackgroundOpacity) => onCustomThemeChange({ footerBackgroundOpacity })}
              />
            </>
          )}
        </section>

        <section className="appearance-group" aria-labelledby="typography-section-title">
          <h2 id="typography-section-title">Typography</h2>
          <label className="appearance-select-row" htmlFor="appearance-font-family">
            <span>Font family</span>
            <select
              id="appearance-font-family"
              value={theme.fontFamily}
              onChange={(event) => onCustomThemeChange({ fontFamily: event.target.value as CustomTheme['fontFamily'] })}
            >
              <option value="system">System</option>
              <option value="serif">Serif</option>
              <option value="mono">Monospace</option>
            </select>
          </label>
          <RangeControl
            id="appearance-font-size"
            label="Font size"
            value={theme.fontSize}
            min="12"
            max="24"
            step="1"
            displayValue={`${theme.fontSize}px`}
            onChange={(fontSize) => onCustomThemeChange({ fontSize })}
          />
          <RangeControl
            id="appearance-line-height"
            label="Line height"
            value={theme.lineHeight}
            min="1.2"
            max="2.4"
            step="0.05"
            displayValue={theme.lineHeight.toFixed(2)}
            onChange={(lineHeight) => onCustomThemeChange({ lineHeight })}
          />
          <RangeControl
            id="appearance-content-width"
            label="Content width"
            value={theme.contentWidth}
            min="480"
            max="1200"
            step="20"
            displayValue={`${theme.contentWidth}px`}
            onChange={(contentWidth) => onCustomThemeChange({ contentWidth })}
          />
        </section>
      </div>

      <footer className="appearance-footer">
        <button
          type="button"
          className="appearance-reset"
          onClick={handleReset}
          aria-label={`Reset to ${baseTheme} appearance defaults`}
        >
          Reset
        </button>
        <button type="button" className="appearance-done" onClick={onClose}>Done</button>
      </footer>
    </div>
  )
}
