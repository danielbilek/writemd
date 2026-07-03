import { syntaxHighlighting, HighlightStyle } from '@codemirror/language'
import { tags as t } from '@lezer/highlight'

/**
 * Syntax highlighting that maps Lezer markdown tags to CSS classes.
 * Marks are visible but dimmed (Obsidian/VS Code style), content is styled.
 */

export const liveHighlightStyle = HighlightStyle.define([
  // Marks — dimmed via CSS opacity
  { tag: t.processingInstruction, class: 'cm-formatting' },

  // Content styling
  { tag: t.emphasis, class: 'cm-emphasis' },
  { tag: t.strong, class: 'cm-strong' },
  { tag: t.strikethrough, class: 'cm-strikethrough' },
  { tag: t.monospace, class: 'cm-monospace' },

  // Links
  { tag: t.url, class: 'cm-url' },
  { tag: t.link, class: 'cm-link' },

  // Headings
  { tag: t.heading1, class: 'cm-header-1' },
  { tag: t.heading2, class: 'cm-header-2' },
  { tag: t.heading3, class: 'cm-header-3' },
  { tag: t.heading4, class: 'cm-header-4' },
  { tag: t.heading5, class: 'cm-header-5' },
  { tag: t.heading6, class: 'cm-header-6' },

  // Quotes
  { tag: t.quote, class: 'cm-quote' }
])

export const liveFormatExtension = syntaxHighlighting(liveHighlightStyle)
