import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The search in the folder on a slow disk: what is found shows while the search goes on, a search for what was typed
/// before is let go when more is typed, and the field and the text take keys while it runs. A pause before each file
/// stands in for the slow disk (FolderSearch.fileDelay). These use the search's own names, so they do not compile on a
/// build without it.
@MainActor struct FolderSearchStreamingTests {
  let tests = FolderSearchTests()

  init() { FolderSearch.fileDelay = 0 }

  func notes(_ count: Int, _ line: String) {
    for index in 0..<count { tests.make("Slow/note\(String(format: "%03d", index)).md", "# Note \(index)\n\n\(line)\n") }
  }

  @Test func theResultsShowAsTheyAreFoundAndTheSummarySaysTheSearchGoesOn() async throws {
    notes(120, "a tram and a bus")
    tests.controller.open(path: tests.make("Slow/start.md", "# Start\n"))
    FolderSearch.fileDelay = 0.01
    defer { FolderSearch.fileDelay = 0 }
    try await tests.type("tram")
    // some results while the search is still going: 120 files at 10 ms each take more than a second
    let partly = await tests.wait(3) {
      let summary = FolderSearchTests.summary(in: tests.controller) ?? ""
      return summary.contains("Searching…") && !(summary.hasPrefix("Searching"))
    }
    #expect(partly, "nothing was shown before the search ended: \(FolderSearchTests.summary(in: tests.controller) ?? "")")
    #expect(tests.rows().count > 0 && tests.rows().count < 240)
    await tests.found("120 results in 120 files", timeout: 10)
    let timing = tests.controller.search.timing
    #expect((timing.first ?? 99) - timing.started < 0.5, "the first results came after \((timing.first ?? 99) - timing.started) s")
  }

  @Test func aNewQueryLetsTheSearchForTheOldOneGo() async throws {
    notes(80, "a tram and a bus")
    tests.controller.open(path: tests.make("Slow/start.md", "# Start\n"))
    FolderSearch.fileDelay = 0.01
    defer { FolderSearch.fileDelay = 0 }
    try await tests.type("tram")
    _ = await tests.wait(3) { (FolderSearchTests.summary(in: tests.controller) ?? "").contains("Searching…") && !tests.rows().isEmpty }
    try await tests.type("bus")
    await tests.settle(0.3)
    // nothing of the tram's search is shown after bus was typed, even while bus's is going on
    for _ in 0..<30 {
      #expect(!tests.rows().contains { $0.contains("tram") && !$0.contains("bus") })
      if !tests.rows().isEmpty { #expect(tests.controller.search.query == "bus") }
      await tests.settle(0.05)
    }
    await tests.found("80 results in 80 files", timeout: 10)
    #expect(tests.controller.search.query == "bus")
  }

  @Test func typingInTheFieldAndTheTextGoesOnWhileASearchRuns() async throws {
    notes(80, "a tram and a bus")
    tests.controller.open(path: tests.make("Slow/start.md", "# Start\n"))
    FolderSearch.fileDelay = 0.02
    defer { FolderSearch.fileDelay = 0 }
    try await tests.type("tram")
    await tests.settle(0.3)
    #expect((FolderSearchTests.summary(in: tests.controller) ?? "").contains("Searching…"))
    // a letter in the text while it runs: in at once
    let view = tests.controller.textView
    tests.controller.window.makeFirstResponder(view)
    let start = ProcessInfo.processInfo.systemUptime
    view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
    #expect(ProcessInfo.processInfo.systemUptime - start < 0.1)
    #expect(view.string.hasPrefix("x"))
  }
}
