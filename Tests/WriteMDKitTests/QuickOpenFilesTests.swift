import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What Quick Open reads and matches, through its own functions (QuickOpenFiles.swift), and the palette where a test
/// needs a hook: a slow disk, a press outside it, what the menu allows while it has the keys. The palette is driven as
/// QuickOpenTests drives it.
@MainActor struct QuickOpenFilesTests {
  let folder: URL

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-qo-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    QuickOpenFiles.readDelay = 0
  }

  /// A file in the test's folder, under `name` (which may name folders), with a short text.
  @discardableResult
  func file(_ name: String, _ content: String = "# A note\n\nSome words.\n") -> String {
    let url = folder.appendingPathComponent(name)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// Every file in the test's folder given the same date: with nothing typed the newest are listed first, and files of
  /// the same date are listed alphabetically, as these tests list them.
  func sameDate() {
    let date = Date(timeIntervalSinceNow: -3600)
    let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    while let url = files?.nextObject() as? URL {
      try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
  }

  /// Each line of a list as its words: a group in brackets, a file by its name and the places of its marked letters.
  func lines(_ rows: [QuickOpenRow]) -> [String] {
    rows.map { row in
      switch row {
      case .group(let name): return "[\(name)]"
      case .file(let file, let marked): return file.name + (marked.isEmpty ? "" : "\(marked)")
      }
    }
  }

  func codes(_ text: String) -> [UInt32] { Array(text.unicodeScalars.map(\.value)) }

  func folded(_ text: String) -> (codes: [UInt32], starts: [Bool]) { QuickOpenFolding().fold(text) }

  /// The text as a file's name or way is kept: one code a character, the top bit where a word starts.
  func merged(_ text: String) -> [UInt32] {
    var folding = QuickOpenFolding()
    return folding.merged(text)
  }

  // MARK: reading

  @Test func itReadsTheMarkdownAndTextFilesOfTheFolderAlphabeticallyAndTheRecentFilesThatAreStillThere() throws {
    let notes = URL(fileURLWithPath: file("Notes/notes.md")).deletingLastPathComponent()
    for name in ["a.md", "B.MARKDOWN", "c.txt", "d.mdx", "e.pdf", "picture.png", ".hidden/x.md", "pics.assets/y.md",
                 "Lisbon/Lisbon.md", "notes.assets/photo.md", "Lisbon/Lisbon.assets/some.md", "Obsidian.md"] {
      file("Notes/" + name)
    }
    // folders one to nine deep
    var nested = "Notes"
    for level in 1...9 {
      nested += "/s\(level)"
      file(nested + "/at\(level).md")
    }
    // a link to a folder is not gone into
    file("Other/other.md")
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Notes/link"), withDestinationURL: folder.appendingPathComponent("Other"))
    let outside = file("Archive/Lisbon notes 2025.md")
    let reading = QuickOpenFiles.read(folder: notes, recent: [
      RecentFile(path: folder.appendingPathComponent("Notes/gone.md").path, name: "gone.md"),
      RecentFile(path: folder.appendingPathComponent("Notes/c.txt").path, name: "c.txt"),
      RecentFile(path: outside, name: "Lisbon notes 2025.md"),
    ])
    #expect(reading.folder == notes.standardizedFileURL.path)
    #expect(reading.folderName == "Notes")
    // .md, .markdown, .txt and .mdx, in any case of the extension; not dot folders, not .assets folders, not deeper than eight folders
    #expect(reading.files.map(\.name) == ["a.md", "B.MARKDOWN", "c.txt", "d.mdx", "Lisbon.md", "notes.md", "Obsidian.md", "at1.md", "at2.md", "at3.md", "at4.md", "at5.md", "at6.md", "at7.md", "at8.md"])
    var deep = "Notes"
    #expect(reading.files.map(\.folder) == ["Notes", "Notes", "Notes", "Notes", "Notes/Lisbon", "Notes", "Notes"]
      + (1...8).map { level in deep += "/s\(level)"; return deep })
    #expect(reading.files.map(\.order) == Array(0..<15))
    // a recent file that is gone is left out; the others by their folder, the one outside by its whole way
    #expect(reading.recents.map(\.name) == ["c.txt", "Lisbon notes 2025.md"])
    #expect(reading.recents.map(\.recency) == [0, 1])
    #expect(reading.recents.map(\.folder) == ["Notes", (folder.appendingPathComponent("Archive").path as NSString).abbreviatingWithTildeInPath])
  }

  @Test func itListsAtMostTenThousandFilesFromAtMostEightFoldersDeep() {
    let notes = URL(fileURLWithPath: file("Notes/notes.md")).deletingLastPathComponent()
    for name in ["a.md", "b.md", "c.md", "deep/d.md", "deep/deeper/e.md"] { file("Notes/" + name) }
    #expect(QuickOpenFiles.cap == 10_000)
    #expect(QuickOpenFiles.maxDepth == 8)
    // the first three the reading meets, in alphabetical order once it has them
    let three = QuickOpenFiles.read(folder: notes, recent: [], cap: 3)
    #expect(three.files.count == 3)
    #expect(three.files.map(\.name).sorted() == three.files.map(\.name))
    let shallow = QuickOpenFiles.read(folder: notes, recent: [], maxDepth: 1)
    #expect(shallow.files.map(\.name) == ["a.md", "b.md", "c.md", "d.md", "notes.md"])
    let nothing = QuickOpenFiles.read(folder: notes, recent: [], cap: 0)
    #expect(nothing.files.isEmpty)
  }

  @Test func anUntitledTextHasNoFolderAndOnlyItsRecentFiles() {
    let b = file("Elsewhere/b.md")
    let reading = QuickOpenFiles.read(folder: nil, recent: [RecentFile(path: b, name: "b.md")])
    #expect(reading.folder == nil)
    #expect(reading.folderName == "")
    #expect(reading.files.isEmpty)
    #expect(reading.recents.map(\.name) == ["b.md"])
    #expect(reading.recents.first?.folder == (folder.appendingPathComponent("Elsewhere").path as NSString).abbreviatingWithTildeInPath)
  }

  // MARK: folding

  @Test func foldingPaysNoHeedToCaseOrAccentsAndKnowsWhereAWordStarts() {
    let folding = QuickOpenFolding()
    let upper = folding.fold("Zpráva ČR notes-2025")
    let lower = folding.fold("zprava cr notes 2025")
    #expect(upper.codes.map { $0 == 45 ? 32 : $0 } == lower.codes)
    #expect(lower.codes == codes("zprava cr notes 2025"))
    // a word starts at the start, after a space, a dot or a dash, and at a capital that follows a small letter
    #expect(upper.starts == [true, false, false, false, false, false, false, true, false, false, true, false, false, false, false, false, true, false, false, false])
    // a letter with its accent apart (as a file name may keep it) is one letter all the same
    #expect(folding.fold("Zpra\u{0301}va").codes == codes("zprava"))
    #expect(folding.fold("Zpra\u{0301}va").starts == folding.fold("Zprava").starts)
    #expect(folding.fold("readMe.md").starts == [true, false, false, false, true, false, false, true, false])
    #expect(folding.fold("📕 book.md").codes == codes("\u{1F4D5} book.md"))
    #expect(folding.fold("\u{1F4D5} book.md").starts == [false, false, true, false, false, false, false, true, false])
    #expect(folding.fold("").codes.isEmpty)
    // a capital I with a dot above lower-cases to two characters: it counts as the first of them; an accent that has
    // joined the character before it is no character of its own
    #expect(folding.fold("\u{0130}").codes == [0x69])
    #expect(folding.fold(" \u{0301}").codes == [32])
  }

  // MARK: matching

  @Test func theLettersAreFoundInOrderAndRunsOfThemNextToEachOtherScoreBest() {
    func places(_ query: String, in text: String) -> [Int]? {
      QuickOpenFiles.places(of: QuickOpenFiles.pattern(query), in: merged(text))
    }
    #expect(places("ls", in: "Lisbon.md") == [0, 2])
    #expect(places("ln", in: "Lisbon notes.md") == [0, 7])
    // a run the first letter was not next to is found from the right instead
    #expect(places("ab", in: "a  ab") == [3, 4])
    #expect(places("ab", in: "a b ab") == [0, 2])
    #expect(places("lisb", in: "Palace visits Belém.md") == [2, 8, 9, 14])
    // case, accents and the separators between words are nothing to it
    #expect(places("zprava", in: "Zpráva.md") == [0, 1, 2, 3, 4, 5])
    #expect(places("a b", in: "a-b") == [0, 1, 2])
    #expect(places("trav lis", in: "Travel/Lisbon.md") == [0, 1, 2, 3, 6, 7, 8, 9])
    #expect(places("", in: "Lisbon.md") == [])
    #expect(places("z", in: "Lisbon.md") == nil)
    #expect(places("lbn", in: "Lisbon.md") == [0, 3, 5])
    #expect(places("nn", in: "notes.md") == nil)

    func score(_ places: [Int], of text: String) -> Int {
      QuickOpenFiles.score(places, of: merged(text))
    }
    // a letter is 1, a word's first letter 9, one next to the letter before it 6 more, and a gap before a letter costs
    // as much as it is long, up to 8
    #expect(score([0, 1, 2, 3], of: "Lisbon.md") == 27)
    #expect(score([1], of: "already.md") == 1)
    #expect(score([2, 3, 4, 5], of: "already.md") == 19)
    #expect(score([0, 5], of: "Lisbon notes.md") == 6)
    #expect(score([0, 7], of: "Lisbon notes.md") == 12)
    #expect(score([3, 4], of: "a  ab") == 15)
    #expect(score([0, 2], of: "a b ab") == 17)
  }

  @Test func aNameMatchComesBeforeAPathMatchAndTheLettersOfTheNameAreMarked() {
    file("Travel/Lisbon/Lisbon.md")
    // as read() makes it: the name, and the way it is matched by, its folders under the folder listed and the name
    let made = QuickOpenFiles.read(folder: folder.appendingPathComponent("Travel"), recent: []).files[0]
    // the codes without the top bit are the small letters; the top bit is where a word starts
    #expect(made.nameCodes.map { $0 & ~QuickOpenFiles.wordStart } == codes("lisbon.md"))
    #expect(made.pathCodes.map { $0 & ~QuickOpenFiles.wordStart } == codes("lisbon/lisbon.md"))
    #expect(made.nameCodes.map(QuickOpenFiles.isWordStart) == [true, false, false, false, false, false, false, true, false])
    #expect(made.pathCodes.map(QuickOpenFiles.isWordStart) == [true, false, false, false, false, false, false, true, false, false, false, false, false, false, true, false])
    #expect(made.nameAt == 7)
    #expect(made.nameCodes == merged("Lisbon.md"))
    #expect(made.folder == "Travel/Lisbon")

    let name = QuickOpenFiles.match(QuickOpenFiles.pattern("lisb"), made)
    #expect(name?.score == QuickOpenFiles.nameBonus + 27)
    #expect(name?.marked == [0, 1, 2, 3])
    // the way after the name: the folder's letters too, and only the name's letters marked
    let both = QuickOpenFiles.match(QuickOpenFiles.pattern("lisb lis"), made)
    #expect(both?.score == 52)
    #expect(both?.marked == [0, 1, 2])
    let way = QuickOpenFiles.match(QuickOpenFiles.pattern("lisbon li"), made)
    #expect(way != nil && way!.score < QuickOpenFiles.nameBonus)
    #expect(way?.marked == [0, 1])
    #expect(QuickOpenFiles.match(QuickOpenFiles.pattern(""), made) == QuickOpenMatch(score: 0, marked: []))
    #expect(QuickOpenFiles.match(QuickOpenFiles.pattern("zzz"), made) == nil)
    // the folder listed's own name is no file's way: every file is in it
    #expect(QuickOpenFiles.match(QuickOpenFiles.pattern("trav"), made) == nil)
    #expect(QuickOpenFiles.match(QuickOpenFiles.pattern("lisbon.md"), made)?.marked == Array(0..<9))
  }

  @Test func aFileDirectlyInTheFolderListedIsMatchedByItsNameAloneAndShownInThatFolder() {
    file("Notes/a.md")
    let made = QuickOpenFiles.read(folder: folder.appendingPathComponent("Notes"), recent: []).files[0]
    #expect(made.folder == "Notes")
    #expect(made.pathCodes == made.nameCodes)
    #expect(made.nameAt == 0)
    // its name found through its way: a name match all the same
    #expect(QuickOpenFiles.match(QuickOpenFiles.pattern("a.md"), made)?.score == QuickOpenFiles.nameBonus + 35)
  }

  @Test func theListHasTheRecentMatchesFirstThenTheFoldersAndListsARecentFileOnce() {
    let notes = URL(fileURLWithPath: file("Notes/notes.md")).deletingLastPathComponent()
    let outside = file("Archive/Lisbon notes 2025.md")
    for name in ["a.md", "c.txt", "Lisbon/Lisbon.md"] { file("Notes/" + name) }
    var nested = "Notes"
    for level in 1...8 { nested += "/s\(level)"; file(nested + "/at\(level).md") }
    sameDate()
    let reading = QuickOpenFiles.read(folder: notes, recent: [RecentFile(path: outside, name: "Lisbon notes 2025.md")])
    #expect(lines(QuickOpenFiles.rows(for: "", of: reading)) == ["[Recent]", "Lisbon notes 2025.md", "[In Notes]", "a.md", "c.txt", "Lisbon.md", "notes.md",
                                                                "at1.md", "at2.md", "at3.md", "at4.md", "at5.md", "at6.md", "at7.md", "at8.md"])
    #expect(lines(QuickOpenFiles.rows(for: "lis", of: reading)) == ["[Recent]", "Lisbon notes 2025.md[0, 1, 2]", "[In Notes]", "Lisbon.md[0, 1, 2]"])
    #expect(lines(QuickOpenFiles.rows(for: "notes", of: reading)) == ["[Recent]", "Lisbon notes 2025.md[7, 8, 9, 10, 11]", "[In Notes]", "notes.md[0, 1, 2, 3, 4]"])
    #expect(lines(QuickOpenFiles.rows(for: "s1at8", of: reading)) == ["[In Notes]", "at8.md[0, 1, 2]"])
    #expect(QuickOpenFiles.rows(for: "zzz", of: reading).isEmpty)

    // equal matches: the more recent file first
    let ono = file("X/ono.md"), one = file("X/one.md")
    // ono.md the more recent of the two
    let tied = QuickOpenFiles.read(folder: URL(fileURLWithPath: one).deletingLastPathComponent(),
                                   recent: [RecentFile(path: ono, name: "ono.md"), RecentFile(path: one, name: "one.md")])
    #expect(lines(QuickOpenFiles.rows(for: "o", of: tied)) == ["[Recent]", "ono.md[0]", "one.md[0]"])
    // with no recency between them, the alphabet is the last word
    let unrecalled = QuickOpenFiles.read(folder: URL(fileURLWithPath: one).deletingLastPathComponent(), recent: [])
    #expect(lines(QuickOpenFiles.rows(for: "o", of: unrecalled)) == ["[In X]", "one.md[0]", "ono.md[0]"])
  }

  // MARK: the palette, with a hook

  @Test func aSlowFolderDoesNotHoldThePaletteBackAndTheListComesWhenItIsRead() async throws {
    let tests = QuickOpenTests()
    defer { QuickOpenFiles.readDelay = 0 }
    tests.controller.open(path: tests.file("Notes/a.md"))
    tests.file("Notes/b.md")
    QuickOpenFiles.readDelay = 0.8
    let started = ProcessInfo.processInfo.systemUptime
    try await tests.open()
    let took = ProcessInfo.processInfo.systemUptime - started
    // the palette is there at once, its field with the keys, and does not say there is nothing: the files are being read
    let palette = try #require(QuickOpenTests.palette(in: tests.controller))
    #expect(took < 0.5, "opening took \(took) seconds with the folder still to be read")
    #expect(tests.controller.window.firstResponder === QuickOpenTests.field(in: palette)?.currentEditor())
    #expect(tests.spoken().isEmpty)
    #expect(!tests.says("No recent files"))
    try await tests.type("b", in: nil)
    #expect(QuickOpenTests.field(in: palette)?.stringValue == "b")
    // the list comes, filtered by what was typed meanwhile
    #expect(await tests.wait { tests.spoken() == ["In Notes", "b.md, Notes"] }, "the list is \(tests.spoken())")
    #expect(tests.app.quickOpen.reads == 1)
    tests.nothingShown()
  }

  @Test func theFolderIsReadAgainEachTimeThePaletteOpensAndTheLastReadingIsShownMeanwhile() async throws {
    let tests = QuickOpenTests()
    defer { QuickOpenFiles.readDelay = 0 }
    tests.controller.open(path: tests.file("Notes/a.md"))
    try await tests.open()
    #expect(await tests.wait { tests.spoken() == ["Recent", "a.md, Notes"] }, "the list is \(tests.spoken())")
    tests.file("Notes/new.md")
    QuickOpenFiles.readDelay = 0.8
    try await tests.open()
    // what the last reading found is there at once, without the new file
    #expect(tests.spoken() == ["Recent", "a.md, Notes"])
    #expect(tests.app.quickOpen.reads == 1)
    #expect(await tests.wait { tests.spoken() == ["Recent", "a.md, Notes", "In Notes", "new.md, Notes"] }, "the list is \(tests.spoken())")
    #expect(tests.app.quickOpen.reads == 2)
    tests.nothingShown()
  }

  @Test func whenTheListIsMadeAgainTheHighlightStaysWhereThePersonMovedIt() async throws {
    let tests = QuickOpenTests()
    defer { QuickOpenFiles.readDelay = 0 }
    tests.controller.open(path: tests.file("Notes/a.md"))
    tests.file("Notes/b.md")
    try await tests.open()
    #expect(await tests.wait { tests.spoken() == ["Recent", "a.md, Notes", "In Notes", "b.md, Notes"] }, "the list is \(tests.spoken())")
    await tests.escape()
    // opened again: the last reading is shown while the folder is read once more
    QuickOpenFiles.readDelay = 0.8
    try await tests.open()
    #expect(tests.spoken() == ["Recent", "a.md, Notes", "In Notes", "b.md, Notes"])
    #expect(tests.current() == 1)
    // moved by hand to b.md, it is still there when the new reading comes
    await tests.down()
    #expect(tests.current() == 3)
    #expect(await tests.wait { tests.app.quickOpen.reads == 2 })
    await tests.settle(0.1)
    #expect(tests.current() == 3)
    // not moved, the highlight is on the first file then, as it would have been on the new list from the start
    await tests.escape()
    try await tests.open()
    #expect(await tests.wait { tests.app.quickOpen.reads == 3 })
    await tests.settle(0.1)
    #expect(tests.current() == 1)
    tests.nothingShown()
  }

  @Test func theLastReadingOfAnotherFolderIsNotShownOverADocumentElsewhere() async throws {
    let tests = QuickOpenTests()
    defer { QuickOpenFiles.readDelay = 0 }
    tests.controller.open(path: tests.file("Notes/a.md"))
    tests.file("Notes/b.md")
    tests.file("Other/d.md")
    try await tests.open()
    #expect(await tests.wait { tests.spoken() == ["Recent", "a.md, Notes", "In Notes", "b.md, Notes"] }, "the list is \(tests.spoken())")
    await tests.escape()
    // a document in another folder in front, and Return pressed before its folder is read
    let next = tests.app.newWindow(visibly: false)
    next.open(path: tests.file("Other/c.md"))
    tests.bringToFront(next)
    QuickOpenFiles.readDelay = 0.8
    try await tests.open()
    #expect(tests.app.quickOpen.reads == 1)
    #expect(!tests.spoken(in: next).contains { $0.hasPrefix("In Notes") || $0.hasPrefix("b.md,") },
            "the list is \(tests.spoken(in: next))")
    #expect(tests.current(in: next) == nil, "a file of another folder can be opened: \(tests.spoken(in: next))")
    await tests.press("\r", 36, in: next)
    #expect(tests.app.controllers.allSatisfy { $0.name != "b.md" }, "a file of another folder was opened")
    // its own folder's files when they are read
    #expect(await tests.wait { tests.app.quickOpen.reads == 2 })
    #expect(tests.spoken(in: next) == ["Recent", "c.md, Other", "a.md, " + tests.elsewhere("Notes"), "In Other", "d.md, Other"], "the list is \(tests.spoken(in: next))")
    tests.nothingShown()
  }

  @Test func aReadingThatComesBackAfterThePaletteOpenedAgainElsewhereIsDropped() async throws {
    let tests = QuickOpenTests()
    defer { QuickOpenFiles.readDelay = 0 }
    tests.controller.open(path: tests.file("Notes/a.md"))
    tests.file("Notes/b.md")
    let other = tests.file("Other/c.md")
    tests.file("Other/d.md")
    QuickOpenFiles.readDelay = 0.8
    try await tests.open()
    await tests.escape()
    let next = tests.app.newWindow(visibly: false)
    next.open(path: other)
    tests.bringToFront(next)
    try await tests.open()
    // the first reading, of Notes, is not put in the list over the window that shows c.md
    // a.md is a recent file too, since it was opened
    #expect(await tests.wait {
      tests.spoken(in: next) == ["Recent", "c.md, Other", "a.md, " + tests.elsewhere("Notes"), "In Other", "d.md, Other"]
    }, "the list is \(tests.spoken(in: next))")
    #expect(tests.spoken().isEmpty)
    #expect(tests.app.quickOpen.reads == 1)
    tests.nothingShown()
  }

  @Test func aPressOutsideThePaletteClosesItAndThePaletteTakesNoPressOfAnotherWindow() async throws {
    let tests = QuickOpenTests()
    tests.controller.open(path: tests.file("Notes/a.md"))
    try await tests.open()
    let palette = try #require(QuickOpenTests.palette(in: tests.controller))
    func press(_ point: NSPoint, in window: NSWindow) -> NSEvent {
      NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    let inside = palette.convert(NSPoint(x: 30, y: 30), to: nil)
    #expect(!tests.app.quickOpen.pressOutside(press(inside, in: tests.controller.window)))
    #expect(QuickOpenTests.palette(in: tests.controller) != nil)
    let elsewhere = tests.app.newWindow(visibly: false)
    let elsewherePress = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
                                            windowNumber: elsewhere.window.windowNumber + 1, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    #expect(!tests.app.quickOpen.pressOutside(elsewherePress))
    #expect(QuickOpenTests.palette(in: tests.controller) != nil)
    #expect(tests.app.quickOpen.pressOutside(press(NSPoint(x: 10, y: 10), in: tests.controller.window)))
    #expect(QuickOpenTests.palette(in: tests.controller) == nil)
    #expect(tests.controller.window.firstResponder === tests.controller.textView)
    tests.nothingShown()
  }

  @Test func theFindMenusItemsAreOffWhileThePaletteHasTheKeys() async throws {
    let tests = QuickOpenTests()
    tests.controller.textView.load("One two\n")
    let edit = try #require(tests.app.makeMenu().items.first { $0.submenu?.title == "Edit" }?.submenu)
    let find = try #require(edit.items.first { $0.title == "Find" }?.submenu)
    func enabled(_ title: String) -> Bool {
      guard let item = find.items.first(where: { $0.title == title }), let action = item.action else { return false }
      var responder = tests.controller.window.firstResponder
      while let current = responder {
        if current.responds(to: action) {
          if let validator = current as? NSUserInterfaceValidations { return validator.validateUserInterfaceItem(item) }
          return true
        }
        responder = current.nextResponder
      }
      return false
    }
    #expect(enabled("Find..."))
    #expect(enabled("Find and Replace..."))
    #expect(enabled("Jump to Selection"))
    try await tests.open()
    for title in ["Find...", "Find and Replace...", "Find Next", "Find Previous", "Use Selection for Find", "Jump to Selection"] {
      #expect(enabled(title) == false, "\(title) is on while the palette has the keys")
    }
    await tests.escape()
    #expect(enabled("Find..."))
    #expect(enabled("Jump to Selection"))
  }
}
