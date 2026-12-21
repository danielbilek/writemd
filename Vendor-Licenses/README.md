# Copied source

Code and data under `Sources/` and `Tests/` that were copied into this repository, and where they came from.
It is kept as source here and changed as Write.md needs; it is not installed as a package.

| What | From | Version | Licence |
|---|---|---|---|
| `Sources/VimMode`, `Tests/VimModeTests` | https://github.com/kano5266/swift-vim-mode | commit 97f33e48ec389d26fbc10b2f21116e21441c11bc | MIT (`VimMode-LICENSE`), ported from CodeMirror's vim mode, MIT (`VimMode-THIRD-PARTY-NOTICES`) |
| `Sources/WriteMDKit/Resources/highlight.min.js` | https://github.com/highlightjs/highlight.js, built at commit 5697ae5187 with `node tools/build.js -t cdn` and the 37 languages in `CodeHighlighter.languages` | 11.11.1 | BSD-3-Clause (`highlight.js-LICENSE.txt` beside it) |
| `Sources/WriteMDKit/Resources/mermaid.min.js` | https://github.com/mermaid-js/mermaid, `dist/mermaid.min.js` of the npm package `mermaid`, unchanged (SHA-256 bf855332d909c8a5ec994c173e012110dea009ff1fc5d562cd736a76d4971bc5) | 13.0.0 | MIT (`mermaid-LICENSE.txt` beside it), with the notices of the code it bundles (`mermaid-THIRD-PARTY-NOTICES.txt` beside it, from the package) |
| `Sources/WriteMDKit/Resources/emoji.txt` | https://github.com/github/gemoji, `db/emoji.json` at tag v4.1.0, made one line per name: the shortcode, a space and its emoji (1,913 names, the Unicode emoji only, not GitHub's own pictures) | 4.1.0 | MIT (`gemoji-LICENSE.txt` beside it) |
| `Sources/WriteMDKit/Resources/katex/` | https://github.com/KaTeX/KaTeX, the npm package `katex` 0.19.1 (sha512 integrity checked): `dist/katex.min.js`, `dist/katex.min.css` and the 20 `.woff2` files of `dist/fonts`, unchanged; the `.woff` and `.ttf` copies of the fonts are not carried | 0.19.1 | MIT (`katex-LICENSE.txt` beside it) |

Changes made to the copied files are marked `Write.md:` in them, and are in this repository's history.
