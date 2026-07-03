import React, { useState, useEffect, useRef, useCallback } from 'react'
import { Editor } from './components/Editor'
import { Preview } from './components/Preview'
import { CorrectionPopup } from './components/CorrectionPopup'
import { StatusBar } from './components/StatusBar'
import { useFile } from './hooks/useFile'
import { useCorrections } from './hooks/useCorrections'
import { useSettings } from './hooks/useSettings'
import { useWordCount } from './hooks/useWordCount'
import type { ViewMode, Correction } from '../../shared/types'
import type { VimMode } from './extensions/vim'

interface ActivePopup {
  correction: Correction
  x: number
  y: number
}

export default function App(): React.ReactElement {
  const { settings, update, loaded } = useSettings()
  const [viewMode, setViewMode] = useState<ViewMode>('unified')
  const [vimEnabled, setVimEnabled] = useState(false)
  const [vimMode, setVimMode] = useState<VimMode>(null)
  const [activePopup, setActivePopup] = useState<ActivePopup | null>(null)
  const [ignoredRules, setIgnoredRules] = useState<Set<string>>(new Set())
  const { fileName, content, dirty, setContent, openFile, saveFile, saveFileAs } = useFile()
  const { corrections, checking } = useCorrections(content, settings.correctionsEnabled)
  const { words, readingTime } = useWordCount(content)

  const editorPaneRef = useRef<HTMLDivElement>(null)
  const previewPaneRef = useRef<HTMLDivElement>(null)
  const syncing = useRef(false)

  // Apply loaded settings once
  useEffect(() => {
    if (!loaded) return
    setViewMode(settings.viewMode)
    setVimEnabled(settings.vimMode)
  }, [loaded])

  // Filter out ignored rules
  const visibleCorrections = corrections.filter((c) => !ignoredRules.has(c.ruleId))

  // Scroll sync
  useEffect(() => {
    if (viewMode !== 'split') return

    const editorScroller = editorPaneRef.current?.querySelector('.cm-scroller') as HTMLElement | null
    const previewScroller = previewPaneRef.current

    if (!editorScroller || !previewScroller) return

    const onEditorScroll = (): void => {
      if (syncing.current) return
      syncing.current = true
      const max = editorScroller.scrollHeight - editorScroller.clientHeight || 1
      const ratio = editorScroller.scrollTop / max
      previewScroller.scrollTop = ratio * (previewScroller.scrollHeight - previewScroller.clientHeight)
      requestAnimationFrame(() => { syncing.current = false })
    }

    const onPreviewScroll = (): void => {
      if (syncing.current) return
      syncing.current = true
      const max = previewScroller.scrollHeight - previewScroller.clientHeight || 1
      const ratio = previewScroller.scrollTop / max
      editorScroller.scrollTop = ratio * (editorScroller.scrollHeight - editorScroller.clientHeight)
      requestAnimationFrame(() => { syncing.current = false })
    }

    editorScroller.addEventListener('scroll', onEditorScroll, { passive: true })
    previewScroller.addEventListener('scroll', onPreviewScroll, { passive: true })

    return () => {
      editorScroller.removeEventListener('scroll', onEditorScroll)
      previewScroller.removeEventListener('scroll', onPreviewScroll)
    }
  }, [viewMode])

  // Keyboard shortcuts + menu actions
  useEffect(() => {
    const handleMenuAction = (action: string): void => {
      switch (action) {
        case 'menu:open':
          void openFile()
          break
        case 'menu:save':
          void saveFile()
          break
        case 'menu:saveAs':
          void saveFileAs()
          break
        case 'menu:toggleView':
          toggleView()
          break
        case 'menu:toggleVim':
          toggleVim()
          break
        case 'menu:toggleCorrections':
          update('correctionsEnabled', !settings.correctionsEnabled)
          break
      }
    }

    window.textiik.onMenuAction(handleMenuAction)

    const handler = (e: KeyboardEvent): void => {
      const cmd = e.metaKey
      if (!cmd) return

      if (e.key === 'o') {
        e.preventDefault()
        void openFile()
      } else if (e.key === 's' && !e.shiftKey) {
        e.preventDefault()
        void saveFile()
      } else if (e.key === 's' && e.shiftKey) {
        e.preventDefault()
        void saveFileAs()
      } else if (e.key === '/') {
        e.preventDefault()
        e.stopPropagation()
        toggleView()
      } else if (e.key === 'v' && e.shiftKey) {
        e.preventDefault()
        toggleVim()
      }
    }
    window.addEventListener('keydown', handler, true)
    return () => window.removeEventListener('keydown', handler, true)
  }, [openFile, saveFile, saveFileAs, settings.correctionsEnabled])

  // Update window title with dirty indicator
  useEffect(() => {
    document.title = `${dirty ? '\u25CF ' : ''}${fileName} \u2014 Textiik`
  }, [fileName, dirty])

  const toggleView = useCallback((): void => {
    setViewMode((m) => {
      const next = m === 'unified' ? 'split' : 'unified'
      update('viewMode', next)
      return next
    })
  }, [update])

  const toggleVim = useCallback((): void => {
    setVimEnabled((v) => {
      const next = !v
      update('vimMode', next)
      if (!next) setVimMode(null)
      return next
    })
  }, [update])

  // Apply a spelling/grammar suggestion
  const handleApplySuggestion = useCallback(
    (suggestion: string): void => {
      if (!activePopup) return
      const { from, to } = activePopup.correction
      const newContent = content.slice(0, from) + suggestion + content.slice(to)
      setContent(newContent)
      setActivePopup(null)
    },
    [activePopup, content, setContent]
  )

  // Ignore a rule
  const handleIgnoreRule = useCallback((ruleId: string): void => {
    setIgnoredRules((prev) => new Set(prev).add(ruleId))
    setActivePopup(null)
  }, [])

  // Handle click on a squiggled word
  const handleCorrectionClick = useCallback(
    (correction: Correction, x: number, y: number): void => {
      setActivePopup({ correction, x, y })
    },
    []
  )

  return (
    <div className="app" data-view={viewMode}>
      <div className="editor-pane" ref={editorPaneRef}>
        <Editor
          value={content}
          onChange={setContent}
          theme={settings.theme}
          corrections={visibleCorrections}
          onCorrectionClick={handleCorrectionClick}
          vimEnabled={vimEnabled}
          onVimModeChange={setVimMode}
        />
      </div>
      {viewMode === 'split' && (
        <div className="preview-pane" ref={previewPaneRef}>
          <Preview content={content} />
        </div>
      )}
      {activePopup && (
        <CorrectionPopup
          correction={activePopup.correction}
          x={activePopup.x}
          y={activePopup.y}
          onApply={handleApplySuggestion}
          onIgnore={handleIgnoreRule}
          onClose={() => setActivePopup(null)}
        />
      )}
      <StatusBar
        wordCount={words}
        readingTime={readingTime}
        correctionsCount={visibleCorrections.length}
        checking={checking}
        correctionsEnabled={settings.correctionsEnabled}
        vimMode={vimMode}
      />
    </div>
  )
}
