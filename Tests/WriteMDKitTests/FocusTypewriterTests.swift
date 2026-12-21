import AppKit
import Foundation
import Testing
@testable import WriteMDKit
import WriteMDEditor
import VimMode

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

  enum Key { case returnKey, down, up, right, pageDown, end }

  func press(_ key: Key) {
    let (character, code): (Int, UInt16) = switch key {
    case .returnKey: (0x0D, 36)
    case .down: (NSDownArrowFunctionKey, 125)
    case .up: (NSUpArrowFunctionKey, 126)
    case .right: (NSRightArrowFunctionKey, 124)
    case .pageDown: (NSPageDownFunctionKey, 121)
    case .end: (NSEndFunctionKey, 119)
    }
    let characters = String(UnicodeScalar(UInt32(character))!)
    let flags: NSEvent.ModifierFlags = switch key {
    case .returnKey: []
    case .pageDown, .end: [.function]
    default: [.numericPad, .function]
    }
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: characters,
                                 charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    view.keyDown(with: event)
    RunLoop.main.run(until: Date())
  }

  static let codes: [Character: UInt16] = ["j": 38, "k": 40, "G": 5, "g": 5, "i": 34, "n": 45, "w": 13, " ": 49, "x": 7, "z": 6, "t": 17]

  /// Control and a letter, as Vim's <C-e> and <C-y>.
  func control(_ letter: Character, code: UInt16) {
    let raw = String(UnicodeScalar(UInt8(letter.asciiValue! - 96)))
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control], timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: raw,
                                 charactersIgnoringModifiers: String(letter), isARepeat: false, keyCode: code)!
    view.keyDown(with: event)
    RunLoop.main.run(until: Date())
  }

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

  // MARK: after the review

  @Test func keysThatOnlyScrollAreLeftToScroll() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 4").location, length: 0))
    type("x")
    #expect(isCentred())
    let caret = view.selectedRange()
    // Page Down scrolls the text and leaves the caret where it is: the text stays where it put it
    let before = clip.bounds.minY
    press(.pageDown)
    await tests.settle(0.3)
    #expect(view.selectedRange() == caret)
    #expect(clip.bounds.minY > before + 200, "Page Down scrolled \(clip.bounds.minY - before)")
    // a letter brings the caret back
    type("y")
    #expect(isCentred("after a letter"))
    // Vim's zt puts the cursor's line at the top, and <C-e> scrolls a line: both stay so
    controller.toggleVim()
    defer { controller.toggleVim() }
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 6").location, length: 0))
    type("j")
    #expect(isCentred("after j"))
    type("zt")
    await tests.settle(0.2)
    #expect(caretOffCentre() < -100, "zt left the caret's line \(caretOffCentre()) from the middle")
    let top = clip.bounds.minY
    control("e", code: 14)
    await tests.settle(0.2)
    #expect(clip.bounds.minY > top + 5, "<C-e> scrolled \(clip.bounds.minY - top)")
  }

  /// Every place the pane is scrolled to while `body` runs.
  func scrolls(during body: () -> Void) -> [CGFloat] {
    var seen: [CGFloat] = []
    clip.postsBoundsChangedNotifications = true
    let observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [clip] _ in
      MainActor.assumeIsolated { seen.append(clip.bounds.minY) }
    }
    body()
    NotificationCenter.default.removeObserver(observer)
    return seen
  }

  @Test func vimsJumpsGoStraightToTheMiddle() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    controller.toggleVim()
    defer { controller.toggleVim() }
    view.setSelectedRange(NSRange(location: 0, length: 0))
    await tests.settle(0.1)
    // G from the top and again after gg: one move, to the middle, not to the pane's foot first. (gg's place is the
    // top whichever way it goes, and AppKit moves the pane as it lays the text out, so it is not counted.)
    for keys in ["G", "gg", "G"] {
      let seen = scrolls { type(keys) }
      guard keys == "G" else { continue }
      #expect(isCentred("after G"))
      let final = clip.bounds.minY
      #expect(seen.allSatisfy { abs($0 - final) < 1 }, "G scrolled through \(seen) to \(final)")
    }
  }

  /// Vim's command line takes a line's height from the foot of the pane as it opens, and gives it back as it closes:
  /// the caret's line is in the middle of the pane that is left, straight away, not only after the next key.
  @Test func vimsCommandLineKeepsTheCaretsLineInTheMiddleAsItOpensAndCloses() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    controller.toggleVim()
    defer { controller.toggleVim() }
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 5").location, length: 0))
    type("jj")
    #expect(abs(caretOffCentre()) <= 1, "before the command line opens")
    let height = clip.bounds.height
    type(":")
    await tests.settle(0.1)
    #expect(controller.vimBarForTests.isPromptOpen)
    #expect(clip.bounds.height < height - 10, "the command line takes room from the pane")
    #expect(abs(caretOffCentre()) <= 1, "the caret's line is \(caretOffCentre()) points from the middle with the command line open")
    // Escape in the command line closes it
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: controller.window.windowNumber, context: nil, characters: "\u{1B}",
                                  charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
    (controller.window.firstResponder as? NSResponder)?.keyDown(with: escape)
    await tests.settle(0.1)
    #expect(!controller.vimBarForTests.isPromptOpen)
    #expect(abs(clip.bounds.height - height) < 0.5)
    #expect(abs(caretOffCentre()) <= 1, "the caret's line is \(caretOffCentre()) points from the middle once the command line closed")

    // scrolled away with the mouse, the pane stays where it was scrolled to when the command line opens
    let away = NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 600)
    clip.scroll(to: away)
    view.enclosingScrollView!.reflectScrolledClipView(clip)
    await tests.settle(0.2)
    type(":")
    await tests.settle(0.1)
    #expect(controller.vimBarForTests.isPromptOpen)
    #expect(abs(clip.bounds.minY - away.y) < 0.5, "the pane moved from \(away.y) to \(clip.bounds.minY)")
    (controller.window.firstResponder as? NSResponder)?.keyDown(with: escape)
    await tests.settle(0.1)
  }

  @Test func theCurrentMatchStaysReadableInADimmedBlock() async throws {
    controller.open(path: tests.file("blocks.md", Self.blocks))
    let find = controller.find
    caret(at: "# Focus")
    find.performFind(.showFindInterface, for: view)
    controller.window.makeFirstResponder(find.panel.searchField)
    let field = try #require(controller.window.firstResponder as? NSTextView)
    field.selectAll(nil)
    field.insertText("Quote line two", replacementRange: field.selectedRange())
    await tests.settle(0.3)
    let match = try #require(find.currentRange)
    func picture() -> NSBitmapImageRep {
      _ = Self.ink(match, in: controller)
      let layout = view.layoutManager!
      let box = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: match, actualCharacterRange: nil), in: view.textContainer!)
        .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y).integral
      let rep = view.bitmapImageRepForCachingDisplay(in: box)!
      view.cacheDisplay(in: box, to: rep)
      return rep
    }
    let plain = picture()
    await tests.choose("Focus Mode")
    #expect(isDimmed("Quote line one"))
    let focused = picture()
    var largest: CGFloat = 0
    for y in 0..<plain.pixelsHigh {
      for x in 0..<plain.pixelsWide {
        guard let a = plain.colorAt(x: x, y: y), let b = focused.colorAt(x: x, y: y) else { continue }
        largest = max(largest, abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
      }
    }
    #expect(largest < 0.05, "the current match differs by \(largest) with Focus Mode on")
    find.performFind(.hideFindInterface, for: view)
  }

  @Test func aSetextHeadingIsABlockOfItsOwn() async throws {
    controller.open(path: tests.file("setext.md", "Intro line\n\nTitle of it\n===========\nBody right under it\nand on\n\nLast\n"))
    await tests.choose("Focus Mode")
    caret(at: "Body right")
    #expect(isDimmed("Title of it"))
    #expect(isDimmed("======"))
    #expect(!isDimmed("and on"))
    caret(at: "Title of it")
    #expect(!isDimmed("======"))
    #expect(isDimmed("Body right"))
  }

  @Test func inSplitViewThePreviewReachesItsEndWithTheEditorsText() async throws {
    controller.window.setContentSize(NSSize(width: 1300, height: 900))
    await openLong()
    controller.toggleSplitView()
    await tests.settle(0.5)
    await tests.choose("Typewriter Mode")
    await tests.settle(0.2)
    let previewScroll = controller.preview.scrollView
    // the editor scrolled to where its text would end without the room Typewriter Mode adds under it
    let extra = max(0, (clip.bounds.height / 2).rounded(.up) - 200)
    #expect(extra > 100)
    let y = view.bounds.height - extra - clip.bounds.height
    clip.scroll(to: NSPoint(x: 0, y: y))
    view.enclosingScrollView!.reflectScrolledClipView(clip)
    await tests.settle(0.3)
    let previewEnd = (previewScroll.documentView?.frame.height ?? 0) - previewScroll.contentView.bounds.height
    #expect(abs(previewScroll.contentView.bounds.minY - previewEnd) < 2, "the preview is at \(previewScroll.contentView.bounds.minY) of \(previewEnd)")
    controller.toggleSplitView()
  }

  @Test func pasteAndAnAgentsEditKeepTheCaretsLineInTheMiddle() async throws {
    // a clipboard of this test's own: a named pasteboard is the whole Mac's, so a name shared with other test runs
    // makes one clipboard of them all. Let go at the end, as a named pasteboard stays the Mac's until it is released
    let clipboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    let kept = VimTextView.pasteboard
    VimTextView.pasteboard = clipboard
    defer {
      VimTextView.pasteboard = kept
      clipboard.releaseGlobally()
    }
    await openLong()
    await tests.choose("Typewriter Mode")
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 5").location, length: 0))
    type("x")
    #expect(isCentred())
    clipboard.clearContents()
    clipboard.setString(String(repeating: "Pasted words on a line of their own.\n", count: 12), forType: .string)
    view.paste(nil)
    await tests.settle(0.3)
    #expect(isCentred("after a paste"))
    // an agent puts lines in above the caret, as the agent's edit_document does
    view.replaceExternally(NSRange(location: 0, length: 0), with: String(repeating: "A line from an agent.\n", count: 15))
    await tests.settle(0.3)
    #expect(isCentred("after an agent's edit"))
  }

  @Test func findNextKeepsTheMatchClearOfThePanel() async throws {
    controller.window.setContentSize(NSSize(width: 900, height: 400))
    await openLong()
    tests.store.setTextZoom(300)
    await tests.settle(0.2)
    await tests.choose("Typewriter Mode")
    view.setSelectedRange(NSRange(location: 0, length: 0))
    let find = controller.find
    find.performFind(.showReplaceInterface, for: view)
    controller.window.makeFirstResponder(find.panel.searchField)
    let field = try #require(controller.window.firstResponder as? NSTextView)
    field.selectAll(nil)
    field.insertText("Section 9", replacementRange: field.selectedRange())
    await tests.settle(0.3)
    let match = try #require(find.currentRange)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let layout = view.layoutManager!
    let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: match.location), effectiveRange: nil)
      .offsetBy(dx: 0, dy: view.textContainerOrigin.y)
    let panelBottom = view.convert(find.panel.convert(find.panel.bounds, to: nil), from: nil).maxY
    #expect(line.minY >= panelBottom, "the match's line starts at \(line.minY), the panel ends at \(panelBottom)")
    find.performFind(.hideFindInterface, for: view)
    tests.store.setTextZoom(100)
  }

  // MARK: a jump without a key

  /// `text`'s whole text laid out and its view sized to it, as it is once it has been scrolled through: until then the
  /// layout guesses the place and the height of what it has not laid out yet.
  static func layOutWhole(_ text: NSTextView) {
    guard let layout = text.layoutManager, let container = text.textContainer else { return }
    layout.ensureLayout(for: container)
    text.sizeToFit()
  }

  /// Whether the line `character` is on is within 40 points of the top of the editor's pane.
  func nearTop(_ character: Int) -> Bool {
    let top = tests.fromTop(character)
    let ok = top >= 0 && top <= 40
    if !ok { Issue.record("the heading is \(top) points from the top") }
    return ok
  }

  /// Whether the line `character` is on is shown in the upper half of the editor's pane.
  func shownAboveTheMiddle(_ character: Int) -> Bool {
    let top = tests.fromTop(character)
    let ok = top >= 0 && top < clip.bounds.height / 2
    if !ok { Issue.record("the heading is \(top) points from the top of the pane") }
    return ok
  }

  /// A long text with a heading on its very first line, and one a few lines under it.
  static let fromTheStart = "# Title\n\nAn intro line.\n\n## Near the top\n\n" + OutlineTests.long(12)

  @Test func anOutlineClickBringsTheHeadingToTheMiddleInTypewriterMode() async throws {
    controller.open(path: tests.file("from-the-start.md", Self.fromTheStart))
    await tests.settle(0.2)
    await tests.choose("Typewriter Mode")
    await tests.showOutline()
    controller.window.makeFirstResponder(nil)
    let text = view.string as NSString
    let title = text.range(of: "# Title").location + 2, near = text.range(of: "## Near the top").location + 3
    // the middle of the text
    await tests.click(row: 8)
    #expect(view.selectedRange() == NSRange(location: tests.section(7).title, length: 0))
    #expect(controller.window.firstResponder === view)
    #expect(isCentred("after a click on Section 7"))
    #expect(tests.marked == 8)
    // the next key does not move the text again
    let before = clip.bounds.minY
    press(.right)
    #expect(abs(clip.bounds.minY - before) < 1, "the key after the click moved the pane by \(clip.bounds.minY - before)")
    // the last heading: the room Typewriter Mode keeps under the text lets its line reach the middle
    await tests.click(row: 13)
    #expect(view.selectedRange() == NSRange(location: tests.section(12).title, length: 0))
    #expect(isCentred("after a click on Section 12"))
    #expect(tests.marked == 13)
    // near the very start there is not half a pane of text above the heading: the pane stays at its top and the heading
    // as high as it is in the text
    await tests.click(row: 1)
    #expect(view.selectedRange() == NSRange(location: near, length: 0))
    #expect(clip.bounds.minY == 0, "the pane is scrolled to \(clip.bounds.minY)")
    #expect(shownAboveTheMiddle(near))
    // the first line of all
    await tests.click(row: 0)
    #expect(view.selectedRange() == NSRange(location: title, length: 0))
    #expect(clip.bounds.minY == 0, "the pane is scrolled to \(clip.bounds.minY)")
    #expect(nearTop(title))
    #expect(tests.marked == 0)
    await tests.choose("Typewriter Mode")
    #expect(tests.app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
  }

  /// Off, a click puts the heading near the top of the pane, as it always did; on, in the middle; off again, near the
  /// top again.
  @Test func withTypewriterModeOffAClickPutsTheHeadingNearTheTopOnItPutsItInTheMiddle() async throws {
    await openLong()
    await tests.showOutline()
    controller.window.makeFirstResponder(nil)
    await tests.click(row: 6)
    #expect(view.selectedRange() == NSRange(location: tests.section(7).title, length: 0))
    #expect(nearTop(tests.section(7).line))
    await tests.choose("Typewriter Mode")
    await tests.click(row: 2)
    #expect(view.selectedRange().location == tests.section(3).title)
    #expect(isCentred("after a click on Section 3"))
    await tests.choose("Typewriter Mode")
    #expect(item("Typewriter Mode")?.state == .off)
    await tests.click(row: 8)
    #expect(view.selectedRange() == NSRange(location: tests.section(9).title, length: 0))
    #expect(nearTop(tests.section(9).line))
  }

  /// Side by side, the click centres the editor's pane and the preview follows it, as it follows every scroll of it.
  @Test func inSplitViewAnOutlineClickCentresTheEditorAndThePreviewFollows() async throws {
    controller.window.setContentSize(NSSize(width: 1300, height: 580))
    await openLong()
    controller.toggleSplitView()
    await tests.choose("Typewriter Mode")
    await tests.showOutline()
    await tests.settle(0.3)
    // both texts laid out whole, so that their lengths are known to the last line, and a turn of the app after it
    Self.layOutWhole(view)
    Self.layOutWhole(controller.preview.textView)
    await tests.settle(0.1)
    await tests.click(row: 6)
    #expect(view.selectedRange().location == tests.section(7).title)
    #expect(isCentred("after a click on Section 7"))
    await tests.settle(0.3)
    // as far down its own length as the editor is; the room Typewriter Mode adds under the text is left out of that
    let previewScroll = controller.preview.scrollView, previewClip = previewScroll.contentView
    let editorRoom = view.bounds.height - clip.bounds.height - view.typewriterRoom
    let previewRoom = (previewScroll.documentView?.frame.height ?? 0) - previewClip.bounds.height
    #expect(editorRoom > 1000 && previewRoom > 1000, "the editor has \(editorRoom) points to scroll, the preview \(previewRoom)")
    let from = clip.bounds.minY / editorRoom, to = previewClip.bounds.minY / previewRoom
    #expect(abs(from - to) < 0.01, "the editor is \(from) of the way down, the preview \(to)")
    controller.toggleSplitView()
    await tests.choose("Typewriter Mode")
  }

  /// In the preview alone there is no caret to keep in the middle: with Typewriter Mode on, a click scrolls the
  /// preview to the heading as it does with it off. It did so before the fix too: this guards that it goes on so.
  @Test func inThePreviewAloneAClickScrollsThePreviewWithTypewriterModeOnToo() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    controller.togglePreview()
    await tests.showOutline()
    await tests.settle(0.3)
    await tests.click(row: 6)
    let preview = controller.preview
    #expect(controller.window.firstResponder === preview.textView)
    let heading = tests.fromTop((preview.textView.string as NSString).range(of: "Section 7").location, in: preview.textView)
    #expect(heading >= 0 && heading <= 40, "the heading is \(heading) points from the top")
    #expect(tests.marked == 6)
    controller.togglePreview()
    await tests.choose("Typewriter Mode")
  }

  /// Edit > Find > Jump to Selection (⌘J) with Typewriter Mode on, the pane scrolled away from the caret by hand: the
  /// caret's line goes to the middle. That is AppKit's own centring of the selection, which needs nothing from the
  /// mode, so this passed before the fix too: it guards that a jump without a key keeps centring.
  @Test func jumpToSelectionBringsTheCaretsLineToTheMiddleInTypewriterMode() async throws {
    await openLong()
    await tests.choose("Typewriter Mode")
    Self.layOutWhole(view)
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 5").location, length: 0))
    // scrolled away by hand, as the wheel or the trackpad does, until the caret is out of sight
    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: 0))
    view.enclosingScrollView!.reflectScrolledClipView(clip)
    await tests.settle(0.2)
    #expect(caretOffCentre() > 400, "the caret's line is \(caretOffCentre()) from the middle before the jump")
    let menu = tests.app.makeMenu()
    let find = try #require(menu.items.first { $0.submenu?.title == "Edit" }?.submenu?.items.first { $0.submenu?.title == "Find" }?.submenu)
    let item = try #require(find.items.first { $0.title == "Jump to Selection" })
    #expect(item.keyEquivalent == "j" && item.keyEquivalentModifierMask == [.command])
    let caret = view.selectedRange()
    let action = try #require(item.action)
    #expect(NSApp.sendAction(action, to: view, from: item))
    await tests.settle(0.2)
    #expect(view.selectedRange() == caret)
    #expect(isCentred("after Jump to Selection"))
  }

  /// Side by side with Typewriter Mode on, a click on a footnote's number in the preview scrolls the preview to its
  /// note. The editor's caret is not moved, so no line of it is brought to the middle: the editor follows the preview
  /// as it follows any scroll of it, and the caret's line stays where it was, out of sight. As before the fix: this
  /// guards that a click in the preview does not start moving the editor's caret.
  @Test func inSplitViewAFootnoteClickScrollsThePreviewAndLeavesTheEditorsCaret() async throws {
    controller.window.setContentSize(NSSize(width: 1300, height: 580))
    let filler = (1...60).map { "Paragraph \($0) of words that fill the page so that the note is far below." }.joined(separator: "\n\n")
    controller.open(path: tests.file("notes.md", "A claim that needs a source.[^src]\n\n\(filler)\n\n[^src]: The source, at the end.\n"))
    controller.toggleSplitView()
    await tests.settle(0.5)
    // the caret on the first line
    view.setSelectedRange(NSRange(location: 0, length: 0))
    await tests.choose("Typewriter Mode")
    Self.layOutWhole(view)
    Self.layOutWhole(controller.preview.textView)
    await tests.settle(0.1)
    let page = controller.preview.rendered
    let shown = page.string as NSString
    let reference = NSMaxRange(shown.range(of: "A claim that needs a source."))
    let link = try #require(page.attribute(.link, at: reference, effectiveRange: nil), "no link at the footnote's number")
    let before = clip.bounds.minY, caret = view.selectedRange()
    #expect(before < 100, "the pane is at \(before) before the click")
    controller.preview.textView.clicked(onLink: link, at: reference)
    await tests.settle(0.4)
    let note = tests.fromTop(shown.range(of: "The source, at the end.").location, in: controller.preview.textView)
    #expect(note >= 0 && note <= controller.preview.scrollView.contentView.bounds.height, "the note is \(note) points from the top of the preview")
    #expect(clip.bounds.minY > before + 1000, "the editor is at \(clip.bounds.minY), before the click \(before): it did not follow the preview")
    #expect(view.selectedRange() == caret, "the caret moved to \(view.selectedRange().location)")
    #expect(abs(caretOffCentre()) > 200, "the caret's line was brought to \(caretOffCentre()) from the middle")
    controller.toggleSplitView()
    await tests.choose("Typewriter Mode")
  }
}
