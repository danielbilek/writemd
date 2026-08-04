import {
  CURATED_FONT_PRESET_IDS,
  isCuratedFontPresetId,
  normalizeLocalFontFamily,
  type CuratedFontPresetId,
  type FontFamily
} from '../../shared/types'

export interface FontPreset {
  id: CuratedFontPresetId
  label: string
  stack: string
}

const FONT_PRESET_CONFIG: Record<CuratedFontPresetId, FontPreset> = {
  system: {
    id: 'system',
    label: 'System Sans',
    stack: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', system-ui, sans-serif"
  },
  avenir: {
    id: 'avenir',
    label: 'Avenir',
    stack: '"Avenir Next", Avenir, system-ui, sans-serif'
  },
  humanist: {
    id: 'humanist',
    label: 'Humanist',
    stack: 'Optima, Candara, system-ui, sans-serif'
  },
  serif: {
    id: 'serif',
    label: 'Classic Serif',
    stack: "Iowan Old Style, Baskerville, 'Times New Roman', serif"
  },
  book: {
    id: 'book',
    label: 'Book',
    stack: 'Charter, Georgia, serif'
  },
  'contemporary-serif': {
    id: 'contemporary-serif',
    label: 'Contemporary Serif',
    stack: '"New York", Georgia, serif'
  },
  mono: {
    id: 'mono',
    label: 'Monospace',
    stack: "'SF Mono', 'JetBrains Mono', 'Fira Code', monospace"
  },
  typewriter: {
    id: 'typewriter',
    label: 'Typewriter',
    stack: 'Menlo, Monaco, monospace'
  }
}

export const FONT_PRESETS: readonly FontPreset[] = CURATED_FONT_PRESET_IDS.map((id) => FONT_PRESET_CONFIG[id])

function quoteCssFontFamily(family: string): string {
  return `"${family.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}", sans-serif`
}

export function getLocalFontFamilyName(value: unknown): string | null {
  const normalized = normalizeLocalFontFamily(value)
  return normalized ? normalized.slice('local:'.length) : null
}

export function fontFamilyToCss(value: FontFamily): string {
  const localFamily = getLocalFontFamilyName(value)
  if (localFamily) return quoteCssFontFamily(localFamily)

  if (isCuratedFontPresetId(value)) return FONT_PRESET_CONFIG[value].stack
  return FONT_PRESET_CONFIG.system.stack
}

export function fontFamilyLabel(value: FontFamily): string {
  const localFamily = getLocalFontFamilyName(value)
  if (localFamily) return localFamily

  if (isCuratedFontPresetId(value)) return FONT_PRESET_CONFIG[value].label
  return FONT_PRESET_CONFIG.system.label
}
