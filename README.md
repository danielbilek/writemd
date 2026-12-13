<p align="center">
  <img src="assets/brand/write-md-icon.png" width="128" height="128" alt="Write.md app icon">
</p>

<h1 align="center">Write.md</h1>

<p align="center">
  <strong>Your words. Your space.</strong>
</p>

<p align="center">
  A free, open-source Markdown editor for macOS that you can shape around the way you like to write.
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

## Make it yours

Create and save appearance profiles for different moods, projects, or times of day. You can adjust:

- Fonts, font size, line height, and content width
- Text, background, accent, header, footer, and border colors
- Window opacity, glass effects, and visible borders
- Unified or separated window regions
- Image and video backgrounds
- Reusable profiles you name and switch yourself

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
- **Optional local corrections:** US English spelling and basic style suggestions. No AI service or account.
- **Three views:** Write in the unified editor, open a rendered preview, or use split view.
- **Useful status details:** File name, word count, reading time, correction count, and Vim mode.
- **Normal local files:** Open and save `.md`, `.markdown`, and `.txt` files on your Mac.

<table>
  <tr>
    <td><img src="https://writemd.app/screenshots/vim.webp" alt="Write.md with Vim mode enabled"></td>
    <td><img src="https://writemd.app/screenshots/correction.webp" alt="Write.md showing a local correction"></td>
  </tr>
</table>

## Download

Download the latest signed and notarized release from the [GitHub Releases page](https://github.com/danielbilek/writemd/releases/latest), or use the direct download on [writemd.app](https://writemd.app/).

Current public builds support **Apple silicon Macs**.

1. Download the DMG.
2. Open it and drag Write.md into Applications.
3. Open a Markdown file and write.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| New window | `⌘N` |
| Open file | `⌘O` |
| Save | `⌘S` |
| Save as | `⌘⇧S` |
| Appearance | `⌘,` |
| Toggle split view | `⌘/` |
| Toggle preview | `⌘P` |
| Toggle Vim mode | `⌘⇧V` |
| Toggle corrections | `⌘⇧C` |

## Privacy and ownership

- No account
- No telemetry
- No analytics
- No AI writing service
- Local Markdown files
- Apache 2.0 licensed source

Packaged builds can contact GitHub Releases to check for app updates. Your document content is not sent with that request.

## Development

Write.md is a native macOS app written in Swift with AppKit and SwiftUI. It needs Xcode 26 or later; there is nothing else to install.

```bash
swift test --no-parallel   # Run the tests; their windows are never shown
scripts/build-app.sh       # Build "Write.md Native.app" in build/, to try beside an installed Write.md
```

The app's version is the one line of `VERSION`.

Signed and notarized releases are produced by the manual `Release macOS` GitHub Actions workflow, which runs `scripts/build-release.sh`.

Write.md was an Electron app up to version 1.0.1; that source is at the tag `v1.0.1`. The native app reads the same settings file and the same release files, so that an installed 1.0.1 updates itself to it.

Source copied into this repository, and its licences, are listed in [`Vendor-Licenses`](Vendor-Licenses/README.md).

## Contributing

Issues and pull requests are welcome. Write.md is independently built and solo-maintained, so focused reports and small, well-explained changes are especially helpful.

## License

Write.md is available under the [Apache License 2.0](LICENSE).

---

Built by [Daniel Bilek](https://danielbilek.me/) with [Jean2](https://jean2.ai/).
