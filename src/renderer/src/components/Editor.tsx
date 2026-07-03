import { EditorView, keymap, drawSelection } from '@codemirror/view'
import { EditorState, Compartment, Prec } from '@codemirror/state'
import { defaultKeymap, history, historyKeymap } from '@codemirror/commands'
import { markdown, markdownLanguage } from '@codemirror/lang-markdown'
import React, { useEffect, useRef } from 'react'
import { darkTheme, lightTheme } from '../extensions/theme'
import { liveFormatExtension } from '../extensions/liveFormat'
import { correctionExtension, setCorrections } from '../extensions/correctionDecorations'
import { createVimExtension, reconfigureVim, type VimMode } from '../extensions/vim'
import { getCM, Vim } from '@replit/codemirror-vim'
import type { ThemeMode, Correction } from '../../../shared/types'

interface EditorProps {
  value: string
  onChange: (value: string) => void
  theme: ThemeMode
  corrections: Correction[]
  onCorrectionClick: (correction: Correction, x: number, y: number) => void
  vimEnabled: boolean
  onVimModeChange: (mode: VimMode) => void
}

export function Editor({
  value,
  onChange,
  theme,
  corrections,
  onCorrectionClick,
  vimEnabled,
  onVimModeChange
}: EditorProps): React.ReactElement {
  const containerRef = useRef<HTMLDivElement>(null)
  const viewRef = useRef<EditorView | null>(null)
  const themeCompartment = useRef(new Compartment())
  const onChangeRef = useRef(onChange)
  const onCorrectionClickRef = useRef(onCorrectionClick)
  const onVimModeChangeRef = useRef(onVimModeChange)

  useEffect(() => {
    onChangeRef.current = onChange
  }, [onChange])

  useEffect(() => {
    onCorrectionClickRef.current = onCorrectionClick
  }, [onCorrectionClick])

  useEffect(() => {
    onVimModeChangeRef.current = onVimModeChange
  }, [onVimModeChange])

  useEffect(() => {
    if (!containerRef.current) return

    const updateListener = EditorView.updateListener.of((update) => {
      if (update.docChanged) {
        onChangeRef.current(update.state.doc.toString())
      }
    })

    // Intercept Ctrl-D/Ctrl-U at highest priority and forward to vim's own
    // handler. This prevents macOS native Ctrl-D (delete forward) and lets
    // vim do its full scroll + cursor move.
    const vimKeyInterceptor = Prec.highest(keymap.of([
      {
        key: 'Ctrl-d',
        preventDefault: true,
        run: (view) => {
          const cm = getCM(view)
          if (!cm?.state?.vim) return false
          Vim.handleKey(cm, '<C-d>', 'mapping')
          return true
        }
      },
      {
        key: 'Ctrl-u',
        preventDefault: true,
        run: (view) => {
          const cm = getCM(view)
          if (!cm?.state?.vim) return false
          Vim.handleKey(cm, '<C-u>', 'mapping')
          return true
        }
      }
    ]))

    const state = EditorState.create({
      doc: value,
      extensions: [
        EditorView.lineWrapping,
        drawSelection(),
        vimKeyInterceptor,
        markdown({ base: markdownLanguage }),
        liveFormatExtension,
        history(),
        Prec.low(keymap.of([...defaultKeymap, ...historyKeymap])),
        updateListener,
        correctionExtension,
        createVimExtension(false, (mode) => onVimModeChangeRef.current(mode)),
        themeCompartment.current.of(theme === 'dark' ? darkTheme : lightTheme)
      ]
    })

    viewRef.current = new EditorView({ state, parent: containerRef.current })

    return () => {
      viewRef.current?.destroy()
      viewRef.current = null
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // External value sync (e.g. file open)
  useEffect(() => {
    if (viewRef.current && value !== viewRef.current.state.doc.toString()) {
      viewRef.current.dispatch({
        changes: { from: 0, to: viewRef.current.state.doc.length, insert: value }
      })
    }
  }, [value])

  // Theme switch
  useEffect(() => {
    viewRef.current?.dispatch({
      effects: themeCompartment.current.reconfigure(theme === 'dark' ? darkTheme : lightTheme)
    })
  }, [theme])

  // Push corrections to CodeMirror as decorations
  useEffect(() => {
    viewRef.current?.dispatch({
      effects: setCorrections.of(corrections)
    })
  }, [corrections])

  // Vim toggle
  useEffect(() => {
    if (viewRef.current) {
      reconfigureVim(viewRef.current as EditorView, vimEnabled)
      onVimModeChangeRef.current(vimEnabled ? 'normal' : null)
    }
  }, [vimEnabled])

  // Handle clicks on squiggled words
  useEffect(() => {
    const container = containerRef.current
    if (!container) return

    const handleClick = (e: MouseEvent): void => {
      const target = e.target as HTMLElement
      if (
        target.classList.contains('cm-spelling-error') ||
        target.classList.contains('cm-grammar-error') ||
        target.classList.contains('cm-style-error')
      ) {
        const view = viewRef.current
        if (!view) return

        const pos = view.posAtCoords({ x: e.clientX, y: e.clientY })
        if (pos === null) return

        const correction = correctionsRef.current.find((c) => pos >= c.from && pos <= c.to)
        if (correction) {
          onCorrectionClickRef.current(correction, e.clientX, e.clientY)
        }
      }
    }

    container.addEventListener('click', handleClick)
    return () => container.removeEventListener('click', handleClick)
  }, [])

  const correctionsRef = useRef(corrections)
  useEffect(() => {
    correctionsRef.current = corrections
  }, [corrections])

  return <div ref={containerRef} className="editor-container" />
}
