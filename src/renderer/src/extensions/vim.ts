import { Compartment, Prec, type Extension } from '@codemirror/state'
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

function isPlainTextKey(event: KeyboardEvent): boolean {
  return event.key.length === 1 && !event.metaKey && !event.ctrlKey && !event.altKey
}

/**
 * Prevent browser/contenteditable text input from leaking through while vim is
 * handling normal-mode commands. This protects command sequences like `dw` when
 * mark decorations are present on the target word.
 */
function vimCommandInputGuard(): Extension {
  let suppressNextInput = false
  let clearTimer: number | null = null

  const clearSuppression = (): void => {
    suppressNextInput = false
    clearTimer = null
  }

  return Prec.highest(
    EditorView.domEventHandlers({
      keydown(event, view) {
        const vimState = getCM(view)?.state?.vim
        if (!vimState || vimState.insertMode) return false

        if (isPlainTextKey(event)) {
          suppressNextInput = true
          if (clearTimer !== null) window.clearTimeout(clearTimer)
          clearTimer = window.setTimeout(clearSuppression, 0)
        }

        return false
      },

      beforeinput(event, view) {
        const vimState = getCM(view)?.state?.vim
        if (!vimState) {
          suppressNextInput = false
          return false
        }

        if (suppressNextInput || !vimState.insertMode) {
          event.preventDefault()
          suppressNextInput = false
          if (clearTimer !== null) {
            window.clearTimeout(clearTimer)
            clearTimer = null
          }
          return true
        }

        return false
      }
    })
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
  const exts: Extension[] = [
    vimCommandInputGuard(),
    vimCompartment.of(enabled ? vim({ status: false }) : [])
  ]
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
