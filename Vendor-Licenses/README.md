# Copied source

Code and data under `Sources/` and `Tests/` that were copied into this repository, and where they came from.
It is kept as source here and changed as Write.md needs; it is not installed as a package.

| What | From | Version | Licence |
|---|---|---|---|
| `Sources/VimMode`, `Tests/VimModeTests` | https://github.com/kano5266/swift-vim-mode | commit 97f33e48ec389d26fbc10b2f21116e21441c11bc | MIT (`VimMode-LICENSE`), ported from CodeMirror's vim mode, MIT (`VimMode-THIRD-PARTY-NOTICES`) |
| `Sources/WriteMDKit/Resources/highlight.min.js` | https://github.com/highlightjs/highlight.js, built at commit 5697ae5187 with `node tools/build.js -t cdn` and the 37 languages in `CodeHighlighter.languages` | 11.11.1 | BSD-3-Clause (`highlight.js-LICENSE.txt` beside it) |
| `Sources/WriteMDKit/Resources/emoji.txt` | https://github.com/github/gemoji, `db/emoji.json` at tag v4.1.0, made one line per name: the shortcode, a space and its emoji (1,913 names, the Unicode emoji only, not GitHub's own pictures) | 4.1.0 | MIT (`gemoji-LICENSE.txt` beside it) |

Changes made to the copied files are marked `Write.md:` in them, and are in this repository's history.
