import { EditorView } from '@codemirror/view'

export const darkTheme = EditorView.theme({
  '&': {
    color: 'rgba(235, 235, 245, 0.95)',
    backgroundColor: 'transparent',
    fontSize: '16px',
    height: '100%'
  },
  '.cm-content': {
    fontFamily: 'var(--font-text)',
    lineHeight: '1.75',
    padding: '60px 40px 200px',
    maxWidth: '720px',
    margin: '0 auto'
  },
  '.cm-line': { padding: '0 2px' },
  '&.cm-focused': { outline: 'none' },
  '.cm-gutters': { display: 'none' },
  '.cm-header-1': { fontSize: '2em', fontWeight: '700', lineHeight: '1.3', letterSpacing: '-0.02em' },
  '.cm-header-2': { fontSize: '1.5em', fontWeight: '600', letterSpacing: '-0.01em' },
  '.cm-header-3': { fontSize: '1.25em', fontWeight: '600' }
})

export const lightTheme = EditorView.theme({
  '&': {
    color: 'rgba(28, 28, 30, 0.95)',
    backgroundColor: 'transparent',
    fontSize: '16px',
    height: '100%'
  },
  '.cm-content': {
    fontFamily: 'var(--font-text)',
    lineHeight: '1.75',
    padding: '60px 40px 200px',
    maxWidth: '720px',
    margin: '0 auto'
  },
  '.cm-line': { padding: '0 2px' },
  '&.cm-focused': { outline: 'none' },
  '.cm-gutters': { display: 'none' },
  '.cm-header-1': { fontSize: '2em', fontWeight: '700', lineHeight: '1.3', letterSpacing: '-0.02em' },
  '.cm-header-2': { fontSize: '1.5em', fontWeight: '600', letterSpacing: '-0.01em' },
  '.cm-header-3': { fontSize: '1.25em', fontWeight: '600' }
})
