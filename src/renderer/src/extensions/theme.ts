import { EditorView } from '@codemirror/view'

/**
 * Typora-inspired dark theme for CodeMirror 6.
 * Transparent background to let macOS vibrancy show through.
 * Formatting marks and content styling handled in editor.css with !important
 * to override CM6's internal theme precedence.
 */
export const darkTheme = EditorView.theme({
  '&': {
    color: '#e0e0e0',
    backgroundColor: 'transparent',
    fontSize: '16px',
    height: '100%'
  },
  '.cm-content': {
    fontFamily: 'var(--font-text)',
    lineHeight: '1.7',
    padding: '60px 10% 200px',
    maxWidth: '720px',
    margin: '0 auto'
  },
  '.cm-line': { padding: '0 2px' },
  '&.cm-focused': { outline: 'none' },
  '.cm-gutters': { display: 'none' },
  '.cm-header-1': { fontSize: '2em', fontWeight: '700', lineHeight: '1.3' },
  '.cm-header-2': { fontSize: '1.5em', fontWeight: '600' },
  '.cm-header-3': { fontSize: '1.25em', fontWeight: '600' }
})

/**
 * Light theme counterpart.
 */
export const lightTheme = EditorView.theme({
  '&': {
    color: '#1f2937',
    backgroundColor: 'transparent',
    fontSize: '16px',
    height: '100%'
  },
  '.cm-content': {
    fontFamily: 'var(--font-text)',
    lineHeight: '1.7',
    padding: '60px 10% 200px',
    maxWidth: '720px',
    margin: '0 auto'
  },
  '.cm-line': { padding: '0 2px' },
  '&.cm-focused': { outline: 'none' },
  '.cm-gutters': { display: 'none' },
  '.cm-header-1': { fontSize: '2em', fontWeight: '700', lineHeight: '1.3' },
  '.cm-header-2': { fontSize: '1.5em', fontWeight: '600' },
  '.cm-header-3': { fontSize: '1.25em', fontWeight: '600' }
})
