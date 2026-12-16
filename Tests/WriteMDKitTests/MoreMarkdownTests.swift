import AppKit
import Foundation
import Testing
import WriteMDEditor
@testable import WriteMDKit

/// The preview with the Markdown that is more than CommonMark, as the person meets it in a window nobody sees: front
/// matter shown as a small block, footnotes numbered with their notes at the end, `==highlight==`, GitHub's callouts,
/// `[toc]`, emoji shortcodes and a few safe HTML tags. Code is shown as it is written.
@MainActor struct MoreMarkdownTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }
  var page: NSAttributedString { controller.preview.rendered }
  var shown: NSString { page.string as NSString }

  /// The document opened in the split view, its preview rendered.
  func open(_ name: String, _ text: String) async {
    controller.open(path: window.file(name, text))
    if controller.previewPane.isHidden { controller.toggleSplitView() }
    _ = await window.wait(3) { controller.preview.renderedMarkdown == text }
    await window.settle(0.1)
  }

  /// Where `text` is in the preview's page, its `occurrence`th time from 0; nil when it is not there.
  func place(_ text: String, _ occurrence: Int = 0, from start: Int = 0) -> Int? {
    var from = start
    for index in 0...occurrence {
      let found = shown.range(of: text, options: .literal, range: NSRange(location: from, length: shown.length - from)).location
      guard found != NSNotFound else { return nil }
      if index == occurrence { return found }
      from = found + 1
    }
    return nil
  }
  /// Where `text` is first after where `anchor` is.
  func place(_ text: String, after anchor: String) -> Int? { place(anchor).flatMap { place(text, from: $0) } }
  func count(_ text: String) -> Int { shown.components(separatedBy: text).count - 1 }
  func font(_ at: Int) -> NSFont? { page.attribute(.font, at: at, effectiveRange: nil) as? NSFont }
  func color(_ at: Int) -> NSColor? { page.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor }
  func baseline(_ at: Int) -> CGFloat { (page.attribute(.baselineOffset, at: at, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0 }
  func style(_ at: Int) -> NSParagraphStyle? { page.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle }
  func attributes(_ at: Int) -> NSDictionary { page.attributes(at: at, effectiveRange: nil) as NSDictionary }
  func isBold(_ font: NSFont?) -> Bool { font.map { NSFontManager.shared.weight(of: $0) >= 8 } ?? false }
  var hasRule: Bool {
    var found = false
    page.enumerateAttribute(.previewRule, in: NSRange(location: 0, length: page.length)) { value, _, _ in if value != nil { found = true } }
    return found
  }
  var editor: NSAttributedString { controller.textView.textStorage! }
  func editorAt(_ text: String) -> Int { (controller.textView.string as NSString).range(of: text).location }

  // MARK: front matter

  static let frontMatter = """
    ---
    title: Hello world
    date: 2026-12-16
    tags: [notes, ideas]
    ---

    # Body

    A sentance here.

    """

  @Test func frontMatterIsASmallMutedBlockInThePreviewNotARuleOrAHeading() async throws {
    await open("front.md", Self.frontMatter)
    for line in ["title: Hello world", "date: 2026-12-16", "tags: [notes, ideas]"] {
      let at = try #require(place(line), "\(line) is not shown")
      #expect(font(at)?.isFixedPitch == true, "\(line) is not in the code font")
      #expect((font(at)?.pointSize ?? 99) < 16, "\(line) is not small")
      #expect(color(at) != controller.palette.text, "\(line) is not muted")
    }
    #expect(!hasRule, "a line of dashes is shown as a rule")
    #expect(place("---") == nil)
    // and the document goes on as Markdown
    let body = try #require(place("Body"))
    #expect(font(body)?.pointSize == 32)

    // only at the very start: further down the same lines are a rule and a heading, as they always were
    await open("later.md", "Intro\n\n---\ntitle: x\n---\n")
    #expect(hasRule)
    #expect(font(try #require(place("title: x")))?.pointSize == 24)
  }

  @Test func frontMatterIsNotCheckedForSpellingNorCountedAsWords() async throws {
    await open("words.md", "---\nauthr: Jhon Smiht\nkeywrds: [teh, wrold]\n---\n\nA sentance here.\n")
    #expect(controller.statusBar.wordCount == 3)
    _ = await window.wait(4) { !controller.visibleCorrections.isEmpty }
    await window.settle(0.3)
    let words = controller.visibleCorrections.map { (controller.textView.string as NSString).substring(with: $0.range) }
    #expect(words == ["sentance"])
  }

  // MARK: footnotes

  static let footnotes = """
    # Notes

    First claim.[^a] Second claim.[^b] The first again.[^a] And one with no note.[^zzz]

    Code `[^a]` and \\[^a] stay as written.

    [^b]: The second note, *emphasised*.
    [^a]: The first note.

        It goes on in a second paragraph.

    """

  @Test func footnotesAreNumberedInOrderOfUseWithTheirNotesAtTheEnd() async throws {
    await open("notes.md", Self.footnotes)
    #expect(count("[^a]") == 2, "the code and the escaped one stay, the others are numbers: \(shown)")
    #expect(count("[^b]") == 0)
    #expect(place("[^zzz]") != nil, "a reference with no note stays as written")
    // the references are small raised numbers, in order of first use
    let body = try #require(place("First"))
    let first = try #require(place("1", after: "First claim."))
    #expect(first == place("First claim.")! + 12)
    #expect((font(first)?.pointSize ?? 99) < (font(body)?.pointSize ?? 0))
    #expect(baseline(first) > baseline(body))
    let second = try #require(place("2", after: "Second claim."))
    #expect(second == place("Second claim.")! + 13)
    let again = try #require(place("1", after: "The first again."))
    #expect(again == place("The first again.")! + 16)
    // the notes, at the end under a rule, numbered in the same order
    #expect(hasRule)
    let one = try #require(place("The first note."))
    let two = try #require(place("The second note"))
    #expect(one > place("stay as written")! && one < two)
    #expect(try #require(place("It goes on in a second paragraph.")) > one)
    #expect(place("emphasised", from: two) != nil)
    #expect(count("↩") == 2)
    #expect(place("[^a]:") == nil && place("[^b]:") == nil)
  }

  /// A click on the link at the character `index` of the preview, as AppKit hands it to the text view once the button
  /// is up. (Not as events: a link's click leaves the button's going up for later, and an event let loose outside a
  /// wait for one stops the run loop the tests run in, which ends them without a word.)
  func click(at index: Int) async {
    let view = controller.preview.textView
    controller.window.contentView?.layoutSubtreeIfNeeded()
    guard index < page.length, let link = page.attribute(.link, at: index, effectiveRange: nil) else {
      Issue.record("no link at \(index): \(shown.substring(with: NSRange(location: index, length: min(20, shown.length - index))).debugDescription)")
      return
    }
    view.clicked(onLink: link, at: index)
    await window.settle(0.2)
  }

  /// Where the letter at `index` is in the preview's visible part, in points from its top; nil when it is not in sight.
  func seen(_ index: Int) -> CGFloat? {
    let view = controller.preview.textView
    guard let layout = view.layoutManager, let container = view.textContainer else { return nil }
    let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
    let line = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: 0, dy: view.textContainerOrigin.y)
    let visible = controller.preview.scrollView.contentView.bounds
    guard line.minY >= visible.minY - 1, line.maxY <= visible.maxY + 1 else { return nil }
    return line.minY - visible.minY
  }

  @Test func clickingAReferenceScrollsToItsNoteAndTheArrowScrollsBack() async throws {
    controller.window.setContentSize(NSSize(width: 1000, height: 600))
    let filler = (1...60).map { "Paragraph \($0) of words that fill the page so that the note is far below." }.joined(separator: "\n\n")
    await open("long.md", "A claim that needs a source.[^src]\n\n\(filler)\n\n[^src]: The source, at the end.\n")
    let reference = try #require(place("1", after: "source."))
    let note = try #require(place("The source, at the end."))
    #expect(seen(note) == nil, "the note is in sight before the click")
    await click(at: reference)
    _ = await window.wait(2) { seen(note) != nil }
    // the note is the page's last line: it comes as high as the page lets it
    #expect(seen(note) != nil, "the click did not bring the note into sight")
    #expect(seen(reference) == nil)
    // the note's arrow brings the reference back
    let arrow = try #require(place("↩", from: note))
    await click(at: arrow)
    _ = await window.wait(2) { seen(reference) != nil }
    #expect(seen(reference) != nil, "the arrow did not bring the reference back into sight")
  }

  // MARK: highlight

  @Test func highlightIsShownInBothAndItsMarksAreDimmedInTheEditor() async throws {
    await open("high.md", "Some ==marked *words*== here, a == b, and `==code==`.\n\n```\n==block==\n```\n")
    #expect(place("==marked") == nil && place("marked") != nil)
    #expect(place("a == b") != nil)
    #expect(place("==code==") != nil && place("==block==") != nil)
    let marked = try #require(place("marked")), plain = try #require(place("Some"))
    #expect(!attributes(marked).isEqual(attributes(plain)), "the highlighted words look like the rest")
    // the emphasised words inside are highlighted too: they carry something the plain words after them do not
    let keys = { (at: Int) in Set(page.attributes(at: at, effectiveRange: nil).keys.map(\.rawValue)) }
    let words = try #require(place("words")), here = try #require(place("here"))
    #expect(!keys(words).subtracting(keys(here)).isEmpty)
    // in the editor the words are marked too, and the marks dimmed as `*` is
    let inEditor = editorAt("marked")
    #expect(!(editor.attributes(at: inEditor, effectiveRange: nil) as NSDictionary).isEqual(editor.attributes(at: 0, effectiveRange: nil)))
    let markAlpha = (editor.attribute(.foregroundColor, at: inEditor - 1, effectiveRange: nil) as? NSColor)?.alphaComponent ?? 1
    #expect(abs(markAlpha - 0.35) < 0.001)
  }

  // MARK: callouts

  static let callouts = """
    > [!NOTE]
    > Useful information.

    > [!TIP]
    > Helpful advice.

    > [!IMPORTANT]
    > Crucial information.

    > [!WARNING]
    > Urgent info.

    > [!caution]
    > Negative outcomes.

    > [!NOTE] with words after it
    > stays a quote.

    """

  @Test func calloutsHaveATitleAndAColourOfTheirOwn() async throws {
    await open("callouts.md", Self.callouts)
    for marker in ["[!NOTE]\n", "[!TIP]", "[!IMPORTANT]", "[!WARNING]", "[!caution]"] { #expect(place(marker) == nil, "\(marker) is shown") }
    #expect(place("[!NOTE] with words after it") != nil, "a marker with words after it is a quote's words")
    var colors: [NSColor] = []
    for (title, body) in [("Note", "Useful"), ("Tip", "Helpful"), ("Important", "Crucial"), ("Warning", "Urgent"), ("Caution", "Negative")] {
      let at = try #require(place(title + "\n") ?? place(title), "no \(title) title")
      #expect(at < place(body)!)
      #expect(isBold(font(at)), "\(title) is not bold")
      // its symbol just before it
      let symbol = (max(0, at - 3)..<at).contains { page.attribute(.attachment, at: $0, effectiveRange: nil) != nil }
      #expect(symbol, "\(title) has no symbol")
      colors.append(try #require(color(at)))
      // the words in it are the text's, readable
      #expect(RGB(color: try #require(color(place(body)!))) == RGB(color: controller.palette.text))
    }
    let distinct = Set(colors.map { $0.usingColorSpace(.sRGB)!.description })
    #expect(distinct.count == 5, "the five kinds share colours: \(colors)")
    // each title readable on the page, in this dark profile and in a light one
    for light in [false, true] {
      if light {
        try window.store.mutate(.activeProfileCustomTheme(.light))
        try window.store.mutate(.activeProfileTheme(.light))
        await window.settle(0.4)
      }
      let background = controller.palette.seenBackground
      for title in ["Note", "Tip", "Important", "Warning", "Caution"] {
        let at = try #require(place(title + "\n") ?? place(title))
        let contrast = RGB(color: try #require(color(at))).contrast(with: background)
        #expect(contrast >= 3, "\(title) is hard to read, \(contrast):1, light \(light)")
      }
    }
  }

  // MARK: [toc]

  @Test func tocListsTheHeadingsAndAClickScrollsToOne() async throws {
    controller.window.setContentSize(NSSize(width: 1000, height: 600))
    let filler = (1...40).map { "Paragraph \($0) of words that fill the page." }.joined(separator: "\n\n")
    await open("toc.md", "[toc]\n\n# One\n\nText.\n\n## Two\n\n\(filler)\n\n### Three\n\nThe end.\n\n```\n[toc]\n```\n\n\(filler)\n")
    #expect(count("[toc]") == 1, "only the one in code is left")
    #expect(count("One") == 2 && count("Two") == 2 && count("Three") == 2)
    // nested by level, before the headings themselves
    let one = try #require(place("One")), two = try #require(place("Two")), three = try #require(place("Three"))
    #expect(one < place("Text.")! && three < place("Text.")!)
    #expect((style(two)?.headIndent ?? 0) > (style(one)?.headIndent ?? 0))
    #expect((style(three)?.headIndent ?? 0) > (style(two)?.headIndent ?? 0))
    let heading = try #require(place("Three", 1))
    #expect(seen(heading) == nil)
    await click(at: three)
    _ = await window.wait(2) { seen(heading) != nil }
    let top = try #require(seen(heading), "the click did not bring the heading into sight")
    #expect(top < 200)
  }

  // MARK: emoji

  @Test func emojiShortcodesAreShownAsTheirEmoji() async throws {
    await open("emoji.md", "Happy :smile: and :+1: and :tada:, not :notanemoji: nor 10:30:45, `:smile:` in code and \\:smile: escaped.\n\n```\n:heart:\n```\n")
    #expect(count("😄") == 1 && count("👍") == 1 && count("🎉") == 1)
    #expect(place(":notanemoji:") != nil && place("10:30:45") != nil)
    #expect(count(":smile:") == 2, "the one in code and the escaped one stay")
    #expect(place(":heart:") != nil && place("❤️") == nil)
  }

  // MARK: HTML

  static let html = """
    Press <kbd>Cmd</kbd>+<kbd>K</kbd>, x<sup>2</sup>, H<sub>2</sub>O, <mark>marked</mark>, <u>under</u>, <small>small</small>, line<br>break.

    Not these: <span>span</span> <script>alert(1)</script> <img src="https://example.com/a.png"> and `<kbd>code</kbd>`.

    <details>
    <summary>More about it</summary>

    Hidden text.

    </details>

    """

  @Test func safeHTMLTagsAreShownAndEverythingElseStaysText() async throws {
    await open("html.md", Self.html)
    // the tags are gone; only the ones in code are left
    for tag in ["<kbd>", "</kbd>"] { #expect(count(tag) == 1, "\(tag) is shown") }
    for tag in ["<sup>", "<sub>", "<mark>", "<u>", "<small>", "<br>", "<details>", "<summary>", "</summary>", "</details>"] {
      #expect(count(tag) == 0, "\(tag) is shown")
    }
    let body = try #require(place("Press"))
    let key = try #require(place("Cmd"))
    #expect(font(key)?.isFixedPitch == true, "a key is not in the key cap's font")
    #expect(!attributes(key).isEqual(attributes(body)))
    let up = try #require(place("2", from: place("x")!)), down = try #require(place("2", from: place("H")!))
    #expect(baseline(up) > baseline(body) && (font(up)?.pointSize ?? 99) < (font(body)?.pointSize ?? 0))
    #expect(baseline(down) < baseline(body))
    #expect(!attributes(try #require(place("marked"))).isEqual(attributes(body)))
    #expect(page.attribute(.underlineStyle, at: try #require(place("under")), effectiveRange: nil) != nil)
    #expect((font(try #require(place("small")))?.pointSize ?? 99) < (font(body)?.pointSize ?? 0))
    #expect(place("line\u{2028}break") != nil)
    // everything else is its text, as before
    for literal in ["<span>span</span>", "<script>alert(1)</script>", "<img src=\"https://example.com/a.png\">", "<kbd>code</kbd>"] {
      #expect(place(literal) != nil, "\(literal) is not shown as written")
    }
    // a details block is shown open, its summary in bold
    let summary = try #require(place("More about it"))
    #expect(isBold(font(summary)))
    #expect(place("Hidden text.") != nil)
  }
}

extension RGB {
  init(color: NSColor) {
    let c = color.usingColorSpace(.sRGB) ?? color
    self.init(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
  }
}

/// The emoji table is read only when a document has something that looks like a shortcode, and let go when none has
/// for a while. Written against EmojiTable, which the code before this did not have.
@MainActor struct EmojiTableMemoryTests {
  @Test func theTableIsReadOnlyWhenADocumentUsesAShortcode() async throws {
    let window = PreviewFixesTests()
    let table = EmojiTable.shared
    let kept = table.idleSeconds
    defer { table.idleSeconds = kept }
    // let go of what earlier tests read
    table.idleSeconds = 0.05
    _ = table.emoji(named: "smile")
    _ = await window.wait(2) { !table.isLoaded }
    #expect(!table.isLoaded)
    table.idleSeconds = kept
    window.controller.open(path: window.file("plain.md", "# Plain\n\nNo shortcodes here, only words and a [link](https://example.com).\n"))
    window.controller.toggleSplitView()
    await window.settle(0.3)
    #expect(!window.controller.preview.rendered.string.isEmpty)
    #expect(!table.isLoaded, "a document with no shortcode read the table")
    window.controller.open(path: window.file("smile.md", "Hello :wave:\n"))
    _ = await window.wait(2) { window.controller.preview.rendered.string.contains("👋") }
    #expect(table.isLoaded)
    #expect(window.controller.preview.rendered.string.contains("👋"))
  }
}
