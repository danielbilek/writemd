import AppKit
import Testing
@testable import WriteMDEditor

/// The editor with the Markdown that is more than CommonMark: front matter at the top, footnotes, `==highlight==`,
/// GitHub's callouts and `[toc]`. Each is styled and nothing is hidden; code is left as it is.
@MainActor struct MoreMarkdownEditorTests {
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
                        backing: .buffered, defer: true)
  let scroll: NSScrollView
  let view: MarkdownTextView

  init() {
    _ = NSApplication.shared
    (scroll, view) = MarkdownTextView.scrollable(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    window.contentView = scroll
  }

  func at(_ word: String, _ occurrence: Int = 0) -> Int {
    let text = view.string as NSString
    var from = 0, found = NSNotFound
    for _ in 0...occurrence {
      found = text.range(of: word, options: .literal, range: NSRange(location: from, length: text.length - from)).location
      guard found != NSNotFound else { Issue.record("\(word.debugDescription) is not in the text"); return 0 }
      from = found + 1
    }
    return found
  }
  func font(_ at: Int) -> NSFont { view.textStorage!.attribute(.font, at: at, effectiveRange: nil) as! NSFont }
  func alpha(_ at: Int) -> CGFloat { (view.textStorage!.attribute(.foregroundColor, at: at, effectiveRange: nil) as! NSColor).alphaComponent }
  func isBold(_ at: Int) -> Bool { font(at).fontDescriptor.symbolicTraits.contains(.bold) }
  func isCode(_ at: Int) -> Bool {
    view.textStorage!.attribute(.writeMDCode, at: at, effectiveRange: nil) != nil
      || view.textStorage!.attribute(.writeMDCodeBlock, at: at, effectiveRange: nil) != nil
  }
  func attributes(_ at: Int) -> NSDictionary { view.textStorage!.attributes(at: at, effectiveRange: nil) as NSDictionary }
  /// A mark, dimmed as `#` and `*` are.
  func isMark(_ at: Int) -> Bool { abs(alpha(at) - 0.35) < 0.001 }

  // MARK: front matter

  @Test func frontMatterIsOneMutedBlockNotAHeadingOrARule() {
    let text = "---\ntitle: Hello world\ntags: [a, b]\n---\n\n# Body\n\nText.\n"
    view.load(text)
    for word in ["title", "tags", "[a, b]"] {
      #expect(isCode(at(word)), "\(word) is not in the block")
      #expect(font(at(word)).isFixedPitch, "\(word) is not in the code font")
      #expect(font(at(word)).pointSize < 16, "\(word) is set as a heading")
      #expect(alpha(at(word)) < 1 && alpha(at(word)) > 0.35, "\(word) is not muted")
      #expect(!isBold(at(word)))
    }
    // its two lines of dashes are the block's own, dimmed, and not a rule or a heading's underline
    #expect(isCode(0) && isMark(0))
    #expect(isCode(at("---", 1)) && isMark(at("---", 1)))
    let lines = MarkdownHighlighter.scan(text as NSString)
    #expect(lines[0].kind != .thematicBreak)
    #expect(lines[1].setextLevel == 0 && lines[2].setextLevel == 0)
    #expect(lines[3].kind != .setextUnderline(2))
    // what follows is Markdown again
    #expect(font(at("Body")).pointSize == 32)
    #expect(!isCode(at("Text")))

    // closed with `...` as YAML allows
    view.load("---\nkey: value\n...\n\nText\n")
    #expect(isCode(at("key")) && font(at("key")).pointSize < 16)
    #expect(!isCode(at("Text")))

    // only at the very start: further down the same lines are a rule and a heading, as they always were
    view.load("Intro\n\n---\ntitle: x\n---\n")
    #expect(!isCode(at("title")))
    #expect(font(at("title")).pointSize == 24)
    // and a `---` with nothing to close it is a rule
    view.load("---\n\nJust text: here\n")
    #expect(MarkdownHighlighter.scan(view.string as NSString)[0].kind == .thematicBreak)
    #expect(!isCode(at("Just")))
  }

  // MARK: footnotes

  @Test func footnoteMarksAreDimmedAndTheirNotesAreText() {
    let text = "A claim[^1] and another[^note].\n\n[^1]: The note text, https://example.com too.\n\n    More of the note.\n\n[^note]: Second.\n\n`[^1]` in code.\n"
    view.load(text)
    let reference = at("[^1]")
    #expect(isMark(reference) && isMark(reference + 1) && isMark(reference + 3), "the reference's marks")
    #expect(isMark(at("[^note]") + 1))
    // a definition's `[^1]:` is its mark, as a list's number is; its words are plain text, not a link's target
    let definition = at("[^1]:")
    for offset in 0..<5 { #expect(isMark(definition + offset), "definition mark \(offset)") }
    #expect(alpha(at("The note")) == 1)
    #expect(!isCode(at("The note")))
    // the indented paragraph after it belongs to the note: text, not code
    #expect(!isCode(at("More of")))
    #expect(alpha(at("More of")) == 1)
    #expect(isMark(at("[^note]:") + 1))
    // code is left alone
    let code = at("`[^1]`")
    #expect(isCode(code + 2) && !isMark(code + 2))
  }

  // MARK: highlight

  @Test func highlightIsMarkedAndItsMarksDimmed() {
    let text = "Some ==marked *words*== here, a == b, and `==code==`.\n\n```\n==block==\n```\n"
    view.load(text)
    let marked = at("marked")
    #expect(isMark(marked - 1) && isMark(marked - 2))
    #expect(isMark(at("== here")) && isMark(at("== here") + 1))
    #expect(!attributes(marked).isEqual(attributes(at("Some"))), "the highlighted words look like the rest")
    #expect(!attributes(at("words")).isEqual(attributes(at("here"))))
    // with spaces on both sides it is not a mark: a == b
    #expect(!isMark(at("== b")))
    #expect(attributes(at("== b") + 3).isEqual(attributes(at("Some"))))
    // code is left alone
    #expect(isCode(at("==code") + 2) && !isMark(at("==code")))
    #expect(isCode(at("==block")) && !isMark(at("==block")))
  }

  // MARK: callouts and [toc]

  @Test func aCalloutsMarkerLineIsDimmedLikeAHeadingsMark() {
    let text = "> [!NOTE]\n> Useful information.\n\n> [!warning]\n> Careful.\n\n> Plain quote\n> [!TIP]\n"
    view.load(text)
    for word in ["[!NOTE]", "[!warning]"] {
      let start = at(word)
      for offset in 0..<(word as NSString).length {
        #expect(isMark(start + offset), "\(word) letter \(offset) is not dimmed")
        #expect(isBold(start + offset), "\(word) letter \(offset) is not a heading mark's weight")
      }
    }
    #expect(alpha(at("Useful")) == 1)
    // only on a quote's first line
    #expect(!isMark(at("TIP")))
  }

  @Test func tocOnItsOwnLineIsDimmed() {
    view.load("[toc]\n\n# One\n\nSee [TOC] in a sentence.\n")
    for offset in 0..<5 { #expect(isMark(offset), "[toc] letter \(offset)") }
    #expect(!isMark(at("TOC")))
  }
}

/// Finding where front matter ends goes over the text once: a long text whose first line is a `---` that nothing closes,
/// with `...` in many lines, is not searched again from each of them.
struct FrontMatterSearchTests {
  @Test func anUnclosedFrontMatterInALongTextIsFoundQuickly() {
    let line = "Then we walked on... and on, for hours... until the hut.\n"
    let text = "---\n" + String(repeating: line, count: 40_000) as NSString
    let start = ProcessInfo.processInfo.systemUptime
    #expect(MarkdownHighlighter.frontMatterEnd(text) == nil)
    let took = ProcessInfo.processInfo.systemUptime - start
    #expect(took < 0.25, "the search took \(took) s")
    // and one that is closed at the end is found
    let closed = text.appending("...\n") as NSString
    #expect(MarkdownHighlighter.frontMatterEnd(closed) == closed.length - 4)
  }
}
