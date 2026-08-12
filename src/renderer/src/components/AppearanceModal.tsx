import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import {
  getActiveAppearanceProfile,
  getDefaultCustomTheme,
  normalizeLocalFontFamily,
  type BackgroundMode,
  type BackdropMode,
  type CustomTheme,
  type ResolvedTheme,
  type Settings,
  type ThemeMode
} from '../../../shared/types'
import { FONT_PRESETS, fontFamilyToCss, getLocalFontFamilyName } from '../fontConfig'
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

type FontDiscoveryStatus = 'idle' | 'loading' | 'loaded' | 'unsupported' | 'denied' | 'failed'

function isFontAccessDenied(error: unknown): boolean {
  if (error instanceof DOMException) {
    return error.name === 'NotAllowedError' || error.name === 'SecurityError'
  }
  return error instanceof Error && /denied|not allowed|permission/i.test(error.message)
}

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
  const doneButtonRef = useRef<HTMLButtonElement>(null)
  const profileMenuRef = useRef<HTMLDivElement>(null)
  const dragRef = useRef<DragState | null>(null)
  const [position, setPosition] = useState<PanelPosition>({
    left: APPEARANCE_PANEL_MARGIN,
    top: APPEARANCE_PANEL_TOP_MARGIN
  })
  const [isDragging, setIsDragging] = useState(false)
  const [profileNameMode, setProfileNameMode] = useState<'create' | 'rename' | null>(null)
  const [profileNameDraft, setProfileNameDraft] = useState('')
  const [profileMenuOpen, setProfileMenuOpen] = useState(false)
  const [fontDiscoveryStatus, setFontDiscoveryStatus] = useState<FontDiscoveryStatus>('idle')
  const [localFontFamilies, setLocalFontFamilies] = useState<string[]>([])
  const [fontSearch, setFontSearch] = useState('')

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
    doneButtonRef.current?.focus()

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
    const handlePointerDown = (event: PointerEvent): void => {
      if (profileMenuRef.current && !profileMenuRef.current.contains(event.target as Node)) {
        setProfileMenuOpen(false)
      }
    }
    const handleKeyDown = (event: KeyboardEvent): void => {
      if (event.key !== 'Escape') return
      if (profileMenuOpen) {
        setProfileMenuOpen(false)
        return
      }
      onClose()
    }

    document.addEventListener('pointerdown', handlePointerDown)
    document.addEventListener('keydown', handleKeyDown)
    return () => {
      document.removeEventListener('pointerdown', handlePointerDown)
      document.removeEventListener('keydown', handleKeyDown)
    }
  }, [onClose, profileMenuOpen])

  const activeProfile = getActiveAppearanceProfile(settings)

  useEffect(() => {
    setProfileNameMode(null)
    setProfileNameDraft('')
    setProfileMenuOpen(false)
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

  const handleBrowseInstalledFonts = async (): Promise<void> => {
    if (fontDiscoveryStatus === 'loading') return

    if (!window.queryLocalFonts) {
      setFontDiscoveryStatus('unsupported')
      return
    }

    setFontDiscoveryStatus('loading')
    try {
      const fontData = await window.queryLocalFonts()
      const families = Array.from(new Set(
        fontData
          .map((font) => (
            typeof font.family === 'string'
              ? normalizeLocalFontFamily(`local:${font.family}`)?.slice('local:'.length) ?? null
              : null
          ))
          .filter((family): family is string => family !== null)
      )).sort((first, second) => first.localeCompare(second))
      setLocalFontFamilies(families)
      setFontDiscoveryStatus('loaded')
    } catch (error: unknown) {
      console.error(error)
      setFontDiscoveryStatus(isFontAccessDenied(error) ? 'denied' : 'failed')
    }
  }

  const filteredLocalFontFamilies = useMemo(() => {
    const query = fontSearch.trim().toLocaleLowerCase()
    if (!query) return localFontFamilies
    return localFontFamilies.filter((family) => family.toLocaleLowerCase().includes(query))
  }, [fontSearch, localFontFamilies])

  const selectedLocalFontFamily = getLocalFontFamilyName(theme.fontFamily)
  const selectedLocalFontUnavailable = selectedLocalFontFamily !== null && (
    fontDiscoveryStatus !== 'loaded' || !localFontFamilies.includes(selectedLocalFontFamily)
  )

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
    setProfileMenuOpen(false)
    setProfileNameMode(mode)
    setProfileNameDraft(mode === 'rename' ? activeProfile.name : '')
  }

  const handleProfileSwitch = (profileId: string): void => {
    setProfileMenuOpen(false)
    setProfileNameMode(null)
    setProfileNameDraft('')
    onProfileSwitch(profileId)
  }

  const handleProfileDuplicate = (): void => {
    setProfileMenuOpen(false)
    onProfileDuplicate(activeProfile.id)
  }

  const handleProfileDelete = (): void => {
    setProfileMenuOpen(false)
    onProfileDelete(activeProfile.id)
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
        <h1 id="appearance-title">Appearance</h1>
      </header>

      <div className="appearance-workspace">

        <main className="appearance-main">
          <div className="appearance-main-heading">
            <div className="appearance-main-heading-copy">
              <h2>Theme</h2>
              <p>Design the window, editor surface, and reading experience.</p>
            </div>
            <section className="appearance-profile-card" aria-labelledby="profiles-section-title">
              <span className="appearance-sr-only" id="profiles-section-title">Profile</span>
              <div className="appearance-profile-picker">
                <label className="appearance-profile-select" htmlFor="appearance-profile-select">
                  <span className="appearance-sr-only">Active appearance profile</span>
                  <select
                    id="appearance-profile-select"
                    value={activeProfile.id}
                    onChange={(event) => handleProfileSwitch(event.target.value)}
                    aria-label="Appearance profile"
                  >
                    {settings.appearanceProfiles.map((profile) => (
                      <option key={profile.id} value={profile.id}>{profile.name}</option>
                    ))}
                  </select>
                </label>
                <div className="appearance-profile-menu" ref={profileMenuRef}>
                  <button
                    className="appearance-profile-menu-trigger"
                    type="button"
                    aria-label="Profile actions"
                    aria-haspopup="menu"
                    aria-expanded={profileMenuOpen}
                    onClick={() => setProfileMenuOpen((open) => !open)}
                  >
                    <span aria-hidden="true">•••</span>
                  </button>
                  {profileMenuOpen && (
                    <div className="appearance-profile-menu-popover" role="menu">
                      <button type="button" role="menuitem" onClick={() => startProfileNameEdit('create')}>New profile</button>
                      <button type="button" role="menuitem" onClick={() => startProfileNameEdit('rename')}>Rename</button>
                      <button type="button" role="menuitem" onClick={handleProfileDuplicate}>Duplicate</button>
                      <button
                        type="button"
                        role="menuitem"
                        className="is-destructive"
                        disabled={settings.appearanceProfiles.length <= 1}
                        onClick={handleProfileDelete}
                      >
                        Delete
                      </button>
                    </div>
                  )}
                </div>
              </div>
              {profileNameMode && (
                <form className="appearance-profile-editor" onSubmit={submitProfileName}>
                  <label className="appearance-sr-only" htmlFor="appearance-profile-name">
                    {profileNameMode === 'create' ? 'New profile name' : 'Profile name'}
                  </label>
                  <input
                    id="appearance-profile-name"
                    autoFocus
                    value={profileNameDraft}
                    maxLength={64}
                    onChange={(event) => setProfileNameDraft(event.target.value)}
                    aria-label={profileNameMode === 'create' ? 'New profile name' : 'Profile name'}
                  />
                  <div className="appearance-profile-editor-actions">
                    <button type="submit">Save</button>
                    <button type="button" onClick={() => setProfileNameMode(null)}>Cancel</button>
                  </div>
                </form>
              )}
            </section>
          </div>

          <div className="appearance-panel-scroll">
            <div className="appearance-settings-content">
              <section className="appearance-setting-card" aria-labelledby="theme-style-title">
                <div className="appearance-card-heading">
                  <div>
                    <h3 id="theme-style-title">Base appearance</h3>
                    <p>Choose whether this profile follows macOS or keeps a fixed appearance.</p>
                  </div>
                </div>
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

              <section className="appearance-setting-card" aria-labelledby="theme-canvas-title">
                <div className="appearance-card-heading">
                  <div>
                    <h3 id="theme-canvas-title">Canvas</h3>
                    <p>Build the surface behind your writing, from color through material.</p>
                  </div>
                </div>

                <div className="appearance-control-stack">
                  <div className="appearance-background-mode">
                    <div>
                      <span className="appearance-control-label">Layout</span>
                      <span className="appearance-control-help">One surface or separate window regions</span>
                    </div>
                    <div className="appearance-segmented appearance-segmented-two" role="group" aria-label="Background layout">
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

                  <div className="appearance-setting-block">
                    <h4>Palette</h4>
                    <div className="appearance-subcard">
                      <div className="appearance-color-list">
                        <ColorControl
                          id="appearance-text-color"
                          label="Text"
                          value={theme.textColor}
                          onChange={(textColor) => onCustomThemeChange({ textColor })}
                        />
                        <ColorControl
                          id="appearance-background-color"
                          label={theme.backgroundMode === 'unified' ? 'Background' : 'Editor'}
                          value={theme.backgroundColor}
                          onChange={(backgroundColor) => onCustomThemeChange({
                            backgroundColor,
                            ...(theme.backgroundOpacity === 0 ? { backgroundOpacity: 1 } : {})
                          })}
                        />
                        {theme.backgroundMode === 'regions' && (
                          <>
                            <ColorControl
                              id="appearance-header-background-color"
                              label="Header"
                              value={theme.headerBackgroundColor}
                              onChange={(headerBackgroundColor) => onCustomThemeChange({
                                headerBackgroundColor,
                                ...(theme.headerBackgroundOpacity === 0 ? { headerBackgroundOpacity: 1 } : {})
                              })}
                            />
                            <ColorControl
                              id="appearance-footer-background-color"
                              label="Footer"
                              value={theme.footerBackgroundColor}
                              onChange={(footerBackgroundColor) => onCustomThemeChange({
                                footerBackgroundColor,
                                ...(theme.footerBackgroundOpacity === 0 ? { footerBackgroundOpacity: 1 } : {})
                              })}
                            />
                          </>
                        )}
                        <ColorControl
                          id="appearance-accent-color"
                          label="Accent"
                          value={theme.accentColor}
                          onChange={(accentColor) => onCustomThemeChange({ accentColor })}
                        />
                      </div>
                    </div>
                  </div>

                  <div className="appearance-setting-block">
                    <h4>Opacity</h4>
                    <div className="appearance-subcard">
                      <RangeControl
                        id={theme.backgroundMode === 'unified' ? 'appearance-background-opacity' : 'appearance-editor-opacity'}
                        label={theme.backgroundMode === 'unified' ? 'Background opacity' : 'Editor opacity'}
                        value={theme.backgroundOpacity}
                        min="0"
                        max="1"
                        step="0.01"
                        displayValue={`${Math.round(theme.backgroundOpacity * 100)}%`}
                        onChange={(backgroundOpacity) => onCustomThemeChange({ backgroundOpacity })}
                      />
                      {theme.backgroundMode === 'regions' && (
                        <>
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
                    </div>
                  </div>

                  <div className="appearance-media-row">
                    <div className="appearance-media-label">
                      <span className="appearance-control-label">Background media</span>
                      <span className="appearance-control-help">
                        {theme.backgroundMedia ? theme.backgroundMedia.name : 'No image selected'}
                      </span>
                    </div>
                    <div className="appearance-media-actions">
                      <button type="button" onClick={() => void handleChooseMedia()}>Choose</button>
                      {theme.backgroundMedia && (
                        <button type="button" onClick={handleRemoveMedia}>Remove</button>
                      )}
                    </div>
                  </div>

                  <div className="appearance-background-mode">
                    <div>
                      <span className="appearance-control-label">Backdrop</span>
                      <span className="appearance-control-help">Native window material</span>
                    </div>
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

                  <div className="appearance-background-mode">
                    <div>
                      <span className="appearance-control-label">Window border</span>
                      <span className="appearance-control-help">A subtle edge around the window</span>
                    </div>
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
                    <div className="appearance-subcard">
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
                    </div>
                  )}
                </div>
              </section>

              <section className="appearance-setting-card" aria-labelledby="typography-title">
                <div className="appearance-card-heading">
                  <div>
                    <h3 id="typography-title">Typography</h3>
                    <p>Set the typeface, reading rhythm, and line length together.</p>
                  </div>
                </div>
                <div className="appearance-subcard">
                  <div className="appearance-font-picker">
                    <div className="appearance-font-presets" role="group" aria-label="Curated font presets">
                      {FONT_PRESETS.map((preset) => (
                        <button
                          key={preset.id}
                          type="button"
                          className={`appearance-font-preset${theme.fontFamily === preset.id ? ' is-selected' : ''}`}
                          aria-pressed={theme.fontFamily === preset.id}
                          onClick={() => onCustomThemeChange({ fontFamily: preset.id })}
                          style={{ fontFamily: preset.stack }}
                        >
                          {preset.label}
                        </button>
                      ))}
                    </div>

                    <div className="appearance-font-discovery">
                      <button
                        type="button"
                        className="appearance-browse-fonts"
                        onClick={() => void handleBrowseInstalledFonts()}
                        disabled={fontDiscoveryStatus === 'loading'}
                        aria-describedby="appearance-font-status"
                      >
                        {fontDiscoveryStatus === 'loading' ? 'Loading Installed Fonts...' : 'Browse Installed Fonts'}
                      </button>
                      <p id="appearance-font-status" className="appearance-control-help" role="status" aria-live="polite">
                        {fontDiscoveryStatus === 'idle' && 'Curated presets are available immediately.'}
                        {fontDiscoveryStatus === 'unsupported' && 'Installed font browsing is not supported in this renderer.'}
                        {fontDiscoveryStatus === 'denied' && 'Font access was denied. Allow access and try again.'}
                        {fontDiscoveryStatus === 'failed' && 'Installed fonts could not be loaded. Try again.'}
                        {fontDiscoveryStatus === 'loaded' && `${localFontFamilies.length} installed font families found.`}
                      </p>
                    </div>

                    {selectedLocalFontUnavailable && selectedLocalFontFamily && (
                      <p className="appearance-font-unavailable" role="status">
                        Selected installed font: <strong style={{ fontFamily: fontFamilyToCss(theme.fontFamily) }}>{selectedLocalFontFamily}</strong>
                        {fontDiscoveryStatus === 'loaded' ? ' is not currently available.' : ' has not been loaded yet.'}
                      </p>
                    )}

                    {fontDiscoveryStatus === 'loaded' && (
                      <div className="appearance-installed-fonts">
                        <label className="appearance-font-search-label" htmlFor="appearance-font-search">
                          <span>Installed fonts</span>
                          <input
                            id="appearance-font-search"
                            type="search"
                            value={fontSearch}
                            onChange={(event) => setFontSearch(event.target.value)}
                            placeholder="Search families"
                            aria-label="Search installed font families"
                          />
                        </label>
                        <div className="appearance-font-family-list" role="group" aria-label="Installed font families">
                          {filteredLocalFontFamilies.map((family) => {
                            const localValue = normalizeLocalFontFamily(`local:${family}`)
                            if (!localValue) return null
                            return (
                              <button
                                key={family}
                                type="button"
                                className={`appearance-font-family-option${theme.fontFamily === localValue ? ' is-selected' : ''}`}
                                aria-pressed={theme.fontFamily === localValue}
                                onClick={() => onCustomThemeChange({ fontFamily: localValue })}
                                style={{ fontFamily: fontFamilyToCss(localValue) }}
                              >
                                {family}
                              </button>
                            )
                          })}
                          {filteredLocalFontFamilies.length === 0 && (
                            <span className="appearance-font-empty">No matching installed fonts.</span>
                          )}
                        </div>
                      </div>
                    )}
                  </div>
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
                </div>
              </section>
            </div>
          </div>
        </main>
      </div>

      <footer className="appearance-footer">
        <button
          type="button"
          className="appearance-reset"
          onClick={handleReset}
          aria-label={`Reset to ${baseTheme} appearance defaults`}
        >
          Reset defaults
        </button>
        <button ref={doneButtonRef} type="button" className="appearance-done" onClick={onClose}>Done</button>
      </footer>
    </div>
  )
}
