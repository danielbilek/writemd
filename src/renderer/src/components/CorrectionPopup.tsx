import React, { useEffect, useRef } from 'react'
import type { Correction } from '../../../shared/types'

interface CorrectionPopupProps {
  correction: Correction
  x: number
  y: number
  onApply: (suggestion: string) => void
  onIgnore: (ruleId: string) => void
  onClose: () => void
}

export function CorrectionPopup({
  correction,
  x,
  y,
  onApply,
  onIgnore,
  onClose
}: CorrectionPopupProps): React.ReactElement {
  const popupRef = useRef<HTMLDivElement>(null)

  // Close on outside click
  useEffect(() => {
    const handler = (e: MouseEvent): void => {
      if (popupRef.current && !popupRef.current.contains(e.target as Node)) {
        onClose()
      }
    }
    // Defer to next tick so the opening click doesn't immediately close it
    const timer = setTimeout(() => {
      document.addEventListener('mousedown', handler)
    }, 0)
    return () => {
      clearTimeout(timer)
      document.removeEventListener('mousedown', handler)
    }
  }, [onClose])

  // Close on Escape
  useEffect(() => {
    const handler = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') onClose()
    }
    document.addEventListener('keydown', handler)
    return () => document.removeEventListener('keydown', handler)
  }, [onClose])

  return (
    <div
      ref={popupRef}
      className="correction-popup"
      style={{ left: x, top: y }}
      role="dialog"
    >
      <div className="correction-popup-message">{correction.message}</div>
      {correction.suggestions.length > 0 && (
        <div className="correction-popup-suggestions">
          {correction.suggestions.map((sug) => (
            <button
              key={sug}
              className="correction-suggestion"
              onClick={() => onApply(sug)}
            >
              {sug}
            </button>
          ))}
        </div>
      )}
      <div className="correction-popup-actions">
        <button onClick={() => onIgnore(correction.ruleId)}>Ignore rule</button>
        <button onClick={onClose}>Close</button>
      </div>
    </div>
  )
}
