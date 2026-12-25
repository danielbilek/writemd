# Changelog

What changed in each version of Write.md, newest first. The release workflow puts a version's section on its GitHub
release page, and refuses to build a version that has no section here.

## 2.5.0

### New

- **Suggestions from agents.** An agent connected over MCP can propose an edit instead of making it. The old words show struck through and the new words beside them, right in the text, with the agent's note. Accept or dismiss each one in the text, or go through them all in the new Review sidebar (`⌃⌘R`), with Accept all and Dismiss all. `⌥⌘]` and `⌥⌘[` move between suggestions. Nothing changes in the file until you accept, and an accept is one undo step.
- **A history of what agents changed.** Review's History lists every change an agent made to the document, newest first: its edits, whole texts it wrote, and the suggestions you accepted or dismissed. Click an entry to find its text, or press Revert to put the old text back. Revert only changes the agent's own text in its own place, and `⌘Z` brings the agent's text back. The history is kept per file on this Mac, never beside the document, and Clear History removes it.
- New tools for agents: `suggest_edit`, `list_suggestions`, `withdraw_suggestion` and `list_history`.

### Better

- The sidebar's four views look alike: one header row with the view's name and its controls, and the same short message when there is nothing to show. Search has its own header now.

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

## 2.4.1

### Better

- Diagrams are filled in your profile's colours, light or dark, with words that stay readable on them. Before, every box had Mermaid's own lavender fill.

### Fixed

- In the preview and in exports, the line after a `$$` formula no longer starts with an extra space.

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

## 2.4.0

### New

- **Math.** Write `$x^2$` in a line or a `$$ … $$` block, and the preview shows the formula. Prices like $5 stay text, and `\$` is a plain dollar. A formula Write.md cannot read shows as written, with the reason, and the rest of the page is unchanged. The editor and the outline know where math is, so a line inside a formula is never a heading, and spelling leaves formulas alone.
- **Mermaid diagrams.** A code block marked `mermaid` shows as a diagram in the preview, in your profile's colours, light or dark. Flowcharts, sequence, class, state and gantt diagrams, pie charts and the rest of what Mermaid draws. A diagram with a mistake shows its code and the reason.
- Formulas and diagrams print, export to PDF and HTML, and copy as rich text. Exported pages stay free of scripts.

### Better

- Math and diagrams are drawn by KaTeX and Mermaid inside the app, so they work offline and nothing is fetched. They load only when a document uses them.
- The spelling toggle in the menu is called Toggle Spelling (still `⇧⌘C`).

### Fixed

- In the preview, a code block at the very end of a document lost the space under its last line.

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

New here? The download is `Write.md-2.4.0-arm64.dmg`, for macOS 14 or later on Apple silicon.

## 2.3.0

### New

- **Find and Replace.** `⌘F` opens Write.md's own find panel, `⌥⌘F` adds Replace. Match case, regular expressions with `$1`, and every match marked in the text. Works with and without Vim mode.
- **Window tabs.** `⌘T` opens a tab. Tabs sit in the strip at the top in your profile's colours: drag to reorder, or out of the window to make it a window of its own. `⇧⌘T` reopens a closed file or tab, and the windows you had open come back at launch.
- **Sidebar.** Three views at the left of the window:
  - the **Outline** of the document's headings (`⌃⌘O`);
  - your **Files** (`⌃⌘E`, or **File → Open Folder…**): a folder as a tree, with New File, New Folder, Rename and Move to Trash, and dragging to move a file or folder like Finder;
  - **Search in the folder** (`⇧⌘F`), with results by file as they are found.
- **Quick Open** (`⇧⌘O`) finds a recent file or one near the document as you type. Files already open are marked.
- **Format menu.** Bold `⌘B`, italic `⌘I`, strikethrough `⇧⌘X`, inline code `⇧⌘K` and link `⌘K`. Brackets and quotes typed over a selection wrap it.
- **Pictures.** Paste or drop a picture and it is saved in a folder beside the document (`notes.assets`) and linked. The preview shows pictures by their relative paths.
- **More Markdown in the preview.** Front matter, footnotes, callouts, `==highlight==`, `[toc]`, emoji shortcodes, safe HTML, clickable task boxes, and headings 4 to 6 with a look of their own.
- **Print and export.** Print (`⌘P`), Page Setup (`⇧⌘P`) and Export as PDF in a clean print look. Export as HTML writes one self-contained page. Copy as Rich Text (`⌥⇧⌘C`) and Copy as HTML (`⌃⌘C`) for Mail, Pages, Notes or Google Docs.
- **Focus Mode** (`⌃⌘J`) dims everything but the paragraph you are in. **Typewriter Mode** (`⌃⌘T`) keeps the line you type on in the middle.
- **Text zoom.** `⌘+`, `⌘−` and `⌘0` in every window, pictures in the preview included.
- **Quit and Keep Windows.** Hold Option in the Write.md menu, or press `⌥⌘Q`.

