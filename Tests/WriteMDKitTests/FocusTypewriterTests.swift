import AppKit
import Foundation
import Testing
@testable import WriteMDKit
import WriteMDEditor

/// View > Focus Mode and View > Typewriter Mode, as a person uses them: chosen from the View menu, kept for the next
/// launch, followed by every window. Focus Mode is checked by what the editor draws (the text outside the caret's block
/// at about a third of its strength), Typewriter Mode by where the caret's line is in the pane after keys are pressed.
/// Everything is found through the menu and the window, so these compile on a build without the two modes, and fail
/// there. The windows are never put on screen; the settings are in a folder of the test's own.
@MainActor struct FocusTypewriterTests {
  let tests = OutlineTests()
  var controller: DocumentWindowController { tests.controller }
  var view: MarkdownTextView { tests.controller.textView }

  init() {
    try? tests.store.mutate(.correctionsEnabled(false))
    controller.window.setContentSize(NSSize(width: 900, height: 580))
  }

  static let blocks = """
    # Focus

    First paragraph, line one,
    and its second line.

    Second paragraph alone.

    - Item one
      wraps on here
    - Item two

    > Quote line one
    > Quote line two

    | Name | Size |
    | ---- | ---- |
    | Cat  | 4    |

    ```swift
    let x = 1
    let y = 2
    ```

    ## Heading two

    Last paragraph.

    """

  // MARK: the menu

  func item(_ title: String, in app: WriteMDApp? = nil) -> NSMenuItem? { tests.viewItem(title, in: app) }

  @Test func theViewMenuHasBothModesOffByDefaultWithTheirShortcuts() throws {
    let focus = try #require(item("Focus Mode"))
    let typewriter = try #require(item("Typewriter Mode"))
    #expect(focus.state == .off)
    #expect(typewriter.state == .off)
    #expect(focus.keyEquivalent == "j")
    #expect(focus.keyEquivalentModifierMask == [.command, .control])
    #expect(typewriter.keyEquivalent == "t")
    #expect(typewriter.keyEquivalentModifierMask == [.command, .control])
  }

  @Test func bothAreKeptForTheNextLaunchAndEveryWindowFollows() async throws {
    let other = tests.app.newWindow(visibly: false)
    other.window.setContentSize(NSSize(width: 900, height: 580))
    other.open(path: tests.file("other.md", Self.blocks))
    controller.open(path: tests.file("blocks.md", Self.blocks))
    await tests.settle(0.2)
    #expect(!isDimmed("Second paragraph", in: other))

    await tests.choose("Focus Mode")
    await tests.choose("Typewriter Mode")
    #expect(item("Focus Mode")?.state == .on)
    #expect(item("Typewriter Mode")?.state == .on)
    // the other window dims too: its caret is at the top, in the heading
    #expect(isDimmed("Second paragraph", in: other))

    // the next launch: a new app reading the same settings file
    let next = WriteMDApp(store: SettingsStore(fileURL: tests.store.fileURL))
    #expect(item("Focus Mode", in: next)?.state == .on)
    #expect(item("Typewriter Mode", in: next)?.state == .on)

    await tests.choose("Focus Mode")
    await tests.choose("Typewriter Mode")
    #expect(item("Focus Mode")?.state == .off)
    #expect(!isDimmed("Second paragraph", in: other))
    let after = WriteMDApp(store: SettingsStore(fileURL: tests.store.fileURL))
    #expect(item("Focus Mode", in: after)?.state == .off)
    #expect(item("Typewriter Mode", in: after)?.state == .off)
    other.window.close()
  }

  // MARK: focus, as drawn

