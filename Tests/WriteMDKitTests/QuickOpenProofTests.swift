import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of Quick Open for the pull request: a real window that is never put on screen, drawn as MarketingShotsTests
/// draws it, two pixels to a point: the palette as it opens, with the recent files and the folder's files, and with a
/// query typed and the letters it found marked, in the dark and the light look; then a loop of a query typed letter by
/// letter and the file opened. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct QuickOpenProofTests {
  static let text = """
    # Trip to Lisbon

    Notes for the week of the 12th, with the plan and what to pack. Alfama in the morning, the tram up to the castle after lunch.

    Belém on Tuesday, then the river walk back at sunset.

    ## What to pack

    - a second pair of shoes, for the cobblestones
    - the good camera, not the light one

    > The trick with a short trip is to plan less than you have days for.

    """

  /// The folders, as the mockup has them: Travel, with a Lisbon folder in it, and Archive beside it.
  static func makeFiles(in tests: QuickOpenTests) -> (lisbon: String, ideas: String, archive: String) {
    let belem = "Palace visits Bel\u{00E9}m.md"
    let lisbon = tests.file("Travel/Lisbon.md", Self.text)
    let ideas = tests.file("Travel/Ideas.md", "# Ideas\n\nA weekend in Porto, and the coast north of it.\n")
    let archive = tests.file("Archive/Lisbon notes 2025.md", "# Lisbon notes 2025\n\nThe year before, for comparison.\n")
    tests.file("Travel/List of books.md", "# List of books\n\n- *The Peregrine*\n- a book about maps\n")
    tests.file("Travel/Lisbon/" + belem, "# Palace visits Belém\n\nTuesday morning, before the heat.\n")
    tests.file("Travel/Lisbon/Packing.md", "# Packing\n\nSocks, the stove, the good camera.\n")
    tests.file("Travel/Budget.md", "# Budget\n\nFlights, three nights, food.\n")
    return (lisbon, ideas, archive)
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = QuickOpenTests()
    try tests.store.mutate(.correctionsEnabled(false))
    let files = Self.makeFiles(in: tests)
    tests.controller.window.setContentSize(NSSize(width: 900, height: 620))
    // Lisbon.md is the most recent file; Lisbon notes 2025.md, in another folder, the one before it
    tests.store.addRecentFile(path: files.archive)
    tests.controller.open(path: files.lisbon)
    await tests.settle(0.5)
    func shot(_ name: String) throws -> NSImage {
      tests.controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: tests.controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }
    /// Opens the palette and types `query` into it, a letter at a time as a person does; a picture as it opens, then
    /// one after each letter with `eachLetter`, or one at the end.
    func type(_ query: String, named name: String, eachLetter: Bool) async throws -> [NSImage] {
      try await tests.open()
      await tests.settle(0.4)
      #expect(await tests.wait { tests.spoken().count == 9 }, "the list is \(tests.spoken())")
      var frames = [try shot(name + "-1-empty.png")]
      for (index, letter) in query.enumerated() {
        let field = try #require(QuickOpenTests.searchField(in: tests.controller))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(String(letter), replacementRange: editor.selectedRange())
        await tests.settle(0.15)
        if eachLetter { frames.append(try shot("\(name)-\(index + 2)-typed.png")) }
      }
      #expect(await tests.wait { tests.spoken().count == 7 }, "the list is \(tests.spoken())")
      if !eachLetter { frames.append(try shot(name + "-query.png")) }
      return frames
    }

    // dark: as it opens, and with "lisb" typed
    _ = try await type("lisb", named: "dark", eachLetter: false)
    await tests.escape()
    await tests.settle(0.3)

    // light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await tests.settle(0.5)
    _ = try await type("lisb", named: "light", eachLetter: false)
    await tests.escape()

    // the loop: Ideas.md in front, "lisb" typed a letter at a time, Return: Lisbon.md opens in a window of its own
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    tests.controller.open(path: files.ideas)
    await tests.settle(0.6)
    let loop = try await type("lisb", named: "loop", eachLetter: true)
    #expect(tests.current() == 1)
    await tests.press("\r", 36)
    await tests.settle(0.5)
    #expect(QuickOpenTests.palette(in: tests.controller) == nil)
    let opened = try #require(tests.app.controllers.last)
    #expect(opened.name == "Lisbon.md")
    opened.window.setContentSize(NSSize(width: 900, height: 620))
    await tests.settle(0.6)
    let openedPicture = MarketingShotsTests.picture(of: opened.window, scale: 2)
    try FindProofTests.writePNG(openedPicture, scale: 2, to: out.appendingPathComponent("loop-6-opened.png"))
    try FindProofTests.writeGIF(loop + [openedPicture], scale: 1, delay: 1.5, to: out.appendingPathComponent("quick-open.gif"))
    tests.nothingShown()
    NSApp.appearance = nil
  }
}
