import { ipcMain } from 'electron'
import nspell from 'nspell'
import dictionaryEn from 'dictionary-en'
import { TextlintKernel } from '@textlint/kernel'
import writeGood from 'textlint-rule-write-good'
import commonMisspellings from 'textlint-rule-common-misspellings'
import type { Correction } from '../../shared/types'

let spell: nspell | null = null

async function initSpell(): Promise<void> {
  if (spell) return
  const dict = await dictionaryEn
  spell = nspell(dict)
}

// Pre-compile word regex once
const WORD_REGEX = /[A-Za-z][A-Za-z']*/g

// Cache of word -> misspelling result. Most words in a document are
// unchanged between checks (user is editing one word), so caching the
// correct/incorrect verdict + suggestions avoids re-querying nspell for
// every word on every debounce-triggered check.
const wordCache = new Map<string, { correct: boolean; suggestions: string[] }>()

function checkWord(word: string): { correct: boolean; suggestions: string[] } {
  if (!spell) return { correct: true, suggestions: [] }
  const cached = wordCache.get(word)
  if (cached) return cached
  const correct = spell.correct(word)
  const suggestions = correct ? [] : spell.suggest(word).slice(0, 5)
  const result = { correct, suggestions }
  wordCache.set(word, result)
  return result
}

function checkSpelling(text: string): Correction[] {
  if (!spell) return []
  const corrections: Correction[] = []
  let match: RegExpExecArray | null
  WORD_REGEX.lastIndex = 0

  while ((match = WORD_REGEX.exec(text)) !== null) {
    const word = match[0]
    const { correct, suggestions } = checkWord(word)
    if (!correct) {
      corrections.push({
        id: `spell:${match.index}`,
        from: match.index,
        to: match.index + word.length,
        message: `"${word}" may be misspelled`,
        suggestions,
        type: 'spelling',
        ruleId: 'spelling'
      })
    }
  }
  return corrections
}

// textlint kernel with curated rules
const kernel = new TextlintKernel()
const rules = [
  { ruleId: 'write-good', rule: writeGood, options: true },
  { ruleId: 'common-misspellings', rule: commonMisspellings, options: true }
]

/**
 * Convert a 1-indexed { line, column } position to an absolute offset.
 */
function lineColToOffset(text: string, line: number, column: number): number {
  const lines = text.split('\n')
  let offset = 0
  for (let i = 0; i < line - 1; i++) {
    offset += lines[i].length + 1
  }
  return offset + column - 1
}

async function checkGrammar(text: string): Promise<Correction[]> {
  if (!text.trim()) return []
  try {
    const results = await kernel.lintText(text, {
      ext: '.md',
      plugins: [],
      rules
    })

    return results.messages.map((msg) => {
      const from = lineColToOffset(text, msg.line, msg.column)
      // textlint doesn't give end position reliably; use the word at this offset
      const after = text.slice(from)
      const wordMatch = after.match(/^[A-Za-z]+/)
      const len = wordMatch ? wordMatch[0].length : 1
      return {
        id: `grammar:${msg.line}:${msg.column}:${msg.ruleId}`,
        from,
        to: from + len,
        message: msg.message,
        suggestions: [],
        type: msg.ruleId === 'write-good' ? ('style' as const) : ('grammar' as const),
        ruleId: msg.ruleId
      }
    })
  } catch {
    return []
  }
}

export function registerCorrectionHandlers(): void {
  ipcMain.handle('corrections:check', async (_e, text: string): Promise<Correction[]> => {
    await initSpell()

    // Spelling is fast and synchronous
    const spellingErrors = checkSpelling(text)

    // Grammar is slower; run after
    const grammarErrors = await checkGrammar(text)

    return [...spellingErrors, ...grammarErrors]
  })
}