  /// The strongest ink in the lines of `range`, as the editor draws them now: 0 for nothing, 1 for full strength.
  static func ink(_ range: NSRange, in controller: DocumentWindowController) -> CGFloat {
    let view = controller.textView
    controller.window.contentView?.layoutSubtreeIfNeeded()
    guard let layout = view.layoutManager, let container = view.textContainer else { return 0 }
    // a short text, laid out whole and the view sized to it, as before it is first drawn
    layout.ensureLayout(for: container)
    view.sizeToFit()
    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
      .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y).insetBy(dx: 0, dy: 2).integral
    guard let rep = view.bitmapImageRepForCachingDisplay(in: box) else { return 0 }
    view.cacheDisplay(in: box, to: rep)
    var strongest: CGFloat = 0
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide { strongest = max(strongest, rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) }
    }
    return strongest
  }

  /// The lines from the start of `words` to the end of its line.
  static func line(_ words: String, in controller: DocumentWindowController) -> NSRange {
    let text = controller.textView.string as NSString
    let start = text.range(of: words).location
    let line = text.lineRange(for: NSRange(location: start, length: 0))
    return NSRange(location: start, length: NSMaxRange(line) - start - 1)
  }

  /// Whether the line with `words` is drawn at about a third of what it is at full strength.
  func isDimmed(_ words: String, in controller: DocumentWindowController? = nil) -> Bool {
    let controller = controller ?? self.controller
    let range = Self.line(words, in: controller)
    let now = Self.ink(range, in: controller)
    return now < 0.6 * fullInk(words, in: controller)
  }

  /// The ink of the line with `words` at full strength: drawn with the caret in it.
  func fullInk(_ words: String, in controller: DocumentWindowController) -> CGFloat {
    let view = controller.textView
    let kept = view.selectedRange()
    let range = Self.line(words, in: controller)
    view.setSelectedRange(NSRange(location: range.location, length: 0))
    let full = Self.ink(range, in: controller)
    view.setSelectedRange(kept)
    return full
  }

  func caret(at words: String, offset: Int = 1) {
    let text = view.string as NSString
    view.setSelectedRange(NSRange(location: text.range(of: words).location + offset, length: 0))
  }

  @Test func onlyTheBlockWithTheCaretIsAtFullStrength() async throws {
    controller.open(path: tests.file("blocks.md", Self.blocks))
    await tests.choose("Focus Mode")
    // each block, with the caret in its first line or its last, and the lines that must be full and dimmed then
    let cases: [(caret: String, full: [String], dimmed: [String])] = [
      ("and its second", ["First paragraph", "and its second"], ["Second paragraph", "# Focus", "Item one"]),
      ("Second paragraph", ["Second paragraph"], ["First paragraph", "Item one"]),
      ("wraps on", ["Item one", "wraps on"], ["Item two", "Second paragraph"]),
      ("Item two", ["Item two"], ["Item one", "Quote line one"]),
      ("Quote line two", ["Quote line one", "Quote line two"], ["Item two", "| Name"]),
      ("| Cat", ["| Name", "| ----", "| Cat"], ["Quote line two", "let x"]),
      ("let y", ["```swift", "let x", "let y"], ["| Cat", "## Heading two"]),
      ("## Heading two", ["## Heading two"], ["Last paragraph", "let y"]),
      ("# Focus", ["# Focus"], ["First paragraph"]),
    ]
    for (at, full, dimmed) in cases {
      caret(at: at)
      for words in full {
        let ink = Self.ink(Self.line(words, in: controller), in: controller)
        #expect(ink > 0.85 * fullInk(words, in: controller), "\(words) with the caret in \(at)")
      }
      for words in dimmed {
        let ink = Self.ink(Self.line(words, in: controller), in: controller)
        let full = fullInk(words, in: controller)
        // about 35% of its colour; a code block's box stays behind its dimmed letters
        #expect(ink < 0.5 * full && ink > 0.2 * full, "\(words) with the caret in \(at): \(ink) of \(full)")
      }
    }
    // the fenced code block's closing fence is part of it
    caret(at: "let x")
    let text = view.string as NSString
    let close = NSRange(location: text.range(of: "let y = 2\n").location + 10, length: 3)
    #expect(Self.ink(close, in: controller) > 0.85 * fullInkOf(close))
  }

  func fullInkOf(_ range: NSRange) -> CGFloat {
    let kept = view.selectedRange()
    view.setSelectedRange(NSRange(location: range.location, length: 0))
    defer { view.setSelectedRange(kept) }
    return Self.ink(range, in: controller)
  }

  @Test func aSelectionOverSeveralBlocksKeepsThemAllAtFullStrength() async throws {
    controller.open(path: tests.file("blocks.md", Self.blocks))
    await tests.choose("Focus Mode")
    let text = view.string as NSString
    let from = text.range(of: "and its second").location + 4
    let to = text.range(of: "Item one").location + 3
    view.setSelectedRange(NSRange(location: from, length: to - from))
    for words in ["First paragraph", "and its second", "Second paragraph", "Item one", "wraps on"] {
      #expect(!isDimmed(words), "\(words)")
    }
    for words in ["# Focus", "Item two", "Quote line one"] { #expect(isDimmed(words), "\(words)") }
  }

  @Test func focusChangesNothingInTheTextNorItsUndoNorItsFile() async throws {
    let path = tests.file("blocks.md", Self.blocks)
    controller.open(path: path)
    await tests.settle(0.2)
    let styled = NSAttributedString(attributedString: view.textStorage!)
    let modified = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    await tests.choose("Focus Mode")
    for words in ["Second paragraph", "Item two", "let x", "## Heading two"] {
      caret(at: words)
      await tests.settle(0.05)
    }
    #expect(isDimmed("Quote line one"))
    await tests.settle(1.3)   // past the autosave's second
    #expect(view.textStorage!.isEqual(to: styled))
    #expect(view.undoManager?.canUndo != true)
    #expect(!controller.isDirty)
    #expect(try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date == modified)
  }

  @Test func typingInAFocusedBlockKeepsItsNewLinesAtFullStrength() async throws {
    controller.open(path: tests.file("blocks.md", Self.blocks))
    await tests.choose("Focus Mode")
    caret(at: "Second paragraph alone.", offset: 23)
    type(" More")
    press(.returnKey)
    type("A new paragraph")
    #expect(view.string.contains("Second paragraph alone. More\nA new paragraph"))
    #expect(!isDimmed("A new paragraph"))
    #expect(!isDimmed("Second paragraph alone. More"))
    press(.returnKey)
    press(.returnKey)
    type("Apart")
    #expect(!isDimmed("Apart"))
    #expect(isDimmed("A new paragraph"))
  }

  @Test func thePreviewIsNotDimmed() async throws {
    controller.window.setContentSize(NSSize(width: 1300, height: 580))
    controller.open(path: tests.file("blocks.md", Self.blocks))
    controller.toggleSplitView()
    await tests.settle(0.5)
    let preview = controller.preview.textView
    func previewInk(_ words: String) -> CGFloat {
      let text = preview.string as NSString
      let range = text.range(of: words)
      guard range.location != NSNotFound, let layout = preview.layoutManager, let container = preview.textContainer else { return 0 }
      let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
        .offsetBy(dx: preview.textContainerOrigin.x, dy: preview.textContainerOrigin.y).integral
      let rep = preview.bitmapImageRepForCachingDisplay(in: box)!
      preview.cacheDisplay(in: box, to: rep)
      var strongest: CGFloat = 0
      for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide { strongest = max(strongest, rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) } }
      return strongest
    }
    let before = previewInk("Second paragraph")
    await tests.choose("Focus Mode")
    caret(at: "Last paragraph")
    await tests.settle(0.3)
    #expect(isDimmed("Second paragraph"))
    #expect(previewInk("Second paragraph") > 0.9 * before)
    controller.toggleSplitView()
  }

  // MARK: keys

  enum Key { case returnKey, down, up, right }

  func press(_ key: Key) {
    let (character, code): (Int, UInt16) = switch key {
    case .returnKey: (0x0D, 36)
    case .down: (NSDownArrowFunctionKey, 125)
    case .up: (NSUpArrowFunctionKey, 126)
    case .right: (NSRightArrowFunctionKey, 124)
    }
    let characters = String(UnicodeScalar(UInt32(character))!)
    let flags: NSEvent.ModifierFlags = key == .returnKey ? [] : [.numericPad, .function]
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: characters,
                                 charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    view.keyDown(with: event)
    RunLoop.main.run(until: Date())
  }

  static let codes: [Character: UInt16] = ["j": 38, "k": 40, "G": 5, "g": 5, "i": 34, "n": 45, "w": 13, " ": 49, "x": 7]

  func type(_ keys: String) {
    for c in keys {
      let code: UInt16 = c == "\u{1B}" ? 53 : Self.codes[c] ?? 0
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: controller.window.windowNumber, context: nil, characters: String(c),
                                   charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: code)!
      view.keyDown(with: event)
      RunLoop.main.run(until: Date())
    }
  }

  // MARK: typewriter

  var clip: NSClipView { view.enclosingScrollView!.contentView }

  /// How far the middle of the caret's line is from the middle of the pane, in points.
  func caretOffCentre(at place: Int? = nil) -> CGFloat {
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let layout = view.layoutManager!
    let at = place ?? view.selectedRange().location, length = (view.string as NSString).length
    var line: NSRect
    if at >= length, length > 0, (view.string as NSString).character(at: length - 1) == 0x0A {
      layout.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1))
      line = layout.extraLineFragmentRect
    } else {
      let character = min(at, max(0, length - 1))
      layout.ensureLayout(forCharacterRange: NSRange(location: character, length: 1))
      line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: character), effectiveRange: nil)
    }
    let middle = line.midY + view.textContainerOrigin.y
    return middle - clip.bounds.midY
  }

  /// The caret's line is at the pane's middle: within a quarter of a line.
  func isCentred(_ note: String = "") -> Bool {
    let off = caretOffCentre()
    let ok = abs(off) <= 7
    if !ok { Issue.record("the caret's line is \(off) points from the middle \(note)") }
    return ok
  }

  func openLong() async {
    controller.open(path: tests.file("long.md", OutlineTests.long(12)))
    await tests.settle(0.2)
  }

  @Test func typingAndArrowsKeepTheCaretsLineInTheMiddle() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    let text = view.string as NSString
    view.setSelectedRange(NSRange(location: text.range(of: "Section 5").location, length: 0))
    type("x")
    #expect(isCentred("after a letter"))
    press(.down); press(.down); press(.down)
    #expect(isCentred("after three arrows down"))
    press(.up)
    #expect(isCentred("after an arrow up"))
    press(.returnKey)
    type("A new line")
    #expect(isCentred("after a return"))
  }

  @Test func theLastLineCanReachTheMiddle() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
    type("x")
    #expect(isCentred("at the end of the text"))
    press(.returnKey)
    #expect(isCentred("on the empty last line"))
  }

  @Test func vimMotionsKeepTheCaretsLineInTheMiddle() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    controller.toggleVim()
    defer { controller.toggleVim() }
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 4").location, length: 0))
    type("jjjj")
    #expect(isCentred("after j"))
    type("G")
    #expect(isCentred("after G"))
    type("kkk")
    #expect(isCentred("after k"))
  }

  @Test func theMouseScrollsFreelyAndTheNextKeyBringsTheCaretBack() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 6").location, length: 0))
    type("x")
    #expect(isCentred())
    // scrolled away, as the wheel or the trackpad does
    let away = NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 900)
    clip.scroll(to: away)
    view.enclosingScrollView!.reflectScrolledClipView(clip)
    await tests.settle(0.4)
    #expect(abs(clip.bounds.minY - away.y) < 0.5)
    type("y")
    #expect(isCentred("after the next key"))
  }

  @Test func findNextCentresTheMatch() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    view.setSelectedRange(NSRange(location: 0, length: 0))
    let find = controller.find
    find.performFind(.showFindInterface, for: view)
    controller.window.makeFirstResponder(find.panel.searchField)
    let field = try #require(controller.window.firstResponder as? NSTextView)
    field.selectAll(nil)
    field.insertText("Section 9", replacementRange: field.selectedRange())
    await tests.settle(0.3)
    find.performFind(.nextMatch, for: view)
    await tests.settle(0.3)
    // with the panel open the match is shown by its mark, the selection left where it was
    let match = try #require(find.currentRange)
    #expect(abs(caretOffCentre(at: match.location)) <= 7, "the match with the panel open")
    // with the panel closed, Find Next from the menu selects the match
    find.performFind(.hideFindInterface, for: view)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.scrollRangeToVisible(view.selectedRange())
    find.performFind(.nextMatch, for: view)
    await tests.settle(0.3)
    #expect(view.selectedRange() == match)
    #expect(isCentred("after Find Next from the menu"))
  }

  @Test func zoomedTextStaysInTheMiddleToo() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    tests.store.setTextZoom(150)
    await tests.settle(0.2)
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 7").location, length: 0))
    type("x")
    press(.down)
    #expect(isCentred("at 150%"))
    tests.store.setTextZoom(100)
  }

  @Test func inSplitViewThePreviewFollows() async throws {
    controller.window.setContentSize(NSSize(width: 1300, height: 580))
    await openLong()
    controller.toggleSplitView()
    await tests.settle(0.5)
    await tests.choose("Typewriter Mode")
    let previewClip = controller.preview.scrollView.contentView
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 8").location, length: 0))
    type("x")
    await tests.settle(0.2)
    #expect(isCentred())
    #expect(previewClip.bounds.minY > 200)
    controller.toggleSplitView()
  }

  @Test func withTypewriterOffNothingIsCentred() async throws {
    await openLong()
    let text = view.string as NSString
    view.setSelectedRange(NSRange(location: text.range(of: "Section 2").location, length: 0))
    view.scrollRangeToVisible(view.selectedRange())
    type("x")
    // as before: the caret is shown, not moved to the middle
    #expect(abs(caretOffCentre()) > 20)
  }
}
