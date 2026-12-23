import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What an agent's suggestions cost while the person types: a letter typed in the middle of a 5 MB text with no
/// suggestion, and with 50 pending ones spread through it (the Review view shown), each timed with the main queue
/// drained after it, and again with the text on screen drawn. Measured only when WRITEMD_SPEED is set, and then best
/// in a release build (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed.
@MainActor struct SuggestionsSpeedTests {
  @Test func typingWithFiftySuggestionsInAFiveMegabyteText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = try SuggestionsTests()
    let speed = FindSpeedTests()
    let (text, _) = FocusTypewriterSpeedTests.largeText(bytes: 5_000_000)
    let (window, _) = await tests.open(text)
    defer { tests.finish(window) }
    await tests.settle(1)
    let view = window.textView
    let sections = text.components(separatedBy: "## Section ").count - 1
    print("SPEED text: \(view.string.utf8.count) bytes, \(sections) sections")

    func key() -> NSEvent { tests.key(window, "x", 7) }
    func draw() {
      let rect = view.visibleRect
      let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
      view.cacheDisplay(in: rect, to: rep)
    }
    func timed(_ count: Int, drawing: Bool) async -> [Double] {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        view.keyDown(with: key())
        if drawing { draw() }
        times.append((await speed.drained() - start) * 1000)
      }
      return times
    }
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    var results: [String: Double] = [:]
    func measure(_ label: String) async {
      // the caret in the middle, between two suggestions
      let middle = (view.string as NSString).length / 2
      view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "The cat", range: NSRange(location: middle, length: 10_000)).location, length: 0))
      view.scrollRangeToVisible(view.selectedRange())
      _ = await timed(5, drawing: false)
      let typed = await timed(30, drawing: false)
      let drawn = await timed(30, drawing: true)
      print(String(format: "SPEED letter, %@: median %.2f ms, slowest %.2f ms; with drawing: median %.2f ms, slowest %.2f ms",
                   label, median(typed), typed.max() ?? 0, median(drawn), drawn.max() ?? 0))
      results[label] = median(typed)
      results[label + " drawn"] = median(drawn)
    }

    await measure("no suggestions")
    // 50 suggestions on headings spread through the text
    for k in 1...50 {
      let n = k * sections / 51
      _ = try window.suggest(old: "Section \(n)\n", new: "Part \(n)\n", all: false, note: "Shorter.", agent: "Claude")
    }
    window.showReview()
    await tests.settle(0.5)
    #expect(window.suggestions.pending.count == 50)
    #expect(view.suggestionMarks.count == 50)
    await measure("50 suggestions")
    #expect(window.suggestions.pending.count == 50)
    #expect(results["50 suggestions"]! < results["no suggestions"]! * 1.5 + 1)
    #expect(results["50 suggestions drawn"]! < results["no suggestions drawn"]! * 1.5 + 2)
  }
}
