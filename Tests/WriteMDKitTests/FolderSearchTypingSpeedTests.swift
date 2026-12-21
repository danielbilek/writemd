import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// A letter typed in the middle of a 5 MB text: with the sidebar hidden, and with the Search view shown with a search
/// whose results include the text. Measured only when WRITEMD_SPEED is set, in a release build; the numbers are
/// printed. It compiles on the main branch too, where ⇧⌘F shows nothing and the second number is the sidebar hidden
/// again, so that the two trees are measured alike.
@MainActor struct FolderSearchTypingSpeedTests {
  @Test func typingInAFiveMegabyteTextStaysAsQuickWithTheSearchShown() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = FolderSearchTests()
    let speed = FindSpeedTests()
    let controller = tests.controller
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    var sections: [String] = []
    var size = 0, n = 0
    while size < 5_000_000 {
      n += 1
      let section = "\(String(repeating: "#", count: n % 3 + 1)) Section \(n) with **bold** words and a tram\n\n" + String(repeating: paragraph, count: 13)
      sections.append(section)
      size += section.utf8.count
    }
    for index in 0..<50 { tests.make("Big/notes/note\(index).md", "# Note \(index)\n\nThe tram at \(index).\n") }
    let large = tests.make("Big/large.md", sections.joined())
    controller.open(path: large)
    await tests.settle(1)
    let view = controller.textView
    func letters(_ count: Int) async -> [Double] {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        view.insertText("x", replacementRange: view.selectedRange())
        times.append((await speed.drained() - start) * 1000)
      }
      return times
    }
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    func line(_ label: String, _ values: [Double]) {
      print(String(format: "SPEED %@: median %.1f ms, slowest %.1f ms (%d letters)", label, median(values), values.max() ?? 0, values.count))
    }
    tests.store.setOutlineShown(false)
    await tests.settle(0.5)
    controller.window.makeFirstResponder(view)
    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))
    _ = await letters(5)
    line("letter, sidebar hidden", await letters(30))

    // the Search view with a search for "tram", its results the 5 MB text's and fifty notes'
    _ = await tests.pressShiftCommandF()
    if FolderSearchTests.field(in: controller) != nil {
      try await tests.type("tram")
      _ = await tests.wait(30) { (FolderSearchTests.summary(in: controller) ?? "").hasPrefix("250 results") }
      print("SPEED search shown: \(FolderSearchTests.summary(in: controller) ?? "")")
    }
    controller.window.makeFirstResponder(view)
    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))
    _ = await letters(5)
    line("letter, Search shown with 250 results (letters in a row)", await letters(30))
    // a letter, then the pause after which the results follow the edit: the search of the 5 MB text runs off the main
    // thread while the next letters are typed
    var paused: [Double] = []
    for _ in 0..<8 {
      paused += await letters(1)
      await tests.settle(0.35)
      paused += await letters(3)
    }
    line("letter, Search shown, each pause searching the text again", paused)
    tests.store.setOutlineShown(false)
  }
}
