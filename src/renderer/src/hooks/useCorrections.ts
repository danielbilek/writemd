import { useState, useEffect, useRef } from 'react'
import type { Correction } from '../../../shared/types'

/**
 * Debounced correction engine.
 *
 * Calls the main process to check text for spelling + grammar errors.
 * 750ms debounce so we don't check on every keystroke.
 */
export function useCorrections(text: string, enabled: boolean): {
  corrections: Correction[]
  checking: boolean
} {
  const [corrections, setCorrections] = useState<Correction[]>([])
  const [checking, setChecking] = useState(false)
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const seqRef = useRef(0)

  useEffect(() => {
    if (timerRef.current) clearTimeout(timerRef.current)

    if (!enabled || !text.trim()) {
      setCorrections([])
      setChecking(false)
      return
    }

    timerRef.current = setTimeout(async () => {
      const seq = ++seqRef.current
      setChecking(true)
      try {
        const results = await window.textik.checkText(text)
        // Only apply if this is still the latest check (not superseded)
        if (seq === seqRef.current) {
          setCorrections(results)
        }
      } catch {
        if (seq === seqRef.current) {
          setCorrections([])
        }
      } finally {
        if (seq === seqRef.current) {
          setChecking(false)
        }
      }
    }, 750)

    return () => {
      seqRef.current += 1
      if (timerRef.current) clearTimeout(timerRef.current)
    }
  }, [text, enabled])

  return { corrections, checking }
}
