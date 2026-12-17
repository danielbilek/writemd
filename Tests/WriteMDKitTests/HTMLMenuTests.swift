import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The menu items of HTML export and rich copy, as the person finds them: File > Export as HTML beside Export as PDF,
/// and Edit > Copy as Rich Text and Copy as HTML under Copy, with their keys. Settings in a folder of their own.
@MainActor struct HTMLMenuTests {
  let window = PreviewFixesTests()

  func menu(_ title: String) throws -> NSMenu {
    let app = WriteMDApp(store: window.store)
    return try #require(app.makeMenu().items.first { $0.submenu?.title == title }?.submenu)
  }

  @Test func theFileMenuHasExportAsHTML() throws {
    let file = try menu("File")
    let titles = file.items.map { $0.isSeparatorItem ? "-" : $0.title }
    #expect(titles.suffix(6) == ["-", "Export as PDF...", "Export as HTML...", "-", "Page Setup...", "Print..."])
    let export = try #require(file.items.first { $0.title == "Export as HTML..." })
    #expect(export.keyEquivalent == "")
  }

  /// Copy as Rich Text is ⌥⇧⌘C and Copy as HTML ⌃⌘C, straight after Copy; plain ⌘C stays Copy.
  @Test func theEditMenuHasTheTwoCopies() throws {
    let edit = try menu("Edit")
    let titles = edit.items.map { $0.isSeparatorItem ? "-" : $0.title }
    let copy = try #require(titles.firstIndex(of: "Copy"))
    #expect(Array(titles[copy...].prefix(4)) == ["Copy", "Copy as Rich Text", "Copy as HTML", "Paste"])
    let plain = try #require(edit.items.first { $0.title == "Copy" })
    #expect(plain.keyEquivalent == "c" && plain.keyEquivalentModifierMask == [.command])
    let rich = try #require(edit.items.first { $0.title == "Copy as Rich Text" })
    #expect(rich.keyEquivalent == "c" && rich.keyEquivalentModifierMask == [.command, .option, .shift])
    let html = try #require(edit.items.first { $0.title == "Copy as HTML" })
    #expect(html.keyEquivalent == "c" && html.keyEquivalentModifierMask == [.command, .control])
  }

  /// The three need a document window with the keys.
  @Test func theyAreOffWithoutADocumentWindow() throws {
    let app = WriteMDApp(store: window.store)
    let bar = app.makeMenu()
    for (menuTitle, title) in [("File", "Export as HTML..."), ("Edit", "Copy as Rich Text"), ("Edit", "Copy as HTML")] {
      let menu = try #require(bar.items.first { $0.submenu?.title == menuTitle }?.submenu)
      let item = try #require(menu.items.first { $0.title == title })
      #expect(app.validateMenuItem(item) == false, "\(title) is on")
    }
  }
}
