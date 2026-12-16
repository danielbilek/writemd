# Proof: preview fixes (feature/preview-fixes)

Pictures for the pull request from `feature/preview-fixes`, made by `Tests/WriteMDKitTests/PreviewProofTests.swift` with `WRITEMD_PROOF_DIR` set. The windows are real Write.md windows that were never put on screen, drawn at two pixels to a point. The `before-` pictures are the same test run on main (d9f822d).

- `before-1-relative-pictures.png`: main. Three pictures written with relative paths show only their words, faint.
- `1-relative-pictures.png`: this branch. `route.png`, `./images/packing.png` and `../shared/logo.png` are read from the document's folder.
- `2-tasks-before-click.png`: a task list, side by side.
- `3-tasks-after-click.png`: a click on the first box in the preview: `[ ]` is `[x]` in the editor, and the title shows the unsaved dot.
- `4-tasks-clicked-again.png`: a second click, unticked again.
- `task-box.gif`: the three above, 1.5 seconds a picture.
- `before-5-headings-dark.png`: main. Headings 4 to 6 look like body text in the editor, and alike in the preview.
- `5-headings-dark.png`, `6-headings-light.png`: this branch. Headings 1 to 6 in the editor and the preview, in a dark and a light profile.
