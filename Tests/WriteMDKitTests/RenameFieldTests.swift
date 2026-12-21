import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The field a name is typed in, in the Files view, as a person sees it: laid exactly over the row's name, in the
/// same place and font, the row's own name hidden under it while it is there and shown again after, both for Rename
/// and for the file New File makes, whose row it is on once the tree has it. Windows are never put on screen.
@MainActor struct RenameFieldTests {
  let t = FolderActionsTests()

  /// The row called `name` in `window`'s tree: its name's label, and the field when one is over it, both in the
  /// tree's own coordinates.
  func look(_ name: String, in window: DocumentWindowController) throws -> (label: NSTextField, labelFrame: NSRect, field: NSTextField?) {
    let table = try #require(FolderActionsTests.table(in: window))
    window.window.contentView?.layoutSubtreeIfNeeded()
    let row = try #require((0..<table.numberOfRows).first { row in
      ((table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView)?.label.stringValue == name)
        || ((table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView)?.toolTip == name)
    }, "no row \(name)")
    let cell = try #require(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView)
    let field = t.renameField(in: window)?.field
    return (cell.label, cell.label.convert(cell.label.bounds, to: table), field.flatMap { $0.isHidden ? nil : $0 })
  }

  func checkCovers(_ name: String, in window: DocumentWindowController) throws {
    let seen = try look(name, in: window)
    let field = try #require(seen.field, "no field over \(name)")
    #expect(field.frame.minX == seen.labelFrame.minX, "the field starts at \(field.frame.minX), the name at \(seen.labelFrame.minX)")
    #expect(field.frame.minY == seen.labelFrame.minY && field.frame.height == seen.labelFrame.height,
            "the field is at \(field.frame), the name at \(seen.labelFrame)")
    #expect(field.frame.width >= seen.labelFrame.width)
    #expect(field.font == seen.label.font)
    #expect(field.alignment == seen.label.alignment)
    #expect(seen.label.isHidden, "the row's own name shows under the field")
  }

  @Test func renameLaysTheFieldExactlyOverTheNameAndHidesTheNameUntilItEnds() async throws {
    t.fixture()
    t.controller.open(path: t.make("Travel/Ideas.md"))
    await t.showFiles()
    let table = try #require(await t.rows(5))
    await t.choose("Rename", from: t.menu(row: t.row("Inbox.md", in: table), in: table))
    try checkCovers("Inbox.md", in: t.controller)
    await t.escapeRename()
    let after = try look("Inbox.md", in: t.controller)
    #expect(!after.label.isHidden && after.field == nil)
    // and again, then named
    await t.choose("Rename", from: t.menu(row: t.row("Inbox.md", in: table), in: table))
    try checkCovers("Inbox.md", in: t.controller)
    await t.rename(to: "Letters.md")
    let renamed = try look("Letters.md", in: t.controller)
    #expect(!renamed.label.isHidden && renamed.field == nil)
  }

  @Test func newFilePutsTheFieldOnTheNewFilesRow() async throws {
    t.fixture()
    t.controller.open(path: t.make("Travel/Ideas.md"))
    await t.showFiles()
    _ = try #require(await t.rows(5))
    try #require(t.plusButton()).performClick(nil)
    await t.settle(0.5)
    let window = try #require(t.app.controllers.last)
    #expect(window.name == "Untitled.md")
    try checkCovers("Untitled.md", in: window)
    // a row put in above it later (a change on disk) takes the field down with the name
    t.make("Travel/Aardvark.md")
    let table = try #require(FolderActionsTests.table(in: window))
    #expect(await t.wait { (0..<table.numberOfRows).contains { (table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? FilesCellView)?.toolTip == "Aardvark.md" } })
    try checkCovers("Untitled.md", in: window)
    await t.escapeRename(in: window)
    #expect(!(try look("Untitled.md", in: window)).label.isHidden)
  }

  @Test func newFileShowsTheTreeInItsNewTabAtOnceWithNoReloadAndTheFieldStaysPut() async throws {
    t.fixture()
    t.controller.open(path: t.make("Travel/Ideas.md"))
    await t.showFiles()
    let first = try #require(await t.rows(5) as? FilesTableView)
    let reloadsBefore = first.reloads
    try #require(t.plusButton()).performClick(nil)
    // no turn of the run loop: what the new tab shows on its first layout
    let window = try #require(t.app.controllers.last)
    #expect(window.name == "Untitled.md")
    window.window.contentView?.layoutSubtreeIfNeeded()
    let table = try #require(FolderActionsTests.table(in: window) as? FilesTableView)
    #expect(table.numberOfRows == 6, "the new tab's tree has \(table.numberOfRows) rows on its first layout")
    try checkCovers("Untitled.md", in: window)
    let field = try #require(t.renameField(in: window)?.field)
    let placed = field.frame
    let views = (0..<table.numberOfRows).map { table.view(atColumn: 0, row: $0, makeIfNecessary: false) }
    // the reading of the folder that comes back after changes nothing: no reload, the same rows, the field where it was
    await t.settle(0.6)
    #expect(table.reloads == 0, "the new tab's tree was reloaded \(table.reloads) times")
    #expect(first.reloads == reloadsBefore, "the first tab's tree was reloaded")
    #expect(table.numberOfRows == 6)
    #expect((0..<table.numberOfRows).map { table.view(atColumn: 0, row: $0, makeIfNecessary: false) }.elementsEqual(views, by: ===),
            "rows that did not change were made again")
    #expect(field.frame == placed, "the field moved from \(placed) to \(field.frame)")
    #expect(t.app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
  }
}
