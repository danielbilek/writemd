# Proof: the Format menu and typed pairs

Pictures for the pull request from `feature/formatting-autopair`, made by `Tests/WriteMDKitTests/FormattingProofTests.swift` with `WRITEMD_PROOF_DIR` set. The windows are real Write.md windows that were never put on screen, drawn at two pixels to a point. Each change was made by the Format menu's items or by typed keys, as in `FormattingTests.swift`. The selection is grey because the window is not the key window. AppKit draws the blinking caret on a layer of its own that a picture of the window leaves out, so the caret (the blue bar) is drawn on the picture where the text view puts it.

- `1-bold-before.png`, `2-bold-after.png`: "plan" selected, then ⌘B: `**plan**`, the word still selected.
- `3-toggle-off-after.png`: ⌘B again takes the marks off.
- `4-italic-after.png`: then ⌘I: `*plan*`.
- `5-link-before.png`, `6-link-after.png`: "plan" selected with `https://writemd.app/` on the clipboard, then ⌘K: `[plan](https://writemd.app/)`, "plan" still selected.
- `7-pair-before.png`, `8-pair-paren.png`: `(` typed at the end of a line puts in `()` with the caret between.
- `9-pair-quote.png`: `"` typed inside them puts in `""`.
- `10-pair-closed.png`: typing `Friday"` and `)` steps over the closing quote and bracket: `(by "Friday")`.
- `11-star-before.png`, `12-star-after.png`: "today" selected, then `*` typed: `*today*`, still selected.
- `13-format-menu.png`: the Format menu and its shortcuts.
- `14-paren-wrap-before.png`, `15-paren-wrap-after.png`: "today" selected, then `(` typed: `(today)`, still selected. Brackets and quotes wrap a selection as the Markdown marks do.
- `16-list-before.png`, `17-list-after.png`: two list items selected, then ⌘B: each item bold on its own line, the bullets outside the marks.
- `bold-toggle-italic.gif`: a word selected, ⌘B, ⌘B again, ⌘I, 1.5 seconds a picture.
