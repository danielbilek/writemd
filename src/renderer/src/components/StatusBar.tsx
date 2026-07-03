import React from 'react'
import type { VimMode } from '../extensions/vim'

interface StatusBarProps {
  wordCount: number
  readingTime: number
  correctionsCount: number
  checking: boolean
  correctionsEnabled: boolean
  vimMode: VimMode
}

export function StatusBar({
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
        {wordCount} words · {readingTime} min read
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
