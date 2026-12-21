import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request of the leftovers, from real windows that are never put on screen, two pixels to a
/// point: a document with unsaved changes dragged in the Files view onto another folder (before and after, and as a
/// loop), the Write.md menu with and without Option held, and Quick Open with the
/// files of the folder above and the open files marked. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct LeftoverExtrasProofTests {
  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try await files(out)
    try menus(out)
    try await quickOpen(out)
    NSApp.appearance = nil
  }

  func shot(_ window: DocumentWindowController, _ name: String, in out: URL) throws -> NSImage {
    window.window.contentView?.layoutSubtreeIfNeeded()
    let picture = MarketingShotsTests.picture(of: window.window, scale: 2)
    try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
    return picture
  }

  /// A document dragged onto the folder beside it: the tree before, and the tree after with the window on the moved
  /// file and its unsaved text.
  func files(_ out: URL) async throws {
    let moves = FilesMoveTests()
    let t = moves.t
    try t.store.mutate(.correctionsEnabled(false))
    let controller = t.controller
    controller.window.setContentSize(NSSize(width: 900, height: 580))
    t.make("Travel/Lisbon/Lisbon.md", QuickOpenProofTests.text)
    t.make("Travel/Lisbon/Packing.md", "# Packing\n")
    t.make("Travel/Porto/notes.txt", "Porto notes\n")
    t.make("Travel/Ideas.md", "# Ideas\n\nA weekend in Porto, and the coast north of it.\n\n![tram](Ideas.assets/tram.png)\n")
    t.make("Travel/Ideas.assets/tram.png", FilesViewTests.png)
    t.make("Travel/Inbox.md")
    t.app.chooseFolder = { t.url("Travel") }
    controller.open(path: t.url("Travel/Ideas.md").path)
    await t.chooseFile("Open Folder...")
    var table = try #require(await t.rows(5))
    await t.pressTriangle(row: try #require(t.row("Lisbon", in: table)), in: table)
    table = try #require(await t.rows(7))
    await t.settle(0.3)
    // typed just now: autosave writes it a second after the typing stops, so the pictures are taken before that
    controller.textView.insertText("Not saved yet. ", replacementRange: NSRange(location: 9, length: 0))
    await t.settle(0.15)
    let before = try shot(controller, "files-1-before.png", in: out)
    #expect(await moves.drag("Ideas.md", onto: "Lisbon", in: table) == .move)
    #expect(await t.wait { t.names(table).contains("Ideas.md") && t.names(table).firstIndex(of: "Ideas.md")! < t.names(table).firstIndex(of: "Porto")! })
    #expect(controller.isDirty && controller.path == t.url("Travel/Lisbon/Ideas.md").path)
    let after = try shot(controller, "files-2-after.png", in: out)
    try FindProofTests.writeGIF([before, after], scale: 1, delay: 1.5, to: out.appendingPathComponent("files-move.gif"))

  }

  /// The Write.md menu as it shows without Option and with it, for each of the Mac's two settings.
  func menus(_ out: URL) throws {
    let app = WriteMDApp(store: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)/config.json")))
    for (keeps, name) in [(false, "quit-1-mac-closes-windows"), (true, "quit-2-mac-keeps-windows")] {
      app.keepsWindowsOnQuit = { keeps }
      let menu = try #require(app.makeMenu().items.first { $0.submenu?.title == "Write.md" }?.submenu)
      let alternate = try #require(menu.items.first { $0.isAlternate })
      // what Option shows: the alternate in the place of Quit
      func shown(option: Bool) -> NSMenu {
        let copy = NSMenu(title: "Write.md")
        for item in menu.items {
          if item.isAlternate != option, item.keyEquivalent == "q" { continue }
          let made = item.isSeparatorItem ? NSMenuItem.separator() : NSMenuItem(title: item.title, action: nil, keyEquivalent: item.keyEquivalent)
          if !item.isSeparatorItem { made.keyEquivalentModifierMask = item.keyEquivalentModifierMask }
          copy.addItem(made)
        }
        return copy
      }
      try FindProofTests.writePNG(FilesProofTests.menuPicture(shown(option: false), heading: "Write.md", picked: "Quit Write.md"), scale: 2,
                                  to: out.appendingPathComponent("\(name)-plain.png"))
      try FindProofTests.writePNG(FilesProofTests.menuPicture(shown(option: true), heading: "Write.md  (Option held)", picked: alternate.title), scale: 2,
                                  to: out.appendingPathComponent("\(name)-option.png"))
    }
  }

  /// Quick Open over a document in a folder of a project: the files of the folder above listed too, the newest first,
  /// and the two files open in windows marked.
  func quickOpen(_ out: URL) async throws {
    let t = QuickOpenTests()
    try t.store.mutate(.correctionsEnabled(false))
    t.controller.window.setContentSize(NSSize(width: 900, height: 620))
    func dated(_ name: String, _ minutes: Double, _ text: String = "# A note\n") -> String {
      let path = t.file(name, text)
      try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -minutes * 60)], ofItemAtPath: path)
      return path
    }
    let lisbon = dated("Travel/Lisbon/Lisbon.md", 1, QuickOpenProofTests.text)
    _ = dated("Travel/Lisbon/Packing.md", 30)
    let budget = dated("Travel/Lisbon/Budget.md", 300)
    _ = dated("Travel/Lisbon/Days/Tuesday.md", 90)
    _ = dated("Travel/Ideas.md", 10)
    _ = dated("Travel/List of books.md", 2000)
    _ = dated("Travel/Porto/Porto.md", 60)
    t.controller.open(path: lisbon)
    _ = try #require(t.app.open(path: budget, from: nil, visibly: false, how: .inItsOwnWindow))
    t.bringToFront(t.controller)
    await t.settle(0.4)
    try await t.open()
    #expect(await t.wait { t.spoken().count == 8 }, "the list is \(t.spoken())")
    await t.settle(0.4)
    _ = try shot(t.controller, "quick-open-1-open-marked.png", in: out)
    try await t.type("bud")
    await t.settle(0.3)
    _ = try shot(t.controller, "quick-open-2-typed.png", in: out)
  }
}
