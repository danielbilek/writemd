# Proof: HTML export and rich copy (feature/html-export)

Written by `HTMLProofTests` (`WRITEMD_PROOF_DIR=... swift test --filter HTMLProofTests`), from real windows that are never put on screen, at two pixels to a point.

1. `1-window-and-html.png`: a document in a dark profile, and its File > Export as HTML page drawn by WebKit.
2. `2-whole-page.png`: the whole exported page.
3. `3-rich-copy-pasted.png`: Edit > Copy as Rich Text, its RTFD as a Mac app sets it, and its HTML as a web editor shows it.
4. `4-preview-selection-as-html.png`: a selection in the preview, and what Edit > Copy as HTML put on the pasteboard.
5. `html-export.gif`: the three, 1.5 s each.
