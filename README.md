# Proof for PR #2, fix/unsaved-text

Pictures made by `Tests/WriteMDKitTests/UnsavedTextProofTests.swift` with `WRITEMD_PROOF_DIR` set: real Write.md windows, never put on screen.

- `1-untitled-text.png`: an untitled window with text typed in.
- `2-close-asks.png`: ⌘W, the question. The alert is the one the app builds, drawn over the window where its sheet sits (a sheet is not attached to a window that is not on screen).
- `3-cancel-keeps-text.png`: Cancel, the window and its text are still there.
- `4-file-written-on-close.png`: a file with a change, closed without a question; the file on disk has the change.
- `5-reopened-after-crash.png`: a new app with the same settings folder reopens the untitled text from its draft.
- `6-file-menu-close.png`: the File menu, with Close on ⌘W.
- `close-cancel.gif`: steps 1 to 3, 1.5 s each, looping.
