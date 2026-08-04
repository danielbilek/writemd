import React from 'react'
import type { VimMode } from '../extensions/vim'

interface StatusBarProps {
  fileName: string
  dirty: boolean
  wordCount: number
  readingTime: number
  correctionsCount: number
  checking: boolean
  correctionsEnabled: boolean
  vimMode: VimMode
}

export function StatusBar({
  fileName,
  dirty,
  wordCount,
  readingTime,
  correctionsCount,
  checking,
  correctionsEnabled,
  vimMode
}: StatusBarProps): React.ReactElement {
  return (
    <div className="status-bar">
      <span className="status-left">
        <span className="status-filename">
          <span className="status-dirty" style={{ opacity: dirty ? 1 : 0 }}>&bull;</span>
          {fileName}
        </span>
        <span className="status-sep">&middot;</span>
        <span>{wordCount} words</span>
        <span className="status-sep">&middot;</span>
        <span>{readingTime} min read</span>
      </span>
      <span className="status-right">
        {correctionsEnabled && (
          <span
            className="status-corrections"
            data-status={checking ? 'checking' : correctionsCount > 0 ? 'issues' : 'clean'}
          >
            {checking ? 'checking...' : correctionsCount > 0 ? `${correctionsCount} issues` : 'clean'}
          </span>
        )}
        {vimMode && (
          <span className={`status-vim-badge vim-${vimMode}`}>
            {vimMode.toUpperCase()}
          </span>
        )}
      </span>
    </div>
  )
}
