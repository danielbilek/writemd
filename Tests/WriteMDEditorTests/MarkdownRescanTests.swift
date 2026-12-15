import Foundation
import Testing
@testable import WriteMDEditor

/// The lines found again for a change are the ones a scan of the whole text finds, whatever the change.
struct MarkdownRescanTests {
  /// Pieces that change what the lines after them are: fences, tables, lists, quotes, `===`, HTML, code by indentation.
  static let pieces = [
    "# Heading\n", "Some *text* with `code` and [a link](https://x.y).\n", "\n", "\n\n", "```swift\nlet a = 1\n", "```\n", "~~~\n",
    "| a | b |\n", "| --- | --- |\n", "| 1 | 2 |\n", "- item\n", "  - nested\n", "1. one\n", "> quote\n", "> > deeper\n",
    "Title\n", "===\n", "---\n", "<div>\n", "</div>\n", "    indented code\n", "[ref]: https://a.b\n", "- [ ] task\n",
    "plain words ", "`", "|", "=", "-", "#", ">", " ", "\n", "*", "~", "<", "x",
  ]

  struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state >> 1 }
  }

  @Test(arguments: 1...40)
  func aChangeAnywhereGivesTheLinesOfTheWholeText(seed: Int) {
    var random = Seeded(state: UInt64(seed) &* 0x9E3779B97F4A7C15)
    var text = (0..<60).map { _ in Self.pieces.randomElement(using: &random)! }.joined()
    var lines = MarkdownHighlighter.scan(text as NSString)
    for step in 0..<60 {
      let old = text as NSString
      let location = Int.random(in: 0...old.length, using: &random)
      let removed = Int.random(in: 0...min(8, old.length - location), using: &random) * (Bool.random(using: &random) ? 1 : 0)
      let inserted = Bool.random(using: &random) || removed == 0 ? Self.pieces.randomElement(using: &random)! : ""
      text = old.replacingCharacters(in: NSRange(location: location, length: removed), with: inserted)
      let edited = NSRange(location: location, length: (inserted as NSString).length)
      MarkdownHighlighter.rescan(text as NSString, lines: &lines, edited: edited, delta: (inserted as NSString).length - removed)
      let whole = MarkdownHighlighter.scan(text as NSString)
      #expect(lines == whole, "seed \(seed), change \(step): \(removed) removed at \(location), \(inserted.debugDescription) put in")
      if lines != whole { return }
    }
  }

  /// A letter typed in the middle of a long text scans a few lines, not all of them.
  @Test func aLetterTypedScansOnlyTheLinesAroundIt() {
    let block = "# Part\n\nA paragraph with *words*.\n\n```swift\nlet a = 1\n```\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n- one\n- two\n\n"
    var text = String(repeating: block, count: 2000)
    var lines = MarkdownHighlighter.scan(text as NSString)
    let middle = (text as NSString).range(of: "A paragraph", options: [], range: NSRange(location: (text as NSString).length / 2, length: 2000)).location
    text = (text as NSString).replacingCharacters(in: NSRange(location: middle, length: 0), with: "x")
    let scanned = MarkdownHighlighter.rescan(text as NSString, lines: &lines, edited: NSRange(location: middle, length: 1), delta: 1)
    #expect(scanned.count <= 3)
    #expect(lines == MarkdownHighlighter.scan(text as NSString))
    // a fence opened that nothing after it closes changes every line after it: they are all scanned, as they must be
    let opened = (text as NSString).range(of: "A paragraph", options: [], range: NSRange(location: middle + 10, length: 2000)).location
    text = (text as NSString).replacingCharacters(in: NSRange(location: opened, length: 0), with: "~~~\n")
    let all = MarkdownHighlighter.rescan(text as NSString, lines: &lines, edited: NSRange(location: opened, length: 4), delta: 4)
    #expect(lines == MarkdownHighlighter.scan(text as NSString))
    #expect(all.count > 1000)
  }
}
