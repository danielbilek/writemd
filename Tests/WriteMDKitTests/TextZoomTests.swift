import AppKit
import Foundation
import Testing
@testable import WriteMDKit
import WriteMDEditor

/// View > Zoom In, Zoom Out and Actual Size: the text of the editor and the preview bigger or smaller in every window,
/// the column with it, remembered for the next launch, and the profile's own font size left as it is. The windows are
/// made as the app makes them and are never put on screen; the settings are in a folder of the test's own.
@MainActor struct TextZoomTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    try? store.mutate(.correctionsEnabled(false))
    app = WriteMDApp(store: store)
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  static let text = "Plain words in a paragraph.\n\n## A heading\n\nMore words.\n"

  /// A window as the app makes one, wide enough for the column to grow to 300%, with the text in it, in the view given.
  func window(_ mode: ViewMode = .unified, in app: WriteMDApp? = nil) async -> DocumentWindowController {
    let window = (app ?? self.app).newWindow(visibly: false)
    window.show(viewMode: mode)
    window.window.setContentSize(NSSize(width: 2100, height: 700))
    window.window.contentView?.layoutSubtreeIfNeeded()
    let url = folder.appendingPathComponent("zoom-\(UUID().uuidString.prefix(6)).md")
    try? Self.text.write(to: url, atomically: true, encoding: .utf8)
    window.open(path: url.path)
    await settle()   // the preview is drawn in the next turn of the app
    return window
  }

  /// The View menu's item called `title`, as the menu has it now.
  func viewItem(_ title: String, in app: WriteMDApp? = nil) throws -> (menu: NSMenu, item: NSMenuItem) {
    let menu = try #require((app ?? self.app).makeMenu().items.first { $0.submenu?.title == "View" }?.submenu)
    let item = try #require(menu.items.first { $0.title == title && !$0.isHidden })
    menu.update()
    return (menu, item)
  }

  /// The person chooses the item from the View menu.
  func choose(_ title: String, in app: WriteMDApp? = nil) async throws {
    let (menu, item) = try viewItem(title, in: app)
    #expect(item.isEnabled)
    menu.performActionForItem(at: menu.index(of: item))
    await settle()
  }

  func editorSize(_ window: DocumentWindowController) -> CGFloat {
    (window.textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
  }
  func previewSize(_ window: DocumentWindowController) -> CGFloat {
    guard let storage = window.preview.textView.textStorage, storage.length > 0 else { return 0 }
    return (storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
  }
  func editorColumn(_ window: DocumentWindowController) -> CGFloat { window.textView.textContainer?.size.width ?? 0 }
  func previewColumn(_ window: DocumentWindowController) -> CGFloat { window.preview.textView.textContainer?.size.width ?? 0 }

  /// The column of text at 100%: the profile's content width without the side padding.
  var column: CGFloat { MarkdownTextView.column(contentWidth: 720, available: 1600).width }

  func expectZoom(_ scale: CGFloat, _ windows: [DocumentWindowController], sourceLocation: SourceLocation = #_sourceLocation) {
    for window in windows {
      if window.viewMode != .preview {
        #expect(abs(editorSize(window) - 16 * scale) < 0.01, "editor font", sourceLocation: sourceLocation)
        #expect(abs(editorColumn(window) - column * scale) < 0.5, "editor column", sourceLocation: sourceLocation)
      }
      if !window.previewPane.isHidden {
        #expect(abs(previewSize(window) - 16 * scale) < 0.01, "preview font", sourceLocation: sourceLocation)
        #expect(abs(previewColumn(window) - column * scale) < 0.5, "preview column", sourceLocation: sourceLocation)
      }
    }
  }

  @Test func theViewMenuHasZoomInZoomOutAndActualSize() throws {
    let menu = try #require(app.makeMenu().items.first { $0.submenu?.title == "View" }?.submenu)
    let zoomIn = try #require(menu.items.first { $0.title == "Zoom In" && !$0.isHidden })
    #expect(zoomIn.keyEquivalent == "+" && zoomIn.keyEquivalentModifierMask == [.command])
    // ⌘= as well, the same key without Shift
    let equals = try #require(menu.items.first { $0.keyEquivalent == "=" })
    #expect(equals.action == zoomIn.action && equals.isHidden && equals.allowsKeyEquivalentWhenHidden)
    let zoomOut = try #require(menu.items.first { $0.title == "Zoom Out" })
    #expect(zoomOut.keyEquivalent == "-" && zoomOut.keyEquivalentModifierMask == [.command])
    let actual = try #require(menu.items.first { $0.title == "Actual Size" })
    #expect(actual.keyEquivalent == "0" && actual.keyEquivalentModifierMask == [.command])
    // the Window menu's Zoom, which sizes the window, is still its own
    let windowMenu = try #require(app.makeMenu().items.first { $0.submenu?.title == "Window" }?.submenu)
    #expect(windowMenu.items.contains { $0.title == "Zoom" && $0.action == #selector(NSWindow.performZoom(_:)) })
  }

  @Test func zoomScalesTheEditorAndThePreviewAndTheColumnInEveryWindow() async throws {
    let editor = await window(.unified), preview = await window(.preview), split = await window(.split)
    split.window.setContentSize(NSSize(width: 800, height: 600))   // a narrow window: the column is as wide as the pane allows
    await settle()
    expectZoom(1, [editor, preview])

    try await choose("Zoom In")
    expectZoom(1.1, [editor, preview])
    #expect(abs(editorSize(split) - 17.6) < 0.01 && abs(previewSize(split) - 17.6) < 0.01)
    try await choose("Zoom In")
    try await choose("Zoom In")
    expectZoom(1.3, [editor, preview])
    try await choose("Zoom Out")
    expectZoom(1.2, [editor, preview])
    // a heading grows with the text
    let heading = (editor.textView.string as NSString).range(of: "A heading").location
    #expect(abs(((editor.textView.textStorage?.attribute(.font, at: heading, effectiveRange: nil) as? NSFont)?.pointSize ?? 0) - 16 * 1.5 * 1.2) < 0.01)
    try await choose("Actual Size")
    expectZoom(1, [editor, preview])
    #expect(abs(editorSize(split) - 16) < 0.01 && abs(previewSize(split) - 16) < 0.01)

    // a window opened after the zoom has it too
    try await choose("Zoom Out")
    expectZoom(0.9, [editor, preview, await window(.unified)])
  }

  @Test func zoomDoesNotChangeTheProfilesFontSizeAndIsKeptForTheNextLaunch() async throws {
    let first = await window()
    try await choose("Zoom In")
    try await choose("Zoom In")
    expectZoom(1.2, [first])
    #expect(store.settings.activeProfile.customTheme.fontSize == 16)
    #expect(store.settings.activeProfile.customTheme.contentWidth == 720)

    // the app as it starts again, with the same settings file
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    #expect(again.store.settings.activeProfile.customTheme.fontSize == 16)
    let next = await window(in: again)
    expectZoom(1.2, [next])
    try await choose("Actual Size", in: again)
    expectZoom(1, [next])
    #expect(SettingsStore(fileURL: store.fileURL).settings.activeProfile.customTheme.fontSize == 16)
    for controller in app.controllers + again.controllers { controller.window.close() }
  }

  @Test func zoomStopsAtFiftyAndThreeHundredPercent() async throws {
    let window = await window()
    #expect(try viewItem("Actual Size").item.isEnabled == false)   // at 100% already
    for _ in 0..<5 { try await choose("Zoom Out") }
    expectZoom(0.5, [window])
    #expect(try viewItem("Zoom Out").item.isEnabled == false)
    #expect(try viewItem("Zoom In").item.isEnabled == true)
    try await choose("Actual Size")
    for _ in 0..<20 { try await choose("Zoom In") }
    expectZoom(3, [window])
    #expect(try viewItem("Zoom In").item.isEnabled == false)
    #expect(try viewItem("Zoom Out").item.isEnabled == true)
  }

  @Test func theLevelIsShownInTheStatusBarForAMoment() async throws {
    let window = await window()
    #expect(window.statusBar.shownZoom == nil)
    try await choose("Zoom In")
    #expect(window.statusBar.shownZoom == "110%")
    try await choose("Zoom In")
    #expect(window.statusBar.shownZoom == "120%")
    await settle(2.5)
    #expect(window.statusBar.shownZoom == nil)
  }

  @Test func theLineAtTheTopStaysAtTheTopWhenTheZoomChanges() async throws {
    let text = (1...400).map { "Line \($0): a sentence long enough to be a line of its own in the editor." }.joined(separator: "\n\n")
    let editor = await window(.unified), preview = await window(.preview)
    for window in [editor, preview] {
      window.window.setContentSize(NSSize(width: 1000, height: 600))
      window.textView.insertText(text, replacementRange: NSRange(location: 0, length: (window.textView.string as NSString).length))
    }
    await settle(0.3)
    for (text, scroll) in [(editor.textView as NSTextView, editor.textView.enclosingScrollView!), (preview.preview.textView, preview.preview.scrollView)] {
      text.layoutManager?.ensureLayout(for: text.textContainer!)
      scroll.contentView.scroll(to: NSPoint(x: 0, y: 6000))
      scroll.reflectScrolledClipView(scroll.contentView)
    }
    let editorTop = topLine(editor.textView), previewTop = topLine(preview.preview.textView)
    #expect(editorTop.hasPrefix("Line ") && previewTop.hasPrefix("Line "))
    for step in ["Zoom In", "Zoom In", "Zoom Out", "Actual Size", "Zoom Out"] {
      try await choose(step)
      await settle(0.2)
      #expect(topLine(editor.textView) == editorTop, "the editor after \(step)")
      #expect(topLine(preview.preview.textView) == previewTop, "the preview after \(step)")
    }
  }

  /// The first line with words in it at the top of `text`, as it is drawn: what is shown is laid out, as drawing it
  /// does, and nothing above it.
  func topLine(_ text: NSTextView) -> String {
    let layout = text.layoutManager!, container = text.textContainer!
    let shown = text.visibleRect.offsetBy(dx: -text.textContainerOrigin.x, dy: -text.textContainerOrigin.y)
    layout.ensureLayout(forBoundingRect: shown, in: container)
    let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: shown, in: container)
    let string = text.string as NSString
    var at = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location
    while at < string.length {
      let line = string.lineRange(for: NSRange(location: at, length: 0))
      let words = string.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
      if !words.isEmpty { return words }
      at = NSMaxRange(line)
    }
    return ""
  }

  @Test func theStatusBarTheHeaderAndTheFindPanelAreNotScaled() async throws {
    let window = await window()
    let statusHeight = window.statusBar.fittingSize.height
    let findFont = window.find.panel.searchField.font?.pointSize
    let header = window.headerHeight
    try await choose("Zoom In")
    try await choose("Zoom In")
    try await choose("Zoom In")
    #expect(window.statusBar.fittingSize.height == statusHeight)
    #expect(window.find.panel.searchField.font?.pointSize == findFont)
    #expect(window.headerHeight == header)
    expectZoom(1.3, [window])
  }

  /// How long a letter takes in a 5 MB text at 100% and at 150%: a zoom changes the sizes once, not after each key.
  /// Measured only when WRITEMD_SPEED is set, as FindSpeedTests; the numbers are printed.
  @Test func typingIsAsQuickZoomedInALargeText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let speed = FindSpeedTests()
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    let text = String(repeating: "## A heading\n\n" + String(repeating: paragraph, count: 6), count: 5_000_000 / (paragraph.utf8.count * 6 + 14))
    let url = folder.appendingPathComponent("large.md")
    try text.write(to: url, atomically: true, encoding: .utf8)
    let window = app.newWindow(visibly: false)
    window.open(path: url.path)
    await settle(1)
    let view = window.textView
    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))
    func letters(_ count: Int) async -> Double {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        view.insertText("x", replacementRange: view.selectedRange())
        times.append((await speed.drained() - start) * 1000)
      }
      return times.sorted()[times.count / 2]
    }
    _ = await letters(5)
    let plain = await letters(30)
    for _ in 0..<5 { try await choose("Zoom In") }
    await settle(1)
    _ = await letters(5)
    let zoomed = await letters(30)
    print(String(format: "SPEED letter at 100%%: median %.1f ms; at 150%%: median %.1f ms", plain, zoomed))
    #expect(zoomed < plain * 1.5 + 5)
    window.window.close()
  }
}
