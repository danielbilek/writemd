# Proof: dragging a tab out

Pictures for the pull request "fix(window): dragging a tab out in full screen, onto another display, and small click
jitter", drawn by `TabDragOutProofTests.swift` (written only when `WRITEMD_PROOF_DIR` is set) from real windows that were
never put on screen, two pixels to a point. The window pictures are the window's content without its three buttons,
which full screen does not have.

- `1-drag-out.png`: a tab dragged down out of the strip: it fades in its place; let go, it is a window of its own.
- `2-drag-out-in-full-screen.png`: the same drag in full screen: the tab stays a tab, in its place and not faded, and
  the tabs start at the strip's left.
- `drag-out-normal-and-full-screen.gif`: the two in turn, 1.5 s each.
- `3-drop-on-second-display.png`: a tab let go near the top of a second display: before (red), the window went back to
  the first display; now (green), it opens on the second, wholly inside the part windows go in.
