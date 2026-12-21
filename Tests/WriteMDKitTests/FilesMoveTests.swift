import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Moving files by dragging them inside the Files view, as a person does: a file or folder dragged onto a folder (or
/// below the rows, onto the folder shown) moves there, like Finder; the windows and tabs of what moved follow it with
/// their unsaved text; a Markdown document's pictures folder moves with it; a name that is taken is asked about. The
/// drag is driven as AppKit drives a drop (entered, updated, prepare, perform, conclude) with the pasteboard the row
/// itself writes, in windows that are never put on screen. The Trash and the question are the tests' own.
@MainActor struct FilesMoveTests {
  let t = FolderActionsTests()

  /// A drag as AppKit hands it to the view under the pointer, offering what a drag from the Files view offers there.
  final class Drop: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    init(_ pasteboard: NSPasteboard, at location: NSPoint, in window: NSWindow?) {
      draggingPasteboard = pasteboard
      draggingLocation = location
      draggingDestinationWindow = window
    }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
  }

  /// The row called `name` dragged and let go on the row called `target`, or below the rows with nil: what the view
  /// offered there (a move, or nothing), and the drop performed when it offered a move.
  @discardableResult
  func drag(_ name: String, onto target: String?, in table: NSTableView, window: DocumentWindowController? = nil) async -> NSDragOperation {
    let window = window ?? t.controller
    guard let row = t.names(table).firstIndex(of: name),
          let item = (table.dataSource as? NSTableViewDataSource)?.tableView?(table, pasteboardWriterForRow: row) else {
      Issue.record("\(name) cannot be dragged: the rows are \(t.names(table))")
      return []
    }
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    board.clearContents()
    board.writeObjects([item])
    window.window.contentView?.layoutSubtreeIfNeeded()
    let point: NSPoint
    if let target {
      guard let at = t.names(table).firstIndex(of: target) else { Issue.record("no row \(target)"); return [] }
      table.scrollRowToVisible(at)
      let rect = table.rect(ofRow: at)
      point = table.convert(NSPoint(x: rect.minX + 60, y: rect.midY), to: nil)
    } else {
      let last = table.rect(ofRow: table.numberOfRows - 1)
      point = table.convert(NSPoint(x: last.minX + 60, y: last.maxY + 30), to: nil)
    }
    let drop = Drop(board, at: point, in: window.window)
    _ = table.draggingEntered(drop)
    let offered = table.draggingUpdated(drop)
    if offered.contains(.move) {
      if table.prepareForDragOperation(drop) { _ = table.performDragOperation(drop) }
      table.concludeDragOperation(drop)
    } else {
      table.draggingExited(drop)
    }
    await t.settle(0.3)
    return offered
  }

  /// The question asked when a name is taken, heard, and answered from `answers` in turn.
  final class Asked { var questions: [String] = []; var answers: [FileActions.Clash] = [] }
  func answer(_ answers: [FileActions.Clash]) -> Asked {
    let asked = Asked()
    asked.answers = answers
    t.controller.askOnClash = { _, name, folder, _, answer in
      asked.questions.append("\(name) in \(folder)")
      answer(asked.answers.isEmpty ? .stop : asked.answers.removeFirst())
    }
    return asked
  }

  @Test func aDraggedRowCarriesItsPictureWhereTheRowIsForAFileAndAFolder() async throws {
    // AppKit's drag session needs each item's frame and picture: without them a drag in the app raised an exception
    // (in -[NSDraggingItem setDraggingFrame:]) on the first move of the mouse
    t.fixture()
    t.controller.open(path: t.url("Travel/Ideas.md").path)
    await t.showFiles()
    let table = try #require(await t.rows(5) as? FilesTableView)
    for name in ["Ideas.md", "Lisbon"] {
      let row = try #require(t.row(name, in: table))
      let item = try #require(table.draggingItem(forRow: row), "\(name) cannot be dragged")
      #expect(item.draggingFrame.width > 0 && item.draggingFrame.height > 0, "\(name)'s drag has no frame: \(item.draggingFrame)")
      #expect(table.rect(ofRow: row).intersects(item.draggingFrame), "\(name)'s picture is not where its row is")
      let image = item.imageComponents?.first?.contents as? NSImage
      #expect(image != nil && (image?.size.width ?? 0) > 0, "\(name)'s drag has no picture")
    }
    #expect(t.app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
  }

  @Test func aDocumentDraggedOntoAFolderMovesThereWithItsPicturesAndItsWindowKeepsItsUnsavedText() async throws {
    t.fixture()
    t.make("Travel/Ideas.md", "# Ideas\n\n![tram](Ideas.assets/tram.png)\n")
    t.make("Travel/Ideas.assets/tram.png", FilesViewTests.png)
    t.controller.open(path: t.url("Travel/Ideas.md").path)
    t.controller.textView.insertText("More. ", replacementRange: NSRange(location: 0, length: 0))
    // the folder opened, so that the tree stays on it when the document moves (it follows the document's folder else)
    t.app.chooseFolder = { self.t.url("Travel") }
    await t.chooseFile("Open Folder...")
    // another file in a tab of the same window
    let inbox = try #require(t.app.open(path: t.url("Travel/Inbox.md").path, from: t.controller, visibly: false, how: .inATab))
    var table = try #require(await t.rows(6))
    #expect(t.names(table) == ["Ideas.assets", "Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md"])

    #expect(await drag("Ideas.md", onto: "Lisbon", in: table) == .move)
    #expect(!t.fileExists("Travel/Ideas.md") && t.fileExists("Travel/Lisbon/Ideas.md"))
    #expect(!t.folderExists("Travel/Ideas.assets") && t.fileExists("Travel/Lisbon/Ideas.assets/tram.png"))
    // the window shows the file where it is now, with the text not saved yet, and its links still lead to its pictures
    #expect(t.controller.path == t.url("Travel/Lisbon/Ideas.md").path)
    #expect(t.controller.textView.string == "More. # Ideas\n\n![tram](Ideas.assets/tram.png)\n")
    #expect(t.controller.isDirty)
    #expect(await t.wait { self.t.names(table) == ["Lisbon", "Porto", "Work", "Inbox.md"] }, "the rows are \(t.names(table))")
    // saved: to its new place, and nothing comes back at the old one
    t.controller.save()
    #expect(t.text("Travel/Lisbon/Ideas.md") == "More. # Ideas\n\n![tram](Ideas.assets/tram.png)\n")
    #expect(!t.fileExists("Travel/Ideas.md"))

    // the tab of the other file follows it too
    #expect(await drag("Inbox.md", onto: "Work", in: table) == .move)
    #expect(inbox.path == t.url("Travel/Work/Inbox.md").path)
    #expect(t.text("Travel/Work/Inbox.md") == "Words.\n")
    #expect(t.app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
  }

  @Test func aFolderDraggedOntoAnotherMovesWithWhatIsInItAndTheFilesOpenFromItFollow() async throws {
    t.fixture()
    t.app.chooseFolder = { self.t.documents }
    t.controller.open(path: t.url("Other/todo.md").path)
    await t.chooseFile("Open Folder...")
    let table = try #require(await t.rows(2))
    #expect(t.names(table) == ["Other", "Travel"])
    #expect(await drag("Other", onto: "Travel", in: table) == .move)
    #expect(!t.folderExists("Other") && t.text("Travel/Other/todo.md") == "- [ ] pack\n")
    #expect(t.controller.path == t.url("Travel/Other/todo.md").path)
    #expect(t.store.recentFiles.first?.path == t.url("Travel/Other/todo.md").path)
    #expect(t.names(try #require(await t.rows(1))) == ["Travel"])
  }

  @Test func droppingOntoItselfItsOwnFolderOrAFolderInsideItDoesNothing() async throws {
    t.fixture()
    t.app.chooseFolder = { self.t.documents }
    t.controller.open(path: t.url("Travel/Ideas.md").path)
    await t.chooseFile("Open Folder...")
    var table = try #require(await t.rows(2))
    await t.pressTriangle(row: try #require(t.row("Travel", in: table)), in: table)
    table = try #require(await t.rows(7))
    #expect(t.names(table) == ["Other", "Travel", "Lisbon", "Porto", "Work", "Ideas.md", "Inbox.md"])
    #expect(await drag("Travel", onto: "Travel", in: table) == [])
    #expect(await drag("Travel", onto: "Lisbon", in: table) == [])
    // onto the file beside it: into the folder it is in already
    #expect(await drag("Ideas.md", onto: "Inbox.md", in: table) == [])
    #expect(await drag("Other", onto: nil, in: table) == [])
    #expect(t.folderExists("Travel/Lisbon") && t.fileExists("Travel/Ideas.md") && t.folderExists("Other"))
    #expect(t.controller.path == t.url("Travel/Ideas.md").path)
    // a file let go below the rows goes into the folder shown
    #expect(await drag("Inbox.md", onto: nil, in: table) == .move)
    #expect(t.fileExists("Inbox.md") && !t.fileExists("Travel/Inbox.md"))
  }

  @Test func aNameThatIsTakenAsksAndStopKeepBothAndReplaceNeverOverwrite() async throws {
    t.fixture()
    t.make("Other/Ideas.md", "# The other ideas\n")
    t.app.chooseFolder = { self.t.documents }
    t.controller.open(path: t.url("Other/todo.md").path)
    await t.chooseFile("Open Folder...")
    var table = try #require(await t.rows(2))
    await t.pressTriangle(row: try #require(t.row("Travel", in: table)), in: table)
    table = try #require(await t.rows(7))
    let asked = answer([.stop, .keepBoth, .replace])

    // Stop: nothing moves
    #expect(await drag("Ideas.md", onto: "Other", in: table) == .move)
    #expect(asked.questions == ["Ideas.md in Other"])
    #expect(t.text("Travel/Ideas.md") == "# Ideas\n" && t.text("Other/Ideas.md") == "# The other ideas\n")
    #expect(!t.fileExists("Other/Ideas 2.md"))

    // Keep Both: under a name not taken, the other file as it was
    #expect(await drag("Ideas.md", onto: "Other", in: table) == .move)
    #expect(asked.questions.count == 2)
    #expect(t.text("Other/Ideas 2.md") == "# Ideas\n" && t.text("Other/Ideas.md") == "# The other ideas\n")
    #expect(!t.fileExists("Travel/Ideas.md"))

    // Replace: the one there goes to the Trash, not away for good
    table = try #require(await t.rows(6))
    #expect(await drag("Inbox.md", onto: "Other", in: table) == .move)
    #expect(asked.questions.count == 2, "no name was taken: nothing to ask")
    t.make("Travel/Inbox.md", "# The new inbox\n")
    t.make("Other/Inbox.md", "# The old inbox\n")
    // a window on the file that is replaced, with no unsaved changes, closes (owner's rule, PR #24 review)
    let old = try #require(t.app.open(path: t.url("Other/Inbox.md").path, from: nil, visibly: false, how: .inItsOwnWindow))
    table = try #require(await t.rows(6))
    #expect(await drag("Inbox.md", onto: "Other", in: table) == .move)
    #expect(asked.questions.count == 3)
    #expect(t.text("Other/Inbox.md") == "# The new inbox\n" && !t.fileExists("Travel/Inbox.md"))
    #expect((try? String(contentsOf: t.trash.appendingPathComponent("Inbox.md"), encoding: .utf8)) == "# The old inbox\n")
    #expect(!t.app.controllers.contains { $0 === old })
  }

  @Test func keepBothForADocumentWithPicturesRenamesItsPicturesFolderAndTheLinksInIt() async throws {
    t.make("Travel/Trip.md", "# Trip\n\n![tram](Trip.assets/tram.png)\n")
    t.make("Travel/Trip.assets/tram.png", FilesViewTests.png)
    t.make("Other/Trip.md", "# Another trip\n\n![bus](Trip.assets/bus.png)\n")
    t.make("Other/Trip.assets/bus.png", FilesViewTests.png)
    t.app.chooseFolder = { self.t.documents }
    t.controller.open(path: t.url("Other/Trip.md").path)
    await t.chooseFile("Open Folder...")
    var table = try #require(await t.rows(2))
    await t.pressTriangle(row: try #require(t.row("Travel", in: table)), in: table)
    table = try #require(await t.rows(4))
    let asked = answer([.keepBoth])
    #expect(await drag("Trip.md", onto: "Other", in: table) == .move)
    #expect(asked.questions == ["Trip.md in Other"])
    // the one moved, closed, has its links renamed on disk; the other is as it was
    #expect(t.text("Other/Trip 2.md") == "# Trip\n\n![tram](Trip%202.assets/tram.png)\n")
    #expect(t.fileExists("Other/Trip 2.assets/tram.png"))
    #expect(t.text("Other/Trip.md") == "# Another trip\n\n![bus](Trip.assets/bus.png)\n" && t.fileExists("Other/Trip.assets/bus.png"))
    #expect(!t.fileExists("Travel/Trip.md") && !t.folderExists("Travel/Trip.assets"))
  }

  // MARK: Replace with both files open

  /// A/x.md and B/x.md both open, as tabs of one window or in windows of their own, the replaced one (B/x.md) edited
  /// or not; A/x.md dragged onto B and Replace chosen. What the windows show after.
  func replaceWithBothOpen(asTabs: Bool, replacedEdited: Bool) async throws -> (moved: DocumentWindowController, replaced: DocumentWindowController) {
    t.make("A/x.md", "# The moved x\n")
    t.make("B/x.md", "# The replaced x\n")
    t.app.chooseFolder = { self.t.documents }
    t.controller.open(path: t.url("A/x.md").path)
    await t.chooseFile("Open Folder...")
    let replaced = try #require(t.app.open(path: t.url("B/x.md").path, from: t.controller, visibly: false, how: asTabs ? .inATab : .inItsOwnWindow))
    #expect((t.controller.window.tabGroup?.windows.count ?? 1) == (asTabs ? 2 : 1))
    if replacedEdited { replaced.textView.insertText("Kept. ", replacementRange: NSRange(location: 0, length: 0)) }
    var table = try #require(await t.rows(2))
    await t.pressTriangle(row: try #require(t.row("A", in: table)), in: table)
    table = try #require(await t.rows(3))
    t.controller.tellPerson = { _, _, _ in }
    replaced.tellPerson = { _, _, _ in }
    let asked = answer([.replace])
    #expect(await drag("x.md", onto: "B", in: table) == .move)
    #expect(asked.questions == ["x.md in B"])
    await t.settle(0.3)
    return (t.controller, replaced)
  }

  /// No two windows show one file.
  func noFileShownTwice() {
    let paths = t.app.controllers.compactMap(\.path)
    #expect(Set(paths).count == paths.count, "a file is shown twice: \(paths)")
  }

  @Test(arguments: [true, false]) func replacingAFileOpenWithoutChangesClosesItsWindowOrTab(asTabs: Bool) async throws {
    let (moved, replaced) = try await replaceWithBothOpen(asTabs: asTabs, replacedEdited: false)
    #expect(moved.path == t.url("B/x.md").path && moved.textView.string == "# The moved x\n")
    #expect(!t.app.controllers.contains { $0 === replaced }, "the replaced document's window is still open")
    #expect(t.app.controllers.count == 1)
    #expect(t.text("B/x.md") == "# The moved x\n" && !t.fileExists("A/x.md"))
    noFileShownTwice()
    #expect(t.app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
  }

  @Test(arguments: [true, false]) func replacingAFileOpenWithChangesKeepsItsTextEditedAndSaveAsksWhere(asTabs: Bool) async throws {
    let (moved, replaced) = try await replaceWithBothOpen(asTabs: asTabs, replacedEdited: true)
    #expect(moved.path == t.url("B/x.md").path && moved.textView.string == "# The moved x\n")
    #expect(t.app.controllers.contains { $0 === replaced })
    #expect(replaced.path == nil, "the replaced text still names \(replaced.path ?? "")")
    #expect(replaced.textView.string == "Kept. # The replaced x\n" && replaced.isDirty)
    noFileShownTwice()
    // ⌘S asks where, and never writes over the moved file
    var asked = 0
    let elsewhere = t.url("kept x.md")
    replaced.chooseSaveLocation = { asked += 1; return elsewhere }
    replaced.save()
    await t.settle(0.3)
    #expect(asked == 1)
    #expect(t.text("B/x.md") == "# The moved x\n")
    #expect(t.text("kept x.md") == "Kept. # The replaced x\n")
    #expect(t.app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
  }
}
