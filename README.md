# Proof: feature/more-markdown

Pictures for the pull request that adds front matter, footnotes, callouts, highlight, `[toc]`, emoji shortcodes and safe HTML to Write.md's editor and preview.

They are drawn by `Tests/WriteMDKitTests/MoreMarkdownProofTests.swift` with `WRITEMD_PROOF_DIR` set: real windows in the split view, never put on screen, two pixels to a point. Spelling marks are turned off so the pictures show the Markdown.

- `1-` to `7-`: each feature, in a dark profile and a light one.
- `8-footnote-click-*.png` and `footnote-click.gif`: a footnote's number clicked, then its note's arrow.
- `before/`: the same test run on main before this change.
