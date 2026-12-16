import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// How long a letter takes in a 5 MB text with the find panel closed and open, and how long the main thread is held
/// by a search, in a window never put on screen. Measured only when WRITEMD_SPEED is set, and then best in a release
/// build (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed.
@MainActor struct FindSpeedTests {
  final class Flag: @unchecked Sendable { var at: Double? }

  /// Waits until what was put on the main queue so far has run (the window's work after a change is put there), and
  /// says when that was. The test runs on the main queue itself, so it lets go of it between looks, and the run loop is
  /// turned for timers; after five seconds it gives up with a failure rather than wait for ever.
  nonisolated func pump() { RunLoop.main.run(until: Date()) }

  func drained() async -> Double {
    let flag = Flag()
    DispatchQueue.main.async { flag.at = ProcessInfo.processInfo.systemUptime }
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    while flag.at == nil {
      if ProcessInfo.processInfo.systemUptime > deadline { Issue.record("the main queue did not run within 5 s"); return deadline }
      await Task.yield()
      if flag.at == nil { pump() }
    }
    return flag.at!
  }

  @Test func typingStaysQuickWithThePanelOpenInALargeText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let find = FindReplaceTests()
    let controller = find.controller
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    let text = String(repeating: "## A heading\n\n" + String(repeating: paragraph, count: 6), count: 5_000_000 / (paragraph.utf8.count * 6 + 14))
    controller.open(path: find.file("large.md", text))
    await find.settle(1)
    let view = controller.textView
    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))

    /// A letter typed in the middle of the text, and all the window does with it before the next key.
    func letters(_ count: Int, in editor: NSTextView) async -> [Double] {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        editor.insertText("x", replacementRange: editor.selectedRange())
        times.append((await drained() - start) * 1000)
      }
      return times
    }
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    func line(_ label: String, _ values: [Double]) {
      print(String(format: "SPEED %@: median %.1f ms, slowest %.1f ms (%d letters)", label, median(values), values.max() ?? 0, values.count))
    }
    func search(_ label: String) {
      let cost = controller.find.lastSearchCost
      print(String(format: "SPEED %@: main thread %.1f ms before and %.1f ms after, %.0f ms in all", label, cost.start * 1000, cost.finish * 1000, cost.total * 1000))
    }
    print("SPEED text: \(view.string.utf8.count) bytes")
    _ = await letters(5, in: view)
    line("letter in the text, panel closed", await letters(30, in: view))
    await find.settle(1)

    await find.choose("Find...")
    await find.type("the", into: "Find")
    await find.settle(1)
    print("SPEED count for \"the\": \(controller.find.countText)")
    search("search for \"the\"")
    controller.window.makeFirstResponder(view)
    line("letter in the text, panel open on 10,000+ matches", await letters(30, in: view))
    await find.settle(1)
    search("search again once the typing paused")

    // letters typed in the search field: each only starts a timer; the search comes once the typing pauses
    controller.window.makeFirstResponder(find.panel.searchField)
    let editor = controller.window.firstResponder as! NSTextView
    editor.selectAll(nil)
    line("letter in the search field", await letters(10, in: editor))
    await find.settle(1)
    search("search for \"xxxxxxxxxx\"")
    #expect(controller.find.countText.contains(" of "))   // the x letters typed in the text above are found
  }
}
