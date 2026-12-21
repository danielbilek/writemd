import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The Files view of the sidebar, as a person uses it: View > Show Files and ⌃⌘E, the switch between Outline and Files,
/// what the tree lists, the current file marked, a click on a file, a folder expanded, a file dragged into the text, and
/// what Finder or another program does to the folder while it is shown. The windows are never put on screen. The view is
/// found as a person or VoiceOver finds it, by what it shows and says, so these compile against a build without it too,
/// and fail there.
@MainActor struct FilesViewTests {
  let root: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController
  /// The folder the files are in; the settings are beside it, out of the tree.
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

  /// A file in `documents`, by its relative path, with its folders made.
  @discardableResult
  func make(_ path: String, _ content: String = "Words.\n") -> String {
    let url = documents.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  func url(_ path: String) -> URL { documents.appendingPathComponent(path) }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.2) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
  }

  /// Waits, at most `timeout` seconds, until `done`.
  func wait(_ timeout: Double = 5, until done: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while Date() < end {
      if done() { return true }
      await settle(0.02)
    }
    return done()
  }

  /// The tree of the mockup: Travel, with a folder of notes in it, one with pictures beside it, a folder of its own and
  /// a folder with nothing shown in it; beside Travel a file of another kind and a dot file, and another folder.
  func fixture() {
    make("Travel/Ideas.md", "# Ideas\n")
    make("Travel/Inbox.md")
    make("Travel/Work/plan.md")
    make("Travel/Porto/notes.txt", "Porto notes\n")
    make("Travel/Lisbon/Lisbon.md", "# Trip to Lisbon\n")
    make("Travel/Lisbon/Packing.md", "# Packing\n")
    make("Travel/Lisbon/Budget.md", "# Budget\n")
    make("Travel/Lisbon/Lisbon.assets/tram.png", Self.png)
    make("Travel/cover.pdf", "not a document")
    make("Travel/.hidden.md", "a dot file")
    make("Other/todo.md", "- [ ] pack\n")
  }

  /// A small picture's bytes, as a PNG file holds them.
  static let png: String = {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.setColor(.red, atX: 0, y: 0)
    return String(data: rep.representation(using: .png, properties: [:])!, encoding: .isoLatin1)!
  }()

  // MARK: the menu and the switch

  func viewItem(_ title: String, in app: WriteMDApp? = nil) -> NSMenuItem? {
    (app ?? self.app).makeMenu().items.first { $0.submenu?.title == "View" }?.submenu?.items.first { $0.title == title }
  }

  func choose(_ title: String, in app: WriteMDApp? = nil) async {
    guard let item = viewItem(title, in: app), let action = item.action else { Issue.record("View has no \(title)"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle()
  }

  /// The sidebar on Files, by the menu as a person finds it: shown if it is not.
  func showFiles() async {
    if viewItem("Show Files") != nil { await choose("Show Files") } else { await settle() }
  }

  /// ⌃⌘ and a letter, as the keyboard sends it, to the menu: whether the menu took it.
  func press(_ letter: String, _ code: UInt16) -> Bool {
    let control = UnicodeScalar(letter.unicodeScalars.first!.value - 96)!
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .control], timestamp: 0,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: String(control),
                                 charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
    return app.makeMenu().performKeyEquivalent(with: event)
  }

  // MARK: the view, as it is found on screen

  /// The table VoiceOver calls "Files", when it is shown.
  static func table(in controller: DocumentWindowController) -> NSTableView? {
    controller.window.contentView?.layoutSubtreeIfNeeded()
    func find(_ view: NSView) -> NSTableView? {
      if let table = view as? NSTableView, table.accessibilityLabel() == "Files", !table.isHiddenOrHasHiddenAncestor,
         (table.enclosingScrollView?.frame.width ?? 0) > 0 { return table }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    return controller.window.contentView.flatMap(find)
  }
  var table: NSTableView? { Self.table(in: controller) }

  /// The outline's list, when the sidebar shows it (OutlineTests' lookup).
  static func outlineTable(in controller: DocumentWindowController) -> NSTableView? { OutlineTests.table(in: controller) }

  /// The Files table once it has `count` rows, or nil if it never does.
  func rows(_ count: Int, in window: DocumentWindowController? = nil) async -> NSTableView? {
    var found: NSTableView?
    let there = await wait { found = Self.table(in: window ?? self.controller); return found?.numberOfRows == count }
    return there ? found : nil
  }

  /// Each row's cell, made if it is not on screen.
  func cells(_ table: NSTableView) -> [NSTableCellView] {
    (0..<table.numberOfRows).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView }
  }

  /// The names as they are drawn.
  func names(_ table: NSTableView) -> [String] { cells(table).map { $0.textField?.stringValue ?? "" } }
  /// What VoiceOver says for each row.
  func spoken(_ table: NSTableView) -> [String] { cells(table).map { $0.accessibilityLabel() ?? "" } }

  /// The row of the file that is marked, as VoiceOver hears it.
  func marked(_ table: NSTableView) -> Int? {
    (0..<table.numberOfRows).first { table.rowView(atRow: $0, makeIfNecessary: true)?.isAccessibilitySelected() == true }
  }

  /// The switch at the top of the sidebar: its buttons, as VoiceOver names them.
  static func switchButtons(in controller: DocumentWindowController) -> [NSButton] {
    func find(_ view: NSView) -> [NSButton] {
      var found: [NSButton] = []
      if let button = view as? NSButton, ["Outline", "Files"].contains(button.accessibilityLabel() ?? ""), !button.isHiddenOrHasHiddenAncestor {
        found.append(button)
      }
      for sub in view.subviews { found += find(sub) }
      return found
    }
    return controller.window.contentView.map(find) ?? []
  }

  /// The button VoiceOver calls "New File" (the + beside the folder's name).
  func plusButton(in window: DocumentWindowController? = nil) -> NSButton? {
    func find(_ view: NSView) -> NSButton? {
      if let button = view as? NSButton, button.accessibilityLabel() == "New File", !button.isHiddenOrHasHiddenAncestor { return button }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    return (window ?? controller).window.contentView.flatMap(find)
  }

  /// A label shown in `window` with `text`, when there is one.
  func label(_ text: String, in window: DocumentWindowController? = nil) -> NSTextField? {
    func find(_ view: NSView) -> NSTextField? {
      if let label = view as? NSTextField, label.stringValue == text, !label.isHiddenOrHasHiddenAncestor { return label }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    return (window ?? controller).window.contentView.flatMap(find)
  }

  /// The row of `name`, scrolled to first.
  func row(_ name: String, in table: NSTableView) -> Int? {
    let row = names(table).firstIndex(of: name)
    if let row { table.scrollRowToVisible(row) }
    controller.window.contentView?.layoutSubtreeIfNeeded()
    return row
  }

  /// A click at `point` in the window, where the mouse would be.
  func click(at point: NSPoint, modifiers: NSEvent.ModifierFlags = [], in window: DocumentWindowController? = nil) async {
    let window = window ?? controller
    guard let root = window.window.contentView else { Issue.record("no window"); return }
    let hit = root.hitTest(root.convert(point, from: nil))
    func event(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    hit?.mouseDown(with: event(.leftMouseDown))
    hit?.mouseUp(with: event(.leftMouseUp))
    await settle(0.2)
  }

  /// A click on `row`, `dx` points in from the row's left edge.
  func click(row: Int, dx: CGFloat = 44, modifiers: NSEvent.ModifierFlags = [], table: NSTableView? = nil, in window: DocumentWindowController? = nil) async {
    guard let table = table ?? self.table else { Issue.record("no Files view"); return }
    table.scrollRowToVisible(row)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let rect = table.convert(table.rect(ofRow: row), to: nil)
    await click(at: NSPoint(x: rect.minX + dx, y: rect.midY), modifiers: modifiers, in: window)
  }

  /// The disclosure triangle of the folder in `row`, pressed as a click on it does.
  func pressTriangle(row: Int, in table: NSTableView, in window: DocumentWindowController? = nil) async {
    table.scrollRowToVisible(row)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let rect = table.convert(table.rect(ofRow: row), to: nil)
    // where the row's triangle is, as deep in the tree as the row is
    let depth = (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView)?.depth ?? 0
    let point = NSPoint(x: rect.minX + 17 + CGFloat(depth) * 14, y: rect.midY)
    let root = (window ?? controller).window.contentView!
    let hit = root.hitTest(root.convert(point, from: nil))
    guard let button = hit as? NSButton else { Issue.record("no disclosure triangle at the row's left, but \(String(describing: hit))"); return }
    button.performClick(nil)
    await settle(0.2)
  }

  /// The context menu as a right-click on `row` shows it; on no row, the menu of the folder itself.
  func menu(row: Int? = nil, in table: NSTableView? = nil) -> NSMenu? {
    guard let table else { return nil }
    let point: NSPoint
    if let row {
      table.scrollRowToVisible(row)
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let rect = table.convert(table.rect(ofRow: row), to: nil)
      point = NSPoint(x: rect.minX + 44, y: rect.midY)
    } else {
      point = table.convert(NSPoint(x: 40, y: table.bounds.height - 4), to: nil)
    }
    let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                   windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    return table.menu(for: event)
  }

  /// Chooses the item called `title` from `menu`, as a click on it does.
  func choose(_ title: String, from menu: NSMenu?) async {
    guard let item = menu?.items.first(where: { $0.title == title }), let action = item.action else { Issue.record("no \(title) in the menu"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle(0.3)
  }

  /// Where the row's name starts, from the left of the window.
  func nameX(_ row: Int, in table: NSTableView) -> CGFloat {
    let field = cells(table)[row].textField!
    return field.convert(field.bounds, to: nil).minX
  }

  /// The windows of `window`'s tab group, in the order of their tabs.
  func tabs(of window: DocumentWindowController) -> [DocumentWindowController] {
    (window.window.tabGroup?.windows ?? [window.window]).compactMap { tab in app.controllers.first { $0.window === tab } }
  }

  // MARK: the switch

  @Test func viewShowFilesShowsTheFolderInTheSidebarInsteadOfTheOutlineAndTheSwitchGoesBack() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    let item = viewItem("Show Files")
    #expect(item?.keyEquivalent == "e")
    #expect(item?.keyEquivalentModifierMask == [.command, .control])
    await showFiles()
    let table = try #require(await rows(5))
    // folders first, then files, alphabetical; other files and dot files are not listed
    #expect(names(table) == ["Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md"])
    #expect(Self.outlineTable(in: controller) == nil)
    #expect(viewItem("Hide Files") != nil)
    #expect(viewItem("Show Outline") != nil)
    #expect(label("TRAVEL") != nil)   // the folder's name as a caption

    // the switch: Outline again, and the Files list goes
    let switcher = Self.switchButtons(in: controller)
    #expect(switcher.map { $0.accessibilityLabel() ?? "" } == ["Outline", "Files"])
    switcher[0].performClick(nil)
    await settle()
    #expect(self.table == nil)
    #expect(Self.outlineTable(in: controller) != nil)
    #expect(viewItem("Hide Outline") != nil)
    #expect(viewItem("Show Files") != nil)
    switcher[1].performClick(nil)
    await settle()
    #expect(names(try #require(await rows(5))) == ["Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md"])
    #expect(viewItem("Hide Files") != nil)
    #expect(Self.outlineTable(in: controller) == nil)
  }

  @Test func controlCommandEShowsTheFilesAndPressingItAgainHidesTheSidebar() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    #expect(press("e", 14))
    _ = try #require(await rows(5))
    #expect(viewItem("Hide Files") != nil)
    // ⌃⌘O while Files is shown: the outline, not a hide
    #expect(press("o", 31))
    await settle()
    #expect(table == nil)
    #expect(Self.outlineTable(in: controller) != nil)
    #expect(press("o", 31))
    await settle()
    #expect(table == nil)
    #expect(Self.outlineTable(in: controller) == nil)
    let show = try #require(viewItem("Show Files"))
    #expect(show.keyEquivalent == "e" && show.keyEquivalentModifierMask == [.command, .control])
    // ⌘E alone is still Use Selection for Find: it does not touch the sidebar
    let plain = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: "e", charactersIgnoringModifiers: "e",
                                 isARepeat: false, keyCode: 14)!
    _ = app.makeMenu().performKeyEquivalent(with: plain)
    await settle()
    #expect(table == nil)
    #expect(press("e", 14))
    _ = try #require(await rows(5))
  }

  @Test func theChosenViewAndWhetherTheSidebarIsShownAreKeptForTheNextLaunch() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let other = app.newWindow(visibly: false)
    other.open(path: make("Other/todo.md"))
    let others = try #require(await rows(1, in: other))
    #expect(names(others) == ["todo.md"])   // every window, each its own folder
    #expect(Self.table(in: other) != nil)

    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    let next = again.newWindow(visibly: false)
    next.open(path: make("Travel/Ideas.md"))
    _ = try #require(await rows(5, in: next))
    #expect(viewItem("Hide Files", in: again) != nil)
    await choose("Hide Files", in: again)
    #expect(Self.table(in: next) == nil)
    let third = WriteMDApp(store: SettingsStore(fileURL: store.fileURL)).newWindow(visibly: false)
    third.open(path: make("Travel/Ideas.md"))
    await settle(0.3)
    #expect(Self.table(in: third) == nil)
    #expect(Self.outlineTable(in: third) == nil)
  }

  /// A settings file from before there were two views, with the outline on: the sidebar still shows the outline.
  @Test func aSettingsFileWithTheOutlineOnStillShowsTheOutline() async throws {
    fixture()
    let old = root.appendingPathComponent("old/config.json")
    try! FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! #"{"outlineShown": true}"#.write(to: old, atomically: true, encoding: .utf8)
    let before = WriteMDApp(store: SettingsStore(fileURL: old))
    let window = before.newWindow(visibly: false)
    window.open(path: make("Travel/Ideas.md"))
    await settle(0.3)
    #expect(Self.outlineTable(in: window) != nil)
    #expect(Self.table(in: window) == nil)
    #expect(viewItem("Hide Outline", in: before) != nil)
    #expect(viewItem("Show Files", in: before)?.keyEquivalent == "e")
  }

  // MARK: what it lists

  @Test func itListsFoldersAndMarkdownAndTextFilesOnlyWithDotFilesAndOtherFilesLeftOut() async throws {
    fixture()
    controller.open(path: make("Travel/Lisbon/Lisbon.md"))
    await showFiles()
    var table = try #require(await rows(4))
    #expect(names(table) == ["Lisbon.assets", "Budget.md", "Lisbon.md", "Packing.md"])
    #expect(label("LISBON") != nil)
    // an .assets folder is dimmed and starts collapsed
    #expect(cells(table)[0].textField?.textColor == controller.palette.textMuted)
    #expect(spoken(table) == ["Lisbon.assets, folder of pictures, collapsed", "Budget.md, file", "Lisbon.md, file", "Packing.md, file"])
    await pressTriangle(row: 0, in: table)
    // expanded, it shows its pictures
    table = try #require(await rows(5))
    #expect(names(table) == ["Lisbon.assets", "tram.png", "Budget.md", "Lisbon.md", "Packing.md"])
    #expect(spoken(table) == ["Lisbon.assets, folder of pictures, expanded", "tram.png, file", "Budget.md, file", "Lisbon.md, file", "Packing.md, file"])
  }

  @Test func theCurrentDocumentIsMarkedAndAFileWithUnsavedChangesInAnyWindowHasADot() async throws {
    fixture()
    controller.open(path: make("Travel/Lisbon/Lisbon.md"))
    let other = app.newWindow(visibly: false)
    other.open(path: make("Travel/Lisbon/Packing.md"))
    await showFiles()
    let table = try #require(await rows(4))
    #expect(marked(table) == 2)
    other.textView.insertText("More ", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.2)
    #expect(spoken(table)[3] == "Packing.md, file, unsaved")
    #expect(cells(table)[3].subviews.contains { ($0 as? NSTextField)?.stringValue == "●" && !$0.isHidden })
    other.textView.insertText("", replacementRange: NSRange(location: 0, length: 5))
    await settle(0.2)
    #expect(spoken(try #require(table))[3] == "Packing.md, file")
    // a file opened in this window is the marked one
    controller.open(path: make("Travel/Lisbon/Budget.md"))
    #expect(marked(try #require(table)) == 1)
  }

  @Test func withoutAFolderTheViewSaysSoAndMakesNothing() async throws {
    await showFiles()
    #expect(label("No folder open") != nil)
    #expect(plusButton()?.isEnabled == false)
  }

  // MARK: a click

  @Test(arguments: [NSWindow.UserTabbingPreference.manual, .always])
  func aClickOnAFileOpensItAsATabAfterTheCurrentOneWhateverTheTabSetting(preference: NSWindow.UserTabbingPreference) async throws {
    fixture()
    app.tabbingPreference = { preference }
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    // a tab of the window the file was chosen in, after the tab in front; that window keeps its file
    await click(row: try #require(row("Inbox.md", in: table)), table: table)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Inbox.md"])
    #expect(controller.name == "Ideas.md")
    // files opened one after another from the same window keep their order
    await pressTriangle(row: try #require(row("Lisbon", in: table)), in: table)
    let open = try #require(await rows(9))
    await click(row: try #require(row("Budget.md", in: open)), table: open)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Inbox.md", "Budget.md"])
    // a file a window shows already is brought forward, not opened twice
    await click(row: try #require(row("Inbox.md", in: open)), table: open)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Inbox.md", "Budget.md"])
    #expect(app.controllers.count == 3)
    #expect(app.controllers.allSatisfy { !$0.window.isVisible })
  }

  /// An empty untitled tab in front with a folder takes the file chosen in it: no second tab.
  @Test func anEmptyUntitledTabThatHasAFolderTakesTheFileChosenInIt() async throws {
    fixture()
    app.tabbingPreference = { .manual }
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let empty = app.newTab(visibly: false, from: controller)
    empty.open(folder: documents.appendingPathComponent("Travel/Lisbon", isDirectory: true))
    let table = try #require(await rows(4, in: empty))
    await click(row: try #require(row("Packing.md", in: table)), table: table, in: empty)
    #expect(empty.name == "Packing.md" && !empty.isEmptyUntitled)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Packing.md"])
    #expect(app.controllers.count == 2)
  }

  @Test(arguments: [NSWindow.UserTabbingPreference.manual, .always])
  func commandClickAndOpenInNewWindowOpenAWindowOfTheirOwnWhateverTheTabSetting(preference: NSWindow.UserTabbingPreference) async throws {
    fixture()
    app.tabbingPreference = { preference }
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    var table = try #require(await rows(5))
    // ⌘-click: a window of its own, whatever the setting
    await click(row: try #require(row("Inbox.md", in: table)), modifiers: [.command], table: table)
    #expect(app.controllers.count == 2)
    #expect(app.controllers.last?.name == "Inbox.md")
    #expect(app.controllers.last?.window.tabGroup?.windows.count ?? 1 == 1)
    await pressTriangle(row: try #require(row("Lisbon", in: table)), in: table)
    table = try #require(await rows(9))
    // the context menu's Open in New Window: a window of its own again
    await choose("Open in New Window", from: menu(row: row("Ideas.md", in: table), in: table))
    #expect(app.controllers.count == 2)   // shown in this window already: brought forward, never twice
    await choose("Open in New Window", from: menu(row: row("Packing.md", in: table), in: table))
    #expect(app.controllers.count == 3)
    #expect(app.controllers.last?.name == "Packing.md")
    #expect(app.controllers.last?.window.tabGroup?.windows.count ?? 1 == 1)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md"])
    #expect(app.controllers.allSatisfy { !$0.window.isVisible })
  }

  // MARK: folders

  @Test func aFolderExpandsLazilyAndStaysExpandedForTheNextLaunch() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    var table = try #require(await rows(5))
    await pressTriangle(row: try #require(row("Lisbon", in: table)), in: table)
    table = try #require(await rows(9))
    // indented one level in; a file has no icon, so its name starts where a folder's icon does
    #expect(names(table) == ["Lisbon", "Lisbon.assets", "Budget.md", "Lisbon.md", "Packing.md", "Porto", "Work", "Ideas.md", "Inbox.md"])
    #expect(nameX(1, in: table) - nameX(0, in: table) == 14)
    #expect(nameX(2, in: table) == nameX(1, in: table) - 20)
    #expect(nameX(3, in: table) == nameX(2, in: table))
    #expect(spoken(table)[0] == "Lisbon, folder, expanded")
    // a click on the folder's name closes it again
    await click(row: 0, table: table)
    #expect(names(try #require(await rows(5))) == ["Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md"])
    #expect(spoken(try #require(table))[0] == "Lisbon, folder, collapsed")

    // the next launch: Porto was expanded, and still is
    table = try #require(table)
    await pressTriangle(row: try #require(row("Porto", in: table)), in: table)
    _ = try #require(await rows(6))
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    let next = again.newWindow(visibly: false)
    next.open(path: make("Travel/Ideas.md"))
    let reopened = try #require(await rows(6, in: next))
    #expect(names(reopened) == ["Lisbon", "Porto", "notes.txt", "Work", "Ideas.md", "Inbox.md"])
  }

  @Test func aDeepTreeIsIndentedByLevelAndLongNamesAreCutWithTheWholeNameAsATooltip() async throws {
    let long = "A note whose name goes on and on well past the width of the sidebar column.md"
    make("a/b/c/d/deep.md", "# Deep\n")
    make("a/b/c/d/e/e.md", "# E\n")
    make("a/b/c/d/e/f/f.md", "# F\n")
    make("a/b/c/d/e/f/g/g.md", "# G\n")
    controller.open(path: make("a/b/c/d/deep.md"))
    await showFiles()
    var table = try #require(await rows(2))
    #expect(names(table) == ["e", "deep.md"])
    for (folder, count) in [(0, 4), (1, 6), (2, 7)] {
      await pressTriangle(row: folder, in: table)
      table = try #require(await rows(count))
    }
    #expect(names(table) == ["e", "f", "g", "g.md", "f.md", "e.md", "deep.md"])
    // each level one step in: a folder's name past its triangle and icon, a file's where the icon is
    let x = (0..<7).map { nameX($0, in: table) }
    #expect(x[1] - x[0] == 14 && x[2] - x[1] == 14)
    #expect(x[5] - x[6] == 14 && x[4] - x[5] == 14 && x[3] - x[4] == 14)
    #expect(x[6] + 20 == x[0] && x[3] + 20 - 14 == x[2])
    #expect(cells(table)[0].toolTip == "e")
    make("a/b/c/d/\(long)", "# Long\n")
    controller.open(path: make("a/b/c/d/deep.md"))
    table = try #require(await rows(8))
    let cut = try #require(names(table).firstIndex(of: long))
    #expect(cells(table)[cut].toolTip == long)
    #expect(cells(table)[cut].textField?.lineBreakMode == .byTruncatingTail)
  }

  @Test func theFilesFollowTheDocument() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    _ = try #require(await rows(5))
    controller.open(path: make("Other/todo.md"))
    #expect(names(try #require(await rows(1))) == ["todo.md"])
    #expect(label("OTHER") != nil)
    let untitled = app.newWindow(visibly: false)
    #expect(await wait { self.label("No folder open", in: untitled) != nil })
  }

  @Test func pastTwoThousandEntriesAFolderSaysHowManyMoreItHas() async throws {
    try! FileManager.default.createDirectory(at: url("Big"), withIntermediateDirectories: true)
    for n in 1...2_005 { FileManager.default.createFile(atPath: url(String(format: "Big/note%04d.md", n)).path, contents: nil) }
    controller.open(path: url("Big/note0001.md").path)
    await showFiles()
    let table = try #require(await rows(2_001), "the folder's rows")
    #expect(names(table).first == "note0001.md")
    #expect(names(table)[1_999] == "note2000.md")
    #expect(names(table).last == "5 more…")
    #expect(cells(table).last?.accessibilityLabel() == "5 more…")
  }

  // MARK: live

  @Test func whatChangesOnDiskWhileTheFolderIsShownAppearsAndGoes() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    make("Travel/After.md", "new\n")
    #expect(await wait(15) { self.names(table) == ["Lisbon", "Porto", "Work", "After.md", "Ideas.md", "Inbox.md"] })
    try! FileManager.default.removeItem(at: url("Travel/Inbox.md"))
    #expect(await wait(15) { !self.names(table).contains("Inbox.md") })
    try! FileManager.default.moveItem(at: url("Travel/Ideas.md"), to: url("Travel/Zebras.md"))
    #expect(await wait(15) { !self.names(table).contains("Ideas.md") })
    #expect(names(table) == ["Lisbon", "Porto", "Work", "After.md", "Zebras.md"])
    // inside a folder that is open
    await pressTriangle(row: try #require(row("Porto", in: table)), in: table)
    _ = try #require(await rows(6))
    try! FileManager.default.moveItem(at: url("Travel/Porto/notes.txt"), to: url("Travel/Porto/gone.txt"))
    #expect(await wait(15) { self.names(table) == ["Lisbon", "Porto", "gone.txt", "Work", "After.md", "Zebras.md"] })
    // a folder renamed from outside
    try! FileManager.default.moveItem(at: url("Travel/Work"), to: url("Travel/Done"))
    #expect(await wait(15) { self.names(table) == ["Done", "Lisbon", "Porto", "gone.txt", "After.md", "Zebras.md"] })
  }

  // MARK: the context menu

  @Test func theContextMenuHasTheFilesActionsForARowAndForTheFolderItself() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    func titles(_ menu: NSMenu?) -> [String] { menu?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? [] }
    #expect(titles(menu(row: row("Inbox.md", in: table), in: table))
            == ["Open", "Open in New Window", "-", "New File", "New Folder", "-", "Rename", "Move to Trash", "-", "Reveal in Finder", "Copy Path"])
    #expect(titles(menu(row: row("Porto", in: table), in: table))
            == ["Open", "-", "New File", "New Folder", "-", "Rename", "Move to Trash", "-", "Reveal in Finder", "Copy Path"])
    #expect(titles(menu(in: table)) == ["New File", "New Folder"])
    // Open on a folder opens the folder; on a file, the file
    await choose("Open", from: menu(row: row("Porto", in: table), in: table))
    #expect(names(try #require(await rows(6))) == ["Lisbon", "Porto", "notes.txt", "Work", "Ideas.md", "Inbox.md"])
    await choose("Open", from: menu(row: row("Inbox.md", in: table), in: table))
    #expect(app.controllers.count == 2 && app.controllers.last?.name == "Inbox.md")
  }

  // MARK: its size and place

  @Test func narrowWindowsPutTheFilesAsideAsTheOutlineAndTextZoomDoesNotScaleThem() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    let before = (cells(table)[0].textField?.font?.pointSize, table.rowHeight)
    store.setTextZoom(150)
    await settle()
    #expect((cells(table)[0].textField?.font?.pointSize, table.rowHeight) == before)
    #expect((controller.textView.font?.pointSize ?? 0) > before.0!)
    store.setTextZoom(100)
    controller.window.setContentSize(NSSize(width: 579, height: 600))
    await settle()
    #expect(self.table == nil)
    controller.window.setContentSize(NSSize(width: 900, height: 600))
    await settle()
    #expect(self.table != nil)
    // side by side, the two panes need their room
    controller.toggleSplitView()
    controller.window.setContentSize(NSSize(width: 220 + 720 - 1, height: 600))
    await settle()
    #expect(self.table == nil)
    controller.window.setContentSize(NSSize(width: 220 + 720, height: 600))
    await settle()
    #expect(self.table != nil)
    controller.toggleSplitView()
  }

  // MARK: dragging into the text

  /// What the table puts on a pasteboard when the row called `name` is dragged, on a pasteboard of the test's own;
  /// nil when the row is not there or cannot be dragged.
  func dragged(_ name: String, in table: NSTableView) -> NSPasteboard? {
    guard let row = names(table).firstIndex(of: name),
          let item = (table.dataSource as? NSTableViewDataSource)?.tableView?(table, pasteboardWriterForRow: row) else { return nil }
    let board = NSPasteboard(name: NSPasteboard.Name("WriteMDFilesTests-\(UUID().uuidString)"))
    board.writeObjects([item])
    return board
  }

  @Test func aFileDraggedFromTheTreeIntoTheTextBecomesALinkRelativeToTheDocument() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "See also:"))
    await showFiles()
    var table = try #require(await rows(5))
    await pressTriangle(row: try #require(row("Porto", in: table)), in: table)
    table = try #require(await rows(6))
    let notes = try #require(dragged("notes.txt", in: table))
    defer { notes.releaseGlobally() }
    #expect(controller.textView.takesDrop(notes))
    #expect(controller.textView.takeDrop(notes, at: 10))
    await settle()
    #expect(controller.textView.string == "See also:[notes](Porto/notes.txt)")
    #expect(app.controllers.count == 1)   // not opened, as a file dropped from Finder is

    // a picture: a picture link, as a picture dropped from Finder is linked where it is
    await pressTriangle(row: try #require(row("Lisbon", in: table)), in: table)
    table = try #require(await rows(10))
    await pressTriangle(row: 1, in: table)
    table = try #require(await rows(11))
    let picture = try #require(dragged("tram.png", in: table))
    defer { picture.releaseGlobally() }
    #expect(controller.textView.takeDrop(picture, at: nil))
    #expect(await wait { self.controller.textView.string.hasSuffix("![tram](Lisbon/Lisbon.assets/tram.png)") })
    #expect(!FileManager.default.fileExists(atPath: url("Travel/Ideas.assets").path))   // linked, not copied

    // an untitled text: the whole path
    let untitled = app.newWindow(visibly: false)
    #expect(untitled.textView.takeDrop(notes, at: nil))
    await settle()
    #expect(untitled.textView.string == "[notes](\(url("Travel/Porto/notes.txt").path))")
  }

  @Test func aFolderDraggedIntoTheTextIsNotTakenAndAFileDroppedFromFinderIsStillOpened() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md", "Words.\n"))
    await showFiles()
    let table = try #require(await rows(5))
    // a folder is dragged to move it in the tree (FilesMoveTests); the text takes nothing of it
    let folder = try #require(dragged("Lisbon", in: table))
    defer { folder.releaseGlobally() }
    #expect(!controller.textView.takesDrop(folder))
    #expect(controller.textView.string == "Words.\n")
    let board = NSPasteboard(name: NSPasteboard.Name("WriteMDFilesTests-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    board.writeObjects([url("Travel/Inbox.md") as NSURL])
    #expect(controller.textView.takeDrop(board, at: nil))
    await settle()
    #expect(app.controllers.count == 2)   // opened, as before
  }
}
