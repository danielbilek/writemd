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
    "a ==mark== b\n", "[^1]: a note\n", "    more note\n", "see[^1] ", "> [!NOTE]\n", "[toc]\n", "...\n", "title: x\n", "^", "!",
  ]

  /// Front matter is only the block at the very top, and a line typed or taken away far below can make or end it: the
  /// lines found again for a change there are the whole scan's too.
  static let topPieces = ["---\n", "...\n", "title: x\n", "\n", "-", ".", "x", "# Heading\n", "```\n", "Words\n"]

  @Test(arguments: 1...40)
  func aChangeAtTheTopOrToFrontMatterGivesTheLinesOfTheWholeText(seed: Int) {
    var random = Seeded(state: UInt64(seed) &* 0xD1B54A32D192ED03)
    // the even seeds start with front matter; the odd ones with a `---` that nothing closes yet, and no line further
    // down that could, until one is typed
    let closed = seed % 2 == 0
    let body = closed ? Self.pieces : Self.pieces.filter { !$0.contains("---") && !$0.contains("...") && $0 != "-" }
    var text = (closed ? "---\ntitle: x\ntags: [a, b]\n---\n\n" : "---\ntitle: x\n\n") + (0..<40).map { _ in body.randomElement(using: &random)! }.joined()
    var lines = MarkdownHighlighter.scan(text as NSString)
    // the block at the top is front matter: not a rule, a paragraph and a heading's underline
    if closed { #expect(lines[0].kind != .thematicBreak && lines[1].setextLevel == 0 && lines[3].kind != .setextUnderline(2)) }
    for step in 0..<60 {
      let old = text as NSString
      // most changes near the top, where the front matter is; some anywhere, which can close or open it
      let near = Int.random(in: 0..<4, using: &random) > 0
      let location = near ? Int.random(in: 0...min(old.length, 40), using: &random) : Int.random(in: 0...old.length, using: &random)
      let removed = Int.random(in: 0...min(6, old.length - location), using: &random) * (Bool.random(using: &random) ? 1 : 0)
      let pool = near ? Self.topPieces : closed ? Self.pieces : Self.topPieces
      let inserted = Bool.random(using: &random) || removed == 0 ? pool.randomElement(using: &random)! : ""
      text = old.replacingCharacters(in: NSRange(location: location, length: removed), with: inserted)
      let edited = NSRange(location: location, length: (inserted as NSString).length)
      MarkdownHighlighter.rescan(text as NSString, lines: &lines, edited: edited, delta: (inserted as NSString).length - removed)
      let whole = MarkdownHighlighter.scan(text as NSString)
      #expect(lines == whole, "seed \(seed), change \(step): \(removed) removed at \(location), \(inserted.debugDescription) put in")
      if lines != whole { return }
    }
  }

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

  /// The `---` at the top is a rule until a line far below closes it, and then front matter.
  @Test func aClosingLineTypedFarBelowMakesFrontMatter() {
    var text = "---\ntitle: x\nWords\n\n" + String(repeating: "A paragraph.\n\n", count: 50) + "End\n"
    var lines = MarkdownHighlighter.scan(text as NSString)
    #expect(lines[0].kind == .thematicBreak)
    let at = (text as NSString).range(of: "End").location
    text = (text as NSString).replacingCharacters(in: NSRange(location: at, length: 0), with: "...\n")
    MarkdownHighlighter.rescan(text as NSString, lines: &lines, edited: NSRange(location: at, length: 4), delta: 4)
    #expect(lines == MarkdownHighlighter.scan(text as NSString))
    #expect(lines[0].kind != .thematicBreak && lines[2].kind != .paragraph)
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
