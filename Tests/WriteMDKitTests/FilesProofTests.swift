import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of the sidebar's Files view for the pull request: real windows that are never put on screen, drawn two
/// pixels to a point. The sidebar on the outline and on Files in a dark, a light and a picture profile; the switch
/// between the two and a file opened from the tree as a loop; a name being renamed; the context menu; a deep tree; the
/// View menu and the File menu. Written only when WRITEMD_PROOF_DIR is set. On a build without the Files view it draws
/// the outline's picture and stops, which is the "before" picture.
@MainActor struct FilesProofTests {
  /// The text of the document in the window, with headings for the outline view (OutlineProofTests').
  static let text = OutlineProofTests.text

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = FilesViewTests()
    let controller = tests.controller
    controller.window.setContentSize(NSSize(width: 900, height: 580))
    // the tree of the mockup: Travel, a folder of notes in it with a pictures folder beside them, two more folders
    tests.make("Travel/Lisbon/Lisbon.md", Self.text)
    tests.make("Travel/Lisbon/Packing.md", "# Packing\n\n- Walking shoes, broken in\n- A light jacket\n")
    tests.make("Travel/Lisbon/Budget.md", "# Budget\n\nAbout 90 a day with the trains.\n")
    tests.make("Travel/Lisbon/Lisbon.assets/tram.png", FilesViewTests.png)
    tests.make("Travel/Porto/notes.txt", "Porto notes\n")
    tests.make("Travel/Ideas.md", Self.text)
    tests.make("Travel/Work/plan.md")
    tests.make("Travel/Inbox.md")
    controller.open(path: tests.url("Travel/Ideas.md").path)
    await tests.choose("Show Outline")
    func shot(_ name: String, in window: DocumentWindowController? = nil) throws -> NSImage {
      let window = window ?? controller
      window.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: window.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }
    // the outline view: the sidebar as it was, with the switch above it now
    _ = try shot("1-outline-dark.png")

