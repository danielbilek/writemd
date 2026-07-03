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
 * StateField that renders squiggle decorations for each correction.
 */
const correctionField = StateField.define<DecorationSet>({
  create(): DecorationSet {
    return Decoration.none
  },
  update(decos, tr): DecorationSet {
    decos = decos.map(tr.changes)
    for (const e of tr.effects) {
      if (e.is(setCorrections)) {
        const corrections = e.value
        const decorations = corrections.map((c) =>
          Decoration.mark({ class: classMap[c.type] }).range(c.from, c.to)
        )
        return decorations.length > 0
          ? Decoration.set(decorations, true)
          : Decoration.none
      }
    }
    return decos
  },
  provide: (f) => EditorView.decorations.from(f)
})

export const correctionExtension = [correctionField]
