import { useMemo } from 'react'

/**
 * Word count and reading time (200 WPM average).
 */
export function useWordCount(text: string): { words: number; chars: number; readingTime: number } {
  return useMemo(() => {
    const trimmed = text.trim()
    const words = trimmed ? trimmed.split(/\s+/).length : 0
    const chars = text.length
    const readingTime = Math.max(1, Math.ceil(words / 200))
    return { words, chars, readingTime }
  }, [text])
}
