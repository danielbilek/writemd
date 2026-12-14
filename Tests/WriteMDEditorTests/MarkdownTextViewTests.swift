import AppKit
import Testing
import VimMode
@testable import WriteMDEditor

/// The editor in a window nobody sees: the text is styled as it is loaded and as it is typed, with vim on and off.
@MainActor struct MarkdownTextViewTests {
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
                        backing: .buffered, defer: true)
  let scroll: NSScrollView
  let view: MarkdownTextView

  init() {
    _ = NSApplication.shared
    (scroll, view) = MarkdownTextView.scrollable(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    window.contentView = scroll
    window.makeFirstResponder(view)
  }

  static let codes: [Character: UInt16] = ["d": 2, "w": 13, "x": 7, "i": 34, "u": 32, "j": 38, "A": 0, "o": 31, "G": 5]

  func type(_ keys: String) {
    for c in keys {
      let code: UInt16 = c == "\u{1B}" ? 53 : Self.codes[c] ?? 0
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: String(c),
                                   charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: code)!
      view.keyDown(with: event)
      RunLoop.current.run(until: Date())
    }
  }

  func font(_ at: Int) -> NSFont { view.textStorage!.attribute(.font, at: at, effectiveRange: nil) as! NSFont }
  func color(_ at: Int) -> NSColor { view.textStorage!.attribute(.foregroundColor, at: at, effectiveRange: nil) as! NSColor }
  func isBold(_ at: Int) -> Bool { font(at).fontDescriptor.symbolicTraits.contains(.bold) }
  func isItalic(_ at: Int) -> Bool { font(at).fontDescriptor.symbolicTraits.contains(.italic) }
  /// Inline code, or a line of a code block.
  func isCode(_ at: Int) -> Bool {
    view.textStorage!.attribute(.writeMDCode, at: at, effectiveRange: nil) != nil
      || view.textStorage!.attribute(.writeMDCodeBlock, at: at, effectiveRange: nil) != nil
  }

  @Test func aLoadedTextIsStyledAndNothingIsHidden() {
    let text = "# Title\n\nSome **bold** and *it* and `code`.\n"
    view.load(text)
    #expect(view.string == text)
    // the heading: twice the size, bold, its mark dimmed but there
    #expect(font(2).pointSize == 32)
    #expect(isBold(2))
    #expect(font(0).pointSize == 32)
    #expect(abs(color(0).alphaComponent - 0.35) < 0.001)
    #expect(color(2).alphaComponent == 1)
    // the body
    #expect(font(9).pointSize == 16)
    #expect(!isBold(9))
    let bold = (text as NSString).range(of: "bold").location
    #expect(isBold(bold))
    #expect(abs(color(bold - 1).alphaComponent - 0.35) < 0.001)
    #expect(font(bold - 1).pointSize == 16)
    let it = (text as NSString).range(of: "it*").location
    #expect(isItalic(it))
    let code = (text as NSString).range(of: "code").location
    #expect(isCode(code))
    #expect(isCode(code - 1))
    #expect(abs(font(code).pointSize - 14.4) < 0.001)
    #expect(font(code).isFixedPitch)
  }

  @Test func linksTakeTheAccentAndTheirTargetIsFainter() {
    let text = "a [link](https://x.y) b"
    view.load(text)
    let accent = view.theme.accent
    let l = (text as NSString).range(of: "link").location
    #expect(color(l).isClose(to: accent))
    let u = (text as NSString).range(of: "https").location
    #expect(color(u).isClose(to: accent.withAlphaComponent(0.7)))
    #expect(color(0).isClose(to: view.theme.text))
  }

  @Test func theLineIsAsTallAsTheAppMadeIt() {
    view.load("body\n# Big\n## Mid\n")
    func height(_ at: Int) -> CGFloat {
      (view.textStorage!.attribute(.paragraphStyle, at: at, effectiveRange: nil) as! NSParagraphStyle).minimumLineHeight
    }
    #expect(height(0) == 28)        // 16 × 1.75
    #expect(height(6) == 42)        // 32 × 1.3, rounded
    #expect(height(12) == 42)       // 24 × 1.75
  }

  @Test func typingRestylesTheLine() {
    view.load("plain\n")
    #expect(!isBold(1))
    view.insertText("# ", replacementRange: NSRange(location: 0, length: 0))
    #expect(view.string == "# plain\n")
    #expect(font(3).pointSize == 32)
    view.insertText("", replacementRange: NSRange(location: 0, length: 2))
    #expect(font(1).pointSize == 16)
  }

  @Test func openingACodeBlockRestylesWhatFollowsIt() {
    view.load("a\n\n*b*\n\nc\n")
    let b = 4
    #expect(isItalic(b))
    #expect(!isCode(b))
    view.insertText("```\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(isCode(b + 4))
    #expect(!isItalic(b + 4))
    #expect(isCode((view.string as NSString).range(of: "c\n").location))
    // and closing it gives the text after it its own look back
    let end = (view.string as NSString).range(of: "\nc\n").location
    view.insertText("```\n", replacementRange: NSRange(location: end, length: 0))
    #expect(!isCode((view.string as NSString).range(of: "c\n", options: .backwards).location))
    #expect(isCode(b + 4))
  }

  @Test func vimEditsAreStyledToo() {
    view.load("word **bold** rest\n")
    view.attachVim()
    view.setSelectedRange(NSRange(location: 0, length: 0))
    type("dw")
    #expect(view.string == "**bold** rest\n")
    #expect(isBold(3))
    #expect(!isBold(10))
    type("u")
    #expect(view.string == "word **bold** rest\n")
    #expect(isBold(8))
    #expect(!isBold(1))
    type("A")
    view.insertText(" *x*", replacementRange: view.selectedRange())
    type("\u{1B}")
    #expect(view.string == "word **bold** rest *x*\n")
    #expect(isItalic((view.string as NSString).range(of: "x").location))
  }

  @Test func typingInTheMiddleKeepsTheCaretAndTheViewWhereTheyAre() {
    view.load(String(repeating: "A line of text to make the page long.\n\n", count: 200))
    view.setSelectedRange(NSRange(location: 10, length: 0))
    view.insertText("x", replacementRange: view.selectedRange())
    #expect(view.selectedRange() == NSRange(location: 11, length: 0))
    view.setSelectedRange(NSRange(location: 20, length: 0))
    view.insertText("y", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(view.selectedRange() == NSRange(location: 21, length: 0))
    view.setSelectedRange(NSRange(location: 30, length: 0))
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
    view.keyDown(with: key)
    #expect(view.selectedRange() == NSRange(location: 31, length: 0))
    #expect(view.visibleRect.minY < 100)
  }

  func typeReturn(at location: Int? = nil) {
    if let location { view.setSelectedRange(NSRange(location: location, length: 0)) }
    view.insertNewline(nil)
  }

  @Test func returnContinuesAListAndAQuote() {
    view.load("- one")
    typeReturn(at: 5)
    #expect(view.string == "- one\n- ")
    view.load("3. three\n4. four\n5. five")
    typeReturn(at: 8)
    #expect(view.string == "3. three\n4. \n5. four\n6. five")   // the items after it are counted on
    #expect(view.selectedRange().location == 12)
    view.load("- [x] done")
    typeReturn(at: 10)
    #expect(view.string == "- [x] done\n- [ ] ")
    view.load("> quoted")
    typeReturn(at: 8)
    #expect(view.string == "> quoted\n> ")
    view.load("> - in a quote")
    typeReturn(at: 14)
    #expect(view.string == "> - in a quote\n> - ")
    view.load("  * nested")
    typeReturn(at: 10)
    #expect(view.string == "  * nested\n  * ")
  }

  @Test func returnInAnEmptyItemEndsTheList() {
    view.load("- one\n- ")
    typeReturn(at: 8)
    #expect(view.string == "- one\n")
    view.load("> quoted\n> ")
    typeReturn(at: 11)
    #expect(view.string == "> quoted\n")
  }

  @Test func returnElsewhereIsAPlainReturn() {
    view.load("plain")
    typeReturn(at: 5)
    #expect(view.string == "plain\n")
    view.load("```\n- code")
    typeReturn(at: 10)
    #expect(view.string == "```\n- code\n")
    view.load("- item")
    typeReturn(at: 0)
    #expect(view.string == "\n- item")
  }

  @Test func backspaceAfterAMarkTakesTheMark() {
    view.load("- item")
    view.setSelectedRange(NSRange(location: 2, length: 0))
    view.deleteBackward(nil)
    #expect(view.string == "item")
    view.load("> - item")
    view.setSelectedRange(NSRange(location: 4, length: 0))
    view.deleteBackward(nil)
    #expect(view.string == "> item")
    view.load("> quote")
    view.setSelectedRange(NSRange(location: 2, length: 0))
    view.deleteBackward(nil)
    #expect(view.string == "quote")
    view.load("- item")
    view.setSelectedRange(NSRange(location: 4, length: 0))
    view.deleteBackward(nil)
    #expect(view.string == "- iem")
  }

  func headIndent(at index: Int) -> CGFloat {
    (view.textStorage!.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? -1
  }

  @Test func aLongListItemOrQuoteGoesOnUnderItsText() {
    view.load("plain text\n- an item\n> a quote\n1. numbered\n# Heading\n")
    let text = view.string as NSString
    #expect(headIndent(at: 0) == 0)
    let item = headIndent(at: text.range(of: "- an").location)
    let quote = headIndent(at: text.range(of: "> a").location)
    let numbered = headIndent(at: text.range(of: "1. n").location)
    #expect(item > 5 && item < 20)       // as wide as "- " in the text's own font
    #expect(quote > 5 && quote < 24)
    #expect(numbered > item)
    #expect(headIndent(at: text.range(of: "# H").location) == 0)
    // the first line stays where it was
    let style = view.textStorage!.attribute(.paragraphStyle, at: text.range(of: "- an").location, effectiveRange: nil) as! NSParagraphStyle
    #expect(style.firstLineHeadIndent == 0)
  }

  @Test func aCodeBlockIsOneBlockFromFenceToFence() {
    view.load("before\n```swift\nlet a = 1\n\nlet b = 2\n```\nafter `inline` text\n")
    let text = view.string as NSString
    let storage = view.textStorage!
    let start = text.range(of: "```swift").location
    var block = NSRange()
    #expect(storage.attribute(.writeMDCodeBlock, at: start, longestEffectiveRange: &block, in: NSRange(location: 0, length: storage.length)) != nil)
    #expect(block.location == start)
    #expect(NSMaxRange(block) == text.range(of: "after").location)   // the empty line in it and the last line's break too
    // the language's name is in the code's letters, as the rest of the block
    let name = storage.attribute(.font, at: text.range(of: "swift").location, effectiveRange: nil) as! NSFont
    #expect(name.isFixedPitch)
    // no small boxes inside the block; inline code keeps its own
    #expect(storage.attribute(.writeMDCode, at: text.range(of: "let a").location, effectiveRange: nil) == nil)
    #expect(storage.attribute(.writeMDCode, at: text.range(of: "inline").location, effectiveRange: nil) != nil)
    #expect(storage.attribute(.writeMDCodeBlock, at: 0, effectiveRange: nil) == nil)
    #expect(storage.attribute(.writeMDCodeBlock, at: text.range(of: "inline").location, effectiveRange: nil) == nil)
  }

  @Test func codeAndWebAddressesAreNotForTheSpellingCheck() {
    view.load("See [the site](https://writemd.app) and https://example.com with `somecode` here\n```\nblockcode\n```\n")
    let text = view.string as NSString
    #expect(view.isSpellChecked(text.range(of: "the site")))
    #expect(view.isSpellChecked(text.range(of: "here")))
    #expect(!view.isSpellChecked(text.range(of: "writemd")))
    #expect(!view.isSpellChecked(text.range(of: "example")))
    #expect(!view.isSpellChecked(text.range(of: "somecode")))
    #expect(!view.isSpellChecked(text.range(of: "blockcode")))
  }

  @Test func headingsLinksAndMarksTakeTheColoursChosenForThem() {
    func color(_ needle: String) -> NSColor {
      view.textStorage!.attribute(.foregroundColor, at: (view.string as NSString).range(of: needle).location, effectiveRange: nil) as! NSColor
    }
    view.load("# Title\n\nplain **bold** and [site](https://a.example)\n")
    // none chosen: a heading is the text's colour, a link the accent's, a mark the text's faded
    #expect(color("Title") == view.theme.text)
    #expect(color("site") == view.theme.accent)
    #expect(color("# ").alphaComponent < 0.4)
    var theme = view.theme
    theme.heading = .systemRed; theme.link = .systemGreen; theme.mark = .systemBlue; theme.cursor = .systemYellow
    view.theme = theme
    #expect(color("Title") == .systemRed)
    #expect(color("site") == .systemGreen)
    #expect(color("# ") == .systemBlue)             // a heading's mark is a mark first
    #expect(color("**") == .systemBlue)
    #expect(color("plain") == view.theme.text)
    #expect(color("bold") == view.theme.text)
    #expect(color("https")  != NSColor.systemBlue)  // an address is a link, fainter, not a mark
    #expect(view.blockCursorColor == .systemYellow)
    #expect(view.barCursorColor == .systemYellow)
  }

  @Test func aNarrowPaneGivesItsSidesToTheText() {
    // 42 on each side from 400 up, 20 under it
    #expect(MarkdownTextView.column(contentWidth: 720, available: 900) == (636, 132))
    #expect(MarkdownTextView.column(contentWidth: 720, available: 400) == (316, 42))
    #expect(MarkdownTextView.column(contentWidth: 720, available: 399) == (359, 20))
    #expect(MarkdownTextView.column(contentWidth: 720, available: 250) == (210, 20))
    #expect(MarkdownTextView.column(contentWidth: 480, available: 900) == (396, 252))
  }

  @Test func theColumnIsCentredAndNoWiderThanTheContentWidth() {
    view.load("text")
    // 900 wide, content width 720: a column of 720 less the padding of 42 on each side, in the middle
    #expect(view.textContainer!.size.width == 636)
    #expect(view.textContainerOrigin.x == 132)
    #expect(view.textContainerOrigin.y == 24)
    scroll.frame.size.width = 500
    scroll.tile()
    view.setFrameSize(NSSize(width: scroll.contentSize.width, height: view.frame.height))
    #expect(view.textContainer!.size.width == scroll.contentSize.width - 84)
    #expect(view.textContainerOrigin.x == 42)
  }

  @Test func aThemeChangeRestylesEverything() {
    view.load("# T\n\nbody\n")
    var theme = view.theme
    theme.fontSize = 20
    theme.lineHeight = 1.5
    view.theme = theme
    #expect(font(2).pointSize == 40)
    #expect(font(6).pointSize == 20)
    #expect((view.textStorage!.attribute(.paragraphStyle, at: 6, effectiveRange: nil) as! NSParagraphStyle).minimumLineHeight == 30)
  }

  @Test func aLongTextStaysQuickToTypeIn() {
    let paragraph = "Some *text* with **marks**, a [link](https://x.y) and `code` in it, as long as a line of a note.\n\n"
    view.load(String(repeating: paragraph, count: 3000))   // about 300,000 characters
    let end = (view.string as NSString).length
    let clock = ContinuousClock()
    let took = clock.measure {
      for _ in 0..<50 { view.insertText("x", replacementRange: NSRange(location: end - 2, length: 0)) }
    }
    // a key should cost a few milliseconds, not a pass over the whole text's styles
    #expect(took < .milliseconds(1500), "50 keys at the end of 300,000 characters took \(took)")
  }
}

extension NSColor {
  func isClose(to other: NSColor) -> Bool {
    guard let a = usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) < 0.01 && abs(a.greenComponent - b.greenComponent) < 0.01
      && abs(a.blueComponent - b.blueComponent) < 0.01 && abs(a.alphaComponent - b.alphaComponent) < 0.01
  }
}
