import { useEffect, useLayoutEffect, useMemo, useState } from 'react'
import {
  defaultCustomThemes,
  getActiveAppearanceProfile,
  getDefaultCustomTheme,
  normalizeCustomTheme,
  type CustomTheme,
  type ResolvedTheme,
  type Settings
} from '../../../shared/types'

const fontFamilyValues: Record<CustomTheme['fontFamily'], string> = {
  system: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', system-ui, sans-serif",
  serif: "Iowan Old Style, Baskerville, 'Times New Roman', serif",
  mono: "'SF Mono', 'JetBrains Mono', 'Fira Code', monospace"
}

interface RGB {
  red: number
  green: number
  blue: number
}

function systemTheme(): ResolvedTheme {
  return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'
}

function parseHex(hex: string): RGB | null {
  const match = /^#([0-9a-f]{6})$/i.exec(hex)
  if (!match) return null
  const value = Number.parseInt(match[1], 16)
  return {
    red: (value >> 16) & 255,
    green: (value >> 8) & 255,
    blue: value & 255
  }
}

function toHex({ red, green, blue }: RGB): string {
  const channel = (value: number): string => Math.round(Math.min(255, Math.max(0, value))).toString(16).padStart(2, '0')
  return `#${channel(red)}${channel(green)}${channel(blue)}`
}

function mixHex(first: string, second: string, secondWeight: number): string {
  const firstRgb = parseHex(first)
  const secondRgb = parseHex(second)
  if (!firstRgb || !secondRgb) return first
  const weight = Math.min(1, Math.max(0, secondWeight))
  return toHex({
    red: firstRgb.red + (secondRgb.red - firstRgb.red) * weight,
    green: firstRgb.green + (secondRgb.green - firstRgb.green) * weight,
    blue: firstRgb.blue + (secondRgb.blue - firstRgb.blue) * weight
  })
}

function relativeLuminance(hex: string): number {
  const rgb = parseHex(hex)
  if (!rgb) return 0
  const linear = (value: number): number => {
    const channel = value / 255
    return channel <= 0.03928 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4
  }
  return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
}

function contrastRatio(first: string, second: string): number {
  const firstLuminance = relativeLuminance(first)
  const secondLuminance = relativeLuminance(second)
  const lighter = Math.max(firstLuminance, secondLuminance)
  const darker = Math.min(firstLuminance, secondLuminance)
  return (lighter + 0.05) / (darker + 0.05)
}

function readableColor(color: string, background: string, darkBackground: boolean, minimum = 3): string {
  if (contrastRatio(color, background) >= minimum) return color
  const toward = darkBackground ? '#ffffff' : '#000000'
  let candidate = color
  for (let index = 1; index <= 10; index += 1) {
    candidate = mixHex(color, toward, index / 10)
    if (contrastRatio(candidate, background) >= minimum) return candidate
  }
  return candidate
}

export function hexToRgba(hex: string, opacity: number): string {
  const rgb = parseHex(hex)
  const alpha = Number.isFinite(opacity) ? Math.min(1, Math.max(0, opacity)) : 0
  if (!rgb) return `rgba(0, 0, 0, ${alpha})`
  return `rgba(${rgb.red}, ${rgb.green}, ${rgb.blue}, ${alpha})`
}

function contrastColor(hex: string): string {
  return relativeLuminance(hex) > 0.45 ? '#1c1c1e' : '#ffffff'
}

export function hasDefaultColors(theme: CustomTheme): boolean {
  return Object.values(defaultCustomThemes).some((defaultTheme) => (
    theme.backgroundMode === defaultTheme.backgroundMode &&
    theme.backdropMode === defaultTheme.backdropMode &&
    theme.windowBorderVisible === defaultTheme.windowBorderVisible &&
    theme.windowBorderColor === defaultTheme.windowBorderColor &&
    theme.windowBorderWidth === defaultTheme.windowBorderWidth &&
    theme.textColor === defaultTheme.textColor &&
    theme.backgroundColor === defaultTheme.backgroundColor &&
    theme.headerBackgroundColor === defaultTheme.headerBackgroundColor &&
    theme.footerBackgroundColor === defaultTheme.footerBackgroundColor &&
    theme.accentColor === defaultTheme.accentColor &&
    theme.backgroundOpacity === defaultTheme.backgroundOpacity &&
    theme.headerBackgroundOpacity === defaultTheme.headerBackgroundOpacity &&
    theme.footerBackgroundOpacity === defaultTheme.footerBackgroundOpacity &&
    theme.backgroundMedia === defaultTheme.backgroundMedia
  ))
}

