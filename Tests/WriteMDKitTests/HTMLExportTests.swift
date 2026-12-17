import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Export as HTML, Copy as Rich Text and Copy as HTML as the person meets them: the page that is written, read back as
/// XML; the pasteboard's types, read back as rich text and HTML. Windows nobody sees, settings in a folder of their own,
/// a pasteboard of the test's own (never the Mac's), and no panel ever shown.
@MainActor struct HTMLExportTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }
  let pasteboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))

  init() {
    let board = pasteboard
    controller.html.pasteboard = { board }
  }

  /// Every feature the preview shows, once.
  static let sample = """
    ---
    title: Garden plan
    season: spring
    ---

    # Garden plan

    [toc]

    The **beds** are dug in *spring*, and the [seed list](https://example.com/seeds) is ordered first.[^1] Mind the ==frost==.

    ## Tasks

    - [ ] Order the seeds
    - [x] Mend the fence
    - Plain item with ~~old~~ `inline <code>`

    1. First
    2. Second

    | Bed | Crop | Rows |
    | --- | :---: | ---: |
    | North | Beans | 4 |

    > Water early in the morning.

    > [!WARNING]
    > Frost is likely until May.

    ```swift
    let rows = 4 < 5
    ```

    ![The north bed](north.png)

    Text with <kbd>Cmd</kbd> and H<sub>2</sub>O, and 1 < 2 & 3 > 2. :tada:

    ---

    [^1]: From the supplier's catalogue.

    """

  func export(name: String = "out.html") async -> (html: String, url: URL, suggested: String, folder: URL?)? {
    let url = window.folder.appendingPathComponent(name)
    var suggested = "", folder: URL?
    controller.html.chooseLocation = { name, place in suggested = name; folder = place; return url }
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    _ = await window.wait(15) { result != nil }
    guard result == true, let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return (html, url, suggested, folder)
  }

  /// The page read as XML, strictly: every element closed, every `<` and `&` in text escaped.
  static func xml(_ html: String) throws -> XMLDocument {
    try XMLDocument(xmlString: html, options: [])
  }

  static func elements(_ document: XMLDocument, _ path: String) -> [XMLElement] {
    ((try? document.nodes(forXPath: path)) ?? []).compactMap { $0 as? XMLElement }
  }

  // MARK: Export as HTML

  @Test func exportWritesOneSelfContainedPage() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("notes/north.png"), width: 120, height: 80, color: .systemGreen)
    controller.open(path: window.file("notes/Garden plan.md", Self.sample))
    let out = try #require(await export())
    #expect(out.suggested == "Garden plan.html")
    #expect(out.folder?.standardizedFileURL == window.folder.appendingPathComponent("notes").standardizedFileURL)
    let html = out.html
    #expect(html.hasPrefix("<!DOCTYPE html>"))
    // it parses: strictly as XML, and as HTML by the system's own tidy
    let document = try Self.xml(html)
    _ = try XMLDocument(data: Data(html.utf8), options: [.documentTidyHTML])
    func all(_ path: String) -> [XMLElement] { Self.elements(document, path) }
    func text(_ path: String) -> String { all(path).map { $0.stringValue ?? "" }.joined(separator: "|") }

    #expect(text("//title") == "Garden plan")
    #expect(!all("//style").isEmpty)
    #expect(text("//h1") == "Garden plan")
    #expect(all("//h1").first?.attribute(forName: "id")?.stringValue == "garden-plan")
    #expect(text("//h2") == "Tasks")
    // inline marks
    #expect(text("//p/strong") == "beds")
    #expect(text("//p/em") == "spring")
    #expect(all("//a[text()='seed list']").first?.attribute(forName: "href")?.stringValue == "https://example.com/seeds")
    #expect(text("//mark") == "frost")
    #expect(text("//del") == "old")
    #expect(text("//li/p/code") == "inline <code>")
    #expect(text("//kbd") == "Cmd")
    #expect(text("//sub") == "2")
    #expect(html.contains("🎉"))
    // lists and tasks
    let boxes = all("//ul/li[@class='task']//input[@type='checkbox']")
    #expect(boxes.count == 2)
    #expect(boxes.allSatisfy { $0.attribute(forName: "disabled") != nil })
    #expect(boxes.map { $0.attribute(forName: "checked") != nil } == [false, true])
    #expect(text("//ul/li[@class='task']") == " Order the seeds| Mend the fence")
    #expect(text("//article/ol/li") == "First|Second")
    // table, with its columns' alignment
    #expect(text("//table/thead/tr/th") == "Bed|Crop|Rows")
    #expect(text("//table/tbody/tr/td") == "North|Beans|4")
    #expect(all("//td[text()='Beans']").first?.attribute(forName: "style")?.stringValue == "text-align: center;")
    #expect(all("//td[text()='4']").first?.attribute(forName: "style")?.stringValue == "text-align: right;")
    // quote and callout
    #expect(text("//blockquote/p") == "Water early in the morning.")
    let callout = try #require(all("//aside[@class='callout callout-warning']").first)
    #expect(callout.stringValue?.hasPrefix("Warning") == true && callout.stringValue?.contains("Frost is likely until May.") == true)
    // code, coloured, `<` escaped
    let code = try #require(all("//pre/code[@class='language-swift']").first)
    #expect(code.stringValue == "let rows = 4 < 5")
    #expect(!(try code.nodes(forXPath: "span[@style]")).isEmpty)
    // the text's own `<`, `&` and `>`
    #expect(html.contains("1 &lt; 2 &amp; 3 &gt; 2"))
    // picture inside the page
    let picture = try #require(all("//img").first)
    #expect(picture.attribute(forName: "src")?.stringValue?.hasPrefix("data:image/png;base64,") == true)
    #expect(picture.attribute(forName: "alt")?.stringValue == "The north bed")
    #expect(picture.attribute(forName: "width")?.stringValue == "120")
    // rules: the one in the text and the one above the notes
    #expect(all("//hr").count == 2)
    // the front matter, small and as it is written
    #expect(text("//pre[@class='front-matter']") == "title: Garden plan\nseason: spring")
    // footnotes: the reference, the note, and its link back
    let reference = try #require(all("//a[@href='#fn-1']").first)
    #expect(reference.attribute(forName: "id")?.stringValue == "fnref-1")
    #expect(text("//section[@class='footnotes']//li/p").contains("From the supplier's catalogue."))
    #expect(!all("//section[@class='footnotes']//a[@href='#fnref-1']").isEmpty)
    // [toc]: links to the headings' ids
    #expect(all("//nav[@class='toc']//a").compactMap { $0.attribute(forName: "href")?.stringValue } == ["#garden-plan", "#tasks"])
    // no scripts, and no Markdown marks in the words
    #expect(!html.lowercased().contains("<script"))
    let words = try #require(all("//article").first?.stringValue)
    for mark in ["**", "](", "```", "[ ]", "[x]", "[^1]", "==", "[!WARNING]", "[toc]"] {
      #expect(!words.contains(mark), "the page has the mark \(mark)")
    }
  }

  /// An untitled text is exported as Untitled.html, with no folder to suggest; nothing is written when cancelled.
  @Test func anUntitledTextAndACancel() async throws {
    controller.textView.insertText("# A draft\n\nWords not yet saved.\n", replacementRange: NSRange(location: 0, length: 0))
    let out = try #require(await export())
    #expect(out.suggested == "Untitled.html")
    #expect(out.folder == nil)
    #expect(out.html.contains("<title>Untitled</title>"))
    #expect(out.html.contains("Words not yet saved."))
    controller.html.chooseLocation = { _, _ in nil }
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    #expect(result == false)
    #expect(!controller.html.busy)
  }

  /// A page that cannot be written leaves the file it was to replace as it was, says so, and leaves nothing beside it.
  @Test func aFailureKeepsTheExistingFile() async throws {
    controller.open(path: window.file("Garden plan.md", "# New words\n"))
    let url = window.folder.appendingPathComponent("Garden plan.html")
    try "<p>The old page</p>".write(to: url, atomically: true, encoding: .utf8)
    controller.html.chooseLocation = { _, _ in url }
    controller.html.write = { data, url in
      try data.prefix(10).write(to: url)
      throw CocoaError(.fileWriteOutOfSpace)
    }
    var shown: (String, String)?
    controller.html.showError = { message, detail, _ in shown = (message, detail) }
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    _ = await window.wait(5) { result != nil }
    #expect(result == false)
    #expect(try String(contentsOf: url, encoding: .utf8) == "<p>The old page</p>")
    #expect(shown?.0 == "The HTML file could not be written.")
    #expect(shown?.1.hasPrefix("Garden plan.html was left as it was.") == true)
    let left = try FileManager.default.contentsOfDirectory(atPath: window.folder.path).filter { $0.hasSuffix(".html") }
    #expect(left == ["Garden plan.html"])
    #expect(!controller.html.busy)
  }

  /// A page that can be written replaces the old one.
  @Test func anExportReplacesTheOldPage() async throws {
    controller.open(path: window.file("Garden plan.md", "# New words\n"))
    let url = window.folder.appendingPathComponent("Garden plan.html")
    try "<p>The old page</p>".write(to: url, atomically: true, encoding: .utf8)
    let out = try #require(await export(name: "Garden plan.html"))
    #expect(out.html.contains("New words"))
    #expect(!out.html.contains("The old page"))
  }

  /// HTML written in the text, and links that would run a script, stay words: the page has no script.
  @Test func noScriptGetsIn() async throws {
    controller.open(path: window.file("bad.md", """
      <script>alert(1)</script>

      A [link](javascript:alert(2)) and <img src=x onerror="alert(3)"> inline.

      <div onclick="alert(4)">block</div>

      """))
    let out = try #require(await export())
    #expect(!out.html.lowercased().contains("<script"))
    #expect(!out.html.contains("<img src=x"))
    #expect(!out.html.contains("<div onclick"))
    #expect(!out.html.contains("href=\"javascript"))
    #expect(out.html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
    _ = try Self.xml(out.html)
  }

  /// A web picture the preview could not read stays at its address; a file that is not there stays at its path.
  @Test func picturesNotReadStayAtTheirAddresses() async throws {
    controller.open(path: window.file("web.md", "![Far away](https://example.invalid/far.png)\n\n![Missing](missing.png)\n"))
    let out = try #require(await export())
    let document = try Self.xml(out.html)
    let sources = Self.elements(document, "//img").compactMap { $0.attribute(forName: "src")?.stringValue }
    #expect(sources.first == "https://example.invalid/far.png")
    #expect(sources.last?.hasSuffix("missing.png") == true)
    #expect(sources.last?.hasPrefix("data:") == false)
  }

  // MARK: copies

  /// Copy as Rich Text puts rich text with its pictures, plain rich text, HTML and words on the pasteboard, of the
  /// whole text when nothing is selected.
  @Test func richCopyPutsRichTextHTMLAndWords() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("north.png"), width: 120, height: 80, color: .systemGreen)
    controller.open(path: window.file("Garden plan.md", Self.sample))
    var done: Bool?
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(5) { done != nil }
    let types = pasteboard.types ?? []
    #expect(types.contains(.rtfd) && types.contains(.rtf) && types.contains(.html) && types.contains(.string))
    // the rich text: words without marks, bold, a link, code in the code font
    let rtf = try NSAttributedString(data: try #require(pasteboard.data(forType: .rtf)), options: [:], documentAttributes: nil)
    let words = rtf.string as NSString
    for word in ["Garden plan", "The beds are dug in spring", "Order the seeds", "Beans", "let rows = 4 < 5", "Water early in the morning."] {
      #expect(words.contains(word), "\(word) is not in the rich text")
    }
    #expect(!words.contains("**") && !words.contains("```"))
    let beds = words.range(of: "beds")
    let bold = rtf.attribute(.font, at: beds.location, effectiveRange: nil) as? NSFont
    #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
    #expect(rtf.attribute(.link, at: words.range(of: "seed list").location, effectiveRange: nil) != nil)
    let code = rtf.attribute(.font, at: words.range(of: "let rows").location, effectiveRange: nil) as? NSFont
    #expect(code?.isFixedPitch == true)
    #expect(words.contains("\u{2610}") && words.contains("\u{2611}"))
    // with its picture
    let rtfd = try NSAttributedString(data: try #require(pasteboard.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    var attachments = 0
    rtfd.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rtfd.length)) { value, _, _ in
      if (value as? NSTextAttachment)?.fileWrapper?.regularFileContents != nil { attachments += 1 }
    }
    #expect(attachments == 1)
    // the HTML, with its look on each element, and the words
    let html = try #require(pasteboard.string(forType: .html))
    #expect(html.contains("<h1 id=\"garden-plan\" style=\""))
    #expect(html.contains("<strong>beds</strong>"))
    #expect(html.contains("data:image/png;base64,"))
    #expect(!html.contains("<style>"))
    _ = try Self.xml(html)
    let plain = try #require(pasteboard.string(forType: .string))
    #expect(plain.contains("The beds are dug in spring"))
    #expect(plain.contains("\u{2610} Order the seeds"))
    #expect(!plain.contains("**"))
  }

  /// Copy as HTML puts the HTML source on the pasteboard as text, and nothing else.
  @Test func copyAsHTMLGivesTheSource() async throws {
    controller.open(path: window.file("Garden plan.md", "# Garden plan\n\nThe **beds** and 1 < 2.\n"))
    var done: Bool?
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    let types = pasteboard.types ?? []
    #expect(types.contains(.string) && !types.contains(.html) && !types.contains(.rtf) && !types.contains(.rtfd))
    let source = try #require(pasteboard.string(forType: .string))
    #expect(source == "<h1 id=\"garden-plan\">Garden plan</h1>\n<p>The <strong>beds</strong> and 1 &lt; 2.</p>\n")
  }

  /// In the editor, the Markdown selected is what is copied.
  @Test func theEditorsSelectionIsCopied() async throws {
    controller.open(path: window.file("Garden plan.md", "# Garden plan\n\nFirst paragraph.\n\n- **One** item\n- Two\n\nLast paragraph.\n"))
    let text = controller.textView.string as NSString
    let from = text.range(of: "- **One**").location
    controller.textView.setSelectedRange(NSRange(location: from, length: text.range(of: "Last").location - from))
    var done: Bool?
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    #expect(pasteboard.string(forType: .string) == "<ul>\n<li><p><strong>One</strong> item</p>\n</li>\n<li><p>Two</p>\n</li>\n</ul>\n")
    done = nil
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(5) { done != nil }
    #expect(pasteboard.string(forType: .string) == "• One item\n• Two")
  }

  /// In the preview, the part of the page selected is what is copied: from the middle of a paragraph to the middle of a
  /// list's second item, the list kept a list, a task's box kept.
  @Test func thePreviewsSelectionIsCopied() async throws {
    controller.open(path: window.file("Garden plan.md", "# Garden plan\n\nThe beds are dug in **early spring** this year.\n\n- [x] Mend the fence\n- Order the seeds\n\nLast paragraph.\n"))
    controller.togglePreview()
    #expect(controller.viewMode == .preview)
    _ = await window.wait(3) { controller.preview.renderedMarkdown == controller.textView.string }
    let page = controller.preview.textView.string as NSString
    let from = page.range(of: "spring this").location
    let to = NSMaxRange(page.range(of: "Order the"))
    controller.preview.textView.setSelectedRange(NSRange(location: from, length: to - from))
    var done: Bool?
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    #expect(pasteboard.string(forType: .string) == """
      <p><strong>spring</strong> this year.</p>
      <ul>
      <li class="task"><p><input type="checkbox" disabled="disabled" checked="checked" /> Mend the fence</p>
      </li>
      <li><p>Order the</p>
      </li>
      </ul>

      """)
    done = nil
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(5) { done != nil }
    let rtf = try NSAttributedString(data: try #require(pasteboard.data(forType: .rtf)), options: [:], documentAttributes: nil)
    #expect(rtf.string.hasPrefix("spring this year."))
    #expect(rtf.string.hasSuffix("Order the"))
    #expect(!rtf.string.contains("Garden plan") && !rtf.string.contains("Last"))
    // nothing selected in the preview: the whole page
    controller.preview.textView.setSelectedRange(NSRange(location: 0, length: 0))
    done = nil
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    let whole = try #require(pasteboard.string(forType: .string))
    #expect(whole.hasPrefix("<h1 id=\"garden-plan\">Garden plan</h1>") && whole.contains("<p>Last paragraph.</p>"))
  }

  /// In split view the copy is the preview's while the preview has the keys, and the editor's while the editor has.
  @Test func splitViewCopiesFromTheViewWithTheKeys() async throws {
    controller.open(path: window.file("Garden plan.md", "# Garden plan\n\nWords.\n"))
    controller.toggleSplitView()
    _ = await window.wait(3) { controller.preview.renderedMarkdown == controller.textView.string }
    controller.window.makeFirstResponder(controller.textView)
    #expect(!controller.copiesFromPreview)
    controller.window.makeFirstResponder(controller.preview.textView)
    #expect(controller.copiesFromPreview)
    let page = controller.preview.textView.string as NSString
    controller.preview.textView.setSelectedRange(page.range(of: "Words."))
    var done: Bool?
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    #expect(pasteboard.string(forType: .string) == "<p>Words.</p>\n")
  }
}
