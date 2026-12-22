import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

/// A display formula written in the middle of a paragraph stands on a line of its own, and the line after it starts
/// with its first word, not a space; nor does the line before it end in one. The same in the preview, Export as HTML,
/// Copy as Rich Text and Export as PDF. Windows nobody sees, settings in a folder of their own, a pasteboard of the
/// test's own.
@MainActor struct DisplayMathSpaceTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }

  static let text = """
    The monthly payment is
    $$M = P \\frac{r(1+r)^n}{(1+r)^n - 1}$$
    where $r$ is the monthly rate.

    """

  init() {
    MathTeX.shared.idleSeconds = 300
    MathPictures.shared.idleSeconds = 300
  }

  /// The formulas the preview shows as pictures.
  var drawn: Int {
    var count = 0
    let page = controller.preview.rendered
    page.enumerateAttribute(.previewMath, in: NSRange(location: 0, length: page.length)) { value, _, _ in
      if value is MathDrawn { count += 1 }
    }
    return count
  }

  /// The words of a page around its display formula: what ends the line before and what starts the line after.
  static func around(_ page: String) -> (before: String, after: String)? {
    let lines = page.components(separatedBy: CharacterSet(charactersIn: "\u{2028}\n"))
    guard let first = lines.firstIndex(where: { $0.contains("monthly payment") }),
          let after = lines.firstIndex(where: { $0.contains("where") }) else { return nil }
    return (lines[first], lines[after])
  }

  @Test func theLineAfterADisplayFormulaStartsWithItsWordInThePreview() async throws {
    controller.open(path: window.file("loan.md", Self.text))
    if controller.previewPane.isHidden { controller.toggleSplitView() }
    #expect(await window.wait(20) { drawn == 2 }, "\(drawn) formulas drawn")
    let page = controller.preview.rendered.string
    let lines = try #require(Self.around(page), "\(page.debugDescription)")
    #expect(lines.after.hasPrefix("where"), "the line after the formula is \(lines.after.debugDescription)")
    #expect(lines.before.hasSuffix("is"), "the line before the formula is \(lines.before.debugDescription)")
    // and the words start where the paragraph's first line starts
    let view = controller.preview.textView
    let manager = view.layoutManager!, container = view.textContainer!
    manager.ensureLayout(for: container)
    func left(_ word: String) -> CGFloat {
      let range = (page as NSString).range(of: word)
      let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      return manager.boundingRect(forGlyphRange: glyphs, in: container).minX
    }
    #expect(abs(left("where") - left("The monthly")) < 1, "where starts at \(left("where")), the paragraph at \(left("The monthly"))")
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }

  @Test func exportedHTMLHasNoSpaceBesideADisplayFormula() async throws {
    let url = window.folder.appendingPathComponent("loan.html")
    controller.html.chooseLocation = { _, _ in url }
    controller.open(path: window.file("loan.md", Self.text))
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    _ = await window.wait(20) { result != nil }
    try #require(result == true)
    let html = try String(contentsOf: url, encoding: .utf8)
    let paragraph = try #require(html.firstMatch(of: /<p[^>]*>The monthly payment is(?s:.*?)<\/p>/).map { String($0.output) }, "\(html)")
    #expect(paragraph.contains("payment is<"), "the words before the formula end in a space: \(paragraph.prefix(80))")
    #expect(paragraph.contains(">where"), "the words after the formula start with a space")
  }

  @Test func copyAsRichTextHasNoSpaceBesideADisplayFormula() async throws {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    controller.html.pasteboard = { pasteboard }
    controller.open(path: window.file("loan.md", Self.text))
    var done: Bool?
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(30) { done != nil }
    try #require(done == true)
    let rtfd = try NSAttributedString(data: try #require(pasteboard.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    let lines = try #require(Self.around(rtfd.string), "\(rtfd.string.debugDescription)")
    #expect(lines.after.hasPrefix("where"), "the line after the formula is \(lines.after.debugDescription)")
    #expect(lines.before.hasSuffix("is"), "the line before the formula is \(lines.before.debugDescription)")
    let rich = String(data: try #require(pasteboard.data(forType: .html)), encoding: .utf8) ?? ""
    #expect(rich.contains("payment is<"), "the HTML copy has a space before the formula")
    #expect(rich.contains(">where"), "the HTML copy has a space after the formula")
  }

  @Test func exportAsPDFStartsTheLineAfterADisplayFormulaWithItsWord() async throws {
    let url = window.folder.appendingPathComponent("loan.pdf")
    controller.printing.chooseLocation = { _, _ in url }
    controller.printing.run = PrintTests.runWithoutPanels
    controller.open(path: window.file("loan.md", Self.text))
    var result: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { result = $0 }
    _ = await window.wait(30) { result != nil }
    try #require(result == true)
    let pdf = try #require(PDFDocument(url: url))
    let page = try #require(pdf.page(at: 0))
    let first = try #require(pdf.findString("The monthly", withOptions: []).first)
    let after = try #require(pdf.findString("where", withOptions: []).first)
    let firstLeft = first.bounds(for: page).minX, afterLeft = after.bounds(for: page).minX
    #expect(abs(afterLeft - firstLeft) < 1, "where starts at \(afterLeft), the paragraph at \(firstLeft)")
  }
}
