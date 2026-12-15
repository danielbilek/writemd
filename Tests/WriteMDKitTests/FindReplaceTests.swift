import AppKit
import Foundation
import Testing
@testable import VimMode
@testable import WriteMDKit

/// Find and Replace as a person uses it: the Edit menu's Find items and the bar they open over the text, in a window that
/// is never put on screen. The menu's items are sent where AppKit sends them, along the window's responder chain.
@MainActor struct FindReplaceTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.2) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
  }

  // MARK: the menu

  /// An item of Edit > Find, by its title.
  func findItem(_ title: String) -> NSMenuItem? {
    let edit = app.makeMenu().items.first { $0.submenu?.title == "Edit" }?.submenu
    return edit?.items.first { $0.title == "Find" }?.submenu?.items.first { $0.title == title }
  }

  /// Where AppKit would send a menu item's action: the first responder that takes it, along the chain.
  func target(for item: NSMenuItem) -> NSResponder? {
    guard let action = item.action else { return nil }
    var responder = controller.window.firstResponder
    while let current = responder {
      if current.responds(to: action) { return current }
      responder = current.nextResponder
    }
    return nil
  }

  /// Whether the item is enabled as the menu would show it.
  func isEnabled(_ title: String) -> Bool {
    guard let item = findItem(title), let target = target(for: item) else { return false }
    if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(item) }
    if let validator = target as? NSUserInterfaceValidations { return validator.validateUserInterfaceItem(item) }
    return true
  }

  /// Chooses the item, as a click on it or its shortcut does.
  func choose(_ title: String) async {
    guard let item = findItem(title) else { Issue.record("Edit > Find has no \(title)"); return }
    #expect(isEnabled(title), "\(title) is disabled")
    _ = target(for: item)?.tryToPerform(item.action!, with: item)
    await settle()
  }

  func undo() async {
    let item = app.makeMenu().items.first { $0.submenu?.title == "Edit" }!.submenu!.items.first { $0.title == "Undo" }!
    var responder = controller.window.firstResponder
    while let current = responder, !current.responds(to: item.action!) { responder = current.nextResponder }
    _ = responder?.tryToPerform(item.action!, with: item)
    await settle()
  }

  // MARK: the bar

  var editorBar: NSView? { controller.textView.enclosingScrollView?.findBarView }
  var isBarShown: Bool { controller.textView.enclosingScrollView?.isFindBarVisible ?? false }

  func views(in view: NSView?) -> [NSView] {
    guard let view else { return [] }
    return [view] + view.subviews.flatMap { views(in: $0) }
  }
  func field(_ placeholder: String, in bar: NSView? = nil) -> NSTextField? {
    views(in: bar ?? editorBar).compactMap { $0 as? NSTextField }.first { $0.placeholderString == placeholder }
  }

  /// Types into the bar's Find or Replace field, as a person does, its old text selected first. In the Find field Return
  /// follows, which goes to the next match: the search as it is typed is not made in a window that is not on screen.
  func type(_ text: String, into placeholder: String, in bar: NSView? = nil) async {
    guard let field = field(placeholder, in: bar) else { Issue.record("no \(placeholder) field"); return }
    controller.window.makeFirstResponder(field)
    guard let editor = controller.window.firstResponder as? NSTextView else { Issue.record("\(placeholder) has no keys"); return }
    editor.selectAll(nil)
    editor.insertText(text, replacementRange: editor.selectedRange())
    if placeholder == "Find" { editor.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    await settle(0.3)
  }

  /// A click on one of the bar's two buttons that are segments of one control: "Replace" and "All". Their control acts
  /// only on a real click (it cannot be selected in code, and a click made up here is not tracked in a window that is
  /// not on screen), so the finder's action the button carries, its tag, is sent to the text as the button sends it.
  func click(_ label: String) async {
    guard let control = views(in: editorBar).compactMap({ $0 as? NSSegmentedControl }).first(where: { control in
      (0..<control.segmentCount).contains { control.label(forSegment: $0) == label }
    }), let segment = (0..<control.segmentCount).first(where: { control.label(forSegment: $0) == label }) else {
      Issue.record("no \(label) button"); return
    }
    #expect(control.isEnabled(forSegment: segment))
    let action = NSMenuItem()
    action.tag = control.tag(forSegment: segment)
    controller.textView.performTextFinderAction(action)
    await settle(0.3)
  }

  func escape() async {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: "\u{1B}",
                                 charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
    controller.window.sendEvent(event)
    await settle(0.3)
  }

  var selected: String {
    let text = controller.textView.string as NSString
    return text.substring(with: controller.textView.selectedRange())
  }

  // MARK: tests

  @Test func theEditMenuHasTheMacsFindItemsWithTheirShortcuts() throws {
    let edit = try #require(app.makeMenu().items.first { $0.submenu?.title == "Edit" }?.submenu)
    #expect(edit.items.map { $0.isSeparatorItem ? "-" : $0.title }
      == ["Undo", "Redo", "-", "Cut", "Copy", "Paste", "Select All", "-", "Find"])
    let find = try #require(edit.items.last?.submenu)
    let shortcuts = find.items.map { item in
      item.isSeparatorItem ? "-" : "\(item.title) \(item.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "")"
        + "\(item.keyEquivalentModifierMask.contains(.option) ? "⌥" : "")⌘\(item.keyEquivalent.uppercased())"
    }
    #expect(shortcuts == ["Find... ⌘F", "Find and Replace... ⌥⌘F", "Find Next ⌘G", "Find Previous ⇧⌘G", "-",
                          "Use Selection for Find ⌘E", "Jump to Selection ⌘J"])
  }

  @Test func findOpensTheBarAndFindsTheWordAndNextAndPreviousGoThroughIt() async {
    controller.textView.load("one cat\ntwo cat\nthree cat\n")
    #expect(!isBarShown)
    await choose("Find...")
    #expect(isBarShown)
    // the search field has the keys, as in every Mac app
    #expect(controller.window.firstResponder === field("Find")?.currentEditor())
    await type("cat", into: "Find")
    #expect(controller.textView.selectedRange() == NSRange(location: 4, length: 3))
    await choose("Find Next")
    #expect(controller.textView.selectedRange() == NSRange(location: 12, length: 3))
    await choose("Find Next")
    #expect(controller.textView.selectedRange() == NSRange(location: 22, length: 3))
    await choose("Find Previous")
    #expect(controller.textView.selectedRange() == NSRange(location: 12, length: 3))
  }

  @Test func useSelectionForFindThenFindNextGoesToTheNextOne() async {
    controller.textView.load("a dog, a cat, a dog\n")
    controller.textView.setSelectedRange(NSRange(location: 2, length: 3))
    await choose("Use Selection for Find")
    await choose("Find Next")
    #expect(controller.textView.selectedRange() == NSRange(location: 16, length: 3))
    #expect(isEnabled("Jump to Selection"))
  }

  @Test func replaceAllChangesEveryMatchAndOneUndoRestoresTheText() async {
    controller.open(path: file("pets.md", "one cat\ntwo cat\nthree cat\n"))
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    controller.textView.insertText("My ", replacementRange: NSRange(location: 0, length: 0))   // typed just before
    await choose("Find and Replace...")
    #expect(field("Replace") != nil)
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    await click("All")
    #expect(controller.textView.string == "My one dog\ntwo dog\nthree dog\n")
    await escape()   // the keys back in the text, where ⌘Z undoes the text's changes, not the field's typing
    await undo()
    #expect(controller.textView.string == "My one cat\ntwo cat\nthree cat\n")   // all of it back, and only it
    await undo()
    #expect(controller.textView.string == "one cat\ntwo cat\nthree cat\n")
  }

  @Test func eachReplaceIsAnUndoStepOfItsOwn() async {
    controller.textView.load("cat cat cat\n")
    await choose("Find and Replace...")
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    await click("Replace")   // the selected match, and on to the next
    await click("Replace")
    #expect(controller.textView.string == "dog dog cat\n")
    await escape()
    await undo()
    #expect(controller.textView.string == "dog cat cat\n")
    await undo()
    #expect(controller.textView.string == "cat cat cat\n")
  }

  @Test func aReplaceIsAnEditLikeTyping() async throws {
    let path = file("draft.md", "plain line\n\nA word here.\n")
    controller.open(path: path)
    try store.mutate(.correctionsEnabled(true))
    let bodySize = (controller.textView.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as! NSFont).pointSize
    #expect(controller.statusBar.wordCount == 5)
    await choose("Find and Replace...")
    await type("plain", into: "Find")
    await type("# A sentance in", into: "Replace")
    await click("All")
    #expect(controller.textView.string == "# A sentance in line\n\nA word here.\n")
    // the line is a heading now, and looks it
    let size = (controller.textView.textStorage!.attribute(.font, at: 4, effectiveRange: nil) as! NSFont).pointSize
    #expect(size > bodySize * 1.5)
    // unsaved, counted, checked, and saved a second later
    #expect(controller.isDirty)
    #expect(controller.headerTitle.isEdited)
    #expect(controller.window.title.hasPrefix("● "))
    #expect(controller.statusBar.wordCount == 8)
    await settle(1.6)
    #expect(controller.visibleCorrections.map { (controller.textView.string as NSString).substring(with: $0.range) } == ["sentance"])
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "# A sentance in line\n\nA word here.\n")
    #expect(!controller.isDirty)
  }

  @Test func escapeInTheBarClosesItAndGivesTheKeysBackToTheEditor() async {
    controller.textView.load("one cat\n")
    controller.toggleSplitView()   // a second text view beside it, which must not take the keys
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find...")
    await type("cat", into: "Find")
    await escape()
    #expect(!isBarShown)
    #expect(controller.window.firstResponder === controller.textView)
  }

  @Test func inVimModeFindWorksEscapeReturnsToTheTextAndSlashStillSearches() async {
    controller.textView.load("one cat\ntwo cat\nthree\n")
    controller.toggleVim()
    controller.window.makeFirstResponder(controller.textView)
    #expect(controller.textView.mode == .normal)
    await choose("Find...")
    #expect(isBarShown)
    await type("cat", into: "Find")
    #expect(controller.textView.selectedRange().location == 4)
    await escape()
    #expect(!isBarShown)
    #expect(controller.window.firstResponder === controller.textView)
    // in normal mode on the match, as after vim's own search, not in visual mode with the match selected
    #expect(controller.textView.mode == .normal)
    #expect(controller.textView.selectedRange().location == 4)

    // vim's own search: / then the pattern then Return, in vim's command line
    func key(_ characters: String, _ code: UInt16) -> NSEvent {
      NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window.windowNumber,
                       context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await settle()
    controller.textView.keyDown(with: key("/", 44))
    await settle()
    #expect(controller.vimBarForTests.isPromptOpen)
    for (character, code) in [("t", UInt16(17)), ("h", 4), ("r", 15)] {
      (controller.window.firstResponder as? NSResponder)?.keyDown(with: key(character, code))
    }
    (controller.window.firstResponder as? NSResponder)?.keyDown(with: key("\r", 36))
    await settle()
    #expect(!controller.vimBarForTests.isPromptOpen)
    #expect(controller.textView.selectedRange().location == 16)
  }

  @Test func aReplaceInVimModeIsUndoneByU() async {
    controller.textView.load("cat cat\n")
    controller.toggleVim()
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find and Replace...")
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    await click("All")
    #expect(controller.textView.string == "dog dog\n")
    await escape()
    let u = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window.windowNumber,
                             context: nil, characters: "u", charactersIgnoringModifiers: "u", isARepeat: false, keyCode: 32)!
    controller.textView.keyDown(with: u)
    await settle()
    #expect(controller.textView.string == "cat cat\n")
  }

  @Test func inTheSplitViewTheEditorsTextIsSearched() async {
    controller.textView.load("one cat\n")
    controller.toggleSplitView()
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(isBarShown)
    #expect(controller.textView.selectedRange() == NSRange(location: 4, length: 3))
  }

  @Test func theFindBarIsUnderTheStripAndClearOfTheFirstLine() async {
    controller.textView.load("# First line\n\ntext\n")
    controller.window.layoutIfNeeded()
    await choose("Find...")
    controller.window.contentView!.layoutSubtreeIfNeeded()
    await settle()
    let root = controller.window.contentView!
    guard let bar = editorBar else { Issue.record("no bar"); return }
    let barBox = bar.convert(bar.bounds, to: root)   // root counts up from the window's foot
    let headerFoot = root.bounds.height - controller.headerHeight
    #expect(abs(barBox.maxY - headerFoot) <= 0.5)   // straight under the strip, not over it
    #expect(barBox.height >= 20)
    // the first line starts under the bar
    let text = controller.textView
    let firstLine = text.convert(NSRect(x: 0, y: text.textContainerOrigin.y, width: 10, height: 10), to: root)
    #expect(firstLine.maxY <= barBox.minY + 0.5)
    // the bar is shown whole: the soft edge at the top of the panes is not over it
    let shown = controller.findBarMaskFramesForTests
    #expect(shown.contains { abs($0.height - barBox.height) <= 0.5 && abs($0.width - barBox.width) <= 0.5 })
    // closed, the text goes back to the top and nothing is left of the bar
    await choose("Find...")
    await escape()
    #expect(controller.findBarMaskFramesForTests.isEmpty)
  }

  @Test func thePreviewAloneIsSearchedAndCannotBeReplacedIn() async {
    controller.textView.load("# Title\n\nA cat and a cat.\n")
    controller.togglePreview()
    controller.preview.renderNow()
    await settle()
    #expect(controller.window.firstResponder === controller.preview.textView)
    #expect(!isEnabled("Find and Replace..."))
    await choose("Find...")
    let bar = controller.preview.scrollView.findBarView
    #expect(controller.preview.scrollView.isFindBarVisible)
    await type("cat", into: "Find", in: bar)
    let found = controller.preview.textView.selectedRange()
    #expect((controller.preview.textView.string as NSString).substring(with: found) == "cat")
    #expect(controller.findBarMaskFramesForTests.count == 1)
    await escape()
    #expect(controller.window.firstResponder === controller.preview.textView)
  }

  /// Pictures of the bar over the window in several looks, for a person to look at. Written to build/find-bar/ only when
  /// WRITEMD_SNAPSHOT_DIR is set.
  @Test func snapshots() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_SNAPSHOT_DIR"] else { return }
    let sample = "# Groceries\n\nA cat, a dog and another cat.\n\n- milk for the cat\n- bread\n\n> The cat sat on the mat.\n"
    controller.open(path: file("Groceries.md", sample))
    func shoot(_ name: String, background: NSColor) throws {
      let view = controller.window.contentView!
      controller.window.layoutIfNeeded()
      view.layoutSubtreeIfNeeded()
      let size = view.bounds.size
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      rep.size = size
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      background.setFill()
      NSRect(origin: .zero, size: size).fill()
      NSGraphicsContext.restoreGraphicsState()
      view.cacheDisplay(in: view.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }
    controller.setContentHeightForTests(460)
    await choose("Find and Replace...")
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    controller.window.makeFirstResponder(field("Find"))
    await settle(0.4)
    try shoot("find-1-default-dark.png", background: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.15, alpha: 1))
    try store.mutate(.activeProfileCustomTheme(.light))
    try store.mutate(.activeProfileTheme(.light))
    await settle(0.3)
    try shoot("find-2-light.png", background: .white)
    var see = CustomTheme.dark
    see.backgroundOpacity = 0.55
    see.backdropMode = .glass
    try store.mutate(.activeProfileTheme(.dark))
    try store.mutate(.activeProfileCustomTheme(see))
    await settle(0.3)
    try shoot("find-3-glass.png", background: NSColor(srgbRed: 0.25, green: 0.4, blue: 0.55, alpha: 1))
    var regions = CustomTheme.dark
    regions.backgroundMode = .regions
    regions.backgroundColor = "#14141c"; regions.backgroundOpacity = 0.9
    regions.headerBackgroundColor = "#2a1a3a"; regions.headerBackgroundOpacity = 1
    regions.footerBackgroundColor = "#1a2a3a"; regions.footerBackgroundOpacity = 1
    regions.windowBorderVisible = true; regions.windowBorderWidth = 2; regions.windowBorderColor = "#ff8800"
    try store.mutate(.activeProfileCustomTheme(regions))
    await settle(0.3)
    try shoot("find-4-regions.png", background: NSColor(srgbRed: 0.3, green: 0.35, blue: 0.4, alpha: 1))
    // a picture behind the text: stripes of colour, drawn here
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    for (index, colour) in [NSColor.systemTeal, .systemIndigo, .systemPink, .systemOrange].enumerated() {
      colour.setFill()
      NSRect(x: 0, y: index * 200, width: 1200, height: 200).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    let picture = folder.appendingPathComponent("stripes.png")
    try rep.representation(using: .png, properties: [:])!.write(to: picture)
    var pictured = CustomTheme.dark
    pictured.backgroundOpacity = 0.35
    pictured.backgroundMedia = BackgroundMedia(id: "stripes", name: "stripes.png", path: picture.path, kind: .image)
    try store.mutate(.activeProfileCustomTheme(pictured))
    await settle(0.6)
    try shoot("find-5-picture.png", background: .black)
    try store.mutate(.activeProfileCustomTheme(regions))
    controller.toggleSplitView()
    await settle(0.4)
    try shoot("find-6-split.png", background: NSColor(srgbRed: 0.3, green: 0.35, blue: 0.4, alpha: 1))
    NSApp.appearance = nil
  }
}
