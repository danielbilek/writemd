<p align="center">
  <img src="assets/brand/write-md-icon.png" width="128" height="128" alt="Write.md app icon">
</p>

<h1 align="center">Write.md</h1>

<p align="center">
  <strong>Your words. Your space.</strong>
</p>

<p align="center">
  A free, open-source, native Markdown editor for macOS that you can shape around the way you like to write.
</p>

<p align="center">
  <a href="https://writemd.app/">Website</a> ·
  <a href="https://github.com/danielbilek/writemd/releases/latest">Download</a> ·
  <a href="https://github.com/danielbilek/writemd/issues">Issues</a>
</p>

<p align="center">
  <img alt="macOS" src="https://img.shields.io/badge/macOS-Apple%20silicon-1c1c1e?style=flat-square&logo=apple&logoColor=white">
  <img alt="License: Apache 2.0" src="https://img.shields.io/badge/license-Apache%202.0-696fe8?style=flat-square">
  <img alt="No telemetry" src="https://img.shields.io/badge/telemetry-none-30a46c?style=flat-square">
</p>

![A customized Write.md editor](https://writemd.app/screenshots/rice-01.webp)

Write.md is a focused desktop editor for ordinary Markdown files. It starts with a clean macOS glass appearance, then gives you control over the writing environment without changing the document underneath.

## Native, and small

Since version 2.0.1, Write.md is a native macOS app written in Swift (AppKit and SwiftUI). It no longer bundles a browser engine, and there is no runtime to install. Your files, profiles and shortcuts work as before.

| | 1.0.1 (Electron) | 2.3.0 (native) |
| --- | --- | --- |
| Installed app | 317 MB | 10.3 MB |
| Download (DMG) | 126 MB | 4.2 MB |
| Update download | 125 MB | 3.6 MB |

Already using Write.md? It updates itself in place as usual. Your settings, appearance profiles and recent files carry over untouched.

## Make it yours

Create and save appearance profiles for different moods, projects, or times of day. Press `⌘,` to open Settings, a standard macOS window with four tabs. Every change shows live in your open windows and is saved to the current profile.

- **General:** Vim mode, spell checking, the view (editor, split or preview), and access for AI agents.
- **Appearance:** create, rename, duplicate and delete profiles; System, Light or Dark; one unified surface or separate regions; opacity; a background picture with an optional blur; glass or clear backdrop; window border colour and width.
- **Colours:** text, background (plus header and footer in Regions layout) and accent. Eight more (headings, links, Markdown marks, code background, selection, cursor, file name, status bar text) stay automatic until you pick one, and each can be reset to automatic.
- **Typography:** eight font presets or any font installed on your Mac, font size, line height and content width.

Backgrounds can be an image, a GIF or a video. For a busy picture or GIF, the picture blur slider (0 to 40) keeps text readable. The small text the app colours itself, such as the file name, word count and Vim badge, is chosen to stay readable against what is actually behind it, including the picture. Colours you pick yourself are used exactly as picked.

Write.md does not ship a catalog of premade themes. The examples below were built with the same appearance controls available in the app.

<table>
  <tr>
    <td><img src="https://writemd.app/screenshots/rice-01.webp" alt="Write.md custom appearance profile 1"></td>
    <td><img src="https://writemd.app/screenshots/rice-02.webp" alt="Write.md custom appearance profile 2"></td>
  </tr>
  <tr>
    <td><img src="https://writemd.app/screenshots/rice-03.webp" alt="Write.md custom appearance profile 3"></td>
    <td><img src="https://writemd.app/screenshots/rice-04.webp" alt="Write.md custom appearance profile 4"></td>
  </tr>
</table>

## Small tools, only when you want them

- **Optional Vim mode:** Modal editing without opening an IDE.
- **Optional local spelling check:** Spelling by macOS, in the languages your Mac has for spelling. Each paragraph is checked in its own language, or pick one language for a document in the status bar; Write.md remembers it for that file. It skips web addresses, link targets and code. No AI service or account.
- **Three views:** Write in the unified editor, open a rendered preview, or use split view. Editor and preview share the same text column, so nothing jumps when you switch.
- **Sidebar with an outline, your files, a search and a review:** The sidebar at the left has four views, switched at its top. **View → Show Outline** lists the document's headings; a click takes the text there. **View → Show Files** (`⌃⌘E`) shows a folder as a tree: the one you open with **File → Open Folder…**, or the folder of the file in front. Folders open one at a time, the current file is marked, and files with unsaved changes have a dot. Click a file to open it in a new tab of the window (`⌘`-click or **Open in New Window** for a window of its own), and right-click for **New File**, **New Folder**, **Rename**, **Move to Trash**, **Reveal in Finder** and **Copy Path**. The tree follows the disk, dragging a file into the text links it, and dragging a file or folder onto a folder moves it there, like Finder: its open windows follow it, a document's pictures folder moves with it, and a name that is taken asks before anything is replaced. **Edit → Find → Find in Folder…** (`⇧⌘F`) searches the Markdown and text files of that folder, open documents as they are in the editor: results come in by file as they are found, each line with its match marked, with match case and regular expressions as in the find panel. `↑` and `↓` choose a result and `Return` or a click opens it with the match selected and the find panel carrying the search, so `⌘G` goes on in that file. The results follow your edits and the disk. **View → Show Review** (`⌃⌘R`) lists the edits an agent suggested, to accept or dismiss (see [Agents](#agents-if-you-invite-them)).
- **Focus and typewriter modes:** View > Focus Mode dims everything but the paragraph, list item, quote, table or code block you are in. View > Typewriter Mode keeps the line you are typing on in the middle of the window. Both are for every window and are remembered.
- **Mermaid diagrams:** A code block marked `mermaid` shows as its diagram in the preview (flowcharts, sequence, class, state, Gantt, pie and the rest Mermaid draws), in the colours of your profile. It is drawn again as you type, and a mistake shows the code with what Mermaid said under it. Exported HTML has the diagram as SVG, and PDFs and rich-text copies have it as a picture. Mermaid is part of the app and works offline.
- **Tidy Markdown:** A long list item or quote wraps under its own text, not under the dash, and a fenced code block reads as one even block.
- **Useful status details:** The file name sits in the strip at the top of the window, with a dot while there are unsaved changes. The status bar shows word count, reading time, spelling issue count, and Vim mode.
- **Normal local files:** Open and save `.md`, `.markdown`, and `.txt` files on your Mac, with autosave for files already saved, recent files, and multiple windows. Drop a Markdown file onto a window to open it. **File → Quick Open…** (`⇧⌘O`) lists your recent files and those around the document (its folder, the folders just above it, or the whole open folder), the newest first, with the ones already open marked.
- **Window tabs:** `⌘T` opens a new tab. A file opened from the sidebar's Files view or from Quick Open opens as a new tab of the window in front, whatever the Mac's setting; `⌘O`, Open Recent and Finder follow the Mac's setting (System Settings → Desktop & Dock), and ⌘-click or **Open in New Window** always opens a window of its own. The tabs sit in the strip at the top, beside the window's buttons, in your profile's colours: click one to show it, drag it to move it or out of the window to make it a window of its own, close it with its × or the middle button. With many tabs they narrow and then scroll. Tabs come back together at the next launch, and `⇧⌘T` puts a closed tab back where it was.
- **Paste and drop pictures:** Paste a screenshot or a copied picture with `⌘V`, or drop pictures onto the editor or the preview. They are kept in a folder beside the document (`notes.md` keeps them in `notes.assets/`) and linked by a relative path, so the preview shows them at once. A picture already in the document's folder is linked where it is.
- **Math:** `$x^2$` in a line and `$$ … $$` as a block are drawn as formulas in the preview, by KaTeX, which the app carries: nothing is fetched. Prices such as "$5 and $10", `\$`, and anything in code stay text, and a formula with a mistake is shown as you wrote it, with the mistake in its tool tip. Export as HTML, Export as PDF, Print and both copies keep the formulas.
- **Share it as a page:** **File → Export as HTML** writes one self-contained `.html` file in a clean print look, pictures included, no scripts. **Edit → Copy as Rich Text** (`⌥⇧⌘C`) pastes headings, lists, links, code and pictures into Mail, Pages, Notes or Google Docs; **Copy as HTML** (`⌃⌘C`) gives the HTML source. Both copy the selection, or the whole document when nothing is selected. Plain `⌘C` still copies Markdown.
- **Optional agent access:** Let an AI agent on your Mac edit your open document or build you a profile. See below.

<table>
  <tr>
    <td><img src="https://writemd.app/screenshots/vim.webp" alt="Write.md with Vim mode enabled"></td>
    <td><img src="https://writemd.app/screenshots/correction.webp" alt="Write.md marking a misspelled word"></td>
  </tr>
</table>

## Agents, if you invite them

Write.md has a built-in [Model Context Protocol](https://modelcontextprotocol.io/) (MCP) server, so an AI agent running on the same Mac, such as Claude Code or Codex, can work with the app while you write. Ask it to fix the slips in the post you have open, or to build a profile from your website's colours, and watch it happen in the window.

It is off until you turn it on in **Settings → General → Allow agents (MCP)**. Under that switch, **Connect an agent** gives a ready-to-copy setup as a plain command, a JSON `mcpServers` block, a `claude mcp add` line for Claude Code, or a `config.toml` block for Codex. The agent starts the app's own program with `--mcp`:

```bash
"/Applications/Write.md.app/Contents/MacOS/Write.md" --mcp
```

There is nothing extra to install. While an agent is connected, the status bar shows the word `agent`.

What an agent can do (14 tools):

- **Documents:** `list_documents`, `read_document` (the text as it is in the editor, plus the selection and cursor), `edit_document` (replace a piece of text), `write_document` (replace all of it).
- **Suggestions:** `suggest_edit` proposes a change without making it, with a short note; `list_suggestions` says which ones you accepted, dismissed or changed since; `withdraw_suggestion` takes one back.
- **History:** `list_history` gives what agents changed in a document before, newest first.
- **Profiles:** `list_profiles`, `get_profile`, `create_profile`, `update_profile`, `activate_profile`, `list_fonts`.
- **Looking:** `look_at_window` returns a picture of the window, so an agent can judge a profile it made and improve it.

Ask an agent to review an article and it can suggest instead of edit. Each suggestion shows in the text: the old words struck through in red and the new ones in green after them, under a dotted line, with the agent's name and note in a popover when you click it. **View → Show Review** (`⌃⌘R`), or a click on `● 3 suggestions` in the status bar, lists them as cards in the sidebar with **Accept all** and **Dismiss all**. On a chosen card or in the popover, `⌘↩` accepts and `⌫` dismisses; **Edit → Next Suggestion** (`⌥⌘]`) and **Previous Suggestion** (`⌥⌘[`) step through them. Accepting is one undo step, and undoing it brings the suggestion back. If you change the text a suggestion was about, it turns outdated and can only be dismissed. Suggestions are never part of the file or the word count, and they are gone when the document closes.

The Review view's **History** lists what agents changed in the document, newest first: each edit, each whole text written (with how many paragraphs came and went, and **Show** for the lines), and each suggestion accepted, dismissed, withdrawn or outdated, with the time and the agent's name. Click one to select its text in the editor, or to learn it is no longer there. **Revert** on an edit, a whole text or an accepted suggestion puts the old text back where the agent's text still is (for a whole text, the parts still there), as one undo step, and marks the entry reverted; once you have changed that text, Revert is off with "Text changed since". Your own typing and undo are not in it. It is kept for each file on this Mac, in Write.md's settings folder, the last 200 changes, and it follows the file when you rename or move it in the Files view or save it under another name; an untitled text keeps its history until its first save. **Clear History…** removes it.

What keeps it in check:

- Every agent edit is one undo step. `⌘Z` takes it back, and so does `u` in Vim mode. Edits go through the editor like typing, so a saved file is autosaved as usual.
- Agents only work with documents that are already open. They cannot open files and cannot delete profiles.
- Bad values are refused with a reason: an invalid colour, a font that is not installed, a picture file that does not exist.
- No network port is opened. The agent's process talks to the running app through a private socket file in the app's own folder, which only your macOS account can open.

## Download

Download the latest signed and notarized release from the [GitHub Releases page](https://github.com/danielbilek/writemd/releases/latest), or use the direct download on [writemd.app](https://writemd.app/).

Requires an **Apple silicon Mac** with **macOS 14** or later.

1. Download the DMG.
2. Open it and drag Write.md into Applications.
3. Open a Markdown file and write.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| New window | `⌘N` |
| New tab | `⌘T` |
| Show next tab | `⌃⇥` |
| Show previous tab | `⌃⇧⇥` |
| Show all tabs | `⇧⌘\` |
| Open file | `⌘O` |
| Open folder | none |
| Quick open | `⇧⌘O` |
| Close window or tab | `⌘W` |
| Reopen closed file or tab | `⇧⌘T` |
| Save | `⌘S` |
| Save as | `⇧⌘S` |
| Page setup | `⇧⌘P` |
| Print | `⌘P` |
| Copy as rich text | `⌥⇧⌘C` |
| Copy as HTML | `⌃⌘C` |
| Settings | `⌘,` |
| Quit and keep windows (or close them, when the Mac keeps them) | `⌥⌘Q` |
| Toggle split view | `⌘/` |
| Toggle preview | `⌥⌘P` |
| Toggle Vim mode | `⇧⌘V` |
| Spelling on or off | `⇧⌘C` |
| Show or hide the outline | `⌃⌘O` |
| Show or hide the files of the folder | `⌃⌘E` |
| Search in the folder (again to hide the sidebar) | `⇧⌘F` |
| Show or hide an agent's suggestions to review | `⌃⌘R` |
| Next or previous suggestion | `⌥⌘]` or `⌥⌘[` |
| Accept or dismiss the chosen suggestion (card or popover) | `⌘↩` or `⌫` |
| Focus mode | `⌃⌘J` |
| Typewriter mode | `⌃⌘T` |
| Zoom in | `⌘+` or `⌘=` |
| Zoom out | `⌘−` |
| Actual size | `⌘0` |
| Find | `⌘F` |
| Find and replace | `⌥⌘F` |
| Find next | `⌘G` |
| Find previous | `⇧⌘G` |
| Use selection for find | `⌘E` |
| Jump to selection | `⌘J` |
| Bold | `⌘B` |
| Italic | `⌘I` |
| Strikethrough | `⇧⌘X` |
| Inline code | `⇧⌘K` |
| Link | `⌘K` |

## Privacy and ownership

- No account
- No telemetry
- No analytics
- No AI writing service
- Local Markdown files
- Apache 2.0 licensed source

The app contacts GitHub Releases to check for updates, and your document content is not sent with that request. The preview also loads images from `https` links when a document contains them. Mermaid diagrams are drawn by the copy of Mermaid inside the app, which fetches nothing. Nothing else goes over the network.

Agent access is off unless you turn it on. If you allow agents and connect one, that agent can read the documents you have open, and what it reads goes to that agent's AI provider under that provider's terms. Write.md itself still sends nothing.

## Development

Write.md is a native macOS app written in Swift with AppKit and SwiftUI. It needs Xcode 26 or later; there is nothing else to install.

```bash
make        # List the commands
make dev    # Build the dev version, close the open one, open the new one
make test   # Run all tests; their windows are never shown
```

The dev version is built as "Write.md Native.app" in `build/`, with settings of its own, so you can try it beside an installed Write.md.

The app's version is the one line of `VERSION`. What changed in each version is in [`CHANGELOG.md`](CHANGELOG.md): its section for a version becomes that version's release page, and a version without a section is not built.

Signed and notarized releases are produced by the manual `Release macOS` GitHub Actions workflow, which runs `scripts/build-release.sh`.

Write.md was an Electron app up to version 1.0.1, and that source is at the tag `v1.0.1`. The native app reads the same settings file and uses the same release files, so an installed 1.0.1 updates itself to it.

Vim mode is a Swift port of CodeMirror's Vim mode, the engine the Electron app used.

Source copied into this repository, and its licences, are listed in [`Vendor-Licenses`](Vendor-Licenses/README.md).

## Contributing

Issues and pull requests are welcome. Write.md is independently built and solo-maintained, so focused reports and small, well-explained changes are especially helpful.

## License

Write.md is available under the [Apache License 2.0](LICENSE).

---

Built by [Daniel Bilek](https://danielbilek.me/).
