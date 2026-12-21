import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of the sidebar's Search view for the pull request: real windows that are never put on screen, drawn two
/// pixels to a point. The results in a dark, a light and a picture profile; a regular expression; a result opened, with
/// its match selected and the find panel carrying the search; no results and an invalid pattern; and a loop of a query
/// typed, its results coming in, and one opened. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct FolderSearchProofTests {
  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = FolderSearchTests()
    let controller = tests.controller
    controller.window.setContentSize(NSSize(width: 980, height: 600))
    // the trip of the mockup: Lisbon, Porto and the budget, each with a tram in it
    tests.make("Travel/Lisbon/Lisbon.md", """
      # Trip to Lisbon

      Notes for the week of the 12th, with the plan and what to pack. Alfama in the morning, the tram up to the castle after lunch.

      ## Plan

      - Monday: Alfama, the castle, Graça
      - Tuesday: Belém, then the river walk back at sunset
      - Sunday: no tram on Sunday mornings, so a walk to the miradouro

      ## Getting around

      The 28 is the old tram through the hills. Buy a day ticket for the tram and the funicular.
      """)
    tests.make("Travel/Lisbon/Budget.md", "# Budget\n\n- 24h tram ticket, 6.80\n- Tram 28 twice\n- Dinner in Alfama, 30\n")
    tests.make("Travel/Lisbon/Packing.md", "# Packing\n\n- Walking shoes, broken in\n- A light jacket\n")
    tests.make("Travel/Porto/Porto.md", "# Porto\n\nOld tram 1 along the river to Foz, then back by the 500 bus.\n")
    tests.make("Travel/Porto/notes.md", "# Notes\n\nThe tram museum is by the river.\n")
    tests.make("Travel/Ideas.md", "# Ideas\n\nA day trip to Sintra by train, not by tram.\n")
    controller.open(path: tests.make("Travel/Plan.md", "# Plan\n\nFirst Lisbon, then Porto by train.\n"))

    func shot(_ name: String, in window: DocumentWindowController? = nil) throws -> NSImage {
      let window = window ?? controller
      window.window.contentView?.layoutSubtreeIfNeeded()
      window.window.displayIfNeeded()
      let picture = MarketingShotsTests.picture(of: window.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // the loop: the field empty, a query typed letter by letter, the results in, one chosen with the keys, opened
    var loop: [NSImage] = []
    _ = await tests.pressShiftCommandF()
    loop.append(try shot("gif-1-empty.png"))
    for (index, part) in ["tr", "tram"].enumerated() {
      try await tests.type(part)
      if index == 0 { await tests.settle(0.05); loop.append(try shot("gif-2-typing.png")) }
    }
    await tests.found("9 results in 5 files")
    loop.append(try shot("gif-3-results.png"))
    await tests.command(#selector(NSResponder.moveDown(_:)))
    await tests.command(#selector(NSResponder.moveDown(_:)))
    await tests.command(#selector(NSResponder.moveDown(_:)))
    loop.append(try shot("gif-4-chosen.png"))
    await tests.command(#selector(NSResponder.insertNewline(_:)))
    let opened = try #require(tests.tabs(of: controller).last)
    opened.window.setContentSize(NSSize(width: 980, height: 600))
    await tests.settle(0.4)
    loop.append(try shot("gif-5-opened.png", in: opened))
    try FindProofTests.writeGIF(loop, scale: 1, delay: 1.5, to: out.appendingPathComponent("search-type-and-open.gif"))
    // the result opened: the file in a tab, its match selected, the find panel with the same search
    _ = try shot("4-result-opened.png", in: opened)
    opened.window.performClose(nil)
    await tests.settle(0.3)

    // the results, dark
    _ = try shot("1-results-dark.png")

    // light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await tests.settle(0.5)
    _ = try shot("2-results-light.png")

    // a picture behind a see-through background
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: tests.root).path, kind: .image)
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.8)
    _ = try shot("3-results-picture.png")
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    await tests.settle(0.5)

    // a regular expression: tram and its number
    try #require(tests.toggle("Regular Expression")).performClick(nil)
    try await tests.type(#"tram \d+"#)
    await tests.found("2 results in 2 files")
    _ = try shot("5-regex.png")
    // a pattern that cannot be read
    try await tests.type(#"tram (\d+"#)
    await tests.found("Invalid pattern")
    _ = try shot("6-invalid-pattern.png")
    try #require(tests.toggle("Regular Expression")).performClick(nil)
    // nothing found
    try await tests.type("gondola")
    await tests.found("No results")
    _ = try shot("7-no-results.png")

    // the narrowest sidebar, 200 points, in each profile and at the largest zoom (which the sidebar ignores)
    tests.store.setOutlineWidth(SettingsStore.outlineWidthRange.lowerBound)
    try await tests.type("tram")
    await tests.found("9 results in 5 files")
    await tests.settle(0.3)
    _ = try shot("8-narrowest-dark.png")
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await tests.settle(0.5)
    _ = try shot("9-narrowest-light.png")
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.8)
    _ = try shot("10-narrowest-picture.png")
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    tests.store.setTextZoom(SettingsStore.textZoomRange.upperBound)
    await tests.settle(0.8)
    _ = try shot("11-narrowest-zoom-300.png")
    tests.store.setTextZoom(100)
    NSApp.appearance = nil
  }
}
