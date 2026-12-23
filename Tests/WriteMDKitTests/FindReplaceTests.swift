import AppKit
import Foundation
import Testing
@testable import VimMode
@testable import WriteMDKit

/// Find and Replace as a person uses it: the Edit menu's Find items and the panel they open over the text, its fields,
/// buttons and keys, in a window that is never put on screen. The menu's items are sent where AppKit sends them, along
/// the window's responder chain.
@MainActor struct FindReplaceTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.2) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
  }

  // MARK: the menu

  /// An item of Edit > Find, by its title.
  func findItem(_ title: String) -> NSMenuItem? {
    let edit = app.makeMenu().items.first { $0.submenu?.title == "Edit" }?.submenu
    return edit?.items.first { $0.title == "Find" }?.submenu?.items.first { $0.title == title }
  }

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

  /// Whether the item is enabled as the menu would show it.
  func isEnabled(_ title: String) -> Bool {
    guard let item = findItem(title), let target = target(for: item) else { return false }
    if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(item) }
    if let validator = target as? NSUserInterfaceValidations { return validator.validateUserInterfaceItem(item) }
    return true
  }

  /// Chooses the item, as a click on it or its shortcut does.
  func choose(_ title: String) async {
    guard let item = findItem(title) else { Issue.record("Edit > Find has no \(title)"); return }
    #expect(isEnabled(title), "\(title) is disabled")
    _ = target(for: item)?.tryToPerform(item.action!, with: item)
    await settle()
  }

  func undo() async {
    let item = app.makeMenu().items.first { $0.submenu?.title == "Edit" }!.submenu!.items.first { $0.title == "Undo" }!
    var responder = controller.window.firstResponder
    while let current = responder, !current.responds(to: item.action!) { responder = current.nextResponder }
    _ = responder?.tryToPerform(item.action!, with: item)
    await settle()
  }

  // MARK: the panel

  var panel: FindPanel { controller.find.panel }
  var isPanelShown: Bool { controller.find.isShown }
  var count: String { controller.find.countText }

  func field(_ name: String) -> NSTextField { name == "Find" ? panel.searchField : panel.replaceField }

  /// Types into the panel's Find or Replace field, as a person does, its old text selected first.
  func type(_ text: String, into name: String) async {
    let field = field(name)
    controller.window.makeFirstResponder(field)
    guard let editor = controller.window.firstResponder as? NSTextView else { Issue.record("\(name) has no keys"); return }
    editor.selectAll(nil)
    editor.insertText(text, replacementRange: editor.selectedRange())
    await settle(0.3)
  }

  /// A key pressed where the keys are.
  func press(_ characters: String, _ code: UInt16, shift: Bool = false) async {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: 0,
                                 windowNumber: controller.window.windowNumber, context: nil, characters: characters,
                                 charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    controller.window.sendEvent(event)
    await settle(0.2)
  }
  func returnKey(shift: Bool = false) async { await press("\r", 36, shift: shift) }
  func escape() async { await press("\u{1B}", 53) }

  func click(_ button: NSButton) async {
    #expect(button.isEnabled && !button.isHiddenOrHasHiddenAncestor, "\(button.accessibilityLabel() ?? button.title) cannot be clicked")
    button.performClick(nil)
    await settle(0.3)
  }

  var selection: NSRange { controller.textView.selectedRange() }
  /// The match the panel is on: marked solid, the selection moved to it when the panel closes.
  var current: NSRange? { controller.find.currentRange }

  /// Whether a place has the faint mark of a match, the solid mark of the current one, or none.
  enum Mark: Equatable { case none, match, current }
  func mark(at index: Int) -> Mark {
    guard let color = controller.find.markForTests(at: index) else { return .none }
    return color.alphaComponent > 0.9 ? .current : .match
  }

  // MARK: the menu

  @Test func theEditMenuHasTheMacsFindItemsWithTheirShortcuts() throws {
    let edit = try #require(app.makeMenu().items.first { $0.submenu?.title == "Edit" }?.submenu)
    #expect(edit.items.map { $0.isSeparatorItem ? "-" : $0.title }
      == ["Undo", "Redo", "-", "Cut", "Copy", "Copy as Rich Text", "Copy as HTML", "Paste", "Select All", "-", "Find",
          "-", "Next Suggestion", "Previous Suggestion"])   // the suggestions: SuggestionsTests
    let find = try #require(edit.items.first { $0.title == "Find" }?.submenu)
    let shortcuts = find.items.map { item in
      // a capital letter is a key with Shift, as the menu writes ⇧⌘F
      item.isSeparatorItem ? "-" : "\(item.title) \(item.keyEquivalentModifierMask.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() ? "⇧" : "")"
        + "\(item.keyEquivalentModifierMask.contains(.option) ? "⌥" : "")⌘\(item.keyEquivalent.uppercased())"
    }
    #expect(shortcuts == ["Find... ⌘F", "Find and Replace... ⌥⌘F", "Find Next ⌘G", "Find Previous ⇧⌘G", "-",
                          "Use Selection for Find ⌘E", "Jump to Selection ⌘J", "-", "Find in Folder... ⇧⌘F"])   // FolderSearchTests
  }

  // MARK: finding

  @Test func findOpensThePanelAndTypingFindsTheWordAndReturnGoesThroughIt() async {
    controller.textView.load("one cat\ntwo cat\nthree cat\n")
    #expect(!isPanelShown)
    await choose("Find...")
    #expect(isPanelShown)
    #expect(controller.window.firstResponder === panel.searchField.currentEditor())   // the search field has the keys
    #expect(panel.replaceField.isHiddenOrHasHiddenAncestor)                          // the replace row only on asking
    await type("cat", into: "Find")
    #expect(current == NSRange(location: 4, length: 3))
    #expect(count == "1 of 3")
    await returnKey()
    #expect(current == NSRange(location: 12, length: 3))
    #expect(count == "2 of 3")
    await returnKey()
    await returnKey()   // past the last: round to the first
    #expect(current == NSRange(location: 4, length: 3))
    await returnKey(shift: true)
    #expect(current == NSRange(location: 22, length: 3))
    #expect(count == "3 of 3")
    await click(panel.previousButton)
    #expect(current == NSRange(location: 12, length: 3))
    await click(panel.nextButton)
    #expect(current == NSRange(location: 22, length: 3))
    await choose("Find Next")
    #expect(current == NSRange(location: 4, length: 3))
    await choose("Find Previous")
    #expect(current == NSRange(location: 22, length: 3))
    await type("dog", into: "Find")
    #expect(count == "No results")
  }

  @Test func findWhileOpenSelectsTheSearchTextAgain() async {
    controller.textView.load("one cat\n")
    await choose("Find...")
    await type("cat", into: "Find")
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find...")
    let editor = controller.window.firstResponder as? NSTextView
    #expect(editor === panel.searchField.currentEditor())
    #expect(editor?.selectedRange() == NSRange(location: 0, length: 3))
  }

  @Test func useSelectionForFindThenFindNextGoesToTheNextOne() async {
    controller.textView.load("a dog, a cat, a dog\n")
    controller.textView.setSelectedRange(NSRange(location: 2, length: 3))
    await choose("Use Selection for Find")
    await choose("Find Next")
    #expect(selection == NSRange(location: 16, length: 3))
    #expect(!isPanelShown)   // as in every Mac app, without the panel
    #expect(isEnabled("Jump to Selection"))
  }

  @Test func matchCaseFindsOnlyTheSameLetters() async {
    controller.textView.load("Cat cat CAT\n")
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(count == "1 of 3")
    await click(panel.caseButton)
    #expect(panel.matchCase)
    #expect(count == "1 of 1")
    #expect(current == NSRange(location: 4, length: 3))
    await click(panel.caseButton)
    #expect(count == "1 of 3")
  }

  @Test func aRegularExpressionFindsAndItsGroupsAreUsedInTheReplacement() async {
    controller.textView.load("John Smith\nJane Doe\nnot a name\n")
    await choose("Find and Replace...")
    await click(panel.regexButton)
    #expect(panel.usesRegex)
    await type("^([A-Z]\\w+) ([A-Z]\\w+)$", into: "Find")
    #expect(count == "1 of 2")
    await type("$2, $1", into: "Replace")
    await click(panel.replaceButton)
    #expect(controller.textView.string == "Smith, John\nJane Doe\nnot a name\n")
    #expect(current == NSRange(location: 12, length: 8))   // on to the next
    await click(panel.replaceAllButton)
    #expect(controller.textView.string == "Smith, John\nDoe, Jane\nnot a name\n")
    #expect(count == "1 replaced")
  }

  @Test func aPatternThatCannotBeReadSaysSoAndChangesNothing() async {
    controller.textView.load("a (b) c\n")
    await choose("Find and Replace...")
    await click(panel.regexButton)
    await type("(b", into: "Find")
    #expect(count == "Invalid pattern")
    #expect(panel.isInvalid)
    await type("x", into: "Replace")
    await click(panel.replaceAllButton)
    await click(panel.replaceButton)
    await choose("Find Next")
    #expect(controller.textView.string == "a (b) c\n")
    await type("\\(b\\)", into: "Find")
    #expect(count == "1 of 1")
    #expect(!panel.isInvalid)
  }

  @Test func theChevronShowsAndHidesTheReplaceRow() async {
    controller.textView.load("cat\n")
    await choose("Find...")
    #expect(panel.replaceField.isHiddenOrHasHiddenAncestor)
    await click(panel.disclosureButton)
    #expect(!panel.replaceField.isHiddenOrHasHiddenAncestor)
    #expect(controller.window.firstResponder === panel.replaceField.currentEditor())
    await click(panel.disclosureButton)
    #expect(panel.replaceField.isHiddenOrHasHiddenAncestor)
    await choose("Find and Replace...")
    #expect(!panel.replaceField.isHiddenOrHasHiddenAncestor)
  }

  // MARK: the marks

  @Test func everyMatchIsMarkedTheCurrentOneSolidlyAndTheMarksGoWhenThePanelCloses() async {
    controller.textView.load("one cat\ntwo cat\nthree cat\n")
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(mark(at: 4) == .current)
    #expect(mark(at: 12) == .match)
    #expect(mark(at: 22) == .match)
    #expect(mark(at: 0) == .none)
    await returnKey()
    #expect(mark(at: 4) == .match)
    #expect(mark(at: 12) == .current)
    // the current match's letters in the colour that reads on the accent
    let letters = controller.textView.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: 12, effectiveRange: nil) as? NSColor
    #expect(letters?.isSame(as: controller.palette.accentForeground) == true)
    await escape()
    #expect(!isPanelShown)
    #expect([4, 12, 22].allSatisfy { mark(at: $0) == .none })
  }

  @Test func typingInTheTextWithThePanelOpenSearchesAgainOnceItPauses() async {
    controller.textView.load("one cat\n")
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(count == "1 of 1")
    controller.textView.insertText(" and a cat", replacementRange: NSRange(location: 7, length: 0))
    await settle(0.6)
    #expect(count == "1 of 2")
    #expect(mark(at: 4) == .current)
    #expect(mark(at: 14) == .match)
  }

  @Test func aSearchThatEndsAfterThePanelClosedAndTheTextChangedIsNotUsed() async {
    controller.textView.load("one cat two cat three cat\n")
    await choose("Find...")
    await type("cat", into: "Find")
    // a search starts off the main thread; before it ends, the panel closes and a word is deleted at the start
    // (all of it before the test lets go of the main thread, so the search's result can only come after it)
    controller.find.startBackgroundSearchForTests(select: true)
    controller.window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: controller.window.windowNumber, context: nil, characters: "\u{1B}",
                                                 charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
    #expect(!isPanelShown)
    controller.window.makeFirstResponder(controller.textView)
    controller.textView.insertText("", replacementRange: NSRange(location: 0, length: 4))
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await settle(0.4)
    #expect(selection == NSRange(location: 0, length: 0))   // the caret did not jump to an old match
    // Find Next uses the text as it is now
    await choose("Find Next")
    #expect((controller.textView.string as NSString).substring(with: selection) == "cat")
    await choose("Find Next")
    #expect((controller.textView.string as NSString).substring(with: selection) == "cat")
  }

  @Test func vimsSearchMarksAndThePanelsMarksLeaveEachOtherAlone() async {
    controller.textView.load("one cat\ntwo dog\nthree cat\n")
    controller.toggleVim()
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(mark(at: 4) == .current)
    // vim marks its own search (here "dog") and clears its old marks: the panel's stay
    controller.textView.mark([NSRange(location: 12, length: 3)])
    #expect(mark(at: 4) == .current)
    #expect(mark(at: 22) == .match)
    #expect(controller.textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 12, effectiveRange: nil) != nil)
    // the panel closes and clears its marks: vim's stay
    await escape()
    #expect(mark(at: 4) == .none)
    #expect(controller.textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 12, effectiveRange: nil) != nil)
  }

  @Test func pastTenThousandMatchesFindNextAndPreviousReachEveryOne() async {
    let total = FindController.limit + 10
    controller.textView.load(String(repeating: "cat ", count: total))
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    let many = "\(FindController.limit.formatted())+"
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(count == "1 of \(many)")
    await choose("Find Previous")                          // round from the first to the very last
    #expect(current == NSRange(location: (total - 1) * 4, length: 3))
    #expect(count == many)
    await choose("Find Next")                              // and on round to the first
    #expect(current == NSRange(location: 0, length: 3))
    #expect(count == "1 of \(many)")
    // with the panel closed, from a caret past the ten thousandth match
    await escape()
    controller.textView.setSelectedRange(NSRange(location: (FindController.limit + 3) * 4 + 1, length: 0))
    await choose("Find Next")
    #expect(selection == NSRange(location: (FindController.limit + 4) * 4, length: 3))
    // and opening the panel there starts from there
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(current.map { $0.location >= (FindController.limit + 4) * 4 } == true)
  }

  @Test func movingThePanelToThePreviewByUseSelectionTurnsReplaceOff() async {
    controller.textView.load("# Title\n\nA cat and a cat.\n")
    controller.toggleSplitView()
    controller.preview.renderNow()
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find and Replace...")
    #expect(!panel.replaceField.isHiddenOrHasHiddenAncestor)
    controller.window.makeFirstResponder(controller.preview.textView)
    let cat = (controller.preview.textView.string as NSString).range(of: "cat")
    controller.preview.textView.setSelectedRange(cat)
    await choose("Use Selection for Find")
    #expect(panel.replaceField.isHiddenOrHasHiddenAncestor)   // the preview is not edited
    #expect(!panel.disclosureButton.isEnabled)
  }

  // MARK: replacing

  @Test func replaceAllChangesEveryMatchAndOneUndoRestoresTheText() async {
    controller.open(path: file("pets.md", "one cat\ntwo cat\nthree cat\n"))
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    controller.textView.insertText("My ", replacementRange: NSRange(location: 0, length: 0))   // typed just before
    await choose("Find and Replace...")
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    await click(panel.replaceAllButton)
    #expect(controller.textView.string == "My one dog\ntwo dog\nthree dog\n")
    #expect(count == "3 replaced")
    await escape()   // the keys back in the text, where ⌘Z undoes the text's changes, not the field's typing
    await undo()
    #expect(controller.textView.string == "My one cat\ntwo cat\nthree cat\n")   // all of it back, and only it
    await undo()
    #expect(controller.textView.string == "one cat\ntwo cat\nthree cat\n")
  }

  @Test func eachReplaceIsAnUndoStepOfItsOwnAndReturnInTheReplaceFieldReplaces() async {
    controller.textView.load("cat cat cat\n")
    await choose("Find and Replace...")
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    await click(panel.replaceButton)   // the current match, and on to the next
    #expect(controller.textView.string == "dog cat cat\n")
    #expect(current == NSRange(location: 4, length: 3))
    await returnKey()                  // Return in the replace field: the same
    #expect(controller.textView.string == "dog dog cat\n")
    await escape()
    await undo()
    #expect(controller.textView.string == "dog cat cat\n")
    await undo()
    #expect(controller.textView.string == "cat cat cat\n")
  }

  @Test func aReplaceIsAnEditLikeTyping() async throws {
    let path = file("draft.md", "plain line\n\nA word here.\n")
    controller.open(path: path)
    try store.mutate(.correctionsEnabled(true))
    let bodySize = (controller.textView.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as! NSFont).pointSize
    #expect(controller.statusBar.wordCount == 5)
    await choose("Find and Replace...")
    await type("plain", into: "Find")
    await type("# A sentance in", into: "Replace")
    await click(panel.replaceAllButton)
    #expect(controller.textView.string == "# A sentance in line\n\nA word here.\n")
    // the line is a heading now, and looks it
    let size = (controller.textView.textStorage!.attribute(.font, at: 4, effectiveRange: nil) as! NSFont).pointSize
    #expect(size > bodySize * 1.5)
    // unsaved, counted, checked, and saved a second later
    #expect(controller.isDirty)
    #expect(controller.headerTitle.isEdited)
    #expect(controller.window.title.hasPrefix("● "))
    #expect(controller.statusBar.wordCount == 8)
    await settle(1.6)
    #expect(controller.visibleCorrections.map { (controller.textView.string as NSString).substring(with: $0.range) } == ["sentance"])
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "# A sentance in line\n\nA word here.\n")
    #expect(!controller.isDirty)
  }

  // MARK: the keys

  @Test func escapeInThePanelClosesItAndGivesTheKeysBackToTheEditor() async {
    controller.textView.load("one cat\n")
    controller.toggleSplitView()   // a second text view beside it, which must not take the keys
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find...")
    await type("cat", into: "Find")
    await escape()
    #expect(!isPanelShown)
    #expect(controller.window.firstResponder === controller.textView)
    #expect(selection == NSRange(location: 4, length: 3))   // the match it was on, selected
  }

  @Test func closingThePanelAfterAClickInTheTextLeavesTheCaretWhereItWasPut() async {
    controller.textView.load("one cat\ntwo cat\n")
    await choose("Find...")
    await type("cat", into: "Find")
    controller.window.makeFirstResponder(controller.textView)   // a click in the text
    controller.textView.setSelectedRange(NSRange(location: 1, length: 0))
    await click(panel.closeButton)
    #expect(!isPanelShown)
    #expect(selection == NSRange(location: 1, length: 0))
    #expect(controller.window.firstResponder === controller.textView)
    #expect(mark(at: 4) == .none)
  }

  @Test func inVimModeFindWorksEscapeReturnsToTheTextAndSlashStillSearches() async {
    controller.textView.load("one cat\ntwo cat\nthree\n")
    controller.toggleVim()
    controller.window.makeFirstResponder(controller.textView)
    #expect(controller.textView.mode == .normal)
    await choose("Find...")
    #expect(isPanelShown)
    await type("cat", into: "Find")
    #expect(current?.location == 4)
    #expect(controller.textView.mode == .normal)   // the match is marked, not selected: no visual mode
    await escape()
    #expect(!isPanelShown)
    #expect(controller.window.firstResponder === controller.textView)
    // in normal mode on the match, as after vim's own search, not in visual mode with the match selected
    #expect(controller.textView.mode == .normal)
    #expect(selection.location == 4)

    // vim's own search: / then the pattern then Return, in vim's command line
    func key(_ characters: String, _ code: UInt16) -> NSEvent {
      NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window.windowNumber,
                       context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await settle()
    controller.textView.keyDown(with: key("/", 44))
    await settle()
    #expect(controller.vimBarForTests.isPromptOpen)
    for (character, code) in [("t", UInt16(17)), ("h", 4), ("r", 15)] {
      (controller.window.firstResponder as? NSResponder)?.keyDown(with: key(character, code))
    }
    (controller.window.firstResponder as? NSResponder)?.keyDown(with: key("\r", 36))
    await settle()
    #expect(!controller.vimBarForTests.isPromptOpen)
    #expect(selection.location == 16)
  }

  @Test func aReplaceInVimModeIsUndoneByU() async {
    controller.textView.load("cat cat\n")
    controller.toggleVim()
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find and Replace...")
    await type("cat", into: "Find")
    await type("dog", into: "Replace")
    await click(panel.replaceAllButton)
    #expect(controller.textView.string == "dog dog\n")
    await escape()
    let u = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window.windowNumber,
                             context: nil, characters: "u", charactersIgnoringModifiers: "u", isARepeat: false, keyCode: 32)!
    controller.textView.keyDown(with: u)
    await settle()
    #expect(controller.textView.string == "cat cat\n")
  }

  // MARK: where the panel is

  /// The pointer over the panel: a hand over its buttons, the I-beam over its fields, the arrow over the rest, and the
  /// text under the panel does not put its I-beam back while the pointer moves over it.
  @Test func overThePanelsButtonsThePointerIsAHand() async throws {
    controller.textView.load("Some text to find in.\n")
    await choose("Find and Replace...")
    let root = controller.window.contentView!
    root.layoutSubtreeIfNeeded()
    func moved(over view: NSView, at offset: NSPoint = .zero) -> NSEvent {
      let frame = view.convert(view.bounds, to: nil)
      let point = NSPoint(x: frame.midX + offset.x, y: frame.midY + offset.y)
      return NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }
    // as AppKit sends them: the panel's area hears the pointer come in, then the text under it hears it move
    func pointer(over view: NSView) -> NSCursor {
      let event = moved(over: view)
      panel.cursorUpdate(with: event)
      controller.textView.mouseMoved(with: event)
      return NSCursor.current
    }
    for button in [panel.disclosureButton, panel.caseButton, panel.regexButton, panel.previousButton, panel.nextButton,
                   panel.closeButton, panel.replaceButton, panel.replaceAllButton] {
      #expect(pointer(over: button) == .pointingHand, "\(button.accessibilityLabel() ?? button.title)")
    }
    #expect(pointer(over: panel.searchField) == .iBeam)
    #expect(pointer(over: panel.replaceField) == .iBeam)
    // the text where the panel is not over it is the text's own
    #expect(!controller.textView.isCovered(at: moved(over: controller.textView, at: NSPoint(x: -100, y: 0))))
    #expect(controller.textView.isCovered(at: moved(over: panel.closeButton)))
  }

  @Test func thePanelFloatsAtTheTopRightUnderTheStripAndTheTextDoesNotMove() async throws {
    controller.textView.load("# First line\n\ntext\n")
    controller.window.layoutIfNeeded()
    let root = controller.window.contentView!
    let textBefore = controller.textView.convert(controller.textView.bounds, to: root)
    await choose("Find...")
    root.layoutSubtreeIfNeeded()
    let box = panel.convert(panel.bounds, to: root)   // root counts up from the window's foot
    #expect(abs(box.maxY - (root.bounds.height - controller.headerHeight - 6)) <= 0.5)   // just under the strip
    #expect(abs(box.maxX - (root.bounds.width - 12)) <= 0.5)                               // 12 in from the right
    #expect(box.width == FindPanel.width)
    #expect(box.height >= 30 && box.height <= 40)                                          // one row
    #expect(controller.textView.convert(controller.textView.bounds, to: root) == textBefore)
    // over the panes, not in them: the soft edge at their top does not fade it
    #expect(!panel.isDescendant(of: controller.textView.enclosingScrollView!.superview!))
    await choose("Find and Replace...")
    root.layoutSubtreeIfNeeded()
    #expect(panel.convert(panel.bounds, to: root).height >= 58)                           // two rows
  }

  @Test func inTheSplitViewThePanelIsOverTheEditorAndSearchesIt() async {
    controller.textView.load("one cat\n")
    controller.toggleSplitView()
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find...")
    await type("cat", into: "Find")
    #expect(current == NSRange(location: 4, length: 3))
    let root = controller.window.contentView!
    root.layoutSubtreeIfNeeded()
    let editor = controller.textView.enclosingScrollView!.convert(controller.textView.enclosingScrollView!.bounds, to: root)
    #expect(abs(panel.convert(panel.bounds, to: root).maxX - (editor.maxX - 12)) <= 0.5)
  }

  @Test func findInThePreviewBesideTheEditorMovesThePanelOverThePreview() async {
    controller.textView.load("# Title\n\nA cat and a cat.\n")
    controller.toggleSplitView()
    controller.preview.renderNow()
    controller.window.makeFirstResponder(controller.textView)
    await choose("Find...")
    await type("cat", into: "Find")
    controller.window.makeFirstResponder(controller.preview.textView)   // a click in the preview, then ⌘F
    controller.preview.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await choose("Find...")
    await returnKey()
    #expect(count == "1 of 2")
    let root = controller.window.contentView!
    root.layoutSubtreeIfNeeded()
    let preview = controller.preview.scrollView.convert(controller.preview.scrollView.bounds, to: root)
    #expect(abs(panel.convert(panel.bounds, to: root).maxX - (preview.maxX - 12)) <= 0.5)
    #expect(panel.replaceField.isHiddenOrHasHiddenAncestor)   // the preview is not edited
    await escape()
    #expect(controller.window.firstResponder === controller.preview.textView)
    let found = controller.preview.textView.selectedRange()
    #expect((controller.preview.textView.string as NSString).substring(with: found) == "cat")
  }

  @Test func theCurrentMatchIsScrolledClearOfThePanel() async {
    var lines = (1...300).map { "line \($0) of a long text" }
    lines[59] = "a needle here"
    lines[60] = "another needle here"
    lines[249] = "a needle far down"
    controller.textView.load(lines.joined(separator: "\n"))
    await choose("Find...")
    await type("needle", into: "Find")
    let root = controller.window.contentView!
    func clear(_ index: Int) -> Bool {
      let range = (controller.textView.string as NSString).range(of: "needle", options: [], range: NSRange(location: index, length: 40))
      let layout = controller.textView.layoutManager!
      let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let box = layout.boundingRect(forGlyphRange: glyphs, in: controller.textView.textContainer!)
        .offsetBy(dx: controller.textView.textContainerOrigin.x, dy: controller.textView.textContainerOrigin.y)
      let inRoot = controller.textView.convert(box, to: root)
      let shown = controller.textView.enclosingScrollView!.convert(controller.textView.enclosingScrollView!.bounds, to: root)
      return inRoot.maxY <= panel.convert(panel.bounds, to: root).minY && inRoot.minY >= shown.minY
    }
    let starts = lines.prefix(249).reduce(0) { $0 + ($1 as NSString).length + 1 }
    await returnKey(); await returnKey()   // the third: far down
    #expect((current?.location ?? 0) > starts)
    #expect(clear(starts))
    // the second scrolled to the very top of the pane, under the panel, then gone to again
    let second = lines.prefix(60).reduce(0) { $0 + ($1 as NSString).length + 1 }
    let layout = controller.textView.layoutManager!
    let glyph = layout.glyphIndexForCharacter(at: second)
    let top = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + controller.textView.textContainerOrigin.y
    controller.textView.enclosingScrollView!.contentView.scroll(to: NSPoint(x: 0, y: top))
    await settle()
    #expect(!clear(second))
    await returnKey(shift: true)
    #expect(current?.location == second + 8)
    #expect(clear(second))
  }

  // MARK: the preview

  @Test func thePreviewAloneIsSearchedAndCannotBeReplacedIn() async {
    controller.textView.load("# Title\n\nA cat and a cat.\n")
    controller.togglePreview()
    controller.preview.renderNow()
    await settle()
    #expect(controller.window.firstResponder === controller.preview.textView)
    #expect(!isEnabled("Find and Replace..."))
    await choose("Find...")
    #expect(isPanelShown)
    #expect(panel.replaceField.isHiddenOrHasHiddenAncestor)
    #expect(!panel.disclosureButton.isEnabled)
    await type("cat", into: "Find")
    #expect(count == "1 of 2")
    await escape()
    #expect(controller.window.firstResponder === controller.preview.textView)
    let found = controller.preview.textView.selectedRange()
    #expect((controller.preview.textView.string as NSString).substring(with: found) == "cat")
  }

  // MARK: the hints

  /// The hint drawn in a field while it is empty: its words, and their colour.
  func hint(_ field: NSTextField) -> (words: String, colour: NSColor?) {
    guard let text = field.placeholderAttributedString else { return (field.placeholderString ?? "", nil) }
    // a hint with no words has no colour to ask for
    return (text.string, text.length > 0 ? text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil)
  }

  /// The panel is drawn again for every change of the profile. Its fields kept their hint the first time only: once
  /// the hint is set with its colour the field no longer tells the hint's words, and the next time they were read as
  /// nothing, so after any change of the profile both fields were blank while empty.
  @Test func theFieldsKeepTheirHintsThroughChangesOfTheProfile() async throws {
    await choose("Find and Replace...")
    #expect(!panel.replaceField.isHiddenOrHasHiddenAncestor)
    let dark = controller.palette.textMuted
    #expect(hint(panel.searchField) == ("Find", dark))
    #expect(hint(panel.replaceField) == ("Replace", dark))
    // twice: to a profile with another colour for its text, and back
    var changed = CustomTheme.dark
    changed.textColor = "#c8c8d4"
    try store.mutate(.activeProfileCustomTheme(changed))
    await settle(0.2)
    let other = controller.palette.textMuted
    #expect(other != dark)
    #expect(hint(panel.searchField) == ("Find", other))
    #expect(hint(panel.replaceField) == ("Replace", other))
    try store.mutate(.activeProfileCustomTheme(.dark))
    await settle(0.2)
    #expect(hint(panel.searchField) == ("Find", dark))
    #expect(hint(panel.replaceField) == ("Replace", dark))
    // the hint is not the field's text: typed over, it is not what is searched for
    await type("cat", into: "Find")
    #expect(panel.searchField.stringValue == "cat")
    #expect(hint(panel.searchField).words == "Find")
    await escape()
  }
}
