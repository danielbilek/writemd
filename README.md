# Proof: Find and Replace (PR #3)

Pictures for pull request #3, made by `Tests/WriteMDKitTests/FindProofTests.swift` with `WRITEMD_PROOF_DIR` set. The windows are real Write.md windows that were never put on screen, drawn at two pixels to a point.

- `1-find.png`: the find bar open, "cat" found 5 times, the count in the field.
- `2-replace.png`: one Replace done, 4 matches left.
- `3-replace-all.png`: after Replace All, 4 more replaced, none left.
- `4-undo-replace-all.png`: one undo takes back all of Replace All; the single Replace before it stays.
- `5-undo-replace.png`: a second undo, the text as it was.
- `6-light.png`, `7-picture.png`: the bar in a light profile and over a background picture.
- `8-menu.png`: the Edit > Find items and their shortcuts.
- `find-replace-undo.gif`: find, Replace All, undo, 1.5 seconds a picture.

The marks on the matches are drawn by the editor's own search marking, for the ranges AppKit's finder found. The system draws its own marks in a separate overlay window, which is not drawn when the window under it is not on screen.
