import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

/// Math as the person meets it: `$x$` and `$$x$$` drawn as formulas in the preview, prices and code left as they are
/// written, a formula KaTeX cannot make shown as its TeX, and the formulas in Export as HTML, Export as PDF, Copy as
/// HTML and Copy as Rich Text. KaTeX and its page are loaded only for a document with math. Windows nobody sees,
/// settings in a folder of their own, a pasteboard of the test's own.
@MainActor struct MathTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }
  var page: NSAttributedString { controller.preview.rendered }
  var shown: NSString { page.string as NSString }

  init() {
    MathTeX.shared.idleSeconds = 300
    MathPictures.shared.idleSeconds = 300
  }

  /// The document opened in the split view, its preview rendered and, when it has any, its formulas drawn.
  func open(_ name: String, _ text: String, formulas: Int = 0) async {
    controller.open(path: window.file(name, text))
    if controller.previewPane.isHidden { controller.toggleSplitView() }
    _ = await window.wait(5) { controller.preview.renderedMarkdown == text }
    if formulas > 0 { _ = await window.wait(20) { drawn.count >= formulas } }
    await window.settle(0.1)
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }

  /// The formulas the preview shows as pictures, in their order, with where each is in the page.
  var drawn: [(at: Int, math: MathDrawn, bounds: NSRect)] {
    var found: [(Int, MathDrawn, NSRect)] = []
    page.enumerateAttribute(.previewMath, in: NSRange(location: 0, length: page.length)) { value, range, _ in
      guard let math = value as? MathDrawn, let attachment = page.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment else { return }
      found.append((range.location, math, attachment.bounds))
    }
    return found
  }

  /// How many pixels of a picture have ink, drawn at twice its size.
  static func ink(_ image: NSImage) -> Int {
    let width = Int(image.size.width * 2), height = Int(image.size.height * 2)
    guard width > 0, height > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                             bytesPerRow: 0, bitsPerPixel: 0) else { return 0 }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    var count = 0
    for y in 0..<height { for x in 0..<width where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { count += 1 } }
    return count
  }

  // MARK: the preview

  @Test func inlineAndDisplayMathAreDrawnAsFormulas() async throws {
    let text = """
      The area is $\\pi r^2$ for a circle.

      $$
      \\int_0^1 x^2\\,dx = \\frac{1}{3}
      $$

      After the block.
      """
    await open("math.md", text, formulas: 2)
    let formulas = drawn
    try #require(formulas.count == 2, "\(formulas.count) formulas drawn")
    // the TeX is not shown as text
    for written in ["$", "\\pi", "\\int", "\\frac"] { #expect(!(shown as String).contains(written), "\(written) is shown as text") }
    #expect(shown.contains("The area is"))
    #expect(shown.contains("for a circle."))
    #expect(shown.contains("After the block."))
    // each is a picture with ink, the block one taller than a line and in the middle of the column
    for formula in formulas {
      #expect(Self.ink(formula.math.image) > 50, "formula \(formula.math.source) has no ink")
      // and no page colour behind it: most of its box is clear
      let size = formula.math.image.size
      #expect(Double(Self.ink(formula.math.image)) < 0.6 * Double(size.width * size.height * 4), "formula \(formula.math.source) is drawn on a box")
    }
    #expect(formulas[0].math.source == "$\\pi r^2$")
    #expect(formulas[1].math.source.hasPrefix("$$"))
    let inline = formulas[0].bounds, block = formulas[1].bounds
    #expect(inline.height > 8 && inline.height < 40, "inline formula \(inline)")
    #expect(block.height > inline.height, "the block formula \(block) is not taller than the inline one \(inline)")
    let style = page.attribute(.paragraphStyle, at: formulas[1].at, effectiveRange: nil) as? NSParagraphStyle
    #expect(style?.alignment == .center)
    // the inline one stands on the line of the letters: part of it below the line
    #expect(inline.minY < 0)
  }

  @Test func mathInQuotesListsAndInTheMiddleOfAParagraphIsDrawn() async throws {
    let text = """
      > A quote with $a+b$ and
      > $$
      > c = \\sqrt{d}
      > $$

      - An item with $e^x$
      - Another: $$f(x)$$ in a line.
      """
    await open("places.md", text, formulas: 4)
    let sources = drawn.map(\.math.source)
    #expect(sources.count == 4, "\(sources)")
    #expect(sources.contains("$a+b$") && sources.contains("$e^x$") && sources.contains("$$f(x)$$"))
    #expect(!(shown as String).contains("$"), "a dollar is shown: \(shown)")
    #expect(shown.contains("in a line."))
  }

  @Test func pricesAndEscapedDollarsStayText() async throws {
    let text = """
      It costs $5 and $10, or $ 3 and 4 $ here.

      Total $20$5 today.

      An escaped \\$x$ and \\$5 and \\$6, and a real one: $y$.
      """
    await open("prices.md", text, formulas: 1)
    #expect(drawn.map(\.math.source) == ["$y$"])
    #expect(shown.contains("It costs $5 and $10, or $ 3 and 4 $ here."))
    #expect(shown.contains("Total $20$5 today."))
    #expect(shown.contains("An escaped $x$ and $5 and $6, and a real one: "))
  }

  @Test func mathInCodeStaysCode() async throws {
    let text = """
      Use `$x$` in a sentence.

      ```
      $$a$$ and $b$
      ```

          $c$ indented

      Then $d$. Prices $5 and `$x$` in code stay as they are.
      """
    await open("code.md", text, formulas: 1)
    #expect(drawn.map(\.math.source) == ["$d$"])
    #expect(shown.contains("Use $x$ in a sentence."))
    #expect(shown.contains("$$a$$ and $b$"))
    #expect(shown.contains("$c$ indented"))
    #expect(shown.contains("Prices $5 and $x$ in code stay as they are."))
    #expect(page.attribute(.previewMathError, at: shown.range(of: "Prices").location, effectiveRange: nil) == nil)
    let code = shown.range(of: "$x$").location
    #expect(page.attribute(.previewInlineCode, at: code, effectiveRange: nil) != nil)
  }

  @Test func aFormulaKaTeXCannotMakeIsShownAsWrittenAndTheRestOfThePageIsKept() async throws {
    let text = """
      Good $x^2$ and bad $\\frac{a$ then **bold** after.

      Next paragraph with $y_1$.
      """
    await open("bad.md", text, formulas: 2)
    #expect(drawn.map(\.math.source) == ["$x^2$", "$y_1$"])
    let bad = try #require(shown.range(of: "$\\frac{a$").location as Int?, "the bad formula is not shown")
    try #require(bad != NSNotFound, "the bad formula is not shown")
    #expect(page.attribute(.previewMathError, at: bad, effectiveRange: nil) != nil)
    let tip = page.attribute(.toolTip, at: bad, effectiveRange: nil) as? String
    #expect(tip?.hasPrefix("Math error:") == true, "tool tip: \(tip ?? "none")")
    let color = page.attribute(.foregroundColor, at: bad, effectiveRange: nil) as? NSColor
    #expect(color == controller.palette.textMuted)
    let bold = page.attribute(.font, at: shown.range(of: "bold").location, effectiveRange: nil) as? NSFont
    #expect(bold.map { NSFontManager.shared.weight(of: $0) >= 8 } == true)
    #expect(shown.contains("Next paragraph with"))
  }

  @Test func aChangedFormulaKeepsItsPictureUntilTheNewOneIsDrawnHoweverOftenThePageIsSet() async throws {
    await open("typing.md", "Energy: $E = mc^2$ here.", formulas: 1)
    let before = try #require(drawn.first?.math.image)
    // a key in the formula, and the page set again twice before the new picture is drawn
    controller.textView.string = "Energy: $E = mc^3$ here."
    controller.preview.show(controller.textView.string, palette: controller.palette)
    controller.preview.renderNow()
    controller.preview.renderNow()
    #expect(drawn.count == 1, "the formula's place shows its TeX while it is drawn: \(shown)")
    #expect(!(shown as String).contains("mc^"))
    _ = await window.wait(10) { controller.preview.imagesForTests.readingCount == 0 && drawn.first?.math.image !== before }
    #expect(drawn.first?.math.image !== before, "the new formula was never drawn")
  }

  @Test func aFormulaInsertedBeforeAnotherDoesNotShowTheOthersPictureWhileItIsDrawn() async throws {
    await open("insert.md", "A $x$ here.", formulas: 1)
    controller.textView.string = "A $\\sum_{k=1}^{n} k$ then $x$ here."
    controller.preview.show(controller.textView.string, palette: controller.palette)
    controller.preview.renderNow()
    // the new formula's place shows its TeX, not the picture of x that stood at its number
    #expect(shown.contains("$\\sum_{k=1}^{n} k$"), "the inserted formula shows another's picture: \(shown)")
    _ = await window.wait(10) { drawn.count == 2 }
    #expect(drawn.map(\.math.source) == ["$\\sum_{k=1}^{n} k$", "$x$"])
  }

  /// Each key sets the page again: a long document's formulas are made by KaTeX once, not again at every key.
  @Test func aLongDocumentsFormulasAreNotMadeAgainEachTimeThePageIsSet() async throws {
    let text = (0..<3000).map { "Formula \($0): $x_{\($0)} + y^{\($0)}$." }.joined(separator: "\n\n")
    controller.open(path: window.file("long.md", text))
    if controller.previewPane.isHidden { controller.toggleSplitView() }
    _ = await window.wait(60) { controller.preview.renderedMarkdown == text }
    defer { MathPictures.shared.letGo() }
    let before = MathTeX.shared.made
    controller.preview.renderNow()
    #expect(MathTeX.shared.made - before == 0, "\(MathTeX.shared.made - before) formulas made again for one setting of the page")
  }

  /// KaTeX is let go five minutes after the last formula was asked for, not five minutes after the last new one: a
  /// document being worked on keeps it.
  @Test func KaTeXStaysLoadedWhileADocumentWithMathIsWorkedOn() async throws {
    MathTeX.shared.letGo()
    MathTeX.shared.idleSeconds = 0.6
    defer { MathTeX.shared.idleSeconds = 300 }
    await open("work.md", "Some $a^2$ and $b^2$.", formulas: 2)
    let loads = MathTeX.shared.loads
    let made = MathTeX.shared.made
    // a key every tenth of a second for two seconds, outside the formulas
    let end = Date(timeIntervalSinceNow: 2)
    while Date() < end {
      controller.preview.renderNow()
      await window.settle(0.1)
    }
    #expect(MathTeX.shared.isLoaded, "KaTeX was let go while the document was worked on")
    #expect(MathTeX.shared.loads == loads, "KaTeX was read again \(MathTeX.shared.loads - loads) times")
    #expect(MathTeX.shared.made == made, "\(MathTeX.shared.made - made) formulas made again")
    // and let go once the work stops
    let letGo = await window.wait(5) { !MathTeX.shared.isLoaded }
    #expect(letGo)
  }

  // MARK: memory

  @Test func aDocumentWithoutMathLoadsNoKaTeXAndMathIsLetGoAfterwards() async throws {
    MathTeX.shared.letGo()
    MathPictures.shared.letGo()
    await open("plain.md", "# Plain\n\nNo math here, only prices: $5 and $10.\n\n```\n$x$\n```\n")
    #expect(!MathTeX.shared.isLoaded, "KaTeX was loaded for a document with no math")
    #expect(!MathPictures.shared.isLoaded, "the math page was made for a document with no math")

    MathTeX.shared.idleSeconds = 0.5
    MathPictures.shared.idleSeconds = 0.5
    defer {
      MathTeX.shared.idleSeconds = 300
      MathPictures.shared.idleSeconds = 300
    }
    await open("math.md", "Some $x^2$ here.", formulas: 1)
    #expect(drawn.count == 1)
    let letGo = await window.wait(5) { !MathTeX.shared.isLoaded && !MathPictures.shared.isLoaded }
    #expect(letGo, "KaTeX \(MathTeX.shared.isLoaded), page \(MathPictures.shared.isLoaded) still in memory")
    // the formula drawn stays in the preview
    #expect(drawn.count == 1)
  }

  // MARK: export and copies

  static let sample = """
    # Formulas

    Inline $a^2 + b^2 = c^2$ and $\\mathcal{L}$ here.

    $$
    \\sum_{n=1}^{\\infty} \\frac{1}{n^2} = \\frac{\\pi^2}{6}
    $$

    A broken one: $\\frac{x$.
    """

  @Test func exportedHTMLHasTheMathWithItsStyleAndFontsAndNoScript() async throws {
    let url = window.folder.appendingPathComponent("formulas.html")
    controller.html.chooseLocation = { _, _ in url }
    controller.open(path: window.file("formulas.md", Self.sample))
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    _ = await window.wait(20) { result != nil }
    try #require(result == true)
    let html = try String(contentsOf: url, encoding: .utf8)
    #expect(!html.lowercased().contains("<script"))
    #expect(html.contains("class=\"katex\""))
    #expect(html.contains("class=\"katex-display\""))
    #expect(html.contains("<math"), "no MathML for screen readers")
    #expect(html.contains("@font-face"))
    #expect(html.contains("data:font/woff2;base64,"))
    // only the fonts it uses: Caligraphic for \mathcal, not Fraktur
    #expect(html.contains("@font-face{font-display:block;font-family:KaTeX_Caligraphic"))
    #expect(html.contains("@font-face{font-display:block;font-family:KaTeX_Main"))
    #expect(!html.contains("@font-face{font-display:block;font-family:KaTeX_Fraktur"))
    // nothing fetched
    #expect(!html.contains("url(fonts/"))
    #expect(!html.contains("src=\"http") && !html.contains("href=\"http"))
    // the broken one as written
    #expect(html.contains("class=\"math-error\""))
    #expect(html.contains("$\\frac{x$"))
    #expect(!html.contains("$a^2"))
  }

  @Test func exportedHTMLOfADocumentWithoutMathHasNoKaTeX() async throws {
    let url = window.folder.appendingPathComponent("plain.html")
    controller.html.chooseLocation = { _, _ in url }
    controller.open(path: window.file("plain.md", "# Plain\n\nPrices: $5 and $10.\n"))
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    _ = await window.wait(20) { result != nil }
    try #require(result == true)
    let html = try String(contentsOf: url, encoding: .utf8)
    #expect(!html.contains("katex"))
    #expect(!html.contains("@font-face"))
    #expect(html.contains("Prices: $5 and $10."))
  }

  @Test func copyAsHTMLGivesMathMLAndCopyAsRichTextGivesPictures() async throws {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    controller.html.pasteboard = { pasteboard }
    controller.open(path: window.file("formulas.md", Self.sample))
    var done: Bool?
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(20) { done != nil }
    let source = try #require(pasteboard.string(forType: .string))
    #expect(source.contains("<math"))
    #expect(!source.lowercased().contains("<script") && !source.contains("@font-face"))
    #expect(source.contains("$\\frac{x$"))

    done = nil
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(30) { done != nil }
    #expect(done == true)
    let rtfd = try NSAttributedString(data: try #require(pasteboard.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    var pictures = 0
    rtfd.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rtfd.length)) { value, _, _ in
      if let data = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents, NSImage(data: data) != nil { pictures += 1 }
    }
    #expect(pictures == 3, "\(pictures) formulas as pictures in the rich text")
    #expect(!rtfd.string.contains("\\sum"))
    let words = try #require(pasteboard.string(forType: .string))
    #expect(words.contains("$a^2 + b^2 = c^2$"), "plain text: \(words)")
    let rich = String(data: try #require(pasteboard.data(forType: .html)), encoding: .utf8) ?? ""
    #expect(rich.contains("<math"))
  }

  @Test func copyAsRichTextFromThePreviewHasTheFormulas() async throws {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    controller.html.pasteboard = { pasteboard }
    await open("formulas.md", Self.sample, formulas: 3)
    controller.preview.textView.window?.makeFirstResponder(controller.preview.textView)
    #expect(controller.copiesFromPreview)
    var done: Bool?
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(30) { done != nil }
    #expect(done == true)
    let rtfd = try NSAttributedString(data: try #require(pasteboard.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    var pictures = 0
    rtfd.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rtfd.length)) { value, _, _ in
      if let data = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents, NSImage(data: data) != nil { pictures += 1 }
    }
    #expect(pictures == 3, "\(pictures) formulas as pictures in the rich text")
  }

  @Test func exportAsPDFDrawsTheFormulas() async throws {
    let url = window.folder.appendingPathComponent("formulas.pdf")
    controller.printing.chooseLocation = { _, _ in url }
    controller.printing.run = PrintTests.runWithoutPanels
    controller.open(path: window.file("formulas.md", Self.sample))
    var result: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { result = $0 }
    _ = await window.wait(30) { result != nil }
    try #require(result == true)
    let pdf = try #require(PDFDocument(url: url))
    let words = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
    #expect(words.contains("Formulas"))
    #expect(!words.contains("\\sum") && !words.contains("$a^2"), "the TeX is printed as text: \(words)")
    #expect(words.contains("$\\frac{x$"), "the broken formula is not printed as written")
    // the formulas are drawn in the page: KaTeX's letters are in its text
    #expect(words.contains("∑") || words.contains("π"), "no formula in the PDF's text: \(words)")
  }

  // MARK: the app's files

  @Test func KaTeXIsCarriedByTheAppAndItsChecks() throws {
    #expect(AppResources.missing.isEmpty, "missing: \(AppResources.missing)")
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for script in ["scripts/build-app.sh", "scripts/build-release.sh"] {
      let text = try String(contentsOf: root.appendingPathComponent(script), encoding: .utf8)
      #expect(text.contains("cp -R Sources/WriteMDKit/Resources/katex \"$APP/Contents/Resources/\""), "\(script) does not copy KaTeX")
    }
    // every font KaTeX's style sheet names is carried
    let css = try #require(AppResources.text("katex/katex.min.css"))
    let named = Set(css.matches(of: /fonts\/([A-Za-z0-9_-]+)\.woff2/).map { String($0.1) + ".woff2" })
    #expect(named == Set(MathTeX.fontFiles))
    let licence = try String(contentsOf: root.appendingPathComponent("Sources/WriteMDKit/Resources/katex-LICENSE.txt"), encoding: .utf8)
    #expect(licence.contains("MIT"))
    let notices = try String(contentsOf: root.appendingPathComponent("Vendor-Licenses/README.md"), encoding: .utf8)
    #expect(notices.contains("katex-LICENSE.txt"))
  }
}
