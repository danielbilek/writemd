import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The Search view of the sidebar, as a person uses it: ⇧⌘F and the menus, what is typed and what is found in the
/// folder the Files view shows, match case and regular expressions, a result clicked or chosen with the keys, and the
/// results following the edits and the disk. The windows are never put on screen. The view is found as a person or
/// VoiceOver finds it, by what it shows and says, so these compile against a build without it too, and fail there.
@MainActor struct FolderSearchTests {
  let root: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController
  let documents: URL

  init() {
    _ = NSApplication.shared
    root = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    documents = root.appendingPathComponent("Documents", isDirectory: true)
    try! FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: root.appendingPathComponent("settings/config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
  }

  @discardableResult
  func make(_ path: String, _ content: String = "Words.\n") -> String {
    let url = documents.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! content.write(to: url, atomically: true, encoding: .utf8)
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

  func wait(_ timeout: Double = 5, until done: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while Date() < end {
      if done() { return true }
      await settle(0.02)
    }
    return done()
  }

  /// The mockup's trip: three notes with a tram in them, one deep down, and the places the search does not look.
  func fixture() {
    make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n")
    make("Travel/Lisbon/Lisbon.md", "# Trip to Lisbon\n\nthe tram up to the castle after lunch\nno tram on Sunday mornings\n")
    make("Travel/Lisbon/Budget.md", "# Budget\n\n24h tram ticket, 6.80\nTram 28 twice\n")
    make("Travel/Porto/Porto.md", "# Porto\n\nold tram 1 along the river\n")
    make("Travel/Deep/a/b/c/d/e/f/g/h/i/deep.txt", "the tram at the bottom\n")
    // not looked into: a pictures folder, a dot folder, a file of another kind
    make("Travel/Lisbon/Lisbon.assets/notes.md", "a tram among the pictures\n")
    make("Travel/.git/tram.md", "tram\n")
    make("Travel/cover.pdf", "tram\n")
    // beside the folder, not in it
    make("Other/tram.md", "tram\n")
  }

  // MARK: the menus and the keys

  /// The item called `title` anywhere in the menu called `menu`.
  func menuItem(_ menu: String, _ title: String, in app: WriteMDApp? = nil) -> NSMenuItem? {
    func find(_ items: [NSMenuItem]) -> NSMenuItem? {
      for item in items {
        if item.title == title { return item }
        if let found = item.submenu.flatMap({ find($0.items) }) { return found }
      }
      return nil
    }
    let top = (app ?? self.app).makeMenu().items.first { $0.submenu?.title == menu }
    return top?.submenu.flatMap { find($0.items) }
  }

  func choose(_ menu: String, _ title: String) async {
    guard let item = menuItem(menu, title), let action = item.action else { Issue.record("\(menu) has no \(title)"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle()
  }

  /// ⇧⌘F as the keyboard sends it, to the menu: whether the menu took it.
  func pressShiftCommandF() async -> Bool {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: "F",
                                 charactersIgnoringModifiers: "F", isARepeat: false, keyCode: 3)!
    let taken = app.makeMenu().performKeyEquivalent(with: event)
    await settle()
    return taken
  }

  // MARK: the view, as it is found on screen

  static func views<T: NSView>(_ type: T.Type, in controller: DocumentWindowController, where test: (T) -> Bool) -> [T] {
    controller.window.contentView?.layoutSubtreeIfNeeded()
    func find(_ view: NSView) -> [T] {
      var found: [T] = []
      if let view = view as? T, !view.isHiddenOrHasHiddenAncestor, test(view) { found.append(view) }
      for sub in view.subviews { found += find(sub) }
      return found
    }
    return controller.window.contentView.map(find) ?? []
  }

  /// The search field VoiceOver calls "Search in Folder", when it is shown.
  static func field(in controller: DocumentWindowController) -> NSTextField? {
    views(NSTextField.self, in: controller) { $0.accessibilityLabel() == "Search in Folder" && $0.isEditable }.first
  }
  var field: NSTextField? { Self.field(in: controller) }

  /// The list VoiceOver calls "Search results", when it is shown.
  static func list(in controller: DocumentWindowController) -> NSOutlineView? {
    views(NSOutlineView.self, in: controller) { $0.accessibilityLabel() == "Search results" && ($0.enclosingScrollView?.frame.width ?? 0) > 0 }.first
  }
  var list: NSOutlineView? { Self.list(in: controller) }

  /// The toggle VoiceOver calls `label` beside the field.
  func toggle(_ label: String) -> NSButton? {
    Self.views(NSButton.self, in: controller) { $0.accessibilityLabel() == label && $0.frame.width > 0 }
      .first { button in field.map { button.convert(button.bounds, to: nil).midY.distance(to: $0.convert($0.bounds, to: nil).midY).magnitude < 20 } ?? false }
  }

  /// The line under the field that says what was found.
  static func summary(in controller: DocumentWindowController) -> String? {
    let pattern = try! NSRegularExpression(pattern: #"^([\d,. \x{A0}\x{202F}]+ results? in [\d,. \x{A0}\x{202F}]+ files?|No results|Invalid pattern|Searching…)"#)
    return views(NSTextField.self, in: controller) { label in
      !label.isEditable && pattern.firstMatch(in: label.stringValue, range: NSRange(location: 0, length: (label.stringValue as NSString).length)) != nil
    }.first?.stringValue
  }
  var summary: String? { Self.summary(in: controller) }

  /// `text` typed into the field in place of what is there, the field shown by ⇧⌘F if it is not.
  func type(_ text: String, in window: DocumentWindowController? = nil) async throws {
    let window = window ?? controller
    if Self.field(in: window) == nil { _ = await pressShiftCommandF() }
    let field = try #require(Self.field(in: window), "no search field")
    field.window!.makeFirstResponder(field)
    let editor = try #require(field.window!.firstResponder as? NSTextView, "the search field has no keys")
    editor.selectAll(nil)
    editor.insertText(text, replacementRange: editor.selectedRange())
    await settle(0.05)
  }

  /// A command given to the field as a key does (Up, Down, Return, Escape).
  func command(_ selector: Selector) async {
    guard let editor = controller.window.firstResponder as? NSTextView, editor.isFieldEditor else { Issue.record("the field has no keys"); return }
    editor.doCommand(by: selector)
    await settle()
  }

  /// Waits for the summary to say `text`.
  @discardableResult
  func found(_ text: String, in window: DocumentWindowController? = nil, timeout: Double = 5) async -> Bool {
    let there = await wait(timeout) { Self.summary(in: window ?? controller) == text }
    if !there { Issue.record("the summary says \(Self.summary(in: window ?? controller) ?? "nothing"), not \(text)") }
    return there
  }

  /// Each row as it is drawn: a file's name, or a match's line.
  func rows(_ list: NSOutlineView? = nil) -> [String] {
    guard let list = list ?? self.list else { return [] }
    return (0..<list.numberOfRows).map { (list.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? "" }
  }

  /// What VoiceOver says for each row.
  func spoken(_ list: NSOutlineView? = nil) -> [String] {
    guard let list = list ?? self.list else { return [] }
    return (0..<list.numberOfRows).map { (list.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.accessibilityLabel() ?? "" }
  }

  /// A click on `row` of the list, where the mouse would be.
  func click(row: Int, in list: NSOutlineView? = nil) async {
    guard let list = list ?? self.list else { Issue.record("no results list"); return }
    list.scrollRowToVisible(row)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let rect = list.convert(list.rect(ofRow: row), to: nil)
    let point = NSPoint(x: rect.minX + 40, y: rect.midY)
    let root = controller.window.contentView!
    let hit = root.hitTest(root.convert(point, from: nil))
    func event(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    hit?.mouseDown(with: event(.leftMouseDown))
    hit?.mouseUp(with: event(.leftMouseUp))
    await settle(0.3)
  }

  /// The row VoiceOver says is chosen.
  func chosen(_ list: NSOutlineView? = nil) -> Int? {
    guard let list = list ?? self.list else { return nil }
    return (0..<list.numberOfRows).first { list.rowView(atRow: $0, makeIfNecessary: true)?.isAccessibilitySelected() == true }
  }

  func tabs(of window: DocumentWindowController) -> [DocumentWindowController] {
    (window.window.tabGroup?.windows ?? [window.window]).compactMap { tab in app.controllers.first { $0.window === tab } }
  }

  func noWindowOnScreen() {
    for window in app.controllers { #expect(!window.window.isVisible, "a window was put on screen") }
  }

  let lisbonResults = ["the tram up to the castle after lunch", "no tram on Sunday mornings"]

  // MARK: the keys and the menus

  @Test func shiftCommandFShowsTheSearchWithItsFieldReadyAndPressedAgainHidesTheSidebar() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    let find = try #require(menuItem("Edit", "Find in Folder..."), "Edit > Find has no Find in Folder...")
    #expect(find.keyEquivalent == "F" && find.keyEquivalentModifierMask == [.command])
    let show = try #require(menuItem("View", "Show Search"), "View has no Show Search")
    #expect(show.keyEquivalent == "F" && show.keyEquivalentModifierMask == [.command])
    // ⇧⌘F was free: no other item of the menu has it
    func all(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + all($0.submenu?.items ?? []) } }
    let taken = all(app.makeMenu().items).filter { $0.keyEquivalent.lowercased() == "f" && $0.keyEquivalentModifierMask == [.command] && $0.keyEquivalent == "F" }
    #expect(taken.map(\.title).sorted() == ["Find in Folder...", "Show Search"])

    #expect(await pressShiftCommandF())
    let field = try #require(self.field, "⇧⌘F showed no search field")
    #expect((controller.window.firstResponder as? NSText)?.delegate === field, "the field does not have the keys")
    #expect(menuItem("View", "Hide Search") != nil)
    try await type("tram")
    await found("6 results in 4 files")

    // the keys back in the text, then ⇧⌘F: the field again, its text selected
    controller.window.makeFirstResponder(controller.textView)
    #expect(await pressShiftCommandF())
    let editor = try #require(controller.window.firstResponder as? NSTextView)
    #expect(editor.isFieldEditor && editor.delegate === self.field)
    #expect(editor.selectedRange() == NSRange(location: 0, length: 4))
    #expect(self.list != nil, "the sidebar was hidden while the field did not have the keys")

    // pressed while the field has the keys: the sidebar goes, the keys go back to the text
    #expect(await pressShiftCommandF())
    #expect(self.field == nil)
    #expect(self.list == nil)
    #expect(controller.window.firstResponder === controller.textView)
    #expect(menuItem("View", "Show Search") != nil)
    noWindowOnScreen()
  }

  @Test func theSwitchHasASearchViewAndItIsKeptForTheNextLaunch() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n"))
    await choose("View", "Show Search")
    let switcher = Self.views(NSButton.self, in: controller) { ["Outline", "Files", "Search"].contains($0.accessibilityLabel() ?? "") }
    #expect(switcher.map { $0.accessibilityLabel() ?? "" } == ["Outline", "Files", "Search"])
    #expect(field != nil)
    switcher.first?.performClick(nil)
    await settle()
    #expect(field == nil)
    #expect(OutlineTests.table(in: controller) != nil)
    switcher.last?.performClick(nil)
    await settle()
    #expect(field != nil)

    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    let next = again.newWindow(visibly: false)
    next.open(path: make("Travel/Ideas.md", "# Ideas\n"))
    await settle(0.3)
    #expect(Self.field(in: next) != nil, "the Search view was not kept")
    #expect(menuItem("View", "Hide Search", in: again) != nil)
  }

  // MARK: what it finds

  @Test func itFindsTheMatchesInTheFolderGroupedByFileWithEachLineAndItsMatchMarked() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    try await type("tram")
    await found("6 results in 4 files")
    let list = try #require(self.list)
    // by file, in the order of their places; the pictures folder, the dot folder, the PDF and the folder beside it
    // are not searched; a file nine folders down is
    #expect(rows(list) == ["deep.txt", "the tram at the bottom", "Budget.md", "24h tram ticket, 6.80", "Tram 28 twice",
                           "Lisbon.md"] + lisbonResults + ["Porto.md", "old tram 1 along the river"])
    // each file's count at its right
    let counts = (0..<list.numberOfRows).compactMap { row -> String? in
      guard let cell = list.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView, cell.textField?.stringValue.hasSuffix(".md") == true || cell.textField?.stringValue.hasSuffix(".txt") == true else { return nil }
      return cell.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.last { !$0.isEmpty }
    }
    #expect(counts == ["1", "2", "2", "1"])
    // the match is marked in its line in the accent colour
    let line = try #require((list.view(atColumn: 0, row: 3, makeIfNecessary: true) as? NSTableCellView)?.textField?.attributedStringValue)
    let marked = line.attribute(.backgroundColor, at: 4, effectiveRange: nil) as? NSColor
    #expect(marked != nil, "the match has no mark")
    #expect(line.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil, "the line around the match is marked too")
    let accent = controller.palette.accent.usingColorSpace(.sRGB)!, mark = marked?.usingColorSpace(.sRGB)
    #expect(abs((mark?.redComponent ?? 0) - accent.redComponent) < 0.01 && abs((mark?.blueComponent ?? 0) - accent.blueComponent) < 0.01)
    noWindowOnScreen()
  }

  @Test func aLongLineIsCutAroundItsMatch() async throws {
    let long = String(repeating: "words before it ", count: 20) + "the tram itself" + String(repeating: " and words after it", count: 40)
    make("Notes/long.md", "# Long\n\n" + long + "\n")
    controller.open(path: make("Notes/other.md", "# Other\n"))
    try await type("tram")
    await found("1 result in 1 file")
    let line = rows()[1]
    #expect(line.hasPrefix("…"))
    #expect(line.contains("the tram itself"))
    #expect((line as NSString).range(of: "tram").location < 40, "the match is not near the start of what is shown: \(line)")
    #expect(line.count < 260)
  }

  @Test func matchCaseAndARegularExpressionAreReadAsTheFindPanelReadsThem() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    try await type("tram")
    await found("6 results in 4 files")
    let matchCase = try #require(toggle("Match Case"), "no Aa beside the field")
    let regex = try #require(toggle("Regular Expression"), "no .* beside the field")
    matchCase.performClick(nil)
    await found("5 results in 4 files")
    #expect(!rows().contains("Tram 28 twice"))
    matchCase.performClick(nil)
    regex.performClick(nil)
    try await type(#"tram \d+"#)
    await found("2 results in 2 files")
    #expect(rows() == ["Budget.md", "Tram 28 twice", "Porto.md", "old tram 1 along the river"])
    // a pattern that cannot be read says so, and searches nothing
    try await type("(tram")
    await found("Invalid pattern")
    #expect(list == nil || rows().isEmpty)
    try await type("zebra")
    await found("No results")
    #expect(list == nil || rows().isEmpty)
    // the same text as plain text again: the brackets are letters
    regex.performClick(nil)
    try await type("(tram")
    await found("No results")
  }

  @Test func anOpenDocumentIsSearchedAsItsTextIsInTheEditorWithItsUnsavedChanges() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    let porto = app.open(path: documents.appendingPathComponent("Travel/Porto/Porto.md").path, from: nil, visibly: false, how: .inItsOwnWindow)!
    // unsaved: the tram line gone, and another one typed
    porto.textView.load("# Porto\n\nthe funicular, not the tram\ntram again\n")
    porto.textView.insertText(" ", replacementRange: NSRange(location: 0, length: 0))
    try await type("tram")
    await found("7 results in 4 files")
    #expect(rows().contains { $0.hasSuffix("funicular, not the tram") })
    #expect(!rows().contains("old tram 1 along the river"))
    noWindowOnScreen()
  }

  @Test func withoutAFolderTheSearchSaysSo() async throws {
    controller.textView.insertText("tram", replacementRange: NSRange(location: 0, length: 0))
    _ = await pressShiftCommandF()
    #expect(Self.views(NSTextField.self, in: controller) { $0.stringValue == "No folder open" }.count == 1)
    #expect(field == nil)
  }

  // MARK: opening a result

  @Test func aClickedResultOpensItsFileInATabWithTheMatchSelectedAndTheFindPanelCarryingTheSearch() async throws {
    fixture()
    let ideas = make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n")
    controller.open(path: ideas)
    try await type("tram")
    await found("6 results in 4 files")
    let row = try #require(rows().firstIndex(of: "no tram on Sunday mornings"))
    await click(row: row)
    let tabs = tabs(of: controller)
    #expect(tabs.count == 2, "the file did not open as a tab")
    let opened = try #require(tabs.last)
    #expect(opened !== controller)
    #expect(WriteMDApp.same(opened.path, documents.appendingPathComponent("Travel/Lisbon/Lisbon.md").path))
    let text = opened.textView.string as NSString
    let second = text.range(of: "tram", options: [], range: NSRange(location: text.range(of: "no tram").location, length: 10))
    #expect(opened.textView.selectedRange() == second, "the match is not selected")
    #expect(opened.window.firstResponder === opened.textView, "the keys are not in the text")
    #expect(opened.find.isShown, "the find panel did not open")
    #expect(opened.find.panel.searchField.stringValue == "tram")
    #expect(opened.find.currentRange == second)
    #expect(opened.find.countText == "2 of 2")
    // the new tab's sidebar shows the same search
    #expect(Self.field(in: opened)?.stringValue == "tram")
    #expect(await wait { Self.summary(in: opened) == "6 results in 4 files" })

    // ⌘G goes on from there: round to the file's first tram
    opened.find.performFind(.nextMatch, for: opened.textView)
    #expect(opened.find.currentRange == text.range(of: "tram"))
    noWindowOnScreen()
  }

  @Test func theFindPanelTakesTheOptionsAndAFileAlreadyOpenIsBroughtForward() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    let budget = app.open(path: documents.appendingPathComponent("Travel/Lisbon/Budget.md").path, from: controller, visibly: false, how: .inATab)!
    let before = app.controllers.count
    try await type(#"Tram \d+"#)
    try #require(toggle("Match Case")).performClick(nil)
    try #require(toggle("Regular Expression")).performClick(nil)
    await found("1 result in 1 file")
    await click(row: 1)
    #expect(app.controllers.count == before, "a second window was made for a file open already")
    let text = budget.textView.string as NSString
    #expect(budget.textView.selectedRange() == text.range(of: "Tram 28"))
    #expect(budget.find.isShown)
    #expect(budget.find.panel.matchCase && budget.find.panel.usesRegex)
    #expect(budget.find.panel.searchField.stringValue == #"Tram \d+"#)
    noWindowOnScreen()
  }

  @Test func upAndDownChooseAResultAndReturnOpensIt() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    try await type("tram")
    await found("6 results in 4 files")
    let list = try #require(self.list)
    await command(#selector(NSResponder.moveDown(_:)))
    #expect(chosen(list) == 1)
    await command(#selector(NSResponder.moveDown(_:)))
    // past the next file's name to its first line
    #expect(chosen(list) == 3)
    await command(#selector(NSResponder.moveDown(_:)))
    await command(#selector(NSResponder.moveUp(_:)))
    #expect(chosen(list) == 3)
    #expect(rows(list)[3] == "24h tram ticket, 6.80")
    await command(#selector(NSResponder.insertNewline(_:)))
    let opened = try #require(tabs(of: controller).last)
    #expect(WriteMDApp.same(opened.path, documents.appendingPathComponent("Travel/Lisbon/Budget.md").path))
    #expect(opened.textView.selectedRange() == (opened.textView.string as NSString).range(of: "tram"))
    noWindowOnScreen()
  }

  @Test func inTypewriterModeTheMatchOpenedComesToTheMiddle() async throws {
    let lines = (1...400).map { $0 == 300 ? "here is the tram we want" : "line \($0) of the long note" }
    make("Long/long.md", lines.joined(separator: "\n") + "\n")
    controller.open(path: make("Long/start.md", "# Start\n"))
    controller.window.setContentSize(NSSize(width: 1000, height: 700))
    store.setTypewriterMode(true)
    try await type("tram")
    await found("1 result in 1 file")
    await click(row: 1)
    let opened = try #require(tabs(of: controller).last)
    opened.window.setContentSize(NSSize(width: 1000, height: 700))
    await settle(0.5)
    let view = opened.textView
    let range = view.selectedRange()
    #expect(range == (view.string as NSString).range(of: "tram"))
    let layout = view.layoutManager!
    let line = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: view.textContainer!)
    let visible = view.enclosingScrollView!.documentVisibleRect
    #expect(abs(line.midY + view.textContainerOrigin.y - visible.midY) < 40, "the match's line is at \(line.midY), the middle at \(visible.midY)")
    store.setTypewriterMode(false)
  }

  // MARK: following the edits and the disk

  @Test func theResultsFollowTheEditsToAnOpenDocument() async throws {
    fixture()
    let ideas = make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n")
    controller.open(path: ideas)
    try await type("tram")
    await found("6 results in 4 files")
    controller.window.makeFirstResponder(controller.textView)
    let view = controller.textView
    view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
    view.insertText("Take the tram home.\n", replacementRange: view.selectedRange())
    await found("7 results in 5 files")
    #expect(rows().contains("Take the tram home."))
    view.insertText("", replacementRange: (view.string as NSString).range(of: "Take the tram home.\n"))
    await found("6 results in 4 files")
  }

  @Test func theResultsFollowTheDiskOneFolderAtATime() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    try await type("tram")
    await found("6 results in 4 files")
    let porto = make("Travel/Porto/More.md", "a tram to the sea\nthe last tram\n")
    await found("8 results in 5 files", timeout: 10)
    #expect(rows().contains("a tram to the sea"))
    try FileManager.default.removeItem(atPath: porto)
    make("Travel/Lisbon/Lisbon.md", "# Trip to Lisbon\n\nby foot today\n")
    await found("4 results in 3 files", timeout: 10)
    #expect(!rows().contains("the tram up to the castle after lunch"))
  }

  // MARK: limits

  @Test func theSearchStopsAtFiveThousandResultsAndLeavesOutFilesOverTenMegabytes() async throws {
    let lines = String(repeating: "a tram line\n", count: 300)
    for index in 0..<20 { make("Many/note\(String(format: "%02d", index)).md", lines) }
    let big = String(repeating: "tram ", count: 2_200_000)
    make("Many/zz-huge.md", big)
    controller.open(path: make("Many/start.md", "# Start\n"))
    try await type("tram")
    _ = await wait(20) { (Self.summary(in: controller) ?? "").contains("not searched") }
    let summary = Self.summary(in: controller) ?? ""
    // 200 lines shown for each file, 20 files: 4,000; the file over 10 MB is left out and said so
    #expect(summary.hasPrefix("\(4_000.formatted()) results in 20 files"), "\(summary)")
    #expect(summary.contains("1 file over 10 MB not searched"), "\(summary)")
    let counts = Set((0..<(list?.numberOfRows ?? 0)).compactMap { row -> String? in
      guard let cell = list?.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView, cell.textField?.stringValue.hasPrefix("note") == true else { return nil }
      return cell.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.last { !$0.isEmpty }
    })
    #expect(counts == ["200+"])

    // more files: the search stops at 5,000
    for index in 20..<30 { make("Many/more\(index).md", lines) }
    try await type("tra")
    try await type("tram")
    let stopped = await wait(20) { (Self.summary(in: controller) ?? "").contains("Search stopped at \(5_000.formatted()) results") }
    #expect(stopped, "no note that the search stopped")
    #expect(Self.summary(in: controller)?.hasPrefix("\(5_000.formatted()) results in 25 files") == true, "\(Self.summary(in: controller) ?? "")")
  }

  // MARK: the list

  @Test func filesOfTheSameNameShowTheirFolderAndAFileCanBeFolded() async throws {
    make("Trips/Lisbon/notes.md", "tram 28\n")
    make("Trips/Porto/notes.md", "tram 1\n")
    make("Trips/only.md", "a tram\n")
    controller.open(path: make("Trips/start.md", "# Start\n"))
    try await type("tram")
    await found("3 results in 3 files")
    let list = try #require(self.list)
    #expect(rows(list) == ["notes.md", "tram 28", "notes.md", "tram 1", "only.md", "a tram"])
    let folders = (0..<list.numberOfRows).compactMap { row -> String? in
      guard let cell = list.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView, cell.textField?.stringValue == "notes.md" else { return nil }
      return cell.subviews.compactMap { ($0 as? NSTextField) }.first { $0 !== cell.textField && !$0.isHidden && !$0.stringValue.isEmpty && Int($0.stringValue) == nil }?.stringValue
    }
    #expect(folders == ["Lisbon", "Porto"])
    // a press on a file's name folds its lines away, and again brings them back
    await click(row: 0)
    #expect(rows(list) == ["notes.md", "notes.md", "tram 1", "only.md", "a tram"])
    await click(row: 0)
    #expect(rows(list).count == 6)
    // a folded file's lines are passed over by the keys
    await click(row: 2)
    #expect(rows(list) == ["notes.md", "tram 28", "notes.md", "only.md", "a tram"])
    try await type("tram")
    await command(#selector(NSResponder.moveDown(_:)))
    await command(#selector(NSResponder.moveDown(_:)))
    #expect(chosen(list).map { rows(list)[$0] } == "a tram")
  }

  @Test func voiceOverReadsTheResultsAsAListGroupedByFile() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n\nA walk by the river.\n"))
    try await type("tram")
    await found("6 results in 4 files")
    let list = try #require(self.list)
    let said = spoken(list)
    #expect(said.first == "deep.txt, 1 result, expanded")
    #expect(said.contains("Lisbon.md, 2 results, expanded"))
    #expect(said.contains("no tram on Sunday mornings, Lisbon.md"))
    #expect(list.level(forRow: 0) == 0 && list.level(forRow: 1) == 1)
    #expect(toggle("Match Case")?.accessibilityValue() as? Bool == false)
  }

  /// At the narrowest sidebar, 200 points, the switch's three names and the search's field with its two toggles fit
  /// without touching, in a dark, a light and a picture profile and at the largest zoom (which the sidebar ignores).
  @Test func atTheNarrowestSidebarTheSwitchAndTheFieldFitInEveryProfileAndZoom() async throws {
    fixture()
    controller.window.setContentSize(NSSize(width: 1000, height: 600))
    store.setOutlineWidth(SettingsStore.outlineWidthRange.lowerBound)
    #expect(store.outlineWidth == 200)
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n"))
    try await type("tram")
    await found("6 results in 4 files")
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: root).path, kind: .image)
    for (name, theme, zoom) in [("dark", CustomTheme.dark, 100), ("light", CustomTheme.light, 100), ("picture", pictured, 100), ("dark", CustomTheme.dark, SettingsStore.textZoomRange.upperBound)] {
      try store.mutate(.activeProfileCustomTheme(theme))
      store.setTextZoom(zoom)
      await settle(0.3)
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let field = try #require(self.field, "\(name)")
      let column = try #require(field.superview?.superview?.superview)
      #expect(column.frame.width == 200, "\(name) at \(zoom)%")
      let buttons = Self.views(NSButton.self, in: controller) { ["Outline", "Files", "Search", "Review"].contains($0.accessibilityLabel() ?? "") }
      #expect(buttons.count == 4)
      for button in buttons {
        let frame = button.convert(button.bounds, to: column)
        let title = button.attributedTitle.size().width
        // the name with room around it, inside the column
        #expect(title + 8 <= frame.width, "\(button.title) is crowded in \(name) at \(zoom)%: \(title) in \(frame.width)")
        #expect(column.bounds.contains(frame), "\(button.title) is cut off in \(name)")
      }
      for (index, one) in buttons.enumerated() {
        for other in buttons[(index + 1)...] {
          #expect(!one.convert(one.bounds, to: column).intersects(other.convert(other.bounds, to: column)))
        }
      }
      // the field keeps room to type in, and its two toggles are inside its box
      let box = try #require(field.superview?.superview)
      #expect(field.frame.width >= 100, "the field is \(field.frame.width) wide in \(name)")
      for label in ["Match Case", "Regular Expression"] {
        let toggle = try #require(self.toggle(label))
        #expect(box.bounds.contains(toggle.convert(toggle.bounds, to: box)), "\(label) is cut off in \(name)")
        #expect(!toggle.convert(toggle.bounds, to: box).intersects(field.convert(field.bounds, to: box)),
                "\(label) at \(toggle.convert(toggle.bounds, to: box)) over the field at \(field.convert(field.bounds, to: box)) in \(name)")
      }
    }
    store.setTextZoom(100)
  }

  @Test func aNarrowWindowPutsTheSearchAsideAndTheZoomDoesNotScaleIt() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n"))
    controller.window.setContentSize(NSSize(width: 900, height: 600))
    try await type("tram")
    await found("6 results in 4 files")
    let font = (list?.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTableCellView)?.textField?.font?.pointSize
    store.setTextZoom(150)
    await settle()
    #expect((list?.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTableCellView)?.textField?.font?.pointSize == font)
    store.setTextZoom(100)
    controller.window.setContentSize(NSSize(width: 579, height: 600))
    await settle()
    #expect(field == nil, "the search stayed in a window too narrow for it")
    controller.window.setContentSize(NSSize(width: 900, height: 600))
    await settle()
    #expect(field?.stringValue == "tram")
  }
}
