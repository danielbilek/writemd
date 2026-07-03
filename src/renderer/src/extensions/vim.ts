import { Compartment, type Extension } from '@codemirror/state'
import { ViewPlugin, type ViewUpdate, EditorView } from '@codemirror/view'
import { vim, getCM, type Vim } from '@replit/codemirror-vim'

const vimCompartment = new Compartment()

export type VimMode = 'normal' | 'insert' | 'visual' | null

/**
 * Track vim mode changes by polling vim state on each editor update.
 */
function vimModeTracker(onModeChange: (mode: VimMode) => void): Extension {
  return ViewPlugin.fromClass(
    class {
      update(update: ViewUpdate): void {
        if (!update.docChanged && !update.selectionSet && !update.focusChanged) return
        const cm = getCM(update.view)
        if (!cm?.state?.vim) return

        const v = cm.state.vim
        let mode: VimMode = 'normal'
        if (v.insertMode) {
          mode = 'insert'
        } else if (v.visualMode) {
          mode = 'visual'
        }
        onModeChange(mode)
      }
    }
  )
}

/**
 * Create the vim extension wrapped in a compartment so it can be toggled.
 * The onModeChange callback fires whenever vim's mode changes.
 */
export function createVimExtension(
  enabled: boolean,
  onModeChange?: (mode: VimMode) => void
): Extension[] {
  const exts: Extension[] = [vimCompartment.of(enabled ? vim({ status: false }) : [])]
  if (onModeChange) {
    exts.push(vimModeTracker(onModeChange))
  }
  return exts
}

/**
 * Toggle vim on/off by reconfiguring the compartment.
 */
export function reconfigureVim(view: EditorView, enabled: boolean): void {
  view.dispatch({
    effects: vimCompartment.reconfigure(enabled ? vim({ status: false }) : [])
  })
}

export { Vim }