export function resolveCustomTheme(settings: Settings, resolvedTheme: ResolvedTheme): CustomTheme {
  const activeProfile = getActiveAppearanceProfile(settings)
  const customTheme = normalizeCustomTheme(activeProfile.customTheme, resolvedTheme)
  if (!hasDefaultColors(customTheme)) return customTheme

  const baseTheme = getDefaultCustomTheme(resolvedTheme)
  return {
    ...customTheme,
    backgroundMode: baseTheme.backgroundMode,
    backdropMode: baseTheme.backdropMode,
    windowBorderVisible: baseTheme.windowBorderVisible,
    windowBorderColor: baseTheme.windowBorderColor,
    windowBorderWidth: baseTheme.windowBorderWidth,
    textColor: baseTheme.textColor,
    backgroundColor: baseTheme.backgroundColor,
    headerBackgroundColor: baseTheme.headerBackgroundColor,
    footerBackgroundColor: baseTheme.footerBackgroundColor,
    accentColor: baseTheme.accentColor,
    backgroundOpacity: baseTheme.backgroundOpacity,
    headerBackgroundOpacity: baseTheme.headerBackgroundOpacity,
    footerBackgroundOpacity: baseTheme.footerBackgroundOpacity,
    backgroundMedia: baseTheme.backgroundMedia
  }
}

function applyTheme(customTheme: CustomTheme, resolvedTheme: ResolvedTheme): void {
  const root = document.documentElement
  const darkBackground = relativeLuminance(customTheme.backgroundColor) < 0.5
  const footerDarkBackground = relativeLuminance(customTheme.footerBackgroundColor) < 0.5
  const surfaceTone = darkBackground ? '#ffffff' : '#000000'
  const textSecondary = readableColor(mixHex(customTheme.textColor, customTheme.backgroundColor, 0.3), customTheme.backgroundColor, darkBackground, 3)
  const textMuted = readableColor(mixHex(customTheme.textColor, customTheme.backgroundColor, 0.58), customTheme.backgroundColor, darkBackground, 2)
  const footerTextSecondary = customTheme.backgroundMode === 'unified' || customTheme.footerBackgroundOpacity === 0
    ? textSecondary
    : readableColor(mixHex(customTheme.textColor, customTheme.footerBackgroundColor, 0.3), customTheme.footerBackgroundColor, footerDarkBackground, 3)
  const footerTextMuted = customTheme.backgroundMode === 'unified' || customTheme.footerBackgroundOpacity === 0
    ? textMuted
    : readableColor(mixHex(customTheme.textColor, customTheme.footerBackgroundColor, 0.58), customTheme.footerBackgroundColor, footerDarkBackground, 2)
  const accentHover = mixHex(customTheme.accentColor, darkBackground ? '#ffffff' : '#000000', darkBackground ? 0.18 : 0.12)
  const syntaxComment = readableColor(mixHex(customTheme.textColor, customTheme.backgroundColor, 0.5), customTheme.backgroundColor, darkBackground, 2.2)
  const syntaxKeyword = readableColor(mixHex(customTheme.accentColor, customTheme.textColor, 0.15), customTheme.backgroundColor, darkBackground)
  const syntaxString = readableColor(mixHex(customTheme.accentColor, customTheme.textColor, 0.48), customTheme.backgroundColor, darkBackground)
  const syntaxNumber = readableColor(mixHex(customTheme.accentColor, customTheme.textColor, 0.72), customTheme.backgroundColor, darkBackground)
  const syntaxTitle = readableColor(mixHex(customTheme.accentColor, customTheme.textColor, 0.32), customTheme.backgroundColor, darkBackground)
  const syntaxMeta = readableColor(mixHex(customTheme.accentColor, customTheme.textColor, 0.6), customTheme.backgroundColor, darkBackground)
  const syntaxDeletion = readableColor(mixHex(customTheme.accentColor, darkBackground ? '#ff453a' : '#d70015', 0.35), customTheme.backgroundColor, darkBackground)
  const insertTint = mixHex(customTheme.accentColor, darkBackground ? '#64d2ff' : '#5ac8fa', 0.45)
  const visualTint = mixHex(customTheme.accentColor, darkBackground ? '#ff9f0a' : '#ff9500', 0.45)

  root.dataset.theme = resolvedTheme
  root.dataset.backgroundMode = customTheme.backgroundMode
  root.dataset.windowBorder = customTheme.windowBorderVisible ? 'visible' : 'hidden'
  root.style.colorScheme = resolvedTheme
  root.style.setProperty('--text', customTheme.textColor)
  root.style.setProperty('--text-secondary', textSecondary)
  root.style.setProperty('--text-muted', textMuted)
  root.style.setProperty('--footer-text-secondary', footerTextSecondary)
  root.style.setProperty('--footer-text-muted', footerTextMuted)
  root.style.setProperty('--window-border-color', customTheme.windowBorderColor)
  root.style.setProperty('--window-border-width', `${customTheme.windowBorderWidth}px`)
  root.style.setProperty('--bg', hexToRgba(customTheme.backgroundColor, customTheme.backgroundOpacity))
  root.style.setProperty('--header-bg', hexToRgba(customTheme.headerBackgroundColor, customTheme.headerBackgroundOpacity))
  root.style.setProperty('--footer-bg', hexToRgba(customTheme.footerBackgroundColor, customTheme.footerBackgroundOpacity))
  root.style.setProperty('--bg-elevated', hexToRgba(customTheme.backgroundColor, darkBackground ? 0.48 : 0.6))
  root.style.setProperty('--bg-glass', hexToRgba(customTheme.backgroundColor, darkBackground ? 0.58 : 0.68))
  root.style.setProperty('--bg-glass-strong', hexToRgba(customTheme.backgroundColor, darkBackground ? 0.78 : 0.84))
  root.style.setProperty('--code-bg', hexToRgba(surfaceTone, darkBackground ? 0.07 : 0.045))
  root.style.setProperty('--border', hexToRgba(surfaceTone, darkBackground ? 0.1 : 0.08))
  root.style.setProperty('--border-strong', hexToRgba(surfaceTone, darkBackground ? 0.17 : 0.14))
  root.style.setProperty('--surface-hover', hexToRgba(surfaceTone, darkBackground ? 0.1 : 0.06))
  root.style.setProperty('--accent', customTheme.accentColor)
  root.style.setProperty('--accent-hover', accentHover)
  root.style.setProperty('--accent-soft', hexToRgba(customTheme.accentColor, darkBackground ? 0.18 : 0.12))
  root.style.setProperty('--border-accent', hexToRgba(customTheme.accentColor, darkBackground ? 0.38 : 0.28))
  root.style.setProperty('--accent-foreground', contrastColor(customTheme.accentColor))
  root.style.setProperty('--font-text', fontFamilyValues[customTheme.fontFamily])
  root.style.setProperty('--editor-font-size', `${customTheme.fontSize}px`)
  root.style.setProperty('--editor-line-height', `${customTheme.lineHeight}`)
  root.style.setProperty('--content-width', `${customTheme.contentWidth}px`)
  root.style.setProperty('--syntax-comment', syntaxComment)
  root.style.setProperty('--syntax-keyword', syntaxKeyword)
  root.style.setProperty('--syntax-string', syntaxString)
  root.style.setProperty('--syntax-number', syntaxNumber)
  root.style.setProperty('--syntax-title', syntaxTitle)
  root.style.setProperty('--syntax-meta', syntaxMeta)
  root.style.setProperty('--syntax-deletion', syntaxDeletion)
  root.style.setProperty('--vim-normal-bg', hexToRgba(customTheme.accentColor, darkBackground ? 0.08 : 0.06))
  root.style.setProperty('--vim-insert-bg', hexToRgba(insertTint, darkBackground ? 0.14 : 0.1))
  root.style.setProperty('--vim-insert-border', hexToRgba(insertTint, darkBackground ? 0.28 : 0.22))
  root.style.setProperty('--vim-visual-bg', hexToRgba(visualTint, darkBackground ? 0.14 : 0.1))
  root.style.setProperty('--vim-visual-border', hexToRgba(visualTint, darkBackground ? 0.28 : 0.22))

  const semantic = darkBackground
    ? { success: '#30d158', warning: '#ff9f0a', error: '#ff453a', info: '#64d2ff' }
    : { success: '#34c759', warning: '#ff9500', error: '#ff3b30', info: '#5ac8fa' }
  root.style.setProperty('--success', semantic.success)
  root.style.setProperty('--warning', semantic.warning)
  root.style.setProperty('--error', semantic.error)
  root.style.setProperty('--info', semantic.info)
}