    guard tests.viewItem("Show Files") != nil else { return }   // a build without the view: its picture is the "before"
    await tests.showFiles()
    let table = try #require(await tests.rows(5))
    await tests.pressTriangle(row: 0, in: table)   // Lisbon
    _ = try #require(await tests.rows(9))
    // a second window shows Packing.md with unsaved changes: its row has the dot
    let other = tests.app.newWindow(visibly: false)
    other.open(path: tests.url("Travel/Lisbon/Packing.md").path)
    other.textView.insertText("New words. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.3)
    _ = try shot("2-files-dark.png")

    // light (the other window's change saved itself meanwhile: typed again, for the dot)
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await tests.settle(0.5)
    other.textView.insertText("And more. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.2)
    _ = try shot("3-files-light.png")

    // a picture behind a see-through background
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: tests.root).path, kind: .image)
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.8)
    other.textView.insertText("Once more. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.2)
    _ = try shot("4-files-picture.png")

    // dark again: the switch to the outline, back to the files, and Budget.md opened from the tree, in a tab of the
    // window: a loop of a second and a half a picture
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    await tests.settle(0.5)
    other.textView.insertText("And again. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.2)
    var loop: [NSImage] = []
    loop.append(try shot("5-switch-1-files.png"))
    let buttons = FilesViewTests.switchButtons(in: controller)
    buttons[0].performClick(nil)
    await tests.settle(0.3)
    loop.append(try shot("6-switch-2-outline.png"))
    buttons[1].performClick(nil)
    await tests.settle(0.3)
    loop.append(try shot("7-switch-3-files-again.png"))
    let tree = try #require(await tests.rows(9))
    await tests.click(row: try #require(tests.row("Budget.md", in: tree)), table: tree)
    let budget = try #require(tests.app.controllers.last)
    budget.window.setContentSize(NSSize(width: 900, height: 580))
    await tests.settle(0.3)
    loop.append(try shot("8-switch-4-budget-opened.png", in: budget))
    try FindProofTests.writeGIF(loop, scale: 1, delay: 1.5, to: out.appendingPathComponent("switch-and-open.gif"))

    // a name being renamed: the name selected, without its extension
    await tests.choose("Rename", from: tests.menu(row: tests.row("Inbox.md", in: tree), in: tree))
    await tests.settle(0.2)
    _ = try shot("9-rename.png")
    (controller.window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    await tests.settle(0.2)

    // the context menu of a file, as a right click on Inbox.md shows it
    let context = try #require(tests.menu(row: tests.row("Inbox.md", in: tree), in: tree))
    try FindProofTests.writePNG(Self.menuPicture(context, heading: "Inbox.md", picked: "Open"), scale: 2, to: out.appendingPathComponent("10-context-menu.png"))

    // a deep tree, every folder open
    for (folder, name) in [("d", "deep"), ("d/e", "e"), ("d/e/f", "f"), ("d/e/f/g", "g"), ("d/e/f/g/h", "h")] {
      tests.make("Notes/\(folder)/\(name).md", "# \(name)\n")
      tests.make("Notes/\(folder)/\(name)-notes.txt", "Notes on \(name).\n")
    }
    let deep = tests.app.newWindow(visibly: false)
    deep.window.setContentSize(NSSize(width: 900, height: 560))
    deep.open(path: tests.url("Notes/d/deep.md").path)
    var deepTable = try #require(await tests.rows(3, in: deep))
    for (row, count) in [(0, 6), (1, 9), (2, 12), (3, 14)] {
      await tests.pressTriangle(row: row, in: deepTable, in: deep)
      deepTable = try #require(await tests.rows(count, in: deep))
    }
    _ = try shot("11-deep-tree.png", in: deep)

    // the menus
    try FindProofTests.writePNG(OutlineProofTests.viewMenuPicture(tests.app.makeMenu(), standingOut: { $0.title.hasSuffix("Files") }),
                                scale: 2, to: out.appendingPathComponent("12-view-menu.png"))
    let file = try #require(tests.app.makeMenu().items.first { $0.submenu?.title == "File" }?.submenu)
    try FindProofTests.writePNG(Self.menuPicture(file, heading: "File", picked: "Open Folder..."), scale: 2, to: out.appendingPathComponent("13-file-menu.png"))
    NSApp.appearance = nil
  }

  /// A menu as it shows, as OutlineProofTests draws the View menu: each item's title and its shortcut on the right, and
  /// the item `picked` standing out.
  static func menuPicture(_ menu: NSMenu, heading: String, picked: String) -> NSImage {
    let rows = menu.items.filter { !$0.isHidden }
    let width: CGFloat = 300, rowHeight: CGFloat = 24, pad: CGFloat = 8
    let height = rows.reduce(2 * pad) { $0 + ($1.isSeparatorItem ? 11 : rowHeight) } + rowHeight + 6
    func shortcut(_ item: NSMenuItem) -> String {
      guard !item.keyEquivalent.isEmpty else { return "" }   // an item without a shortcut shows none
      let mask = item.keyEquivalentModifierMask
      return (mask.contains(.control) ? "⌃" : "") + (mask.contains(.option) ? "⌥" : "") + (mask.contains(.shift) ? "⇧" : "")
        + (mask.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
    }
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
      NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
      NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
      let font = NSFont.systemFont(ofSize: 13)
      var y = pad
      (heading as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
      y += rowHeight + 6
      for item in rows {
        if item.isSeparatorItem {
          NSColor(white: 0, alpha: 0.12).setFill()
          NSRect(x: 16, y: y + 5, width: width - 32, height: 1).fill()
          y += 11
          continue
        }
        let stands = item.title == picked
        if stands {
          NSColor(srgbRed: 0.04, green: 0.42, blue: 0.95, alpha: 1).setFill()
          NSBezierPath(roundedRect: NSRect(x: 6, y: y, width: width - 12, height: rowHeight), xRadius: 5, yRadius: 5).fill()
        }
        let color = stands ? NSColor.white : NSColor.black
        if item.state == .on { ("✓" as NSString).draw(at: NSPoint(x: 4, y: y + 3), withAttributes: [.font: font, .foregroundColor: color]) }
        (item.title as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: [.font: font, .foregroundColor: color])
        let keys = shortcut(item) as NSString
        let keyAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: stands ? NSColor.white : NSColor(white: 0.45, alpha: 1)]
        keys.draw(at: NSPoint(x: width - 16 - keys.size(withAttributes: keyAttributes).width, y: y + 3), withAttributes: keyAttributes)
        y += rowHeight
      }
      return true
    }
  }
}
