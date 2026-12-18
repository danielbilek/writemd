import AppKit
import Foundation
import Testing
@testable import VimMode
@testable import WriteMDEditor
@testable import WriteMDKit

/// The Format menu and the pairs typing puts in, as a person uses them: keys typed into a window that is never put on
/// screen, and the menu's items sent where AppKit sends them, along the window's responder chain.
@MainActor struct FormattingTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController
  /// The clipboard Link reads: this test's own, never the Mac's. A named pasteboard is the whole Mac's, so tests that
  /// share a name, in this run or in another run going on at the same time, share one clipboard and each overwrites
  /// what the others put there.
  let clipboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
  /// The clipboard the editor read before this test's own was put in its place.
  private let keptClipboard: NSPasteboard

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
    keptClipboard = VimTextView.pasteboard
    VimTextView.pasteboard = clipboard
    clipboard.clearContents()
  }

  /// Lets this test's clipboard go and puts back the one the editor read before. Every test calls it in a defer: a
  /// named pasteboard stays the Mac's until it is released, so without it every test would leave one behind.
  func letGoOfTheClipboard() {
    VimTextView.pasteboard = keptClipboard
    clipboard.releaseGlobally()
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// Timers and the main queue's next turn, which the editor waits for. Never longer than `seconds`.
  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.05) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 2_000_000)
    }
  }

  var view: NSTextView { controller.textView }
  var text: String { controller.textView.string }
  var selection: NSRange { controller.textView.selectedRange() }

  /// A text in the editor, with `selected` selected, as a drag of the mouse leaves it.
  func start(_ content: String, selecting selected: NSRange? = nil) async {
    controller.textView.load(content)
    controller.window.makeFirstResponder(controller.textView)
    if let selected { controller.textView.setSelectedRange(selected) }
    await settle()
  }

  /// The range of the first `needle` in the text.
  func range(of needle: String) -> NSRange { (text as NSString).range(of: needle) }

  // MARK: the menu

  var formatMenu: NSMenu? { app.makeMenu().items.first { $0.submenu?.title == "Format" }?.submenu }

  /// Where AppKit would send a menu item's action: the first responder that takes it, along the chain.
  func target(for item: NSMenuItem) -> NSResponder? {
    guard let action = item.action else { return nil }
    var responder = controller.window.firstResponder
    while let current = responder {
      if current.responds(to: action) { return current }
      responder = current.nextResponder
    }
    return nil
  }

  func isEnabled(_ item: NSMenuItem) -> Bool {
    guard let target = target(for: item) else { return false }
    if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(item) }
    if let validator = target as? NSUserInterfaceValidations { return validator.validateUserInterfaceItem(item) }
    return true
  }

  /// The Format item with this shortcut, chosen as pressing the shortcut chooses it.
  func press(_ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) async {
    guard let item = formatMenu?.items.first(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers }) else {
      Issue.record("no Format item has the shortcut \(modifiers.contains(.shift) ? "⇧" : "")⌘\(key.uppercased())")
      return
    }
    #expect(isEnabled(item), "\(item.title) is disabled")
    _ = target(for: item)?.tryToPerform(item.action!, with: item)
    await settle()
  }
  func bold() async { await press("b") }
  func italic() async { await press("i") }
  func strikethrough() async { await press("x", [.command, .shift]) }
  func inlineCode() async { await press("k", [.command, .shift]) }
  func link() async { await press("k") }

  func undo() async {
    let item = app.makeMenu().items.first { $0.submenu?.title == "Edit" }!.submenu!.items.first { $0.title == "Undo" }!
    _ = target(for: item)?.tryToPerform(item.action!, with: item)
    await settle()
  }

  // MARK: keys

  static let codes: [Character: UInt16] = ["a": 0, "b": 11, "d": 2, "e": 14, "h": 4, "i": 34, "l": 37, "n": 45, "o": 31,
                                           "t": 17, "u": 32, "0": 29, "A": 0, "V": 9, "j": 38, "q": 12, "@": 19, ".": 47, "f": 3, "g": 5, "z": 6, "r": 15, "s": 1, "p": 35, "v": 9, "w": 13, "x": 7, "y": 16, " ": 49, "(": 25, ")": 29,
                                           "[": 33, "]": 30, "{": 33, "}": 30, "\"": 39, "'": 39, "*": 28, "_": 27,
                                           "`": 50, "~": 50, "=": 24, "\r": 36, "\u{1B}": 53, "\u{7F}": 51]

  /// Each character typed as a key, where the keys are.
  func type(_ keys: String) async {
    for key in keys {
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: controller.window.windowNumber, context: nil, characters: String(key),
                                   charactersIgnoringModifiers: String(key), isARepeat: false, keyCode: Self.codes[key] ?? 0)!
      controller.window.sendEvent(event)
      await settle(0.01)
    }
  }
  func backspace() async { await type("\u{7F}") }
  /// A key with Control held, as Vim reads it.
  func control(_ key: String) async {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control], timestamp: 0,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: String(UnicodeScalar(UInt8(key.unicodeScalars.first!.value & 0x1F))),
                                 charactersIgnoringModifiers: key, isARepeat: false, keyCode: Self.codes[Character(key)] ?? 0)!
    controller.window.sendEvent(event)
    await settle(0.01)
  }
  func escape() async { await type("\u{1B}") }

  func isBold(_ at: Int) -> Bool {
    let font = controller.textView.textStorage!.attribute(.font, at: at, effectiveRange: nil) as? NSFont
    return font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false
  }

  // MARK: the menu

  @Test func theFormatMenuSitsBetweenEditAndViewWithItsShortcuts() throws {
    defer { letGoOfTheClipboard() }
    let menu = app.makeMenu()
    #expect(menu.items.map { $0.submenu?.title } == ["Write.md", "File", "Edit", "Format", "View", "Window"])
    let format = try #require(formatMenu)
    #expect(format.items.map { $0.isSeparatorItem ? "-" : $0.title } == ["Bold", "Italic", "Strikethrough", "Inline Code", "-", "Link"])
    func shortcut(_ title: String) -> String {
      guard let item = format.items.first(where: { $0.title == title }) else { return "" }
      let mask = item.keyEquivalentModifierMask
      return (mask.contains(.shift) ? "⇧" : "") + (mask.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
    }
    #expect(["Bold", "Italic", "Strikethrough", "Inline Code", "Link"].map(shortcut) == ["⌘B", "⌘I", "⇧⌘X", "⇧⌘K", "⌘K"])
  }

  @Test func theFormatItemsAreOnInTheEditorAndOffInThePreview() async throws {
    defer { letGoOfTheClipboard() }
    await start("some text")
    let item = try #require(formatMenu?.items.first { $0.title == "Bold" })
    #expect(isEnabled(item))
    controller.togglePreview()
    await settle()
    controller.window.makeFirstResponder(controller.preview.textView)
    #expect(!isEnabled(item))
  }

  // MARK: with a selection

  @Test func boldWrapsTheSelectionKeepsItSelectedAndIsAnEditLikeTyping() async throws {
    defer { letGoOfTheClipboard() }
    let path = file("note.md", "a word here")
    controller.open(path: path)
    controller.window.makeFirstResponder(controller.textView)
    controller.textView.setSelectedRange(NSRange(location: 2, length: 4))
    await bold()
    #expect(text == "a **word** here")
    #expect(selection == NSRange(location: 4, length: 4))
    #expect(isBold(4))
    #expect(controller.isDirty)
    // saved a second later, as typing is
    await settle(1.3)
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "a **word** here")
    #expect(!controller.isDirty)
    // the word count follows the text
    controller.textView.setSelectedRange(NSRange(location: 11, length: 4))
    await type("more words")
    #expect(controller.statusBar.wordCount == 4)
  }

  @Test func eachMarkWrapsTheSelectionAndTakesItOffAgain() async {
    defer { letGoOfTheClipboard() }
    let cases: [(String, () async -> Void)] = [("**", bold), ("*", italic), ("~~", strikethrough), ("`", inlineCode)]
    for (mark, action) in cases {
      await start("a word here", selecting: NSRange(location: 2, length: 4))
      await action()
      #expect(text == "a \(mark)word\(mark) here", "\(mark) on")
      let inside = NSRange(location: 2 + mark.utf16.count, length: 4)
      #expect(selection == inside, "\(mark) on")
      await action()
      #expect(text == "a word here", "\(mark) off")
      #expect(selection == NSRange(location: 2, length: 4), "\(mark) off")
    }
  }

  @Test func aSelectionWithItsMarksInsideItLosesThemAndKeepsTheText() async {
    defer { letGoOfTheClipboard() }
    await start("a **word** here", selecting: NSRange(location: 2, length: 8))
    await bold()
    #expect(text == "a word here")
    #expect(selection == NSRange(location: 2, length: 4))
    await start("a ~~word~~ here", selecting: NSRange(location: 2, length: 8))
    await strikethrough()
    #expect(text == "a word here")
    #expect(selection == NSRange(location: 2, length: 4))
  }

  @Test func boldAndItalicTogetherAndEachComesOffAlone() async {
    defer { letGoOfTheClipboard() }
    await start("a word here", selecting: NSRange(location: 2, length: 4))
    await bold()
    await italic()
    #expect(text == "a ***word*** here")
    #expect(selection == NSRange(location: 5, length: 4))
    await bold()
    #expect(text == "a *word* here")
    #expect(selection == NSRange(location: 3, length: 4))
  }

  // MARK: with no selection

  @Test func withNoSelectionThePairGoesInWithTheCaretBetween() async {
    defer { letGoOfTheClipboard() }
    await start("a ", selecting: NSRange(location: 2, length: 0))
    await bold()
    #expect(text == "a ****")
    #expect(selection == NSRange(location: 4, length: 0))
    await type("x")
    #expect(text == "a **x**")
    // pressed again between an empty pair, the pair goes
    await start("a ", selecting: NSRange(location: 2, length: 0))
    await inlineCode()
    #expect(text == "a ``")
    await inlineCode()
    #expect(text == "a ")
    #expect(selection == NSRange(location: 2, length: 0))
  }

  @Test func theWordUnderTheCaretIsFormattedAndTheCaretStaysInIt() async {
    defer { letGoOfTheClipboard() }
    await start("one two three", selecting: NSRange(location: 5, length: 0))
    await italic()
    #expect(text == "one *two* three")
    #expect(selection == NSRange(location: 6, length: 0))
    await italic()
    #expect(text == "one two three")
    #expect(selection == NSRange(location: 5, length: 0))
    await start("one **two** three", selecting: NSRange(location: 7, length: 0))
    await bold()
    #expect(text == "one two three")
    #expect(selection == NSRange(location: 5, length: 0))
  }

  // MARK: links

  @Test func aLinkWithoutAWebAddressPutsTheCaretBetweenTheParentheses() async {
    defer { letGoOfTheClipboard() }
    await start("see the site now", selecting: NSRange(location: 8, length: 4))
    await link()
    #expect(text == "see the [site]() now")
    #expect(selection == NSRange(location: 15, length: 0))
    await start("", selecting: NSRange(location: 0, length: 0))
    await link()
    #expect(text == "[]()")
    #expect(selection == NSRange(location: 3, length: 0))
    // text on the clipboard that is not a web address is not used
    clipboard.clearContents()
    clipboard.setString("not a link", forType: .string)
    await start("site", selecting: NSRange(location: 0, length: 4))
    await link()
    #expect(text == "[site]()")
  }

  @Test func aLinkTakesTheWebAddressOnTheClipboardAndSelectsTheText() async {
    defer { letGoOfTheClipboard() }
    clipboard.clearContents()
    clipboard.setString("https://writemd.app/", forType: .string)
    await start("see the site now", selecting: NSRange(location: 8, length: 4))
    await link()
    #expect(text == "see the [site](https://writemd.app/) now")
    #expect(selection == NSRange(location: 9, length: 4))
    await start("", selecting: NSRange(location: 0, length: 0))
    await link()
    #expect(text == "[](https://writemd.app/)")
    #expect(selection == NSRange(location: 1, length: 0))
  }

  // MARK: undo

  @Test func eachFormattingIsOneStepOfUndo() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("hello world")
    controller.textView.setSelectedRange(NSRange(location: 6, length: 5))
    await bold()
    #expect(text == "hello **world**")
    await undo()
    #expect(text == "hello world")
    await undo()
    #expect(text == "")
    clipboard.clearContents()
    clipboard.setString("https://writemd.app/", forType: .string)
    await start("a **word**", selecting: NSRange(location: 4, length: 4))
    await bold()
    await link()
    #expect(text == "a [word](https://writemd.app/)")
    await undo()
    #expect(text == "a word")
    await undo()
    #expect(text == "a **word**")
  }

  // MARK: pairs as they are typed

  @Test func bracketsAndQuotesPairBeforeASpaceTheLinesEndOrAClosingBracket() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("(")
    #expect(text == "()")
    #expect(selection == NSRange(location: 1, length: 0))
    await type("[{\"")
    #expect(text == "([{\"\"}])")
    #expect(selection == NSRange(location: 4, length: 0))
    await start("a  b\nc", selecting: NSRange(location: 2, length: 0))
    await type("(")
    #expect(text == "a () b\nc")
    await start("a\nc", selecting: NSRange(location: 1, length: 0))
    await type("[")
    #expect(text == "a[]\nc")
    // not before a word
    await start("word", selecting: NSRange(location: 0, length: 0))
    await type("(\"")
    #expect(text == "(\"word")
    await start("\u{1F600}", selecting: NSRange(location: 0, length: 0))
    await type("[")
    #expect(text == "[\u{1F600}")
  }

  @Test func aDoubleQuoteAfterALetterOrDigitIsJustItself() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("word\"")
    #expect(text == "word\"")
    await type(" 5\"")
    #expect(text == "word\" 5\"")
    // a quoted word typed from scratch: the first quote pairs, the second steps over its partner
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("say \"hello\"")
    #expect(text == "say \"hello\"")
    #expect(selection == NSRange(location: 11, length: 0))
  }

  @Test func anApostropheAfterALetterIsJustItself() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("don't")
    #expect(text == "don't")
    await type(" '")
    #expect(text == "don't ''")
    #expect(selection == NSRange(location: 7, length: 0))
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("90's")
    #expect(text == "90's")
  }

  @Test func typingTheClosingCharacterStepsOverIt() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("(")
    #expect(text == "()")
    await type(")")
    #expect(text == "()")
    #expect(selection == NSRange(location: 2, length: 0))
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("(a) [b] {c} \"d\" 'e'")
    #expect(text == "(a) [b] {c} \"d\" 'e'")
    #expect(selection == NSRange(location: 19, length: 0))
  }

  @Test func backspaceAfterAnOpeningCharacterTakesItsPartnerToo() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("(")
    await backspace()
    #expect(text == "")
    await type("x \"")
    #expect(text == "x \"\"")
    await backspace()
    #expect(text == "x ")
    // a partner with text between is left alone
    await type("[a")
    await backspace()
    #expect(text == "x []")
    await backspace()
    #expect(text == "x ")
  }

  @Test func marksTypedOnTheirOwnAreJustThemselves() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("* one\r")
    #expect(text == "* one\n* ")
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("**b** _i_ `c` ~~s~~ ==m==")
    #expect(text == "**b** _i_ `c` ~~s~~ ==m==")
  }

  @Test func aMarkTypedOverASelectionWrapsItAndKeepsItSelected() async {
    defer { letGoOfTheClipboard() }
    for mark in ["*", "_", "`", "~", "="] {
      await start("a word here", selecting: NSRange(location: 2, length: 4))
      await type(mark)
      #expect(text == "a \(mark)word\(mark) here")
      #expect(selection == NSRange(location: 3, length: 4))
      await type(mark)
      #expect(text == "a \(mark)\(mark)word\(mark)\(mark) here")
      #expect(selection == NSRange(location: 4, length: 4))
    }
  }

  @Test func aBracketOrQuoteTypedOverASelectionWrapsItAndKeepsItSelected() async {
    defer { letGoOfTheClipboard() }
    for (open, close) in [("(", ")"), ("[", "]"), ("{", "}"), ("\"", "\""), ("'", "'")] {
      await start("a word here", selecting: NSRange(location: 2, length: 4))
      await type(open)
      #expect(text == "a \(open)word\(close) here")
      #expect(selection == NSRange(location: 3, length: 4))
    }
    // wrapping is asked for, so quotes wrap in code too
    await start("```\nx = word\n```\n", selecting: NSRange(location: 8, length: 4))
    await type("\"")
    #expect(text == "```\nx = \"word\"\n```\n")
    #expect(selection == NSRange(location: 9, length: 4))
    await start("a `b word` c", selecting: NSRange(location: 5, length: 4))
    await type("'")
    #expect(text == "a `b 'word'` c")
    // one step of undo, apart from the typing before it
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("one two")
    controller.textView.setSelectedRange(NSRange(location: 4, length: 3))
    await type("(")
    #expect(text == "one (two)")
    await undo()
    #expect(text == "one two")
    #expect(selection == NSRange(location: 4, length: 3))
  }

  @Test func quotesDoNotPairInCodeButBracketsDo() async {
    defer { letGoOfTheClipboard() }
    await start("```\nx = \n```\n", selecting: NSRange(location: 8, length: 0))
    await type("\"")
    #expect(text == "```\nx = \"\n```\n")
    await type(" '")
    #expect(text == "```\nx = \" '\n```\n")
    await type(" (")
    #expect(text == "```\nx = \" ' ()\n```\n")
    // inline code, closed and not yet closed
    await start("a `b  c` d", selecting: NSRange(location: 5, length: 0))
    await type("\"")
    #expect(text == "a `b \" c` d")
    await start("a `b ", selecting: NSRange(location: 5, length: 0))
    await type("'")
    #expect(text == "a `b '")
    // after inline code is closed, quotes pair again
    await start("a `b` ", selecting: NSRange(location: 6, length: 0))
    await type("\"")
    #expect(text == "a `b` \"\"")
  }

  @Test func theTypedPairIsOneStepOfUndoWithTheTypingAroundIt() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("say (")
    #expect(text == "say ()")
    await type("hi) now")
    #expect(text == "say (hi) now")
    await undo()
    #expect(text == "")
  }

  @Test func markedTextIsNeverPaired() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    // a dead key's mark, as Option-E or the Czech háček shows it, then a key typed while it is shown
    controller.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(controller.textView.hasMarkedText())
    await type("(")
    #expect(!text.contains(")"))
    await start("", selecting: NSRange(location: 0, length: 0))
    controller.textView.setMarkedText("ˇ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    await type("\"")
    #expect(text.filter { $0 == "\"" }.count == 1)
    // and an accent finished as usual
    await start("", selecting: NSRange(location: 0, length: 0))
    controller.textView.setMarkedText("ˇ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    controller.textView.insertText("č", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(text == "č")
    #expect(!controller.textView.hasMarkedText())
  }

  // MARK: Vim

  @Test func inVimPairsGoInOnlyInInsertMode() async {
    defer { letGoOfTheClipboard() }
    await start("one two\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    #expect(controller.textView.mode == .normal)
    await type("(")
    #expect(text == "one two\n")
    await type("A (")
    #expect(controller.textView.mode == .insert)
    #expect(text == "one two ()\n")
    await type("x)")
    #expect(text == "one two (x)\n")
    await escape()
    #expect(controller.textView.mode == .normal)
    await type("u")
    #expect(text == "one two\n")
  }

  @Test func inVimNormalModeFormattingTakesTheWordUnderTheCursor() async {
    defer { letGoOfTheClipboard() }
    await start("one two three\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("w")
    #expect(selection.location == 4)
    await bold()
    #expect(text == "one **two** three\n")
    #expect(controller.textView.mode == .normal)
    // vim's keys still work, and u takes the change back
    await type("u")
    #expect(text == "one two three\n")
    #expect(controller.textView.mode == .normal)
    await type("x")
    #expect(text.hasPrefix("one "))
    #expect(text.count == 13)
  }

  @Test func inVimVisualModeFormattingTakesTheSelectionAndLeavesNormalMode() async {
    defer { letGoOfTheClipboard() }
    await start("one two three\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("wwve")
    #expect(controller.textView.mode == .visual)
    await italic()
    #expect(text == "one two *three*\n")
    #expect(controller.textView.mode == .normal)
    await type("0iA ")
    #expect(controller.textView.mode == .insert)
    #expect(text == "A one two *three*\n")
    await escape()
    await type("u")
    #expect(text == "one two *three*\n")
    await type("u")
    #expect(text == "one two three\n")
  }

  @Test func inVimInsertModeFormattingIsAsWithoutVim() async {
    defer { letGoOfTheClipboard() }
    await start("one two\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("A ")
    await strikethrough()
    #expect(text == "one two ~~~~\n")
    #expect(controller.textView.mode == .insert)
    await type("s")
    #expect(text == "one two ~~s~~\n")
  }

  // MARK: from the review

  @Test func withTheCaretInASpanOfSeveralWordsItsMarksComeOff() async {
    defer { letGoOfTheClipboard() }
    await start("a **foo bar** b", selecting: NSRange(location: 5, length: 0))
    await bold()
    #expect(text == "a foo bar b")
    #expect(selection == NSRange(location: 3, length: 0))
    await start("a `foo bar` b", selecting: NSRange(location: 4, length: 0))
    await inlineCode()
    #expect(text == "a foo bar b")
    #expect(selection == NSRange(location: 3, length: 0))
    // a selection inside the span takes the span's marks off too, with the selection kept
    await start("a ~~foo bar~~ b", selecting: NSRange(location: 8, length: 3))
    await strikethrough()
    #expect(text == "a foo bar b")
    #expect(selection == NSRange(location: 6, length: 3))
  }

  @Test func underscoresInAWordAreItsOwnNotMarks() async {
    defer { letGoOfTheClipboard() }
    await start("a foo_bar_baz b", selecting: NSRange(location: 7, length: 0))
    await italic()
    #expect(text == "a *foo_bar_baz* b")
    #expect(selection == NSRange(location: 8, length: 0))
  }

  @Test func marksAtTheEndsOfASelectionThatDoNotPairAreWrappedNotTakenOff() async {
    defer { letGoOfTheClipboard() }
    await start("*a* and *b*", selecting: NSRange(location: 0, length: 11))
    await italic()
    #expect(text == "**a* and *b**")
    await start("`x` or `y`", selecting: NSRange(location: 0, length: 10))
    await inlineCode()
    #expect(text == "``x` or `y``")
    await start("*a* b *c*", selecting: NSRange(location: 3, length: 3))
    await italic()
    #expect(text == "*a* *b* *c*")
    #expect(selection == NSRange(location: 5, length: 1))
  }

  @Test func aSelectionOfLinesIsFormattedLineByLineWithItsMarksOutside() async {
    defer { letGoOfTheClipboard() }
    // a line selected with its line break, as a triple click selects it
    await start("- one\n- two\n", selecting: NSRange(location: 0, length: 6))
    await bold()
    #expect(text == "- **one**\n- two\n")
    // two list items: each its own span
    await start("- one\n- two\n", selecting: NSRange(location: 0, length: 12))
    await bold()
    #expect(text == "- **one**\n- **two**\n")
    // and off again, both
    controller.textView.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
    await bold()
    #expect(text == "- one\n- two\n")
    await start("# Title\n> quoted\n", selecting: NSRange(location: 0, length: 17))
    await italic()
    #expect(text == "# *Title*\n> *quoted*\n")
  }

  @Test func inVimLineAndBlockSelectionsAreFormattedLineByLine() async {
    defer { letGoOfTheClipboard() }
    await start("- item\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("V")
    #expect(controller.textView.mode == .visualLine)
    await bold()
    #expect(text == "- **item**\n")
    #expect(controller.textView.mode == .normal)
    await start("one two\nsix ten\n", selecting: NSRange(location: 0, length: 0))
    await control("v")
    #expect(controller.textView.mode == .visualBlock)
    await type("je")
    await italic()
    #expect(text == "*one* two\n*six* ten\n")
    #expect(controller.textView.mode == .normal)
  }

  @Test func aClosingCharacterTypedAsAnInputMethodEndsItsSyllableStillStepsOver() async {
    defer { letGoOfTheClipboard() }
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("(")
    controller.textView.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    await type(")")
    #expect(text == "(한)")
    #expect(selection == NSRange(location: 3, length: 0))
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("\"")
    controller.textView.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    await type("\"")
    #expect(text == "\"한\"")
  }

  @Test func onlyPartnersTheEditorPutInAreSteppedOverOrTakenByBackspace() async {
    defer { letGoOfTheClipboard() }
    // typed by the person, not put in: a closing bracket typed is a new one
    await start("f(g(x)", selecting: NSRange(location: 5, length: 0))
    await type(")")
    #expect(text == "f(g(x))")
    await start("\"word\"", selecting: NSRange(location: 0, length: 0))
    await type("\"")
    #expect(text == "\"\"word\"")
    await start("\"a\"\"b\"", selecting: NSRange(location: 3, length: 0))
    await backspace()
    #expect(text == "\"a\"b\"")
    // nested pairs the editor put in are stepped over one by one
    await start("", selecting: NSRange(location: 0, length: 0))
    await type("f(g(x))")
    #expect(text == "f(g(x))")
    #expect(selection == NSRange(location: 7, length: 0))
    // an apostrophe after a closing mark is only itself
    await start("**Bob**", selecting: NSRange(location: 7, length: 0))
    await type("'s")
    #expect(text == "**Bob**'s")
  }

  @Test func inVimDotRepeatsTypedPairsSteppedOverAndRemoved() async {
    defer { letGoOfTheClipboard() }
    await start("\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("Afoo(bar)baz")
    await escape()
    #expect(text == "foo(bar)baz\n")
    await type(".")
    #expect(text == "foo(bar)bazfoo(bar)baz\n")
    await start("\n", selecting: NSRange(location: 0, length: 0))
    await type("A(\u{7F}x")
    await escape()
    #expect(text == "x\n")
    await type(".")
    #expect(text == "xx\n")
    // and a macro
    await start("\n", selecting: NSRange(location: 0, length: 0))
    await type("qqA[y]z")
    await escape()
    await type("q@q")
    #expect(text == "[y]z[y]z\n")
  }

  @Test func inVimInsertModeAFormatIsNotRepeatedAsTypedText() async {
    defer { letGoOfTheClipboard() }
    await start("one\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("A ")
    await bold()
    await type("x")
    await escape()
    #expect(text == "one **x**\n")
    await type(".")
    #expect(!text.contains("****"))
    #expect(text.components(separatedBy: "**").count == 3)
  }

  @Test func anAddressWithAnUnbalancedParenthesisIsPutInAngleBrackets() async {
    defer { letGoOfTheClipboard() }
    clipboard.clearContents()
    clipboard.setString("https://en.wikipedia.org/wiki/Foo_(bar", forType: .string)
    await start("site", selecting: NSRange(location: 0, length: 4))
    await link()
    await settle(0.2)
    #expect(text == "[site](<https://en.wikipedia.org/wiki/Foo_(bar>)")
    clipboard.clearContents()
    clipboard.setString("https://en.wikipedia.org/wiki/Foo_(bar)", forType: .string)
    await start("site", selecting: NSRange(location: 0, length: 4))
    await link()
    await settle(0.2)
    #expect(text == "[site](https://en.wikipedia.org/wiki/Foo_(bar))")
  }

  @Test func whenTheClipboardIsAskedFirstOnlyAWebAddressIsRead() async {
    defer { letGoOfTheClipboard() }
    guard #available(macOS 15.4, *) else { return }
    let before = MarkdownTextView.asksBeforeReading
    MarkdownTextView.asksBeforeReading = { _ in true }
    defer { MarkdownTextView.asksBeforeReading = before }
    func linked(_ expected: String) async {
      let end = Date(timeIntervalSinceNow: 3)
      while text != expected, Date() < end { await settle(0.02) }
    }
    clipboard.clearContents()
    clipboard.setString("https://writemd.app/", forType: .string)
    await start("site", selecting: NSRange(location: 0, length: 4))
    await link()
    await linked("[site](https://writemd.app/)")
    #expect(text == "[site](https://writemd.app/)")
    #expect(selection == NSRange(location: 1, length: 4))
    clipboard.clearContents()
    clipboard.setString("a shopping list", forType: .string)
    await start("site", selecting: NSRange(location: 0, length: 4))
    await link()
    await linked("[site]()")
    #expect(text == "[site]()")
  }

  // MARK: from the second review

  @Test func linesThatAreNotTextAreLeftAloneInASelectionOfLines() async {
    defer { letGoOfTheClipboard() }
    await start("para\n\n```\ncode\n```\n\n    indented\n\nend\n", selecting: NSRange(location: 0, length: 0))
    controller.textView.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
    await bold()
    #expect(text == "**para**\n\n```\ncode\n```\n\n    indented\n\n**end**\n")
    await start("x\n\n| a | b |\n|---|---|\n| c | d |\n", selecting: NSRange(location: 0, length: 0))
    controller.textView.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
    await bold()
    #expect(text == "**x**\n\n| a | b |\n|---|---|\n| c | d |\n")
    await start("Title\n===\n\ntext\n\n---\n", selecting: NSRange(location: 0, length: 0))
    controller.textView.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
    await italic()
    #expect(text == "*Title*\n===\n\n*text*\n\n---\n")
    // a word chosen in a table's cell is formatted
    await start("| a | bb |\n|---|---|\n", selecting: NSRange(location: 6, length: 2))
    await bold()
    #expect(text == "| a | **bb** |\n|---|---|\n")
  }

  @Test func boldOrItalicOnASelectedBoldItalicWordTakesOnlyItsOwnMarksOff() async {
    defer { letGoOfTheClipboard() }
    await start("a ***x*** b", selecting: NSRange(location: 2, length: 7))
    await bold()
    #expect(text == "a *x* b")
    await start("a ***x*** b", selecting: NSRange(location: 2, length: 7))
    await italic()
    #expect(text == "a **x** b")
  }

  @Test func aLinkGoesWhereTheSelectionWasWhenCommandKWasPressed() async {
    defer { letGoOfTheClipboard() }
    guard #available(macOS 15.4, *) else { return }
    let before = MarkdownTextView.asksBeforeReading
    MarkdownTextView.asksBeforeReading = { _ in true }
    defer { MarkdownTextView.asksBeforeReading = before }
    clipboard.clearContents()
    clipboard.setString("https://writemd.app/", forType: .string)
    let item = formatMenu!.items.first { $0.title == "Link" }!
    func linkNow() { _ = target(for: item)?.tryToPerform(item.action!, with: item) }
    func waitForChange(from old: String) async {
      let end = Date(timeIntervalSinceNow: 2)
      while text == old, Date() < end { await settle(0.02) }
    }
    // the selection moved while the clipboard was being asked: the link is made of what was selected
    await start("one two", selecting: NSRange(location: 0, length: 3))
    linkNow()
    controller.textView.setSelectedRange(NSRange(location: 4, length: 3))
    await waitForChange(from: "one two")
    #expect(text == "[one](https://writemd.app/) two")
    // the text changed meanwhile: nothing is done
    await start("one two", selecting: NSRange(location: 0, length: 3))
    linkNow()
    controller.textView.insertText("zero ", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.5)
    #expect(text == "zero one two")
  }

  @Test func inVimAPairClosedAsAnInputMethodEndsItsSyllableRepeatsInOrder() async {
    defer { letGoOfTheClipboard() }
    await start("\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("A(")
    controller.textView.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    await type(")")
    #expect(text == "(한)\n")
    await escape()
    await type(".")
    #expect(text == "(한)(한)\n")
    // after it, a jump of the caret in insert mode starts the recording again
    await start("\n", selecting: NSRange(location: 0, length: 0))
    await type("A(")
    controller.textView.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    await type(")")
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await settle()
    await type("z")
    await escape()
    #expect(text == "z(한)\n")
    await type(".")
    #expect(text == "z(한)z\n")
  }

  @Test func inVimTheLastInsertedTextIsWhatWasTyped() async {
    defer { letGoOfTheClipboard() }
    await start("\n", selecting: NSRange(location: 0, length: 0))
    controller.toggleVim()
    await settle()
    await type("Afoo(bar)baz")
    await escape()
    await type("\".p")
    #expect(text == "foo(bar)bazfoo(bar)baz\n")
    await start("\n", selecting: NSRange(location: 0, length: 0))
    await type("A(\u{7F}x")
    await escape()
    await type("\".p")
    #expect(text == "xx\n")
    // and Control-R . in insert mode
    await start("\n", selecting: NSRange(location: 0, length: 0))
    await type("Aa[b]c")
    await escape()
    await type("o")
    await control("r")
    await type(".")
    await escape()
    #expect(text == "a[b]c\na[b]c\n")
  }

  // MARK: the clipboard

  @Test func anotherTestBeginningDoesNotWriteToThisTestsClipboard() {
    defer { letGoOfTheClipboard() }
    clipboard.setString("https://writemd.app/", forType: .string)
    // another test beginning, as a second run of this suite at the same time begins its tests, and the text that test
    // copies going on what it takes for its clipboard
    let other = FormattingTests()
    defer { other.letGoOfTheClipboard() }
    other.clipboard.clearContents()
    other.clipboard.setString("not a link", forType: .string)
    #expect(clipboard.string(forType: .string) == "https://writemd.app/")
  }
}

