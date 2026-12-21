import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Quick Open's extras, as a person sees them: the files of the folders just above the document's are listed too (the
/// whole open folder when the window has one around the document; never the home folder), the folder's files are
/// listed the newest first while nothing is typed, and a file a window shows already is marked open, and choosing it
/// brings that window to the front instead of opening it twice. Windows are never put on screen.
@MainActor struct QuickOpenExtrasTests {
  let t = QuickOpenTests()

  /// Sets when `path` was last changed, `minutes` ago.
  func touch(_ path: String, minutesAgo minutes: Double) {
    try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -minutes * 60)], ofItemAtPath: path)
  }

  /// What VoiceOver says of each line: its label, and its value when it has one.
  func heard() -> [String] {
    guard let table = t.palette.flatMap(QuickOpenTests.list(in:)) else { return [] }
    return t.cells(table).map { cell in
      let value = cell.accessibilityValue() as? String
      return (cell.accessibilityLabel() ?? "") + (value.map { ", " + $0 } ?? "")
    }
  }

  @Test func theFilesOfTheTwoFoldersAboveTheDocumentsAreListedButNotTheirOtherFolders() async throws {
    let plan = t.file("Projects/Trip/plan.md")
    t.file("Projects/Trip/Days/monday.md")
    let overview = t.file("Projects/overview.md")
    let top = t.file("top.md")
    t.file("Projects/Other/elsewhere.md")
    touch(plan, minutesAgo: 1)
    touch(overview, minutesAgo: 2)
    touch(top, minutesAgo: 3)
    touch(t.folder.appendingPathComponent("Projects/Trip/Days/monday.md").path, minutesAgo: 4)
    t.controller.open(path: plan)
    try await t.open()
    let name = t.folder.lastPathComponent
    #expect(await t.wait {
      t.spoken() == ["Recent", "plan.md, \(name)/Projects/Trip", "In \(name)", "overview.md, \(name)/Projects", "top.md, \(name)",
                     "monday.md, \(name)/Projects/Trip/Days"]
    }, "the list is \(t.spoken())")
    // found by typing too
    try await t.type("overv")
    #expect(await t.wait { t.spoken() == ["In \(name)", "overview.md, \(name)/Projects"] }, "the list is \(t.spoken())")
    t.nothingShown()
  }

  @Test func withAFolderOpenAroundTheDocumentItsWholeFolderIsListedAndNothingAboveIt() async throws {
    let plan = t.file("Projects/Trip/plan.md")
    t.file("Projects/Other/elsewhere.md")
    t.file("top.md")
    t.controller.open(path: plan)
    t.controller.open(folder: t.folder.appendingPathComponent("Projects"))
    try await t.open()
    #expect(await t.wait { t.spoken().contains("elsewhere.md, Projects/Other") }, "the list is \(t.spoken())")
    #expect(!t.spoken().contains { $0.hasPrefix("top.md") })
    #expect(t.titles().contains("IN PROJECTS"))
    t.nothingShown()
  }

  @Test func theHomeFolderAndTheFoldersAboveItAreNeverRead() {
    let home = "/Users/someone"
    // a document in a folder of the home folder: that folder alone
    let near = QuickOpenFiles.scope(document: "\(home)/Notes/a.md", openFolder: nil, home: home, temporary: "/tmp/x")
    #expect(near?.walked.path == "\(home)/Notes" && near?.above == [])
    // deeper: one folder above, not the home folder
    let deeper = QuickOpenFiles.scope(document: "\(home)/Notes/Trips/a.md", openFolder: nil, home: home, temporary: "/tmp/x")
    #expect(deeper?.above.map(\.path) == ["\(home)/Notes"])
    // deeper still: two folders above at most
    let deepest = QuickOpenFiles.scope(document: "\(home)/A/B/C/a.md", openFolder: nil, home: home, temporary: "/tmp/x")
    #expect(deepest?.above.map(\.path) == ["\(home)/A/B", "\(home)/A"])
    // the home folder opened as the folder: not read whole, the document's folders as without it
    let opened = QuickOpenFiles.scope(document: "\(home)/A/B/a.md", openFolder: URL(fileURLWithPath: home), home: home, temporary: "/tmp/x")
    #expect(opened?.walked.path == "\(home)/A/B" && opened?.above.map(\.path) == ["\(home)/A"])
    // a disk's top folder neither
    let disk = QuickOpenFiles.scope(document: "/Volumes/Stick/Notes/a.md", openFolder: nil, home: home, temporary: "/tmp/x")
    #expect(disk?.above == [])
    #expect(QuickOpenFiles.scope(document: nil, openFolder: nil) == nil)
  }

  @Test func withNothingTypedTheFoldersFilesAreTheNewestFirst() async throws {
    let doc = t.file("Notes/doc.md")
    let old = t.file("Notes/aa old.md")
    let new = t.file("Notes/zz new.md")
    let middle = t.file("Notes/mm middle.md")
    touch(doc, minutesAgo: 10)
    touch(old, minutesAgo: 60)
    touch(middle, minutesAgo: 30)
    touch(new, minutesAgo: 5)
    t.controller.open(path: doc)
    try await t.open()
    #expect(await t.wait {
      t.spoken() == ["Recent", "doc.md, Notes", "In Notes", "zz new.md, Notes", "mm middle.md, Notes", "aa old.md, Notes"]
    }, "the list is \(t.spoken())")
    // typed: the best match first, and alphabetical between equal matches, as before
    try await t.type(".md")
    #expect(await t.wait {
      t.spoken() == ["Recent", "doc.md, Notes", "In Notes", "aa old.md, Notes", "mm middle.md, Notes", "zz new.md, Notes"]
    }, "the list is \(t.spoken())")
    t.nothingShown()
  }

  @Test func aFileAWindowShowsIsMarkedOpenAndChoosingItBringsThatWindowInsteadOfASecond() async throws {
    let a = t.file("X/a.md")
    let b = t.file("X/b.md")
    t.file("X/c.md")
    touch(b, minutesAgo: 1)
    touch(t.folder.appendingPathComponent("X/c.md").path, minutesAgo: 2)
    t.controller.open(path: a)
    let other = try #require(t.app.open(path: b, from: nil, visibly: false, how: .inItsOwnWindow))
    t.bringToFront(t.controller)
    try await t.open()
    #expect(await t.wait { heard() == ["Recent", "b.md, X, open", "a.md, X, open", "In X", "c.md, X"] }, "the list is \(heard())")
    // the mark is drawn after the name
    let table = try #require(t.palette.flatMap(QuickOpenTests.list(in:)))
    let marks = t.cells(table).compactMap { cell in (cell as? QuickOpenCellView).map { $0.openMark.isHidden ? "" : $0.openMark.stringValue } }
    #expect(marks == ["", "open", "open", "", ""])
    // chosen: the window that shows it, not a second one
    await t.press("\r", 36)
    #expect(t.palette == nil)
    #expect(t.app.controllers.count == 2)
    #expect(t.app.controllers.filter { $0.path == b }.count == 1)
    #expect(other.path == b)
    t.nothingShown()
  }
}
