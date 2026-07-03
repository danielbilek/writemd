import React from 'react'
import type { VimMode } from '../extensions/vim'

interface VimStatusProps {
  mode: VimMode
}

export function VimStatus({ mode }: VimStatusProps): React.ReactElement | null {
  if (!mode) return null

  return (
    <span className={`status-vim vim-${mode}`}>
      -- {mode.toUpperCase()} --
    </span>
  )
}
