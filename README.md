# Proof: Find and Replace (PR #3)

Pictures for pull request #3, made by `Tests/WriteMDKitTests/FindProofTests.swift` with `WRITEMD_PROOF_DIR` set. The windows are real Write.md windows that were never put on screen, drawn at two pixels to a point. The marks on the matches are the find panel's own, drawn in the text.

- `1-find.png`: the panel open, "cat" found 5 times, the first one solid.
- `2-replace.png`: one Replace done, on to the next, 4 left.
- `3-replace-all.png`: after Replace All, none left.
- `4-undo-replace-all.png`: one undo takes back all of Replace All; the single Replace before it stays.
- `5-undo-replace.png`: a second undo, the text as it was.
- `6-regex.png`, `7-regex-replaced.png`: a regular expression with two groups, and Replace All with `the $2 $1`.
- `8-light.png`, `9-picture.png`: the panel in a light profile and over a background picture.
- `10-menu.png`: the Edit > Find items and their shortcuts.
- `find-replace-undo.gif`: find, Replace, Replace All, undo, 1.5 seconds a picture.
