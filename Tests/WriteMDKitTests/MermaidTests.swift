import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

/// Mermaid diagrams as a person meets them: a `mermaid` code block shown as its diagram in the preview, in the look of
/// the profile, kept in place while its text changes, its code with a muted line when Mermaid cannot read it, and the
/// diagram in what Export as HTML, Export as PDF and the copies make. Windows nobody sees, settings in a folder of
/// their own, a pasteboard of the test's own, and no panel ever shown.
@MainActor struct MermaidTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }
  var engine: MermaidEngine { .shared }

  static let flowchart = """
    flowchart LR
      A[Start here] --> B{Is it ready?}
      B -->|Yes| C[Ship it]
      B -->|No| D[Wait a day]
    """

  static let sequence = """
    sequenceDiagram
      Alice->>Bob: Hello Bob
      Bob-->>Alice: Hi Alice
    """

  static func document(_ diagrams: String..., after: String = "The end.") -> String {
    "# Plans\n\n" + diagrams.map { "```mermaid\n\($0)\n```\n\n" }.joined() + after + "\n"
  }

  /// The diagrams the preview shows now, as pictures, in the order of the text.
  static func diagrams(in page: NSAttributedString) -> [NSImage] {
    var found: [NSImage] = []
    page.enumerateAttribute(.previewPicture, in: NSRange(location: 0, length: page.length)) { value, _, _ in
      if let image = value as? NSImage { found.append(image) }
    }
    return found
  }

  var shown: [NSImage] { Self.diagrams(in: controller.preview.rendered) }

  func noWindowOnScreen() {
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }

  func openInSplitView(_ markdown: String, name: String = "plans.md") {
    controller.open(path: window.file(name, markdown))
    controller.show(viewMode: .split)
  }

  // MARK: the preview

  @Test func aMermaidBlockIsShownAsItsDiagram() async throws {
    openInSplitView(Self.document(Self.flowchart, Self.sequence))
    #expect(await window.wait(20) { shown.count == 2 }, "the preview shows \(shown.count) diagrams")
    let page = controller.preview.rendered.string
    // the diagrams, not their text
    #expect(!page.contains("flowchart LR"))
    #expect(!page.contains("Alice->>Bob"))
    #expect(page.contains("Plans"))
    #expect(page.contains("The end."))
    let sizes = shown.map(\.size)
    #expect(sizes.allSatisfy { $0.width > 100 && $0.height > 50 }, "\(sizes)")
    // drawn as Mermaid draws them: an SVG with the diagram's words
    let svg = try #require(drawnSVG(Self.flowchart))
    #expect(svg.hasPrefix("<svg"))
    #expect(svg.contains("Start here"))
    noWindowOnScreen()
  }

  /// Flowchart, sequence, class, state, gantt and pie: each one is drawn.
  @Test func everyCommonKindOfDiagramIsDrawn() async throws {
    let kinds = [
      Self.flowchart, Self.sequence,
      "classDiagram\n  class Animal {\n    +String name\n    +eat()\n  }\n  Animal <|-- Duck",
      "stateDiagram-v2\n  [*] --> Still\n  Still --> Moving\n  Moving --> [*]",
      "gantt\n  title Garden\n  dateFormat YYYY-MM-DD\n  section Beds\n  Dig :a1, 2026-03-01, 7d\n  Sow :after a1, 5d",
      "pie title Crops\n  \"Beans\" : 40\n  \"Peas\" : 60",
    ]
    openInSplitView(Self.document(kinds[0], kinds[1], kinds[2], kinds[3], kinds[4], kinds[5]))
    #expect(await window.wait(30) { shown.count == kinds.count }, "the preview shows \(shown.count) of \(kinds.count) diagrams")
    #expect(!controller.preview.rendered.string.contains("Mermaid:"), "a diagram failed: \(controller.preview.rendered.string)")
    noWindowOnScreen()
  }

  @Test func otherCodeBlocksAreShownAsTheyWere() async throws {
    let code = "```swift\nlet rows = 4\n```\n\n```\nflowchart LR\n  A --> B\n```\n\n```mermaidish\nA --> B\n```\n"
    openInSplitView(code + "\n```mermaid\n\(Self.flowchart)\n```\n")
    #expect(await window.wait(20) { shown.count == 1 })
    let page = controller.preview.rendered
    // the same code blocks, set as they were, with the diagram after them
    let alone = PreviewRenderer(palette: controller.palette, images: PreviewImages()).render(code)
    #expect(page.attributedSubstring(from: NSRange(location: 0, length: alone.length)).string == alone.string)
    let place = (page.string as NSString).range(of: "let").location
    #expect(place != NSNotFound)
    let keyword = page.attribute(.foregroundColor, at: place, effectiveRange: nil) as? NSColor
    #expect(keyword == controller.palette.syntaxKeyword)
    #expect(page.string.contains("flowchart LR\n  A --> B"))
    #expect(page.string.contains("A --> B"))
    noWindowOnScreen()
  }

  @Test func aDiagramMermaidCannotReadShowsItsCodeAndAMutedLine() async throws {
    openInSplitView(Self.document("flowchart LR\n  A --> ", Self.sequence, after: "Still **here**."))
    #expect(await window.wait(20) { controller.preview.rendered.string.contains("Mermaid:") })
    let page = controller.preview.rendered
    let text = page.string as NSString
    // the code as it is written, then what was wrong, muted
    #expect(text.range(of: "flowchart LR\n  A -->").location != NSNotFound)
    let line = text.range(of: "Mermaid:")
    try #require(line.location != NSNotFound, "no line says what was wrong")
    let said = text.substring(with: text.lineRange(for: line))
    #expect(said.lowercased().contains("error") || said.lowercased().contains("expecting"), "\(said)")
    #expect(page.attribute(.foregroundColor, at: line.location, effectiveRange: nil) as? NSColor == controller.palette.textMuted)
    #expect(page.attribute(.previewCodeBlock, at: line.location, effectiveRange: nil) != nil, "the line is not in the code's box")
    // the rest of the page as ever, the other diagram drawn
    #expect(await window.wait(20) { shown.count == 1 })
    #expect(page.string.contains("Still here."))
    noWindowOnScreen()
  }

  /// A diagram's text cannot run anything, link anywhere or reach the network: no script in what is drawn.
  @Test func aDiagramsTextRunsNothing() async throws {
    let hostile = """
      %%{init: {"securityLevel": "loose"}}%%
      flowchart LR
        A["<img src=x onerror=alert(1)>Hi<script>alert(2)</script>"] --> B[There]
        click A "javascript:alert(3)"
        click B call alert(4)
      """
    openInSplitView(Self.document(hostile))
    #expect(await window.wait(20) { drawnSVG(hostile) != nil || controller.preview.rendered.string.contains("Mermaid:") })
    if let svg = drawnSVG(hostile) {
      #expect(!Mermaid.runs(svg), "\(svg)")
      #expect(!svg.lowercased().contains("<script"))
      #expect(!svg.lowercased().contains("javascript:"))
    }
    noWindowOnScreen()
  }

  /// Words in a label that look like code ("online = true", "javascript:") are words: the diagram is drawn. Only markup
  /// that runs is refused.
  @Test func wordsInALabelThatLookLikeCodeAreDrawn() async throws {
    let words = """
      flowchart LR
        A["set online = true"] --> B["javascript: links are blocked"]
        B --> C[only = 3]
      """
    let talk = "sequenceDiagram\n  Alice->>Bob: only = 3, onload = never"
    openInSplitView(Self.document(words, talk))
    #expect(await window.wait(20) { shown.count == 2 }, "the preview shows \(shown.count) of 2 diagrams")
    #expect(!controller.preview.rendered.string.contains("Mermaid:"), "\(controller.preview.rendered.string)")
    #expect(drawnSVG(words)?.contains("online = true") == true)
    // markup that runs is still refused
    #expect(Mermaid.runs("<svg><script>alert(1)</script></svg>"))
    #expect(Mermaid.runs("<svg><g onclick=\"alert(1)\"></g></svg>"))
    #expect(Mermaid.runs("<svg><a xlink:href=\" javascript:alert(1)\"><text>x</text></a></svg>"))
    #expect(Mermaid.runs("<svg><a href='JavaScript:alert(1)'></a></svg>"))
    #expect(!Mermaid.runs("<svg><text>set online = true; javascript: links</text></svg>"))
    noWindowOnScreen()
  }

  // MARK: memory

  /// More diagrams on screen than the engine keeps: each is drawn once, and then nothing more is drawn. Letting go of
  /// one on screen would draw it again, which would let go of the next, without end.
  @Test func moreDiagramsOnScreenThanAreKeptAreDrawnOnceAndNoMore() async throws {
    let before = engine.kept
    defer { engine.kept = before }
    engine.kept = 2
    let codes = (1...4).map { "flowchart LR\n  Step\($0) --> Next\($0)" }
    openInSplitView(Self.document(codes[0], codes[1], codes[2], codes[3]))
    #expect(await window.wait(20) { shown.count == 4 }, "the preview shows \(shown.count) of 4 diagrams")
    await window.settle(0.5)
    let renders = engine.renders
    await window.settle(2)
    #expect(engine.renders == renders, "\(engine.renders - renders) more diagrams were drawn with nothing changed")
    #expect(shown.count == 4)
    noWindowOnScreen()
  }

  @Test func nothingIsLoadedWithoutADiagramAndItIsLetGoAfter() async throws {
    let before = (idle: engine.idleSeconds, settle: engine.settleSeconds)
    defer { engine.idleSeconds = before.idle; engine.settleSeconds = before.settle }
    // what earlier tests left loaded is let go first
    engine.idleSeconds = 0.3
    _ = await window.wait(10) { !engine.isLoaded }
    #expect(!engine.isLoaded)
    let renders = engine.renders
    openInSplitView("# Plain\n\n```swift\nlet a = 1\n```\n\nNo diagram here.\n")
    await window.settle(1)
    #expect(!engine.isLoaded, "Mermaid was loaded for a text with no diagram")
    #expect(engine.renders == renders)
    // a diagram loads it, and it is let go a while after
    controller.textView.insertText("\n```mermaid\nflowchart TD\n  Loaded --> Gone\n```\n", replacementRange: NSRange(location: (controller.textView.string as NSString).length, length: 0))
    #expect(await window.wait(20) { shown.count == 1 })
    #expect(engine.renders == renders + 1)
    #expect(await window.wait(10) { !engine.isLoaded }, "Mermaid was kept after the diagram was drawn")
    noWindowOnScreen()
  }

  // MARK: editing

  /// Changing one diagram draws only that one again, once the typing stops; until then the page keeps the diagram it
  /// had, so nothing below it moves.
  @Test func changingADiagramDrawsOnlyItAgainAndThePageStaysPut() async throws {
    openInSplitView(Self.document(Self.flowchart, Self.sequence))
    #expect(await window.wait(20) { shown.count == 2 })
    await window.settle(0.5)
    try #require(shown.count == 2)
    let first = shown[0], second = shown[1]
    let endBefore = controller.preview.rendered.string.count
    let renders = engine.renders
    // a few keys in the second diagram, as a person types them
    let place = (controller.textView.string as NSString).range(of: "Hi Alice").location + 8
    for (index, letter) in "!!!".enumerated() {
      controller.textView.insertText(String(letter), replacementRange: NSRange(location: place + index, length: 0))
      await window.settle(0.05)
      // the page as it was: two diagrams, the second still the one drawn before, the text after it in its place
      #expect(shown.count == 2)
      #expect(shown.last === second, "the diagram was taken away while its text changed")
      #expect(controller.preview.rendered.string.count == endBefore)
    }
    #expect(await window.wait(20) { shown.count == 2 && shown.last !== second })
    await window.settle(0.5)
    #expect(engine.renders == renders + 1, "\(engine.renders - renders) diagrams were drawn for one change")
    #expect(shown.first === first, "the diagram that did not change was drawn again")
    noWindowOnScreen()
  }

  // MARK: the look

  @Test func theDiagramFollowsTheProfilesLook() async throws {
    func drawn(_ palette: Palette) async -> NSImage? {
      let preview = PreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
      preview.show("```mermaid\n\(Self.flowchart)\n```\n", palette: palette)
      _ = await window.wait(20) { Self.diagrams(in: preview.rendered).count == 1 }
      return Self.diagrams(in: preview.rendered).first
    }
    let light = Palette(theme: .light, resolvedTheme: .light), dark = Palette(theme: .dark, resolvedTheme: .dark)
    #expect(Mermaid.look(for: dark).contains("\"theme\":\"dark\""))
    #expect(Mermaid.look(for: light).contains("\"theme\":\"default\""))
    let onLight = try #require(await drawn(light)), onDark = try #require(await drawn(dark))
    // the nodes are light in the light look and dark in the dark one: the average of what is drawn
    let lightInk = Self.averageInk(of: onLight), darkInk = Self.averageInk(of: onDark)
    #expect(lightInk > 0.6, "\(lightInk)")
    #expect(darkInk < 0.4, "\(darkInk)")
    noWindowOnScreen()
  }

  /// The average lightness of the pixels a picture covers, the clear ones left out.
  static func averageInk(of image: NSImage) -> CGFloat {
    let side = 64
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    var total: CGFloat = 0, count: CGFloat = 0
    for x in 0..<side { for y in 0..<side {
      guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.9 else { continue }
      total += luminance(color); count += 1
    } }
    return count > 0 ? total / count : 0
  }

  // MARK: on the page

  /// What the preview draws, as pixels, with the places of its text: the text view's own background is not drawn, so
  /// whatever is not clear was drawn by the page (a box, a frame, letters).
  struct Drawn {
    let rep: NSBitmapImageRep
    let scale: CGFloat
    let view: NSTextView
    /// The view's rectangle of the characters in `range`.
    func rect(of range: NSRange) -> NSRect {
      let manager = view.layoutManager!, container = view.textContainer!
      let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      return manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
    }
    func alpha(x: CGFloat, y: CGFloat) -> CGFloat {
      rep.colorAt(x: Int((x * scale).rounded()), y: Int((y * scale).rounded()))?.alphaComponent ?? 0
    }
  }

  func draw(_ preview: PreviewView) -> Drawn {
    let view = preview.textView
    preview.layoutSubtreeIfNeeded()
    view.layoutManager!.ensureLayout(for: view.textContainer!)
    let used = view.layoutManager!.usedRect(for: view.textContainer!)
    view.setFrameSize(NSSize(width: max(view.frame.width, 900), height: used.maxY + 2 * view.textContainerOrigin.y + 40))
    view.layoutManager!.ensureLayout(for: view.textContainer!)
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    return Drawn(rep: rep, scale: CGFloat(rep.pixelsWide) / view.bounds.width, view: view)
  }

  func preview(_ markdown: String, _ palette: Palette, diagrams: Int) async -> PreviewView {
    let preview = PreviewView(frame: NSRect(x: 0, y: 0, width: 900, height: 900))
    preview.show(markdown, palette: palette)
    _ = await window.wait(20) { !preview.rendered.string.isEmpty && Self.diagrams(in: preview.rendered).count == diagrams }
    await window.settle(0.3)
    return preview
  }

  /// The drawn box around the code block whose text starts with `words`: its height, and the room under its last line.
  func box(around words: String, in drawn: Drawn) -> (height: CGFloat, below: CGFloat)? {
    let text = drawn.view.string as NSString
    let place = text.range(of: words)
    guard place.location != NSNotFound else { return nil }
    let line = text.lineRange(for: place)
    let letters = drawn.rect(of: NSRange(location: line.location, length: max(1, line.length - 1)))
    // a column inside the box, left of the letters
    let x = letters.minX - 8, middle = letters.midY
    // the box's colour is see-through in some looks: anything drawn there is the box
    guard drawn.alpha(x: x, y: middle) > 0.05 else { return nil }
    var top = middle, bottom = middle
    while top > 0, drawn.alpha(x: x, y: top - 1) > 0.05 { top -= 1 }
    while bottom < drawn.view.bounds.height - 1, drawn.alpha(x: x, y: bottom + 1) > 0.05 { bottom += 1 }
    return (bottom - top, bottom - letters.maxY)
  }

  /// A diagram is drawn straight on the page: no box, frame or colour around it, in the middle of the column, in both
  /// looks. Only one Mermaid cannot read keeps the code's box.
  @Test func aDiagramIsDrawnOnThePageWithNoFrame() async throws {
    for palette in [Palette(theme: .light, resolvedTheme: .light), Palette(theme: .dark, resolvedTheme: .dark)] {
      let shown = await preview(Self.document(Self.flowchart), palette, diagrams: 1)
      let page = shown.rendered
      var place = NSNotFound
      page.enumerateAttribute(.previewPicture, in: NSRange(location: 0, length: page.length)) { value, range, _ in if value != nil { place = range.location } }
      try #require(place != NSNotFound)
      #expect(page.attribute(.previewCodeBlock, at: place, effectiveRange: nil) == nil, "the diagram is in a code box")
      let drawn = draw(shown)
      let rect = drawn.rect(of: NSRange(location: place, length: 1))
      // its corners and the middle of each edge are clear: no frame, no background
      let inset: CGFloat = 1.5
      for (x, y) in [(rect.minX + inset, rect.minY + inset), (rect.maxX - inset, rect.minY + inset), (rect.minX + inset, rect.maxY - inset),
                     (rect.maxX - inset, rect.maxY - inset), (rect.minX + inset, rect.midY), (rect.maxX - inset, rect.midY),
                     (rect.midX, rect.minY + inset), (rect.midX, rect.maxY - inset)] {
        #expect(drawn.alpha(x: x, y: y) < 0.1, "drawn at \(x), \(y) of \(rect) in the \(palette.darkBackground ? "dark" : "light") look")
      }
      // and around it, the room a paragraph has: nothing drawn just outside it either
      #expect(drawn.alpha(x: rect.minX - 6, y: rect.midY) < 0.1)
      // in the middle of the column
      let column = shown.textView.textContainer!.size.width, left = rect.minX - shown.textView.textContainerOrigin.x
      #expect(abs(left - (column - rect.width) / 2) <= 2, "left \(left) in a column of \(column), \(rect.width) wide")
    }
    noWindowOnScreen()
  }

  /// A code block after a diagram has the box it has with no diagram before it: as tall, with its room under the last
  /// line, at the end of the text and before more text, in both looks, and after the diagram is drawn again.
  @Test func aCodeBlockAfterADiagramKeepsItsWholeBox() async throws {
    let bash = "```bash\nbrew install my-software\n```\n"
    for palette in [Palette(theme: .light, resolvedTheme: .light), Palette(theme: .dark, resolvedTheme: .dark)] {
      let look = palette.darkBackground ? "dark" : "light"
      let plain = try #require(box(around: "brew", in: draw(await preview("Intro.\n\n" + bash + "\nAfter.\n", palette, diagrams: 0))))
      #expect(plain.below >= 12, "\(look): \(plain.below) pt under the last line with text after it")
      for (name, markdown) in [("at the end", "```mermaid\n\(Self.flowchart)\n```\n\n" + bash),
                               ("before more text", "```mermaid\n\(Self.flowchart)\n```\n\n" + bash + "\nAfter.\n"),
                               ("with no diagram, at the end", "Intro.\n\n" + bash)] {
        let diagrams = markdown.contains("mermaid") ? 1 : 0
        let shown = await preview(markdown, palette, diagrams: diagrams)
        let made = try #require(box(around: "brew", in: draw(shown)), "\(look), \(name): no box")
        #expect(abs(made.height - plain.height) <= 1, "\(look), \(name): the box is \(made.height) pt tall, \(plain.height) without a diagram")
        #expect(abs(made.below - plain.below) <= 1, "\(look), \(name): \(made.below) pt under the last line, \(plain.below) without a diagram")
      }
    }
    // after the diagram is drawn again
    openInSplitView("```mermaid\n\(Self.flowchart)\n```\n\n" + bash)
    #expect(await window.wait(20) { shown.count == 1 })
    let before = try #require(box(around: "brew", in: draw(controller.preview)))
    let first = shown.first
    let place = (controller.textView.string as NSString).range(of: "[Ship it]").location + 8
    controller.textView.insertText(" now", replacementRange: NSRange(location: place, length: 0))
    #expect(await window.wait(20) { shown.first != nil && shown.first !== first })
    await window.settle(0.3)
    let after = try #require(box(around: "brew", in: draw(controller.preview)))
    #expect(abs(after.height - before.height) <= 1 && abs(after.below - before.below) <= 1, "\(before) before the redraw, \(after) after")
    noWindowOnScreen()
  }

  static func luminance(_ color: NSColor) -> CGFloat {
    let c = color.usingColorSpace(.sRGB) ?? color
    return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
  }

  // MARK: export, print and copy

  @Test func exportedHTMLHasEachDiagramAsInlineSVGAndNoScript() async throws {
    // one diagram twice: two figures, no two elements of one name
    openInSplitView(Self.document(Self.flowchart, Self.sequence, Self.flowchart))
    let url = window.folder.appendingPathComponent("plans.html")
    controller.html.chooseLocation = { _, _ in url }
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    #expect(await window.wait(30) { result != nil })
    #expect(result == true)
    let html = try String(contentsOf: url, encoding: .utf8)
    #expect(html.components(separatedBy: "<figure class=\"mermaid\"").count - 1 == 3)
    #expect(html.components(separatedBy: "<svg").count - 1 >= 3)
    #expect(!html.lowercased().contains("<script"))
    #expect(!html.contains("flowchart LR"))
    #expect(html.contains("Start here"))
    #expect(html.contains("Hello Bob"))
    let ids = html.matches(of: /\sid="([^"]+)"/).map { String($0.1) }
    #expect(Set(ids).count == ids.count, "ids written twice: \(Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted())")
    #expect(html.contains("id=\"mermaid-1\"") && html.contains("id=\"mermaid-3\""))
    // drawn on the page: no frame, colour or padding around the figure
    let rule = try #require(html.firstMatch(of: /figure\.mermaid \{([^}]*)\}/).map { String($0.1) })
    #expect(!rule.contains("border") && !rule.contains("background") && rule.contains("padding: 0"), "\(rule)")
    noWindowOnScreen()
  }

  @Test func theExportedPDFHasTheDiagram() async throws {
    openInSplitView(Self.document(Self.flowchart))
    let url = window.folder.appendingPathComponent("plans.pdf")
    controller.printing.chooseLocation = { _, _ in url }
    controller.printing.run = PrintTests.runWithoutPanels
    var result: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { result = $0 }
    #expect(await window.wait(30) { result != nil })
    let pdf = try #require(PDFDocument(url: url))
    let text = pdf.string ?? ""
    // the diagram's words, drawn as text in the page, not its code
    #expect(text.contains("Start here"), "\(text)")
    #expect(!text.contains("flowchart LR"))
    // on paper, as in the preview, the diagram has no frame; a picture keeps its own
    var made: PrintView?
    controller.makePrintView { made = $0 }
    #expect(await window.wait(20) { made != nil })
    let storage = try #require(made?.textStorage)
    var cells: [PrintPictureCell] = []
    storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
      if let cell = (value as? NSTextAttachment)?.attachmentCell as? PrintPictureCell { cells.append(cell) }
    }
    #expect(cells.count == 1)
    #expect(cells.allSatisfy { !$0.framed })
    noWindowOnScreen()
  }

  /// Rich text cannot carry SVG: the diagram goes as a picture, and the HTML beside it has the SVG.
  @Test func aRichCopyHasAPictureOfTheDiagram() async throws {
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    controller.html.pasteboard = { board }
    openInSplitView(Self.document(Self.flowchart))
    var copied: Bool?
    controller.copyAsRichText { copied = $0 }
    #expect(await window.wait(30) { copied != nil })
    #expect(copied == true)
    let rich = try NSAttributedString(data: try #require(board.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    var pictures = 0
    rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
      if let file = (value as? NSTextAttachment)?.fileWrapper, file.regularFileContents?.isEmpty == false { pictures += 1 }
    }
    #expect(pictures == 1)
    #expect(!rich.string.contains("flowchart LR"))
    let html = try #require(board.string(forType: .html))
    #expect(html.contains("<svg"))
    #expect(!html.lowercased().contains("<script"))
    noWindowOnScreen()
  }

  /// A copy is set in the print look, dark words for white paper, whatever the window shows. A copy from the preview
  /// of a dark profile gets its diagrams in that look too, not the light lines of the dark window, which would all but
  /// vanish on white once the picture has no box of its own.
  @Test func aCopyFromTheDarkPreviewHasTheDiagramInThePrintLook() async throws {
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    controller.html.pasteboard = { board }
    try window.store.mutate(.activeProfileTheme(.dark))
    try window.store.mutate(.activeProfileCustomTheme(.dark))
    controller.applyAppearance()
    openInSplitView(Self.document(Self.flowchart))
    #expect(controller.palette.resolvedTheme == .dark)
    #expect(await window.wait(20) { shown.count == 1 }, "the preview shows \(shown.count) diagrams")
    // the window's diagram is the dark one
    let onScreen = try #require(shown.first)
    #expect(Self.averageInk(of: onScreen) < 0.4, "\(Self.averageInk(of: onScreen))")
    controller.window.makeFirstResponder(controller.preview.textView)
    #expect(controller.copiesFromPreview)
    var copied: Bool?
    controller.copyAsRichText { copied = $0 }
    #expect(await window.wait(30) { copied != nil })
    #expect(copied == true)
    let rich = try NSAttributedString(data: try #require(board.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    var pictures: [NSImage] = []
    rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
      if let data = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents, let image = NSImage(data: data) { pictures.append(image) }
    }
    let picture = try #require(pictures.first)
    #expect(pictures.count == 1)
    // drawn as on white paper: Mermaid's light theme, light boxes with dark words, as the print look's own drawing is
    let ink = Self.averageInk(of: picture)
    #expect(ink > 0.6, "the copied diagram is drawn in the dark look: \(ink)")
    // the HTML beside it has the light theme's SVG too
    let html = try #require(board.string(forType: .html))
    let printSVG = try #require(drawnSVG(Self.flowchart, palette: controller.printLook))
    let darkSVG = try #require(drawnSVG(Self.flowchart))
    #expect(html.contains("<svg"))
    // the colours only the print look's drawing has are in the HTML, and those only the dark one has are not
    func colours(_ text: String) -> Set<String> {
      Set(text.lowercased().matches(of: /#[0-9a-f]{6}\b/).map { String($0.output) })
    }
    let printOnly = colours(printSVG).subtracting(colours(darkSVG)), darkOnly = colours(darkSVG).subtracting(colours(printSVG))
    #expect(!printOnly.isEmpty && !darkOnly.isEmpty)
    #expect(printOnly.isSubset(of: colours(html)), "the HTML copy lacks the print look's colours \(printOnly.subtracting(colours(html)))")
    #expect(darkOnly.isDisjoint(with: colours(html)), "the HTML copy has the dark look's colours \(darkOnly.intersection(colours(html)))")
    noWindowOnScreen()
  }

  // MARK: with math

  /// Math (KaTeX) and diagrams (Mermaid) in one document: each is drawn in the preview, Export as HTML, Export as PDF
  /// and a rich copy from the preview, and neither takes the other's place. A dollar in a diagram's label is the
  /// diagram's text, not a formula.
  @Test func aFormulaAndADiagramInOneDocumentAreBothDrawn() async throws {
    let diagram = """
      flowchart LR
        A[Price $5] --> B[Area is pi r squared]
      """
    let text = """
      # Circles

      The area is $\\pi r^2$ for a circle.

      ```mermaid
      \(diagram)
      ```

      $$
      \\int_0^1 x^2\\,dx = \\frac{1}{3}
      $$

      The end.

      """
    openInSplitView(text, name: "circles.md")
    func formulas(in page: NSAttributedString) -> Int {
      var count = 0
      page.enumerateAttribute(.previewMath, in: NSRange(location: 0, length: page.length)) { value, _, _ in
        if value is MathDrawn { count += 1 }
      }
      return count
    }
    func diagrams(in page: NSAttributedString) -> Int {
      var count = 0
      page.enumerateAttribute(.previewDiagram, in: NSRange(location: 0, length: page.length)) { value, _, _ in
        if value != nil { count += 1 }
      }
      return count
    }
    #expect(await window.wait(30) { formulas(in: controller.preview.rendered) == 2 && diagrams(in: controller.preview.rendered) == 1 },
            "the preview shows \(formulas(in: controller.preview.rendered)) formulas and \(diagrams(in: controller.preview.rendered)) diagrams")
    let page = controller.preview.rendered.string
    for written in ["\\pi", "\\int", "flowchart LR", "Price $5"] { #expect(!page.contains(written), "\(written) is shown as text") }
    #expect(page.contains("The area is") && page.contains("The end."))
    // the diagram's own picture, in the light look, beside the formulas' pictures
    var diagramPicture: NSImage?
    controller.preview.rendered.enumerateAttribute(.previewDiagram, in: NSRange(location: 0, length: controller.preview.rendered.length)) { value, range, _ in
      if value != nil { diagramPicture = controller.preview.rendered.attribute(.previewPicture, at: range.location, effectiveRange: nil) as? NSImage }
    }
    let ink = Self.averageInk(of: try #require(diagramPicture))
    if controller.palette.resolvedTheme == .dark { #expect(ink < 0.4, "\(ink)") } else { #expect(ink > 0.6, "\(ink)") }

    // Export as HTML: KaTeX's formulas with their style, the diagram as inline SVG, no script
    let url = window.folder.appendingPathComponent("circles.html")
    controller.html.chooseLocation = { _, _ in url }
    var exported: Bool?
    controller.exportAsHTML { exported = $0 }
    #expect(await window.wait(30) { exported != nil })
    #expect(exported == true)
    let html = try String(contentsOf: url, encoding: .utf8)
    #expect(html.contains("class=\"katex\"") && html.contains("class=\"katex-display\""))
    #expect(html.contains("@font-face"))
    #expect(html.components(separatedBy: "<figure class=\"mermaid\"").count - 1 == 1)
    #expect(html.contains("Price $5"), "the diagram's label lost its dollar")
    #expect(!html.lowercased().contains("<script"))
    // the TeX is only in MathML's annotation for screen readers, not written as text
    #expect(!html.contains("flowchart LR") && !html.contains("$\\pi"))

    // Export as PDF: the formulas' letters and the diagram's words are in the page
    let pdfURL = window.folder.appendingPathComponent("circles.pdf")
    controller.printing.chooseLocation = { _, _ in pdfURL }
    controller.printing.run = PrintTests.runWithoutPanels
    var printed: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { printed = $0 }
    #expect(await window.wait(30) { printed != nil })
    #expect(printed == true)
    let pdf = try #require(PDFDocument(url: pdfURL))
    let words = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
    #expect(words.contains("π"), "no formula in the PDF: \(words)")
    #expect(words.contains("Price $5"), "no diagram in the PDF: \(words)")
    #expect(!words.contains("\\pi") && !words.contains("flowchart LR"))

    // a rich copy from the preview: two formulas and the diagram, each a picture
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    controller.html.pasteboard = { board }
    controller.window.makeFirstResponder(controller.preview.textView)
    #expect(controller.copiesFromPreview)
    var copied: Bool?
    controller.copyAsRichText { copied = $0 }
    #expect(await window.wait(30) { copied != nil })
    #expect(copied == true)
    let rich = try NSAttributedString(data: try #require(board.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    var pictures = 0
    rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
      if let data = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents, NSImage(data: data) != nil { pictures += 1 }
    }
    #expect(pictures == 3, "\(pictures) pictures in the rich copy, not 2 formulas and 1 diagram")
    #expect(!rich.string.contains("\\pi") && !rich.string.contains("flowchart LR"))
    noWindowOnScreen()
  }

  // MARK: the app's files

  @Test func mermaidIsInTheAppsResourcesAndTheBuild() throws {
    let url = try #require(AppResources.url("mermaid.min.js"))
    #expect(((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int ?? 0) > 1_000_000)
    #expect(AppResources.missing.isEmpty)
    // both builds copy it into the app's Resources, beside its licence
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for script in ["scripts/build-app.sh", "scripts/build-release.sh"] {
      let text = try String(contentsOf: root.appendingPathComponent(script), encoding: .utf8)
      #expect(text.contains("Resources/mermaid.min.js"), "\(script) does not copy Mermaid")
      #expect(text.contains("Resources/*LICENSE.txt") && text.contains("Resources/*NOTICES.txt"), "\(script) does not copy its licence")
    }
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/WriteMDKit/Resources/mermaid-LICENSE.txt").path))
  }

  // MARK: helpers

  func drawnSVG(_ code: String, palette: Palette? = nil) -> String? {
    let look = Mermaid.look(for: palette ?? controller.palette)
    if case .drawn(let diagram)? = engine.result(MermaidKey(code: code, look: look)) { return diagram.svg }
    return nil
  }
}
