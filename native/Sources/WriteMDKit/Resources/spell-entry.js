import nspell from 'nspell'
// The Electron app's spelling check (src/main/ipc/corrections.ts), as it was: every run of letters is a word, a word
// is asked once, and five suggestions are kept.
let spell = null
const cache = new Map()
function checkWord(word) {
  const cached = cache.get(word)
  if (cached) return cached
  const correct = spell.correct(word)
  const result = { correct, suggestions: correct ? [] : spell.suggest(word).slice(0, 5) }
  cache.set(word, result)
  return result
}
globalThis.__writemdSpell = {
  init(aff, dic) { spell = nspell(aff, dic) },
  check(text) {
    if (!spell) return '[]'
    const out = []
    const re = /[A-Za-z][A-Za-z']*/g
    let match
    while ((match = re.exec(text)) !== null) {
      const word = match[0]
      const { correct, suggestions } = checkWord(word)
      if (!correct) out.push({ from: match.index, to: match.index + word.length, word, suggestions })
    }
    return JSON.stringify(out)
  }
}
