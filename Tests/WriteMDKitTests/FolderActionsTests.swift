import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the Files view does to files, as a person uses it: File > Open Folder…, the + and the context menu's New File,
/// New Folder, Rename, Move to Trash, Reveal in Finder and Copy Path, in windows that are never put on screen. The
/// folder chosen in the open panel, the question before the Trash, what the person is told, the Trash itself, Finder and
/// the clipboard are the tests' own, never the Mac's. These use hooks a build without the view does not have.
@MainActor struct FolderActionsTests {
  let root: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController
  /// The folder the files are in; the settings are beside it, out of the tree.
  let documents: URL
  /// Where the tests' "Trash" is.
  let trash: URL

  init() {
    _ = NSApplication.shared
    root = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    documents = root.appendingPathComponent("Documents", isDirectory: true)
    trash = root.appendingPathComponent("Trash", isDirectory: true)
    try! FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: root.appendingPathComponent("settings/config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
    // the Mac's Trash, Finder and clipboard are never touched, whatever a test forgets
    let bin = trash
    FileActions.moveToTrash = { url in try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent)) }
    FileActions.revealInFinder = { _ in }
    FileActions.copyPath = { _ in }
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
  func fileExists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url(path).path) }
  func folderExists(_ path: String) -> Bool { (try? url(path).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
  func text(_ path: String) -> String { (try? String(contentsOf: url(path), encoding: .utf8)) ?? "" }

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

  func fixture() {
    make("Travel/Ideas.md", "# Ideas\n")
    make("Travel/Inbox.md")
    make("Travel/Work/plan.md")
    make("Travel/Porto/notes.txt", "Porto notes\n")
    make("Travel/Lisbon/Lisbon.md", "# Trip to Lisbon\n")
    make("Travel/Lisbon/Packing.md", "# Packing\n")
    make("Travel/Lisbon/Budget.md", "# Budget\n")
    make("Other/todo.md", "- [ ] pack\n")
  }

  // MARK: finding things as a person does (as FilesViewTests does)

  func viewItem(_ title: String) -> NSMenuItem? {
    app.makeMenu().items.first { $0.submenu?.title == "View" }?.submenu?.items.first { $0.title == title }
  }

  func fileItem(_ title: String) -> NSMenuItem? {
    app.makeMenu().items.first { $0.submenu?.title == "File" }?.submenu?.items.first { $0.title == title }
  }

  func chooseView(_ title: String) async {
    guard let item = viewItem(title), let action = item.action else { Issue.record("View has no \(title)"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle()
  }

  /// The sidebar on Files, by the menu as a person finds it: shown if it is not.
  func showFiles() async {
    if viewItem("Show Files") != nil { await chooseView("Show Files") } else { await settle() }
  }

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

  func rows(_ count: Int, in window: DocumentWindowController? = nil) async -> NSTableView? {
    var found: NSTableView?
    let there = await wait { found = Self.table(in: window ?? self.controller); return found?.numberOfRows == count }
    return there ? found : nil
  }

  func cells(_ table: NSTableView) -> [NSTableCellView] {
    (0..<table.numberOfRows).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView }
  }

  func names(_ table: NSTableView) -> [String] { cells(table).map { $0.textField?.stringValue ?? "" } }

  func marked(_ table: NSTableView) -> Int? {
    (0..<table.numberOfRows).first { table.rowView(atRow: $0, makeIfNecessary: true)?.isAccessibilitySelected() == true }
  }

  func plusButton() -> NSButton? {
    func find(_ view: NSView) -> NSButton? {
      if let button = view as? NSButton, button.accessibilityLabel() == "New File", !button.isHiddenOrHasHiddenAncestor { return button }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    return controller.window.contentView.flatMap(find)
  }

  func label(_ text: String, in window: DocumentWindowController? = nil) -> NSTextField? {
    func find(_ view: NSView) -> NSTextField? {
      if let label = view as? NSTextField, label.stringValue == text, !label.isHiddenOrHasHiddenAncestor { return label }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    return (window ?? controller).window.contentView.flatMap(find)
  }

  func row(_ name: String, in table: NSTableView) -> Int? {
    let row = names(table).firstIndex(of: name)
    if let row { table.scrollRowToVisible(row) }
    controller.window.contentView?.layoutSubtreeIfNeeded()
    return row
  }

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

  /// The disclosure triangle of the folder in `row`, pressed as a click on it does.
  func pressTriangle(row: Int, in table: NSTableView) async {
    table.scrollRowToVisible(row)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let rect = table.convert(table.rect(ofRow: row), to: nil)
    // where the row's triangle is, as deep in the tree as the row is
    let depth = (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView)?.depth ?? 0
    let point = NSPoint(x: rect.minX + 17 + CGFloat(depth) * 14, y: rect.midY)
    let root = controller.window.contentView!
    guard let button = root.hitTest(root.convert(point, from: nil)) as? NSButton else {
      Issue.record("no disclosure triangle at the row's left, but \(String(describing: controller.window.contentView?.hitTest(root.convert(point, from: nil))))")
      return
    }
    button.performClick(nil)
    await settle(0.2)
  }

  func choose(_ title: String, from menu: NSMenu?) async {
    guard let item = menu?.items.first(where: { $0.title == title }), let action = item.action else { Issue.record("no \(title) in the menu"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle(0.3)
  }

  /// The windows of `window`'s tab group, in the order of their tabs.
  func tabs(of window: DocumentWindowController) -> [DocumentWindowController] {
    (window.window.tabGroup?.windows ?? [window.window]).compactMap { tab in app.controllers.first { $0.window === tab } }
  }

  func chooseFile(_ title: String) async {
    guard let item = fileItem(title), let action = item.action else { Issue.record("File has no \(title)"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle()
  }

  /// The field a name is being renamed in, in `window`: the text that has the keys, and its field.
  func renameField(in window: DocumentWindowController? = nil) -> (editor: NSTextView, field: NSTextField)? {
    let editor = (window ?? controller).window.firstResponder as? NSTextView
    guard let editor, let field = editor.delegate as? NSTextField, field.identifier?.rawValue == "writemd.rename" else { return nil }
    return (editor, field)
  }

  /// Types `name` into the field a rename is in, replacing what is selected, and confirms with Return.
  func rename(to name: String, in window: DocumentWindowController? = nil) async {
    guard let renaming = renameField(in: window) else { Issue.record("nothing is being renamed"); return }
    renaming.editor.selectAll(nil)
    renaming.editor.insertText(name, replacementRange: renaming.editor.selectedRange())
    #expect(renaming.field.stringValue == name)
    renaming.editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    await settle(0.3)
  }

  /// Ends the rename in `window` with Escape.
  func escapeRename(in window: DocumentWindowController? = nil) async {
    renameField(in: window)?.editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    await settle(0.3)
  }

  /// What the app asked and told.
  final class Heard { var asked: [String] = []; var told: [String] = [] }

  /// The question before the Trash and what the person is told are heard, and the question is answered as `yes` says.
  func ownTrash(yes: Bool) -> Heard {
    let heard = Heard()
    controller.askToTrash = { _, name, _, answer in heard.asked.append(name); answer(yes) }
    controller.tellPerson = { _, message, _ in heard.told.append(message) }
    return heard
  }

  // MARK: File > Open Folder…

  @Test func openFolderSetsTheWindowsFolderWhichStaysWhenTheDocumentChanges() async throws {
    fixture()
    app.chooseFolder = { self.documents }
    controller.open(path: make("Travel/Ideas.md"))
    let item = try #require(fileItem("Open Folder..."))
    #expect(item.keyEquivalent == "")   // no shortcut: ⌘⇧O is kept for Quick Open
    NSApp.sendAction(try #require(item.action), to: item.target, from: item)
    let table = try #require(await rows(2))
    #expect(names(table) == ["Other", "Travel"])
    #expect(label("DOCUMENTS") != nil)
    // the document changes; the folder that was opened stays
    controller.open(path: make("Other/todo.md"))
    #expect(names(try #require(await rows(2))) == ["Other", "Travel"])
    #expect(label("DOCUMENTS") != nil)
    // another window has a folder of its own: its document's
    let other = app.newWindow(visibly: false)
    other.open(path: url("Travel/Lisbon/Lisbon.md").path)
    #expect(names(try #require(await rows(3, in: other))) == ["Budget.md", "Lisbon.md", "Packing.md"])
  }

  @Test func theOpenedFolderComesBackWithTheWindowAtTheNextLaunch() async throws {
    fixture()
    app.chooseFolder = { self.documents }
    controller.open(path: make("Travel/Ideas.md"))
    await chooseFile("Open Folder...")
    _ = try #require(await rows(2))
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { true }
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    let back = try #require(again.controllers.first)
    #expect(back.path == url("Travel/Ideas.md").path)
    #expect(names(try #require(await rows(2, in: back))) == ["Other", "Travel"])
    #expect(label("DOCUMENTS", in: back) != nil)
    // closed by mistake and reopened with ⇧⌘T: its folder with it
    back.window.close()
    _ = again.reopenClosedFile(visibly: false)
    let reopened = try #require(again.controllers.first)
    #expect(names(try #require(await rows(2, in: reopened))) == ["Other", "Travel"])
  }

  @Test func anEmptyFolderSaysSoAndOneThatCannotBeReadToo() async throws {
    make("Empty/.DS_Store")
    app.chooseFolder = { self.url("Empty") }
    controller.open(path: make("Travel/Ideas.md", "# Ideas\n"))
    await showFiles()
    await chooseFile("Open Folder...")
    #expect(await wait { self.label("No Markdown or text files") != nil })
    try! FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url("Empty").path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url("Empty").path) }
    await chooseFile("Open Folder...")
    #expect(await wait { self.label("The folder could not be read.") != nil })
  }

  // MARK: New File

  @Test func thePlusMakesAnUntitledFileOnDiskOpensItAndSelectsItsNameForRenaming() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    _ = try #require(await rows(5))
    let plus = try #require(plusButton())
    plus.performClick(nil)
    await settle(0.3)
    #expect(fileExists("Travel/Untitled.md") && text("Travel/Untitled.md") == "")
    // opened as a click opens it: a tab after the current one of this window, where its name is being renamed
    #expect(app.controllers.count == 2)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Untitled.md"])
    let window = try #require(app.controllers.last)
    #expect(window.path == url("Travel/Untitled.md").path && window.name == "Untitled.md")
    let renaming = try #require(renameField(in: window))
    #expect(renaming.field.stringValue == "Untitled.md")
    #expect(renaming.editor.selectedRange() == NSRange(location: 0, length: 8))   // the name, not its extension
    // while that name is taken the next one takes a number, in a window of its own; the first naming is over
    plus.performClick(nil)
    await settle(0.3)
    let second = try #require(app.controllers.last)
    #expect(second !== window && second.name == "Untitled 2.md")
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Untitled.md", "Untitled 2.md"])   // in their order
    #expect(text("Travel/Untitled 2.md") == "")
    #expect(renameField(in: window) == nil)
    await escapeRename(in: second)
    #expect(renameField(in: second) == nil)   // Escape ends the naming; the file stays as it was made
    #expect(fileExists("Travel/Untitled 2.md"))
    // the first file, named in the second window's tree, which shows the same folder: the window that shows it follows
    let secondTable = try #require(Self.table(in: second))
    await choose("Rename", from: menu(row: row("Untitled.md", in: secondTable), in: secondTable))
    await rename(to: "Trip.md", in: second)
    #expect(!fileExists("Travel/Untitled.md") && text("Travel/Trip.md") == "")
    #expect(window.path == url("Travel/Trip.md").path && window.name == "Trip.md")
    #expect(second.path == url("Travel/Untitled 2.md").path)
    #expect(names(try #require(Self.table(in: second))) == ["Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md", "Trip.md", "Untitled 2.md"])
    #expect(marked(try #require(Self.table(in: second))) == 6)
    // this window's tree shows the same folder: both new files are in it
    #expect(names(try #require(await rows(7))) == ["Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md", "Trip.md", "Untitled 2.md"])
  }

  @Test func newFileFromTheMenuOnAFolderRowIsMadeInsideThatFolder() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    await choose("New File", from: menu(row: row("Work", in: table), in: table))
    #expect(await wait { self.fileExists("Travel/Work/Untitled.md") })
    let window = try #require(app.controllers.last)
    #expect(window.path == url("Travel/Work/Untitled.md").path)
    #expect(tabs(of: controller).map(\.name) == ["Ideas.md", "Untitled.md"])
    #expect(await wait { self.renameField(in: window)?.field.stringValue == "Untitled.md" })
    await rename(to: "later.md", in: window)
    #expect(fileExists("Travel/Work/later.md"))
    // on no row: in the folder shown
    await choose("New File", from: menu(in: table))
    #expect(await wait { self.fileExists("Travel/Untitled.md") })
  }

  /// The + in an empty untitled window with a folder: the file takes that window, as an opened file does.
  @Test func newFileFromThePlusInAnEmptyWindowOpensItThere() async throws {
    fixture()
    app.chooseFolder = { self.documents }
    app.tabbingPreference = { .manual }
    await showFiles()
    await chooseFile("Open Folder...")
    _ = try #require(await rows(2))
    plusButton()?.performClick(nil)
    await settle(0.3)
    #expect(fileExists("Untitled.md"))
    #expect(controller.name == "Untitled.md" && controller.path == url("Untitled.md").path)
    #expect(app.controllers.count == 1 && tabs(of: controller).count == 1)
  }

  @Test func newFolderIsMadeBesideTheRowOrInsideAFoldersAndNamedInline() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    var table = try #require(await rows(5))
    // on a file's row: beside it
    await choose("New Folder", from: menu(row: row("Inbox.md", in: table), in: table))
    #expect(folderExists("Travel/Untitled Folder"))
    let renaming = try #require(renameField())
    #expect(renaming.field.stringValue == "Untitled Folder")
    #expect(renaming.editor.selectedRange() == NSRange(location: 0, length: 15))
    await escapeRename()
    #expect(folderExists("Travel/Untitled Folder"))   // Escape only ends the naming
    await choose("Rename", from: menu(row: row("Untitled Folder", in: table), in: table))
    await rename(to: "Archive")
    #expect(folderExists("Travel/Archive") && !folderExists("Travel/Untitled Folder"))
    // on a folder's row: inside it, and the folder opens to show it
    await choose("New Folder", from: menu(row: row("Porto", in: table), in: table))
    #expect(folderExists("Travel/Porto/Untitled Folder"))
    #expect(await wait { self.renameField()?.field.stringValue == "Untitled Folder" })
    await rename(to: "2027")
    table = try #require(await rows(8))
    #expect(names(table) == ["Archive", "Lisbon", "Porto", "2027", "notes.txt", "Work", "Ideas.md", "Inbox.md"])
    // a name that is taken takes a number
    make("Travel/Untitled Folder/keep")
    await choose("New Folder", from: menu(in: table))
    #expect(await wait { self.renameField()?.field.stringValue == "Untitled Folder 2" })
    await escapeRename()
    #expect(folderExists("Travel/Untitled Folder 2"))
  }

  // MARK: Rename

  @Test func renameIsInlineReturnConfirmsItAndEscapeCancelsIt() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    await choose("Rename", from: menu(row: row("Inbox.md", in: table), in: table))
    let renaming = try #require(renameField())
    #expect(renaming.field.stringValue == "Inbox.md")
    #expect(renaming.editor.selectedRange() == NSRange(location: 0, length: 5))   // the name, not its extension
    renaming.editor.insertText("Plan", replacementRange: renaming.editor.selectedRange())
    #expect(renaming.field.stringValue == "Plan.md")
    await escapeRename()
    #expect(renameField() == nil)
    #expect(fileExists("Travel/Inbox.md") && !fileExists("Travel/Plan.md"))
    #expect(names(table)[4] == "Inbox.md")
    #expect(controller.window.firstResponder === controller.textView)   // the keys back with the text
    await choose("Rename", from: menu(row: 4, in: table))
    await rename(to: "Plan.md")
    #expect(!fileExists("Travel/Inbox.md") && text("Travel/Plan.md") == "Words.\n")
    #expect(names(try #require(await rows(5))) == ["Lisbon", "Porto", "Work", "Ideas.md", "Plan.md"])
    // a folder, with what is in it
    await choose("Rename", from: menu(row: row("Porto", in: table), in: table))
    #expect(renameField()?.editor.selectedRange() == NSRange(location: 0, length: 5))
    await rename(to: "Oporto")
    #expect(folderExists("Travel/Oporto") && text("Travel/Oporto/notes.txt") == "Porto notes\n")
    #expect(names(try #require(table)) == ["Lisbon", "Oporto", "Work", "Ideas.md", "Plan.md"])
  }

  @Test func renamingAnOpenDocumentKeepsItsWindowOnTheNewFileAndRenamesItsPicturesFolderWithIt() async throws {
    make("Trip.md", "# Trip\n\n![tram](Trip.assets/tram.png)\n")
    make("Trip.assets/tram.png", FilesViewTests.png)
    make("Other.md")
    controller.open(path: url("Trip.md").path)
    // the spelling language chosen for a file is kept for it under its new name, when the Mac has one
    let language = SpellingEngine.languages.first
    if let language { controller.setSpellingLanguage(language) }
    await showFiles()
    let table = try #require(await rows(3))
    #expect(names(table) == ["Trip.assets", "Other.md", "Trip.md"])
    await choose("Rename", from: menu(row: row("Trip.md", in: table), in: table))
    await rename(to: "Holiday.md")
    #expect(!fileExists("Trip.md") && fileExists("Holiday.md"))
    #expect(!folderExists("Trip.assets") && fileExists("Holiday.assets/tram.png"))
    // the window points at the new file, and its links at the new folder
    #expect(controller.path == url("Holiday.md").path && controller.name == "Holiday.md")
    #expect(controller.textView.string == "# Trip\n\n![tram](Holiday.assets/tram.png)\n")
    #expect(controller.isDirty)
    #expect(store.recentFiles.first?.path == url("Holiday.md").path)
    if let language { #expect(store.spellingLanguage(for: url("Holiday.md").path) == language) }
    #expect(names(try #require(await rows(3))) == ["Holiday.assets", "Holiday.md", "Other.md"])
    #expect(marked(try #require(table)) == 1)
  }

  @Test func aPicturesFolderNotNamedForTheDocumentIsLeftAloneAndSoIsOneTheNewNameHas() async throws {
    make("notes.md", "![a](pics/a.png)\n")
    make("pics/a.png", FilesViewTests.png)
    make("a.md", "![x](a.assets/x.png)\n")
    make("a.assets/x.png", FilesViewTests.png)
    make("b.assets/keep", "")
    controller.open(path: url("notes.md").path)
    await showFiles()
    var table = try #require(await rows(5))
    await choose("Rename", from: menu(row: row("notes.md", in: table), in: table))
    await rename(to: "plans.md")
    // the folder is not named for the file: it stays, and the links with it
    #expect(controller.path == url("plans.md").path)
    #expect(controller.textView.string == "![a](pics/a.png)\n" && !controller.isDirty)
    #expect(folderExists("pics"))
    controller.open(path: url("a.md").path)
    table = try #require(await rows(5))
    var told: [String] = []
    controller.tellPerson = { _, message, _ in told.append(message) }
    await choose("Rename", from: menu(row: row("a.md", in: table), in: table))
    await rename(to: "b.md")
    // the new name has a pictures folder already: nothing is overwritten, the links stay as they were, and the person
    // is told where the pictures are
    #expect(controller.path == url("b.md").path)
    #expect(folderExists("a.assets") && text("b.assets/keep") == "")
    #expect(controller.textView.string == "![x](a.assets/x.png)\n" && !controller.isDirty)
    #expect(told == ["b.md was renamed. Its pictures stay in a.assets, as b.assets exists already."])
  }

  @Test func aRenameToATakenOrEmptyNameIsRefusedAndNothingChanges() async throws {
    fixture()
    controller.open(path: url("Travel/Ideas.md").path)
    await showFiles()
    let table = try #require(await rows(5))
    var told: [String] = []
    controller.tellPerson = { _, message, _ in told.append(message) }
    await choose("Rename", from: menu(row: row("Inbox.md", in: table), in: table))
    await rename(to: "Ideas.md")
    #expect(told == ["Inbox.md could not be renamed."])
    #expect(text("Travel/Inbox.md") == "Words.\n" && text("Travel/Ideas.md") == "# Ideas\n")
    #expect(renameField() == nil)
    // only the case differs: that is the same file on this disk (which does not tell case apart), and is allowed
    await choose("Rename", from: menu(row: row("Inbox.md", in: table), in: table))
    await rename(to: "inbox.md")
    #expect(try FileManager.default.contentsOfDirectory(atPath: url("Travel").path).contains("inbox.md"))
    #expect(!names(try #require(table)).contains("Inbox.md"))
    // a name that is empty, is a folder's, has a slash in it or is a dot: refused each time
    for bad in ["", "Work", "a/b.md", "."] {
      await choose("Rename", from: menu(row: try #require(row("inbox.md", in: table)), in: table))
      await rename(to: bad)
    }
    #expect(told.count == 5)
    #expect(text("Travel/inbox.md") == "Words.\n" && folderExists("Travel/Work"))
    #expect(names(try #require(table)).contains("inbox.md"))
  }

  @Test func aFolderRenamedFromTheFilesViewStaysOpenAndKeepsFollowingTheDisk() async throws {
    fixture()
    controller.open(path: url("Travel/Ideas.md").path)
    await showFiles()
    var table = try #require(await rows(5))
    await pressTriangle(row: try #require(row("Work", in: table)), in: table)
    table = try #require(await rows(6))
    await choose("Rename", from: menu(row: row("Work", in: table), in: table))
    await rename(to: "Projects")
    // still open under its new name
    #expect(names(try #require(await rows(6))) == ["Lisbon", "Porto", "Projects", "plan.md", "Ideas.md", "Inbox.md"])
    // and read again when something changes in it
    make("Travel/Projects/later.md", "Later\n")
    #expect(await wait(15) { self.names(table).contains("later.md") })
    #expect(names(table) == ["Lisbon", "Porto", "Projects", "later.md", "plan.md", "Ideas.md", "Inbox.md"])
    // the next launch finds it open under the new name
    let next = WriteMDApp(store: SettingsStore(fileURL: store.fileURL)).newWindow(visibly: false)
    next.open(path: url("Travel/Ideas.md").path)
    #expect(names(try #require(await rows(7, in: next))) == ["Lisbon", "Porto", "Projects", "later.md", "plan.md", "Ideas.md", "Inbox.md"])
  }

  /// Only the Markdown document a pictures folder is named for takes it along: not a folder with the same name, and
  /// not a text file with it.
  /// On a disk that tells cases apart, Inbox.md and inbox.md are two files: renaming one to the other's name must
  /// not overwrite it. No such disk is made in a test; the app is told, as the disk would tell it, that they are two.
  @Test func aNameThatDiffersOnlyInCaseIsRefusedWhenItIsAnotherFile() async throws {
    fixture()
    controller.open(path: url("Travel/Ideas.md").path)
    await showFiles()
    let table = try #require(await rows(5))
    var told: [String] = []
    controller.tellPerson = { _, message, _ in told.append(message) }
    FileActions.sameFile = { _, _ in false }
    defer { FileActions.sameFile = FileActions.oneFile }
    await choose("Rename", from: menu(row: try #require(row("Inbox.md", in: table)), in: table))
    await rename(to: "inbox.md")
    #expect(told == ["Inbox.md could not be renamed."])
    #expect(text("Travel/Inbox.md") == "Words.\n")
    #expect(names(try #require(table)).contains("Inbox.md"))
    // the same name under another case on this Mac's disk, which does not tell cases apart: still allowed
    FileActions.sameFile = FileActions.oneFile
    await choose("Rename", from: menu(row: try #require(row("Inbox.md", in: table)), in: table))
    await rename(to: "inbox.md")
    #expect(told.count == 1 && text("Travel/inbox.md") == "Words.\n")
  }

  @Test func aFolderOrATextFileNamedLikeADocumentDoesNotTakeItsPicturesFolder() async throws {
    make("Notes.md", "# Notes\n\n![a](Notes.assets/a.png)\n")
    make("Notes.assets/a.png", FilesViewTests.png)
    make("Notes/keep", "")
    make("Notes.txt", "Plain\n")
    controller.open(path: url("Notes.md").path)
    await showFiles()
    let table = try #require(await rows(4))
    // the folder
    await choose("Rename", from: menu(row: try #require(row("Notes", in: table)), in: table))
    await rename(to: "Archive")
    #expect(folderExists("Archive") && folderExists("Notes.assets") && fileExists("Notes.assets/a.png") && !folderExists("Archive.assets"))
    #expect(controller.textView.string == "# Notes\n\n![a](Notes.assets/a.png)\n" && !controller.isDirty)
    // the text file
    await choose("Rename", from: menu(row: try #require(row("Notes.txt", in: table)), in: table))
    await rename(to: "Plain.txt")
    #expect(fileExists("Plain.txt") && folderExists("Notes.assets") && fileExists("Notes.assets/a.png") && !folderExists("Plain.assets"))
    #expect(controller.textView.string == "# Notes\n\n![a](Notes.assets/a.png)\n" && !controller.isDirty)
  }

  @Test func aSecondMarkdownDocumentWithTheSameNameKeepsThePicturesFolderWhereItIs() async throws {
    make("Notes.md", "![a](Notes.assets/a.png)\n")
    make("Notes.markdown", "Also ![a](Notes.assets/a.png)\n")
    make("Notes.assets/a.png", FilesViewTests.png)
    controller.open(path: url("Notes.md").path)
    await showFiles()
    let table = try #require(await rows(3))
    await choose("Rename", from: menu(row: try #require(row("Notes.md", in: table)), in: table))
    await rename(to: "Ideas.md")
    // the folder may be the other document's too: it stays, and the links of both with it
    #expect(fileExists("Ideas.md") && fileExists("Notes.markdown") && fileExists("Notes.assets/a.png") && !folderExists("Ideas.assets"))
    #expect(controller.textView.string == "![a](Notes.assets/a.png)\n" && !controller.isDirty)
  }

  @Test func renamingAFolderKeepsTheWindowsOfTheFilesInItOnTheirNewPaths() async throws {
    fixture()
    controller.open(path: url("Travel/Ideas.md").path)
    await showFiles()
    let other = app.newWindow(visibly: false)
    other.open(path: url("Travel/Work/plan.md").path)
    let language = SpellingEngine.languages.first
    if let language { other.setSpellingLanguage(language) }
    other.textView.insertText("Typed. ", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    let table = try #require(await rows(5))
    await choose("Rename", from: menu(row: row("Work", in: table), in: table))
    await rename(to: "Projects")
    #expect(!folderExists("Travel/Work") && fileExists("Travel/Projects/plan.md"))
    // the window showing a file that was in it points at the file's new place, with its changes
    #expect(other.path == url("Travel/Projects/plan.md").path && other.name == "plan.md")
    #expect(other.textView.string == "Typed. Words.\n")
    #expect(store.recentFiles.contains { $0.path == url("Travel/Projects/plan.md").path } && !store.recentFiles.contains { $0.path == url("Travel/Work/plan.md").path })
    if let language { #expect(store.spellingLanguage(for: url("Travel/Projects/plan.md").path) == language) }
    // what is typed next is saved there
    other.textView.insertText("More. ", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    #expect(text("Travel/Projects/plan.md") == "More. Typed. Words.\n")
    // that window's tree follows its document into the renamed folder
    #expect(names(try #require(await rows(1, in: other))) == ["plan.md"])
    #expect(names(try #require(table)) == ["Lisbon", "Porto", "Projects", "Ideas.md", "Inbox.md"])
  }

  @Test func aFolderMovedToTheTrashWithADocumentInItKeepsItsTextAsAnUntitledText() async throws {
    fixture()
    controller.open(path: url("Travel/Ideas.md").path)
    await showFiles()
    let other = app.newWindow(visibly: false)
    other.open(path: url("Travel/Porto/notes.txt").path)
    other.textView.insertText("Typed. ", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    let heard = ownTrash(yes: true)
    var toldOther: [String] = []
    other.tellPerson = { _, message, _ in toldOther.append(message) }
    let table = try #require(await rows(5))
    await choose("Move to Trash", from: menu(row: row("Porto", in: table), in: table))
    #expect(!folderExists("Travel/Porto"))
    // the window showing a file that was in the folder keeps its text, unsaved, as an untitled text
    #expect(other.path == nil && other.name == "notes.txt")
    #expect(other.textView.string == "Typed. Porto notes\n" && other.isDirty)
    #expect(toldOther == ["notes.txt is in a folder that was moved to the Trash."])
    #expect(heard.asked == ["Porto"] && heard.told.isEmpty)
  }

  // MARK: Move to Trash

  @Test func moveToTrashAsksFirstAndMovesItOnlyOnYes() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    var heard = ownTrash(yes: false)
    #expect(DocumentWindowController.trashAlert(name: "Porto", isFolder: true).messageText == "Move “Porto” to the Trash, with everything in it?")
    #expect(DocumentWindowController.trashAlert(name: "Inbox.md", isFolder: false).messageText == "Move “Inbox.md” to the Trash?")
    await choose("Move to Trash", from: menu(row: row("Inbox.md", in: table), in: table))
    #expect(heard.asked == ["Inbox.md"])
    #expect(fileExists("Travel/Inbox.md") && table.numberOfRows == 5)
    heard = ownTrash(yes: true)
    await choose("Move to Trash", from: menu(row: row("Inbox.md", in: table), in: table))
    #expect(await wait { table.numberOfRows == 4 })
    #expect(!fileExists("Travel/Inbox.md"))
    #expect((try? String(contentsOf: trash.appendingPathComponent("Inbox.md"), encoding: .utf8)) == "Words.\n")
    // a folder goes with what is in it
    await choose("Move to Trash", from: menu(row: row("Porto", in: table), in: table))
    #expect(heard.asked == ["Inbox.md", "Porto"] && heard.told.isEmpty)
    #expect((try? String(contentsOf: trash.appendingPathComponent("Porto/notes.txt"), encoding: .utf8)) == "Porto notes\n")
    #expect(names(table) == ["Lisbon", "Work", "Ideas.md"])
  }

  @Test func anOpenDocumentMovedToTheTrashKeepsItsTextAsAnUntitledText() async throws {
    fixture()
    controller.open(path: url("Travel/Ideas.md").path)
    controller.textView.insertText("Typed words. ", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    await showFiles()
    let table = try #require(await rows(5))
    let heard = ownTrash(yes: true)
    await choose("Move to Trash", from: menu(row: row("Ideas.md", in: table), in: table))
    #expect(!fileExists("Travel/Ideas.md"))
    #expect(heard.asked == ["Ideas.md"] && heard.told == ["Ideas.md was moved to the Trash."])
    // the window keeps its text, unsaved, as an untitled text: it asks before the window closes
    #expect(controller.path == nil && controller.name == "Ideas.md")
    #expect(controller.textView.string == "Typed words. # Ideas\n")
    #expect(controller.isDirty)
    #expect(controller.window.title.hasPrefix("● Ideas.md"))   // unsaved, under the file's name
    #expect(Drafts(store: store).all().map(\.text) == ["Typed words. # Ideas\n"])
    #expect(await wait { table.numberOfRows == 4 })
    var askedToSave = false
    controller.askToSave = { _, _, answer in askedToSave = true; answer(.dontSave) }
    _ = NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: controller.window, from: nil)   // ⌘W
    #expect(askedToSave)
    #expect(controller.window.isVisible == false)
  }

  // MARK: Reveal in Finder, Copy Path

  @Test func revealInFinderAndCopyPathHandOverTheFilesPath() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    var revealed: [URL] = [], copied: [String] = []
    FileActions.revealInFinder = { revealed.append($0) }
    FileActions.copyPath = { copied.append($0) }
    await choose("Reveal in Finder", from: menu(row: row("Work", in: table), in: table))
    await choose("Copy Path", from: menu(row: row("Inbox.md", in: table), in: table))
    #expect(revealed == [url("Travel/Work")])
    #expect(copied == [url("Travel/Inbox.md").path])
  }

  // MARK: what cannot be done

  @Test func aFileThatCannotBeMadeTellsThePersonAndNothingIsOpened() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    var told: [String] = []
    controller.tellPerson = { _, message, _ in told.append(message) }
    try! FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url("Travel").path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url("Travel").path) }
    plusButton()?.performClick(nil)
    await settle(0.3)
    #expect(told == ["Untitled.md could not be created."])
    #expect(app.controllers.count == 1)
    #expect(!fileExists("Travel/Untitled.md"))
    await choose("Rename", from: menu(row: row("Inbox.md", in: table), in: table))
    await rename(to: "Plan.md")
    #expect(told.last == "Inbox.md could not be renamed.")
    #expect(fileExists("Travel/Inbox.md"))
  }

  // MARK: changes from outside

  @Test func aChangeFromOutsideMovesOnlyTheRowsThatChanged() async throws {
    fixture()
    controller.open(path: make("Travel/Ideas.md"))
    await showFiles()
    let table = try #require(await rows(5))
    // expanded: the three rows under Lisbon come in, and no others move
    await pressTriangle(row: try #require(row("Lisbon", in: table)), in: table)
    _ = try #require(await rows(8))
    let moves = controller.files.movedRows
    #expect(moves >= 8)   // the five of the listing and the three that came with the click
    make("Travel/After.md", "new\n")
    #expect(await wait(15) { table.numberOfRows == 9 })
    // one row came in: the others stayed where they were, and the list was not made again
    #expect(controller.files.movedRows == moves + 1)
    #expect(names(table) == ["Lisbon", "Budget.md", "Lisbon.md", "Packing.md", "Porto", "Work", "After.md", "Ideas.md", "Inbox.md"])
  }
}
