import { EditorView } from '@codemirror/view'

const sharedTheme = {
  '&': {
    color: 'var(--text)',
    backgroundColor: 'transparent',
    fontSize: 'var(--editor-font-size)',
    height: '100%'
  },
  '.cm-content': {
    fontFamily: 'var(--font-text)',
    lineHeight: 'var(--editor-line-height)',
    padding: '60px 40px 200px',
    maxWidth: 'var(--content-width)',
    margin: '0 auto'
  },
  '.cm-line': { padding: '0 2px' },
  '&.cm-focused': { outline: 'none' },
  '.cm-gutters': { display: 'none' },
  '.cm-header-1': { fontSize: '2em', fontWeight: '700', lineHeight: '1.3', letterSpacing: '-0.02em' },
  '.cm-header-2': { fontSize: '1.5em', fontWeight: '600', letterSpacing: '-0.01em' },
  '.cm-header-3': { fontSize: '1.25em', fontWeight: '600' }
}

export const darkTheme = EditorView.theme(sharedTheme, { dark: true })
export const lightTheme = EditorView.theme(sharedTheme, { dark: false })