export function useTheme(settings: Settings, settingsLoaded: boolean): {
  resolvedTheme: ResolvedTheme
  customTheme: CustomTheme
} {
  const [systemResolvedTheme, setSystemResolvedTheme] = useState<ResolvedTheme>(systemTheme)

  useEffect(() => {
    const media = window.matchMedia('(prefers-color-scheme: dark)')
    const update = (event?: MediaQueryListEvent): void => {
      setSystemResolvedTheme(event ? (event.matches ? 'dark' : 'light') : (media.matches ? 'dark' : 'light'))
    }

    update()
    media.addEventListener('change', update)
    return () => media.removeEventListener('change', update)
  }, [])

  const activeProfile = getActiveAppearanceProfile(settings)
  const resolvedTheme: ResolvedTheme = activeProfile.theme === 'system' ? systemResolvedTheme : activeProfile.theme
  const customTheme = useMemo(
    () => resolveCustomTheme(settings, resolvedTheme),
    [settings, resolvedTheme]
  )

  useLayoutEffect(() => {
    applyTheme(customTheme, resolvedTheme)
  }, [customTheme, resolvedTheme])

  useEffect(() => {
    if (!settingsLoaded) return
    void window.textik.setBackdropMode(customTheme.backdropMode).catch((error: unknown) => {
      console.error(error)
    })
  }, [customTheme.backdropMode, settingsLoaded])

  return { resolvedTheme, customTheme }
}