### Better

- Write.md asks before closing a window or quitting with unsaved changes, and an untitled text is kept as a draft that comes back after a crash.
- `⌘W` and File → Close close the window or tab in front.
- `⌘O`, Open Recent and Finder open a file in a window of its own, or in the empty window in front.
- Toggle Preview moved to `⌥⌘P`, so `⌘P` can print.
- Drop a Markdown file onto a window to open it.
- Export, Print, Copy as Rich Text and Save As of a long document no longer hold the window while they work.

### Fixed

- Spelling marks from another file could stay after a profile change.
- The outline listed a few lines as headings that the preview did not.

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

New here? The download is `Write.md-2.3.0-arm64.dmg`, for macOS 14 or later on Apple silicon.

## 2.2.0

### New

- **Spelling in your languages.** Spelling is checked by macOS, in the languages your Mac has for spelling. Each paragraph is checked in its own language, so Czech and English can sit in one document. To use one language for a document, click the language next to the issue count in the status bar. Write.md remembers it for that file.
- **Learn a word.** Click a marked word, then Learn, to add it to your Mac's dictionary. Other Mac apps use it too.

### Better

- Write.md uses much less memory. Opening a file used to reach about 190 MB for a moment, and switching to a blurred background picture about 290 MB. Both now stay under 90 MB. Closing Settings gives back its memory.
- Typing in very large files is quick again. A letter typed in a 5 MB file took about half a second, and now takes under 30 ms.
- The spelling popup is sharp, and each action is on its own line, written out in full. "Ignore rule" is now "Hide spelling marks in this window".

### Changed

- English suggestions come from macOS, so some differ from 2.1.

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

New here? The download is `Write.md-2.2.0-arm64.dmg`, for macOS 14 or later on Apple silicon.

## 2.1.1

### Better

- In the preview, a task in a bullet list shows its checkbox where the bullet was, not a bullet and a checkbox side by side. A numbered task keeps its number.
- The General tab of Settings is as tall as what is in it, and grows and shrinks with it. The empty space under "Connect an agent" is gone.

### Fixed

- The status bar said "1 issues" for a single misspelled word. It says "1 issue".

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

## 2.1.0

### New

- **Agents (MCP).** An AI agent on your Mac can read and edit the document you have open and build appearance profiles. It is off by default: turn it on in Settings, General, "Allow agents (MCP)", then copy the setup for your agent from "Connect an agent". Every agent edit is one Cmd+Z, agents only work with documents that are already open, and no network port is opened. A connected agent can read your open documents, and what it reads goes to that agent's AI provider. Write.md itself still sends nothing.
- **Settings window.** Cmd+, opens a macOS Settings window with four tabs: General, Appearance, Colours and Typography. It replaces the floating appearance panel.
- **Colours tab.** Eight more colours you can set yourself: headings, links, Markdown marks, code background, selection, cursor, file name and status bar text. Each stays automatic until you pick one, and can be reset.
- **Picture blur.** A slider to blur a background picture or GIF, so text stays readable over a busy one.

### Better

- The small text the app colours itself (file name, word count, status) stays readable over any background picture.
- A long list item or quote wraps under its own text.
- A fenced code block is one even block.
- The spelling check ignores web addresses, link targets and code.
- The file name sits at the top of the window, with a dot while there are unsaved changes.
- Editor and preview use the same text column, so text does not jump when you switch.
- The window border follows the window's rounded corners, and the three window buttons sit centred in the top strip.
- The spelling popup stays inside the window.
- Narrow windows give more of their width to the text.

### Updating

Existing installs update themselves. Settings, profiles and recent files carry over.

New here? The download is `Write.md-2.1.0-arm64.dmg`, for macOS 14 or later on Apple silicon.

## 2.0.1

### Write.md is now a native macOS app

Write.md has been rewritten in Swift. It no longer bundles a browser engine. Your files, profiles and shortcuts work as before, and existing installs update in place.

| | 1.0.1 (Electron) | 2.0.1 (native) |
|---|---|---|
| Installed app | 317 MB | 5.5 MB |
| Download (DMG) | 126 MB | 2.2 MB |
| Update download | 125 MB | 1.7 MB |

### Changed

- Corrections are spelling only (US English, checked on your Mac).
- Requires macOS 14 or later on Apple silicon.

### Fixed

- 2.0.0 could close itself when a text was checked for spelling. 2.0.0 was withdrawn, and 2.0.1 replaces it.

## Earlier versions

1.0.1 and before were built on Electron. Their release pages are on
[GitHub](https://github.com/danielbilek/writemd/releases).
