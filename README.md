# Proof: a Files view of the open folder in the sidebar

Pictures for the pull request `feat(window): a Files view of the open folder in the sidebar` (item 17, design A).
Real windows made by the app and never put on screen, drawn by `FilesProofTests` and `TabsProofTests` (run only
with `WRITEMD_PROOF_DIR` set) two pixels to a point. The context menu and the File and View menus are drawn from
their items, as the earlier proofs draw them; the Trash question's sheet is not drawn.

| File | What it shows |
| --- | --- |
| `before-1-outline-dark.png` | main, before: the outline sidebar |
| `1-outline-dark.png` | the sidebar on Outline, with the switch at its top |
| `2-files-dark.png` | the sidebar on Files, dark profile: Travel open at Lisbon, `Lisbon.assets` dimmed, a dot on Packing.md (unsaved in another window), Ideas.md marked as the current file |
| `3-files-light.png` | the same, light profile |
| `4-files-picture.png` | the same, see-through over a background picture |
| `switch-and-open.gif` | Files, the switch to Outline, back to Files, then Budget.md opened from the tree, in a tab of the window after the one in front (1.5 s a picture) |
| `8-switch-4-budget-opened.png` | the last picture of the loop: Budget.md in a tab of the window, its row marked |
| `9-rename.png` | Inbox.md being renamed in its row, the name selected without its extension; Budget.md in a second tab |
| `10-context-menu.png` | the context menu of a file |
| `11-deep-tree.png` | a tree five folders deep, every folder open |
| `12-view-menu.png` | the View menu, with the sidebar on Files |
| `13-file-menu.png` | the File menu, with Open Folder… |

## The tabs in the strip

Every tab has a slot at its left that is always kept: the dot of a text with unsaved changes, or, while the
pointer is on the tab, the × that closes it. The name never moves.

| File | What it shows |
| --- | --- |
| `tabs/01-one-tab.png` | one tab: the file's name in a pill, as before |
| `tabs/02-two-tabs-dark.png` | two tabs, dark profile |
| `tabs/03-five-tabs-unsaved-and-hover-dark.png` | five tabs: Standup.md under the pointer, its × in the slot; Budget 2027.md unsaved, its dot in the slot |
| `tabs/04-five-tabs-light.png` | the same, light profile |
| `tabs/05-twelve-tabs-same-names-light.png` | twelve tabs narrowed, files of the same name told apart by their folder |
| `tabs/06-thirty-tabs-narrow-dark.png`, `tabs/07-sixty-tabs-narrow-dark.png` | 30 and 60 tabs in a narrow window, scrolled |
| `tabs/08-sixty-tabs-wide-dark.png` | 60 tabs in a wide window |
| `tabs/09-five-tabs-picture.png` | five tabs see-through over a background picture |
| `tabs/10-five-tabs-header-colour.png` | five tabs in a profile with a header colour of its own |
| `tabs/11-menus.png` | the Window and File menus with their items for tabs |
| `tabs/12-choose-1.png` to `tabs/12-choose-4.png`, `tabs/tabs-chosen-in-turn.gif` | tabs chosen in turn |
| `tabs/13-tab-dragged-out.png` | a tab dragged out of the strip |
| `tabs/14-pill-normal-dark.png` | three tabs, the pointer off them: nothing in the slot of a clean tab |
| `tabs/15-pill-hovered-dark.png` | the pointer on Reading list.md: its pill a little lighter, the × in its slot, the name where it was |
| `tabs/16-pill-unsaved-dark.png` | Standup.md with unsaved changes: a dot in its slot, the tab as wide as before |
| `tabs/17-pill-hovered-unsaved-dark.png` | the pointer on the unsaved tab: the × in the dot's place |
| `tabs/18-pill-on-the-close-dark.png` | the pointer on the × itself: a faint round background behind it |
| `tabs/19-pill-unsaved-light.png`, `tabs/20-pill-hovered-unsaved-light.png` | the unsaved tab and the unsaved tab under the pointer, light profile |
| `tabs/21-pill-many-tabs-hovered-dark.png` | 30 tabs in a narrow window, scrolled, the pointer on one of them: nothing moved |
