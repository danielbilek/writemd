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
    // the corner is the code box's colour of each look
    #expect(Self.luminance(Self.corner(of: onLight)) > 0.8)
    #expect(Self.luminance(Self.corner(of: onDark)) < 0.3)
    noWindowOnScreen()
  }

  static func corner(of image: NSImage) -> NSColor {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: 20, height: 20), from: NSRect(x: 0, y: 0, width: 4, height: 4), operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.colorAt(x: 10, y: 10) ?? .clear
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

  func drawnSVG(_ code: String) -> String? {
    let look = Mermaid.look(for: controller.palette)
    if case .drawn(let diagram)? = engine.result(MermaidKey(code: code, look: look)) { return diagram.svg }
    return nil
  }
}
