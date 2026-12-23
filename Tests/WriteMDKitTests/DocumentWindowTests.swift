import AppKit
import Foundation
import Testing
import VimMode
@testable import WriteMDKit

/// A window nobody sees (it is never put on screen), with settings in a folder of its own.
@MainActor struct DocumentWindowTests {
  let folder: URL
  let store: SettingsStore
  let controller: DocumentWindowController

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    controller = DocumentWindowController(store: store)
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// Timers and the main queue's next turn, which the editor and the autosave wait for.
  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
  }

  @Test func aNewWindowIsAnUntitledEmptyText() {
    #expect(controller.name == "Untitled.md")
    #expect(controller.path == nil)
    #expect(!controller.isDirty)
    #expect(controller.window.title == "Untitled.md — Write.md")
    #expect(controller.statusBar.wordCount == 0)
    #expect(controller.window.minSize == NSSize(width: 500, height: 400))
    #expect(controller.window.frame.size.width == 900)
  }

  @Test func wordsAreCountedAsTheElectronAppCountedThem() {
    #expect(StatusBarView.wordCount(of: "") == 0)
    #expect(StatusBarView.wordCount(of: "   \n ") == 0)
    #expect(StatusBarView.wordCount(of: "one") == 1)
    #expect(StatusBarView.wordCount(of: "  one two\n\nthree ") == 3)
    #expect(StatusBarView.wordCount(of: "# Title **bold**") == 3)
    // the spaces of other scripts, and a word that the pieces the text is read in cut in two
    #expect(StatusBarView.wordCount(of: "a\u{00A0}b\u{2003}c\u{3000}d\u{FEFF}e é\u{1680}ž") == 7)
    let long = String(repeating: "x", count: 65_530) + " " + String(repeating: "y", count: 20) + " z"
    #expect(StatusBarView.wordCount(of: long) == 3)
    #expect(StatusBarView.wordCount(of: String(repeating: "word ", count: 50_000)) == 50_000)
  }

  @Test func openingAFileShowsItAndRemembersIt() async {
    let path = file("note.md", "# Hello\n\nthree more words\n")
    #expect(controller.open(path: path))
    #expect(controller.textView.string == "# Hello\n\nthree more words\n")
    #expect(controller.name == "note.md")
    #expect(controller.window.title == "note.md — Write.md")
    #expect(controller.statusBar.wordCount == 5)
    #expect(!controller.isDirty)
    #expect(store.recentFiles.first?.path == path)
    #expect(controller.textView.undoManager?.canUndo == false)
    #expect(!controller.open(path: folder.appendingPathComponent("missing.md").path))
    #expect(controller.name == "note.md")
  }

  @Test func anEditMakesItDirtyAndASecondLaterItIsSaved() async throws {
    let path = file("auto.md", "start\n")
    controller.open(path: path)
    controller.textView.insertText("more ", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    #expect(controller.isDirty)
    #expect(controller.window.title == "● auto.md — Write.md")
    #expect(controller.headerTitle.isEdited)
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "start\n")
    await settle(1.3)
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "more start\n")
    #expect(!controller.isDirty)
    #expect(controller.window.title == "auto.md — Write.md")
  }

  @Test func undoingBackToTheSavedTextMakesItCleanAgain() async {
    controller.open(path: file("clean.md", "same\n"))
    controller.textView.insertText("x", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    #expect(controller.isDirty)
    controller.textView.insertText("", replacementRange: NSRange(location: 0, length: 1))
    await settle()
    #expect(!controller.isDirty)
    #expect(controller.window.title == "clean.md — Write.md")
  }

  @Test func anUntitledTextIsNeverSavedByItself() async {
    controller.textView.insertText("words here", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    #expect(controller.isDirty)
    #expect(controller.path == nil)
    #expect(controller.statusBar.wordCount == 2)
  }

  @Test func theViewsToggleAsTheElectronAppsDid() {
    #expect(controller.viewMode == .unified)
    controller.toggleSplitView()
    #expect(controller.viewMode == .split)
    #expect(store.settings.viewMode == .split)
    #expect(!controller.previewPane.isHidden)
    controller.togglePreview()          // from split: to the preview alone
    #expect(controller.viewMode == .preview)
    controller.toggleSplitView()        // from the preview: to split
    #expect(controller.viewMode == .split)
    controller.toggleSplitView()
    #expect(controller.viewMode == .unified)
    #expect(controller.previewPane.isHidden)
    controller.togglePreview()
    controller.togglePreview()
    #expect(controller.viewMode == .unified)
  }

  @Test func vimShowsItsModeInTheStatusBar() {
    #expect(controller.statusBar.vim == nil)
    controller.toggleVim()
    #expect(store.settings.vimMode)
    #expect(controller.textView.hasVim)
    #expect(controller.statusBar.vim == .normal)
    controller.window.makeFirstResponder(controller.textView)
    let i = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                             windowNumber: controller.window.windowNumber, context: nil, characters: "i",
                             charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34)!
    controller.textView.keyDown(with: i)
    #expect(controller.statusBar.vim == .insert)
    controller.toggleVim()
    #expect(controller.statusBar.vim == nil)
    #expect(!controller.textView.hasVim)
  }

  @Test func aProfilesLookReachesTheEditor() throws {
    var theme = CustomTheme.dark
    theme.accentColor = "#ff8800"
    theme.fontSize = 20
    theme.contentWidth = 600
    theme.fontFamily = "mono"
    try store.mutate(.activeProfileCustomTheme(theme))
    controller.applyAppearance()
    #expect(controller.textView.theme.fontSize == 20)
    #expect(controller.textView.theme.contentWidth == 600)
    #expect(controller.textView.theme.accent.isSame(as: RGB(hex: "#ff8800")!.color()))
    #expect(controller.palette.theme.accentColor == "#ff8800")
  }

  @Test func aBackgroundPictureIsDecodedForTheWindowNotAtItsFullSize() async throws {
    // a picture as large as a camera's
    let size = NSSize(width: 6000, height: 4000)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 6000, pixelsHigh: 4000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let url = folder.appendingPathComponent("large.png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    #expect(BackgroundMediaView.pixelSize(of: url.path) == CGSize(width: 6000, height: 4000))

    let view = BackgroundMediaView()
    view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
    // 900 by 700 points on a screen of two pixels a point: the picture must cover 1800 by 1400, so its long side is 2100,
    // and a tenth more
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    #expect(view.neededSide(for: CGSize(width: 6000, height: 4000)) == Int((6000 * (700 / 4000.0) * scale * 1.1).rounded(.up)))
    #expect(view.neededSide(for: CGSize(width: 800, height: 600)) == 800)   // never more than the picture has
    view.show(BackgroundMedia(id: "a1", name: "large.png", path: url.path, kind: .image))
    #expect(view.decodedSide == view.neededSide(for: CGSize(width: 6000, height: 4000)))
    #expect(view.decodedSide < 3000)
    // the window made much larger: the picture is decoded again, larger
    view.setFrameSize(NSSize(width: 1800, height: 1400))
    await settle(0.6)
    #expect(view.decodedSide > Int(2000 * scale))   // 4620 on a screen of two pixels a point, 2310 on one of one
    view.show(nil)
  }

  @Test func aBlurredPictureIsHeldSmallerAndItsEdgesStayLight() throws {
    // black and white stripes, 40 pixels each: sharp edges all over, white at the picture's own edge
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 2400, height: 1600).fill()
    NSColor.black.setFill()
    for stripe in stride(from: 40, to: 2400, by: 80) { NSRect(x: stripe, y: 0, width: 40, height: 1600).fill() }
    NSGraphicsContext.restoreGraphicsState()
    let url = folder.appendingPathComponent("stripes.png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    let media = BackgroundMedia(id: "s1", name: "stripes.png", path: url.path, kind: .image)

    let view = BackgroundMediaView()
    view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
    view.show(media)
    let sharpSide = view.heldSide
    #expect(sharpSide == view.decodedSide)                 // not blurred: held as it is decoded
    view.show(media, blur: 20)
    #expect(view.blur == 20)
    #expect(view.heldSide * 4 <= sharpSide)                // blurred: held much smaller
    #expect(view.decodedSide == sharpSide)                 // and still counted as fitting the window
    view.show(media, blur: 0)
    #expect(view.heldSide == sharpSide)                    // and sharp again

    // the blur itself: stripes become grey, and the white edge stays white, not darkened from outside the picture
    func grey(_ image: CGImage, x: Int, y: Int) -> CGFloat {
      NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!.redComponent
    }
    let sharp = rep.cgImage!
    #expect(grey(sharp, x: 60, y: 800) < 0.05 && grey(sharp, x: 100, y: 800) > 0.95)
    let blurred = BackgroundMediaView.blurred(sharp, sigma: 60)
    #expect(blurred.width == 2400 && blurred.height == 1600)
    #expect(abs(grey(blurred, x: 1220, y: 800) - grey(blurred, x: 1260, y: 800)) < 0.1)   // a black stripe and a white one, now alike
    #expect(grey(blurred, x: 1, y: 800) > 0.6)                                             // the edge: white going on, not black coming in
    #expect(BackgroundMediaView.reduction(forSigma: 0) == 1)
    #expect(BackgroundMediaView.reduction(forSigma: 16) == 4)
    #expect(BackgroundMediaView.reduction(forSigma: 400) == 8)
    view.show(nil)
  }

  @Test func theSettingsWindowsSwitchesReachAnOpenWindow() {
    let app = WriteMDApp(store: store)
    let window = app.newWindow(visibly: false)
    defer { window.window.close() }
    let settings = app.showSettings(visibly: false)
    settings.model.setVimMode(true)
    settings.model.setViewMode(.split)
    #expect(window.vimMode)
    #expect(window.textView.hasVim)
    #expect(window.viewMode == .split)
    #expect(store.settings.vimMode)
    settings.model.setVimMode(false)
    settings.model.setViewMode(.unified)
    #expect(!window.textView.hasVim)
    #expect(window.viewMode == .unified)
    #expect(app.showSettings(visibly: false) === settings)   // one for the app
    settings.close()
  }

  /// Closed, the Settings window is let go with all its tabs hold, and made again, on the tab and in the place it was
  /// left, by the next ⌘,.
  @Test func theSettingsWindowIsLetGoWhenClosedAndComesBackAsItWasLeft() async {
    let app = WriteMDApp(store: store)
    weak var first: SettingsWindowController?
    var topLeft = NSPoint.zero
    do {
      let settings = app.showSettings(visibly: false)
      first = settings
      settings.selectTab(2)
      settings.window.setFrameTopLeftPoint(NSPoint(x: 120, y: 700))
      topLeft = NSPoint(x: settings.window.frame.minX, y: settings.window.frame.maxY)
      settings.window.performClose(nil)
    }
    await settle()
    #expect(first == nil)
    let again = app.showSettings(visibly: false)
    #expect(again.selectedTab == 2)
    #expect(again.window.frame.minX == topLeft.x && again.window.frame.maxY == topLeft.y)
    // and it still works: a switch reaches the settings
    again.model.setVimMode(true)
    #expect(store.settings.vimMode)
    again.model.setVimMode(false)
    again.close()
    await settle()
  }

  @Test func theFilesNameIsInTheStripAtTheTop() async {
    #expect(controller.headerTitle.shownName == "Untitled.md")
    #expect(!controller.headerTitle.isEdited)
    controller.open(path: file("trip.md", "text\n"))
    #expect(controller.headerTitle.shownName == "trip.md")
    controller.textView.insertText("more ", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    #expect(controller.headerTitle.isEdited)
    controller.save()
    #expect(!controller.headerTitle.isEdited)
    // it takes no click: the strip still moves the window
    #expect(controller.headerTitle.hitTest(NSPoint(x: 1, y: 1)) == nil)
  }

  @Test func theSpellingCheckLeavesAddressesAndCodeAlone() async {
    controller.open(path: file("links.md", "A sentance, see [here](https://writemd.app) and `sentance` and https://sentance.example\n"))
    await settle(1.6)
    #expect(controller.visibleCorrections.count == 1)
    #expect(controller.visibleCorrections.first?.range.location == 2)
  }

  @Test func aLongNameStaysOnOneLineInTheStrip() async {
    controller.open(path: file("a-file-with-a-rather-long-name-to-see-what-the-strip-does-with-it-when-there-is-no-room.md", "text\n"))
    controller.window.setContentSize(NSSize(width: 500, height: 400))
    controller.window.layoutIfNeeded()
    await settle()
    let title = controller.headerTitle
    #expect(title.frame.height < 20)                      // one line of 12 point letters
    #expect(title.frame.minX >= HeaderTitleView.sideClearance)   // clear of the three buttons
    #expect(title.frame.maxX <= 500 - HeaderTitleView.sideClearance)
  }

  @Test func theEditorAndThePreviewHaveTheSameColumn() async {
    controller.open(path: file("note.md", "# Title\n\ntext\n"))
    for (mode, width) in [(ViewMode.unified, 900.0), (.split, 1400.0), (.split, 500.0)] {
      controller.show(viewMode: mode)
      controller.window.setContentSize(NSSize(width: width, height: 600))
      controller.window.layoutIfNeeded()
      await settle(0.3)
      // taken now: the editor is laid out again once it is hidden
      let width = controller.textView.textContainer!.size.width, origin = controller.textView.textContainerOrigin
      controller.show(viewMode: mode == .unified ? .preview : mode)   // the preview alone has the whole window, as the editor had
      controller.window.layoutIfNeeded()
      await settle(0.3)
      let preview = controller.preview.textView
      #expect(preview.textContainer!.size.width == width)
      #expect(preview.textContainerOrigin.x == origin.x)
      #expect(preview.textContainerOrigin.y == origin.y)
    }
  }

  @Test func theTextFadesOutUnderTheStrip() async {
    controller.window.setContentSize(NSSize(width: 900, height: 700))
    controller.window.layoutIfNeeded()
    await settle()
    let (body, edge) = controller.topFadeFramesForTests
    // the panes are the window less the strip at the top and the status bar of 36: all of them shown but the top 16
    #expect(edge.height == 16)
    #expect(body.height == controller.window.contentView!.bounds.height - controller.headerHeight - 36 - 16)
    #expect(body.width == 900 && edge.width == 900)
    #expect(body.intersection(edge).isEmpty)
  }

  @Test func theThreeButtonsAreInTheMiddleOfTheStrip() {
    controller.window.layoutIfNeeded()
    let root = controller.window.contentView!
    for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      let button = controller.window.standardWindowButton(kind)!
      let centre = root.frame.height - button.convert(button.bounds, to: nil).midY
      #expect(abs(centre - controller.headerHeight / 2) <= 1)
    }
    // the name is in the same middle
    let title = controller.headerTitle.convert(controller.headerTitle.bounds, to: nil)
    #expect(abs(root.frame.height - title.midY - controller.headerHeight / 2) <= 1)
    #expect(controller.headerHeight >= 28 && controller.headerHeight <= 52)
  }

  @Test func theBorderIsAsRoundAsTheWindow() {
    let radius = DocumentWindowController.cornerRadius(of: controller.window)
    #expect(radius >= 4 && radius <= 40)
    #expect(controller.borderCornerRadiusForTests == radius)
  }

  @Test func theMenuIsTheElectronAppsMenu() {
    let app = WriteMDApp(store: store)
    app.keepsWindowsOnQuit = { false }   // the Mac's setting, never the real one
    store.addRecentFile(path: "/tmp/a.md")
    let menu = app.makeMenu()
    #expect(menu.items.map { $0.submenu?.title } == ["Write.md", "File", "Edit", "Format", "View", "Window"])
    func titles(_ index: Int) -> [String] { menu.items[index].submenu!.items.map { $0.isSeparatorItem ? "-" : $0.title } }
    #expect(titles(0) == ["About Write.md", "Check for Updates...", "-", "Settings...", "Profiles", "-", "Services", "-",
                          "Hide Write.md", "Hide Others", "Show All", "-", "Quit Write.md", "Quit and Keep Windows"])   // the second shown with Option: QuitKeepWindowsTests
    #expect(titles(1) == ["New Window", "New Tab", "-", "Open...", "Open Folder...", "Quick Open...", "Open Recent", "Reopen Closed File", "-", "Close", "Save", "Save As...",
                          "-", "Export as PDF...", "Export as HTML...", "-", "Page Setup...", "Print..."])   // PrintTests, HTMLMenuTests, QuickOpenTests, FilesViewTests
    #expect(titles(2) == ["Undo", "Redo", "-", "Cut", "Copy", "Copy as Rich Text", "Copy as HTML", "Paste", "Select All", "-", "Find",
                          "-", "Next Suggestion", "Previous Suggestion"])   // Find: FindReplaceTests; suggestions: SuggestionsTests
    #expect(titles(3) == ["Bold", "Italic", "Strikethrough", "Inline Code", "-", "Link"])   // FormattingTests
    #expect(titles(4) == ["Toggle Split View", "Toggle Preview", "Toggle Vim Mode", "Toggle Spelling", "Show Outline", "Show Files", "Show Search", "Show Review", "-",
                          "Focus Mode", "Typewriter Mode", "-",
                          "Zoom In", "Zoom In", "Zoom Out", "Actual Size", "-", "Show All Tabs", "-", "Toggle Full Screen"])
    // Outline: OutlineTests; Files: FilesViewTests; Search: FolderSearchTests; Focus Mode and Typewriter Mode: FocusTypewriterTests; Zoom: TextZoomTests; tabs: WindowTabsTests
    #expect(titles(5) == ["Minimize", "Zoom", "-", "Show Previous Tab", "Show Next Tab", "Move Tab to New Window", "Merge All Windows",
                          "-", "Bring All to Front"])
    let recent = menu.items[1].submenu!.items[6].submenu!.items
    #expect(menu.items[1].submenu!.items[9].keyEquivalent == "w")
    #expect(recent.map { $0.isSeparatorItem ? "-" : $0.title } == ["1  a.md", "-", "Clear Recent Files"])
    let profiles = menu.items[0].submenu!.items[4].submenu!.items
    #expect(profiles.map(\.title) == ["Default"])
    #expect(profiles[0].state == .on)
    let view = menu.items[4].submenu!.items
    #expect(view[0].keyEquivalent == "/")
    #expect(view[1].keyEquivalent == "p" && view[1].keyEquivalentModifierMask == [.command, .option])
    #expect(view[2].keyEquivalent == "v" && view[2].keyEquivalentModifierMask == [.command, .shift])
  }

  /// A picture of the window's content, drawn without the window being on screen, for a person to look at.
  /// Written only when WRITEMD_SNAPSHOT_DIR is set. The glass behind the window is not in it: that is the system's.
  @Test func snapshots() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_SNAPSHOT_DIR"] else { return }
    let sample = """
      # Write.md, native

      A paragraph with **bold**, *italic*, ~~struck~~ and `inline code`, a [link](https://writemd.app) and a bare
      https://example.com address. Marks stay visible, only dimmed.

      ## Second heading

      - a list item that is long enough to run onto a second line of the window, so that where it goes on can be seen
      - [ ] a task
      1. numbered

      > A quote with *emphasis*.

      ### Third heading

      ```swift
      let answer = 42
      func greet(name: String) {
        print(name)
      }
      ```

      | Column | Other |
      |--------|-------|
      | cell   | `x`   |
      """
    func shoot(_ name: String, background: NSColor) throws {
      let view = controller.window.contentView!
      controller.window.layoutIfNeeded()
      view.layoutSubtreeIfNeeded()
      let size = view.bounds.size
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      rep.size = size
      let context = NSGraphicsContext(bitmapImageRep: rep)!
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      background.setFill()
      NSRect(origin: .zero, size: size).fill()
      NSGraphicsContext.restoreGraphicsState()
      view.cacheDisplay(in: view.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }
    controller.open(path: file("Sample.md", sample + "\n\nA sentance with a mispelled word.\n"))
    await settle(1.4)   // the corrections' check has run
    try shoot("1-default-dark.png", background: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.15, alpha: 1))
    // the end of the text, where the misspelled words are, with the popup a click on one opens
    controller.textView.scrollToEndOfDocument(nil)
    await settle(0.2)
    if let correction = controller.textView.corrections.first {
      controller.textView.onCorrectionClick?(correction, NSPoint(x: 300, y: 330))
      await settle(0.2)
      try shoot("9-corrections.png", background: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.15, alpha: 1))
      NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window.windowNumber,
                                       context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
    }
    controller.textView.scrollToBeginningOfDocument(nil)
    controller.toggleVim()
    await settle(0.2)
    try shoot("2-vim.png", background: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.15, alpha: 1))
    var theme = CustomTheme.dark
    theme.backgroundMode = .regions
    theme.backgroundColor = "#14141c"; theme.backgroundOpacity = 0.9
    theme.headerBackgroundColor = "#2a1a3a"; theme.headerBackgroundOpacity = 1
    theme.footerBackgroundColor = "#1a2a3a"; theme.footerBackgroundOpacity = 1
    theme.windowBorderVisible = true; theme.windowBorderWidth = 2; theme.windowBorderColor = "#ff8800"
    theme.accentColor = "#ff8800"; theme.fontFamily = "serif"; theme.fontSize = 18
    try store.mutate(.activeProfileCustomTheme(theme))
    await settle(0.2)
    try shoot("3-regions-serif.png", background: NSColor(srgbRed: 0.3, green: 0.35, blue: 0.4, alpha: 1))
    try store.mutate(.activeProfileCustomTheme(.light))
    try store.mutate(.activeProfileTheme(.light))
    await settle(0.2)
    try shoot("4-light.png", background: .white)
    controller.toggleSplitView()
    await settle(0.4)
    try shoot("7-split-light.png", background: .white)
    controller.togglePreview()
    await settle(0.4)
    try shoot("8-preview-light.png", background: .white)
    controller.togglePreview()
    try store.mutate(.activeProfileTheme(.dark))
    try store.mutate(.activeProfileCustomTheme(theme))
    await settle(0.2)

    // the Settings window, each tab, never put on screen
    let app = WriteMDApp(store: store)
    try store.mutate(.agentAccess(true))   // so that the picture has the way an agent is set up in it
    let settings = app.showSettings(visibly: false)
    func shootSettings(_ name: String) throws {
      let view = settings.window.contentView!
      settings.window.layoutIfNeeded()
      view.layoutSubtreeIfNeeded()
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }
    for (index, name) in ["general", "appearance", "colours", "typography"].enumerated() {
      settings.selectTab(index)
      await settle(0.5)
      #expect(settings.window.title == name.capitalized)
      try shootSettings("5-settings-\(name).png")
    }
    #expect(settings.window.contentView!.bounds.height == 480)
    settings.close()
    NSApp.appearance = nil
  }
}
