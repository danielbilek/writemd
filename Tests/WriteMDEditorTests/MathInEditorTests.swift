import AppKit
import Testing
@testable import WriteMDEditor

/// Math in the editor: `$x$` and `$$ … $$` are read where the preview reads them (MathFinder, the preview's own rules),
/// and nothing inside is a heading, a list, a quote or emphasis, nor marked for spelling.
@MainActor struct MathInEditorTests {
  /// The owner's example: a matrix whose `=` stands alone on a line, which made the lines above it a heading.
  static let matrix = """
    Some words before.

    $$
    A
    =
    \\begin{pmatrix}
    1 & 2 \\\\
    - 3 & 4
    # 5 & 6
    > 7
    \\end{pmatrix}
    ---
    $$

    A real heading
    ==============

    """

  func styles(_ text: String) -> (lines: [MarkdownLine], styles: [MarkdownStyle]) {
    let lines = MarkdownHighlighter.scan(text as NSString)
    return (lines, MarkdownHighlighter.styles(text as NSString, lines: lines, lineRange: 0..<lines.count).styles)
  }

  @Test func aDisplayFormulaIsNoHeadingListOrQuoteInside() {
    let text = Self.matrix as NSString
    let (lines, styles) = styles(Self.matrix)
    let open = text.range(of: "$$\nA").location, close = text.range(of: "---\n$$").location + 6
    for line in lines where line.range.location > open && line.range.location < close {
      #expect(line.kind == .paragraph, "\(text.substring(with: line.range).debugDescription) is \(line.kind)")
      #expect(line.setextLevel == 0 && !line.startsItem && line.quoteDepth == 0)
    }
    for index in open..<close where !MarkdownHighlighter.isLineBreak(text.character(at: index)) {
      #expect(styles[index].headingLevel == 0 && !styles[index].contains(.emphasis) && styles[index].contains(.math),
              "\(text.substring(with: NSRange(location: index, length: 1)).debugDescription) at \(index): \(styles[index])")
    }
    // the dollars are marks, dimmed as the other marks are
    #expect(styles[open].contains(.mark) && styles[open + 1].contains(.mark))
    #expect(styles[close - 1].contains(.mark) && !styles[open + 3].contains(.mark))
    // a real `===` heading outside math is one still
    let title = text.range(of: "A real heading").location
    #expect(styles[title].headingLevel == 1)
    #expect(lines.contains { $0.kind == .setextUnderline(1) })
    #expect(lines.filter { if case .setextUnderline = $0.kind { true } else { false } }.count == 1)
  }

  @Test func inlineMathHoldsNoEmphasisAndItsDollarsAreMarks() {
    let source = "Here $a*b*c$ and *real* and $5 or $10 today, \\$x too.\n"
    let text = source as NSString
    let (_, styles) = styles(source)
    let formula = text.range(of: "$a*b*c$")
    for index in formula.location..<NSMaxRange(formula) { #expect(styles[index].contains(.math) && !styles[index].contains(.emphasis)) }
    #expect(styles[formula.location].contains(.mark) && styles[NSMaxRange(formula) - 1].contains(.mark))
    #expect(!styles[formula.location + 2].contains(.mark))
    #expect(styles[text.range(of: "real").location].contains(.emphasis))
    // prices and an escaped dollar are text, as in the preview
    for word in ["$5", "$10", "\\$x"] { #expect(!styles[text.range(of: word).location + 1].contains(.math), "\(word)") }
  }

  @Test func mathInCodeIsCode() {
    let source = "A `$x$` span.\n\n```\n$$\n=\n$$\n```\n"
    let text = source as NSString
    let (lines, styles) = styles(source)
    #expect(!styles[text.range(of: "$x$").location].contains(.math))
    #expect(!lines.contains { $0.kind == .setextUnderline(1) })
    #expect(lines.allSatisfy { $0.math.isEmpty })
  }

  @Test func noSpellingMarksInsideMath() {
    let (scroll, view) = MarkdownTextView.scrollable(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    _ = scroll
    view.load("Here $\\mathrm{speling}$ and words.\n\n$$\n\\text{wrnog} = 1\n$$\n\nPlain mispeled text.\n")
    let text = view.string as NSString
    #expect(!view.isSpellChecked(text.range(of: "speling")))
    #expect(!view.isSpellChecked(text.range(of: "wrnog")))
    #expect(view.isSpellChecked(text.range(of: "mispeled")))
    #expect(view.isSpellChecked(text.range(of: "words")))
    // in the code's font, without the box behind inline code
    let font = view.textStorage!.attribute(.font, at: text.range(of: "wrnog").location, effectiveRange: nil) as! NSFont
    #expect(font.isFixedPitch)
    #expect(view.textStorage!.attribute(.writeMDCode, at: text.range(of: "wrnog").location, effectiveRange: nil) == nil)
  }

  /// Typing the closing `$$` makes the lines above math; taking it away makes them what they were. The lines found again
  /// for each change are the whole scan's.
  @Test func typingAndRemovingADollarPairRescansTheLinesItChanges() {
    var text = "Intro.\n\n$$\nA\n=\nB\n- c\n" as NSString
    var lines = MarkdownHighlighter.scan(text)
    #expect(lines.contains { $0.kind == .setextUnderline(1) })
    let end = text.length
    text = text.replacingCharacters(in: NSRange(location: end, length: 0), with: "$$\n") as NSString
    MarkdownHighlighter.rescan(text, lines: &lines, edited: NSRange(location: end, length: 3), delta: 3)
    #expect(lines == MarkdownHighlighter.scan(text))
    #expect(!lines.contains { $0.kind == .setextUnderline(1) })
    let open = text.range(of: "$$").location
    text = text.replacingCharacters(in: NSRange(location: open, length: 1), with: "") as NSString
    MarkdownHighlighter.rescan(text, lines: &lines, edited: NSRange(location: open, length: 0), delta: -1)
    #expect(lines == MarkdownHighlighter.scan(text))
    #expect(lines.contains { $0.kind == .setextUnderline(1) })
  }

  static let pieces = MarkdownRescanTests.pieces + ["$$\n", "$", "$$", "$x$ ", "\\begin{matrix}\n", "=\n", "$5 ", "\\$", "> $$\n", "- $$\n"]

  @Test(arguments: 1...40)
  func aChangeAnywhereInATextWithMathGivesTheLinesOfTheWholeText(seed: Int) {
    var random = MarkdownRescanTests.Seeded(state: UInt64(seed) &* 0x2545F4914F6CDD1D)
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
}
