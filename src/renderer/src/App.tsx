import React, { useState, useEffect, useRef, useCallback, useMemo } from 'react'
import { Editor, type EditorHandle } from './components/Editor'
import { Preview } from './components/Preview'
import { CorrectionPopup } from './components/CorrectionPopup'
import { AppearancePanel } from './components/AppearanceModal'
import { WindowBackground } from './components/WindowBackground'
import { StatusBar } from './components/StatusBar'
import { useFile } from './hooks/useFile'
import { useCorrections } from './hooks/useCorrections'
import { useSettings } from './hooks/useSettings'
import { useTheme } from './hooks/useTheme'
import { useWordCount } from './hooks/useWordCount'
import type { ThemeMode, ViewMode, Correction } from '../../shared/types'
import type { VimMode } from './extensions/vim'

interface ActivePopup {
  correction: Correction
  x: number
  y: number
}

export default function App(): React.ReactElement {
  const {
    settings,
    update,
    updateTheme,
    updateCustomTheme,
    switchAppearanceProfile,
    createAppearanceProfile,
    renameAppearanceProfile,
    duplicateAppearanceProfile,
    deleteAppearanceProfile,
    loaded
  } = useSettings()
  const { resolvedTheme, customTheme } = useTheme(settings, loaded)
  const [viewMode, setViewMode] = useState<ViewMode>('unified')
  const [vimEnabled, setVimEnabled] = useState(false)
  const [vimMode, setVimMode] = useState<VimMode>(null)
  const [activePopup, setActivePopup] = useState<ActivePopup | null>(null)
  const [appearanceOpen, setAppearanceOpen] = useState(false)
  const [ignoredRules, setIgnoredRules] = useState<Set<string>>(new Set())
  const { fileName, content, dirty, setContent, openFile, openFileByPath, saveFile, saveFileAs } = useFile()
  const { corrections, checking } = useCorrections(content, settings.correctionsEnabled)
  const { words, readingTime } = useWordCount(content)

  const editorPaneRef = useRef<HTMLDivElement>(null)
  const previewPaneRef = useRef<HTMLDivElement>(null)
  const editorRef = useRef<EditorHandle>(null)
  const syncing = useRef(false)

  // Apply loaded settings once
  useEffect(() => {
    if (!loaded) return
    setViewMode(settings.viewMode)
    setVimEnabled(settings.vimMode)
  }, [loaded, settings.viewMode, settings.vimMode])

  // Filter out ignored rules. Memoized so the array identity stays stable
  // across re-renders that don't actually change the filtered result. Without
  // this, a new array ref on every render triggers CM decoration rebuilds on
  // every keystroke, causing lag.
  const visibleCorrections = useMemo(
    () => corrections.filter((c) => !ignoredRules.has(c.ruleId)),
    [corrections, ignoredRules]
  )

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
    const handleMenuAction = (action: string, data?: string): void => {
      switch (action) {
        case 'menu:open':
          void openFile()
          break
        case 'menu:openByPath':
          if (data) void openFileByPath(data)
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
        case 'menu:togglePreview':
          togglePreview()
          break
        case 'menu:toggleVim':
          toggleVim()
          break
        case 'menu:toggleCorrections':
          update('correctionsEnabled', !settings.correctionsEnabled)
          break
        case 'menu:appearance':
          setAppearanceOpen(true)
          break
      }
    }

    const unsubscribeMenu = window.textik.onMenuAction(handleMenuAction)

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
      } else if (e.key === 'p' && !e.shiftKey) {
        e.preventDefault()
        e.stopPropagation()
        togglePreview()
      } else if (e.key === 'v' && e.shiftKey) {
        e.preventDefault()
        toggleVim()
      }
    }
    window.addEventListener('keydown', handler, true)
    return () => {
      unsubscribeMenu()
      window.removeEventListener('keydown', handler, true)
    }
  }, [openFile, saveFile, saveFileAs, settings.correctionsEnabled])

  // Update window title with dirty indicator
  useEffect(() => {
    document.title = `${dirty ? '\u25CF ' : ''}${fileName} \u2014 Write.md`
  }, [fileName, dirty])

  const toggleView = useCallback((): void => {
    setViewMode((m) => {
      const next = m === 'split' ? 'unified' : 'split'
      update('viewMode', next)
      return next
    })
  }, [update])

  const togglePreview = useCallback((): void => {
    setViewMode((m) => {
      const next = m === 'preview' ? 'unified' : 'preview'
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

  const closeAppearance = useCallback((): void => {
    setAppearanceOpen(false)
  }, [])

  const handleAppearanceThemeChange = useCallback((theme: ThemeMode): void => {
    updateTheme(theme)
  }, [updateTheme])

  // Apply a spelling/grammar suggestion.
  // Uses a targeted CodeMirror dispatch (via the imperative handle) instead
  // of a full-doc replacement. This preserves scroll position, avoids losing
  // characters typed while the popup was open, and only touches the
  // correction's text range.
  const handleApplySuggestion = useCallback(
    (suggestion: string): void => {
      if (!activePopup) return
      editorRef.current?.applyCorrection(activePopup.correction.id, suggestion)
      setActivePopup(null)
    },
    [activePopup]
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
    <>
      <WindowBackground media={customTheme.backgroundMedia} />
      <div className="app" data-view={viewMode}>
        {loaded && <>
          {viewMode !== 'preview' && (
            <div className="editor-pane" ref={editorPaneRef}>
              <Editor
                ref={editorRef}
                value={content}
                onChange={setContent}
                theme={resolvedTheme}
                corrections={visibleCorrections}
                onCorrectionClick={handleCorrectionClick}
                vimEnabled={vimEnabled}
                onVimModeChange={setVimMode}
              />
            </div>
          )}
          {viewMode === 'split' && (
            <div className="preview-pane" ref={previewPaneRef}>
              <Preview content={content} />
            </div>
          )}
          {viewMode === 'preview' && (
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
            fileName={fileName}
            dirty={dirty}
            wordCount={words}
            readingTime={readingTime}
            correctionsCount={visibleCorrections.length}
            checking={checking}
            correctionsEnabled={settings.correctionsEnabled}
            vimMode={vimMode}
          />
        </>}
      </div>
      {loaded && appearanceOpen && (
        <AppearancePanel
          settings={settings}
          resolvedTheme={resolvedTheme}
          onThemeChange={handleAppearanceThemeChange}
          onCustomThemeChange={updateCustomTheme}
          onProfileSwitch={switchAppearanceProfile}
          onProfileCreate={(name) => createAppearanceProfile(name, resolvedTheme)}
          onProfileRename={renameAppearanceProfile}
          onProfileDuplicate={duplicateAppearanceProfile}
          onProfileDelete={deleteAppearanceProfile}
          onClose={closeAppearance}
        />
      )}
    </>
  )
}
