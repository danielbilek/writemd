import { StateEffect, StateField } from '@codemirror/state'
import { EditorView, Decoration, type DecorationSet } from '@codemirror/view'
import type { Correction } from '../../../shared/types'

/**
 * StateEffect to push correction updates into CodeMirror's state.
 * Dispatch this when the corrections array changes (from React).
 */
export const setCorrections = StateEffect.define<Correction[]>()

const classMap: Record<Correction['type'], string> = {
  spelling: 'cm-spelling-error',
  grammar: 'cm-grammar-error',
  style: 'cm-style-error'
}

/**
 * Convert a list of corrections to a DecorationSet.
 * Sort by `from` to satisfy Decoration.set's ordering requirement.
 */
function buildDecorations(corrections: Correction[]): DecorationSet {
  const validCorrections = corrections.filter((c) => c.from < c.to)
  if (validCorrections.length === 0) return Decoration.none

  const sorted = [...validCorrections].sort((a, b) => a.from - b.from)
  const decorations = sorted.map((c) =>
    Decoration.mark({ class: classMap[c.type] }).range(c.from, c.to)
  )
  return Decoration.set(decorations, true)
}

interface CorrectionState {
  corrections: Correction[]
  decorations: DecorationSet
}

const emptyState: CorrectionState = {
  corrections: [],
  decorations: Decoration.none
}

/**
 * StateField that stores BOTH the raw correction data and the derived
 * decoration set. Storing the data lets us:
 *   - Map positions through doc changes so corrections stay accurate
 *   - Look up which correction a click landed on
 *   - Apply a suggestion via a targeted dispatch (no full-doc replacement)
 */
const correctionField = StateField.define<CorrectionState>({
  create(): CorrectionState {
    return emptyState
  },
  update(state, tr): CorrectionState {
    // If corrections were replaced via the effect, rebuild from scratch
    for (const e of tr.effects) {
      if (e.is(setCorrections)) {
        return {
          corrections: e.value,
          decorations: buildDecorations(e.value)
        }
      }
    }

    // If the doc changed, map correction positions through the change so
    // decorations stay aligned without a full re-check. Drop corrections whose
    // ranges collapsed because their marked text was deleted.
    if (tr.docChanged) {
      const mapped = state.corrections
        .map((c) => {
          const from = tr.changes.mapPos(c.from, 1)
          const to = tr.changes.mapPos(c.to, -1)
          if (from === c.from && to === c.to) return c
          return { ...c, from, to }
        })
        .filter((c) => c.from < c.to)
      return {
        corrections: mapped,
        decorations: buildDecorations(mapped)
      }
    }

    return state
  },
  provide: (f) => EditorView.decorations.from(f, (s) => s.decorations)
})

export const correctionExtension = [correctionField]

/**
 * Find the correction covering a document position, if any.
 */
export function getCorrectionAt(view: EditorView, pos: number): Correction | null {
  const state = view.state.field(correctionField, false)
  if (!state) return null
  return state.corrections.find((c) => pos >= c.from && pos <= c.to) ?? null
}

/**
 * Apply a suggestion to a correction via a targeted dispatch.
 * Replaces only the correction range, preserves scroll position and
 * keeps the caret right after the inserted text.
 */
export function applyCorrection(
  view: EditorView,
  correctionId: string,
  suggestion: string
): boolean {
  const state = view.state.field(correctionField, false)
  if (!state) return false

  const correction = state.corrections.find((c) => c.id === correctionId)
  if (!correction) return false

  view.dispatch({
    changes: { from: correction.from, to: correction.to, insert: suggestion },
    selection: { anchor: correction.from + suggestion.length },
    scrollIntoView: false
  })
  view.focus()
  return true
}
