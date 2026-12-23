/* the text view with vim in it, its keys vim's before AppKit sees them.
   In normal and visual mode every key is vim's, taken or not, so none reaches the input context and a Japanese input
   method cannot swallow j.
   An insert is one undo step, broken as vim breaks it (an arrow or a click, :help ins-special-special) and as
   CodeMirror's history does (a pause of half a second, an edit away from the last one). */
import AppKit

protocol VimChrome: AnyObject {
  func vimStatus(mode: String, keys: String)
  /// A message: shown for `duration` milliseconds, until replaced when -1, cleared when 0.
  func vimMessage(_ text: String, duration: Double)
  func vimOpenPrompt(prefix: String, value: String, description: String)
  func vimSetPromptValue(_ value: String)
  func vimClosePrompt()
  func vimSave()
}

protocol VimDriver: AnyObject {
  /// A key as the KeyboardEvent the engine reads; true when vim took it.
  func handleKey(_ event: [String: Any]) -> Bool
  /// A key in the command line, keydown or keyup; true when vim stopped it.
  func promptKey(_ type: String, _ event: [String: Any], _ value: String) -> Bool
  func applyChange(_ from: Int, _ removed: Int, _ text: String, _ origin: String)
  func commit(_ text: String)
  func nativeSelection(_ flat: [Int])
  func flush()
  func setCursor(_ line: Int, _ ch: Int)
  var cursor: (line: Int, ch: Int) { get }
  var engineEditor: AnyObject { get }
  /// An error the engine threw and nothing caught, since the last `clearError()`.
  var uncaughtError: String? { get }
  func clearError()
  /// Does what Vim does where vim.js does not (Core/DEVIATIONS.md, "Vim's way").
  var followsVim: Bool { get }
  /// An ex command, as typed after `:`.
  func ex(_ command: String)
}

/// A group opened only by a registration: NSUndoManager keeps an empty group as a step that undoes nothing.
final class VimUndoManager: UndoManager {
  weak var view: NSTextView?

  func cut() {
    while groupingLevel > 0 { endUndoGrouping() }
    view?.breakUndoCoalescing()
  }
  private func open() {
    if groupingLevel == 0 && !isUndoing && !isRedoing { beginUndoGrouping() }
  }
  override func registerUndo(withTarget target: Any, selector: Selector, object anObject: Any?) {
    open()
    super.registerUndo(withTarget: target, selector: selector, object: anObject)
  }
  override func prepare(withInvocationTarget target: Any) -> Any {
    open()
    return super.prepare(withInvocationTarget: target)
  }
  override func undo() {
    cut()
    if canUndo { super.undo() }
    view?.breakUndoCoalescing()
  }
  override func redo() {
    cut()
    if canRedo { super.redo() }
    view?.breakUndoCoalescing()
  }
}

/// A plain-text NSTextView with vim's keys: `attachVim()` turns them on. It is its text storage's delegate and its own
/// undo manager, and sets itself up as plain text in a 13-point monospaced font with automatic substitutions off.
open class VimTextView: NSTextView, NSTextStorageDelegate {
  public enum Mode: String, Sendable {
    case normal, insert, replace, visual
    case visualLine = "visual line", visualBlock = "visual block"
    public var isVisual: Bool { self == .visual || self == .visualLine || self == .visualBlock }
  }

  /// nil while vim is off.
  private(set) var driver: VimDriver?
  /// nil while vim is off.
  var editor: AnyObject? { driver?.engineEditor }
  /// Whether vim's keys are on.
  public var hasVim: Bool { driver != nil }
  /// Another engine in place of the Swift one, for views attaching vim from now on.
  static var makeDriver: ((VimTextView, [String: Any]) -> VimDriver)?
  static var setDriverOption: ((String, Bool) -> Void)?
  /// What vim's + register reads and writes. Write.md: and where the Format menu's Link looks for a web address.
  public static var pasteboard = NSPasteboard.general
  /// An option that is on or off, for every view, as `:set` would set it. The only one is `pcre`, on by default: when
  /// it is off, a search pattern is read as a Vim regular expression rather than a JavaScript one.
  public static func setOption(_ name: String, _ value: Bool) {
    if let set = setDriverOption { set(name, value) } else { _ = Vim.shared.setOption(name, .bool(value)) }
  }
  weak var chrome: VimChrome?
  /// Every change to the characters, whoever made it: the range the old text held and its new text, in UTF-16 offsets.
  public var onEdit: ((NSRange, String) -> Void)?
  /// Every change of the selection, whoever made it.
  public var onSelect: (() -> Void)?
  public var onModeChange: ((Mode) -> Void)?
  /// The block cursor's colour, in normal and visual mode.
  public var blockCursorColor: NSColor = .controlAccentColor
  /// Write.md: the line cursor's colour, in insert mode and with vim off.
  public var barCursorColor: NSColor = .textColor { didSet { if cursorStyle == "bar" { insertionPointColor = barCursorColor } } }
  let vimUndo = VimUndoManager()
  public private(set) var mode = Mode.normal
  /// In insert or replace mode, where keys type.
  public var isInserting: Bool { mode == .insert || mode == .replace }
  /// The keys of a command not yet complete (`2d`), as vim's showcmd.
  public private(set) var pendingKeys = ""

  private var engineCall = 0        // the engine is in a primitive: what the view does now is the engine's doing
  private var markingText = false   // an input method is composing: its interim text is not typing
  private var inEvent = 0           // a key or a click is being handled: the engine hears of it at its end
  private var inKey = 0             // a key is being handled, by vim or by AppKit (a dead key, an input method)
  private var flushQueued = false
  private var cursorOffset = 0
  private var cursorStyle = "bar"

  /// A subclass returns true to be laid out by TextKit 2. A view on TextKit 2 must never be asked for its
  /// layoutManager, which turns it to TextKit 1 for good.
  open class var usesTextKit2: Bool { false }
  /// Write.md: false leaves the font, the insets, rich text and the spelling settings as AppKit made them.
  open class var setsUpPlainTextLook: Bool { true }
  /// Write.md: false leaves the undo manager to AppKit (the delegate's) while vim is off.
  open class var keepsVimUndoWithoutVim: Bool { true }

  /// Write.md: true leaves the text system to AppKit's own `init(frame:)` (TextKit 2 on the systems the app runs on).
  /// AppKit's undo of a text change tells the view of it (`didChangeText`) only in a text system AppKit made itself.
  open class var usesSystemTextStack: Bool { false }

  public override init(frame: NSRect) {
    if Self.usesSystemTextStack {
      super.init(frame: frame)   // which calls init(frame:textContainer:), and so setUp()
      return
    }
    let container = NSTextContainer(size: NSSize(width: frame.width, height: .greatestFiniteMagnitude))
    container.widthTracksTextView = true
    let made: AnyObject
    if Self.usesTextKit2 {
      let content = NSTextContentStorage(), layout = NSTextLayoutManager()
      content.addTextLayoutManager(layout)
      layout.textContainer = container
      made = content
    } else {
      let storage = NSTextStorage(), layout = NSLayoutManager()
      storage.addLayoutManager(layout)
      layout.addTextContainer(container)
      made = storage
    }
    super.init(frame: frame, textContainer: container)
    network = made
    setUp()
  }
  /* TextKit 2's layout manager holds its content storage weakly */
  private var network: AnyObject?

  public override init(frame: NSRect, textContainer: NSTextContainer?) {
    super.init(frame: frame, textContainer: textContainer)
    setUp()
  }

  private var isSetUp = false
  private func setUp() {
    guard !isSetUp else { return }
    isSetUp = true
    textStorage?.delegate = self
    vimUndo.view = self
    vimUndo.groupsByEvent = false
    allowsUndo = true
    // Write.md: a view with a look of its own (the markdown editor's) keeps AppKit's defaults.
    guard Self.setsUpPlainTextLook else { return }
    isRichText = false
    importsGraphics = false
    usesFindBar = false
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticTextReplacementEnabled = false
    isAutomaticSpellingCorrectionEnabled = false
    isContinuousSpellCheckingEnabled = false
    isGrammarCheckingEnabled = false
    smartInsertDeleteEnabled = false
    isVerticallyResizable = true
    isHorizontallyResizable = false
    autoresizingMask = [.width]
    textContainerInset = NSSize(width: 6, height: 8)
    let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    self.font = font
    typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
  }

  public required init?(coder: NSCoder) { fatalError("VimTextView is made in code") }

  open override var undoManager: UndoManager? { hasVim || Self.keepsVimUndoWithoutVim ? vimUndo : super.undoManager }

  /* ⌘Z and ⇧⌘Z left to the window reach its own undo manager, which the text never writes to. With vim on they are
     vim's undo, as gvim's Edit menu gives it: u in normal mode, after <C-o> in insert mode, after Esc in visual mode
     (where u lowercases); NSUndoManager alone would leave its restored selection to be read as the user's */
  // Write.md: open, so that the markdown editor's view (another module) can name them when it validates the menu.
  // Write.md: a change made for the person by something else (an agent) is a step of undo of its own, apart from
  // what was typed before it and what is typed after it.
  // Write.md: `alongside` registers what else that step undoes (an agent's suggestion that comes back), before the text
  // is changed, so that undo puts the text back first and redo does it first.
  public func replaceAsOneUndoStep(_ range: NSRange, with text: String, alongside: ((UndoManager) -> Void)? = nil) {
    vimUndo.cut()
    if let alongside {
      vimUndo.beginUndoGrouping()
      alongside(vimUndo)
      // the step is cut here already: the change must not cut it again, away from what was alongside it
      lastTyped = nil
      cutBeforeNextChange = false
      inSingleChange += 1
    }
    insertText(text, replacementRange: range)
    if alongside != nil { inSingleChange -= 1 }
    vimUndo.cut()
  }

  // Write.md: a change made by one of the app's own commands (the Format menu), a step of undo of its own, with
  // `selection` selected after it. Vim in visual mode goes back to normal mode first, as after an operator, and in
  // normal mode its cursor is put at the start of `selection`; in insert mode, and with vim off, it is a change like
  // typing, reported as typing.
  public func replaceAsCommand(_ range: NSRange, with text: String, selecting selection: NSRange) {
    inEvent += 1
    if let driver, mode.isVisual {
      _ = driver.handleKey(["key": "Escape", "code": "Escape", "ctrlKey": false, "altKey": false, "metaKey": false, "shiftKey": false])
    }
    vimUndo.cut()
    if driver != nil, !isInserting {
      engineReplace(range.location, NSMaxRange(range), text)
      setSelectedRange(NSRange(location: selection.location, length: 0))
    } else {
      // not typing: vim's `.` does not put it in again as typed text
      commandChange = true
      insertText(text, replacementRange: range)
      commandChange = false
      setSelectedRange(selection)
    }
    vimUndo.cut()
    inEvent -= 1
    flush()
  }
  private var commandChange = false

  /// Write.md: true while a key is being handled, by vim or by AppKit: what is inserted now was typed.
  public var isHandlingKey: Bool { inKey > 0 }

  /// Write.md: the caret was moved on to `location` as part of typing, over a closing bracket the editor put in. The next
  /// key typed there is in the same step of undo as the typing before it, and vim's `.` repeats it as a step over.
  /// Called before the caret is moved: what was typed before it (an input method's commit) is recorded first.
  public func caretSteppedOver(to location: Int) {
    if let last = lastTyped { lastTyped = (last.from, max(last.to, location), last.at) }
    if isInserting, let swift = driver as? SwiftVimDriver {
      flush()
      swift.recordTyped(.stepOver)
    }
  }

  /// Write.md: the change about to be made for the key typed is `pair`, an opening character and its partner, with the
  /// caret to go between them: vim's `.` repeats it so.
  public func typingPutsInPair(_ pair: String) {
    if isInserting, let swift = driver as? SwiftVimDriver {
      flush()
      swift.recordTyped(.pair(pair))
    }
  }

  /// Write.md: backspace took the partner after the caret with the opening character before it: vim's `.` repeats it.
  public func typingRemovedPartner() {
    if isInserting { (driver as? SwiftVimDriver)?.recordTyped(.partnerRemoved) }
  }

  @objc open func undo(_ sender: Any?) { menuUndo(redo: false) }
  @objc open func redo(_ sender: Any?) { menuUndo(redo: true) }
  private func menuUndo(redo: Bool) {
    guard let driver else { redo ? vimUndo.redo() : vimUndo.undo(); return }
    func key(_ k: String, ctrl: Bool = false) -> [String: Any] {
      ["key": k, "code": k.count == 1 ? "Key" + k.uppercased() : "", "ctrlKey": ctrl, "altKey": false, "metaKey": false,
       "shiftKey": false]
    }
    inEvent += 1
    if isInserting { _ = driver.handleKey(key("o", ctrl: true)) }
    else if mode.isVisual { _ = driver.handleKey(key("Escape")) }
    _ = driver.handleKey(redo ? key("r", ctrl: true) : key("u"))
    inEvent -= 1
    flush()
  }
  open override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(undo(_:)) { return isEditable && vimUndo.canUndo }
    if item.action == #selector(redo(_:)) { return isEditable && vimUndo.canRedo }
    return super.validateUserInterfaceItem(item)
  }

  /// `tabSize` is a tab's width in columns; `indentUnit` what `>>` and `<<` shift by.
  public func attachVim(tabSize: Int = 4, indentUnit: Int = 2) {
    attachVim(options: ["tabSize": tabSize, "indentUnit": indentUnit])
  }
  /// The engine's own options, as vim_test.js gives them.
  func attachVim(options: [String: Any]) {
    driver = VimTextView.makeDriver?(self, options) ?? SwiftVimDriver(view: self, options: options)
  }

  /// An ex command, as typed after `:` (`imap jk <Esc>`, `nnoremap Y y$`, `%s/a/b/g`); nothing while vim is off.
  /// Mappings and options apply to every view, as Vim's do.
  public func ex(_ command: String) {
    guard let driver else { return }
    inEvent += 1
    vimUndo.cut()
    driver.ex(command)
    vimUndo.cut()
    inEvent -= 1
    flush()
  }

  public func detachVim() {
    guard driver != nil else { return }
    driver = nil
    setMode(.normal)
    cursorStyle = "bar"
    insertionPointColor = barCursorColor
    updateInsertionPointStateAndRestartTimer(true)
    highlightMatches([])
    chrome?.vimClosePrompt()
    chrome?.vimStatus(mode: "", keys: "")
    needsDisplay = true
  }

  /// A change made elsewhere (another editor of the same document), an undo step of its own.
  public func replaceExternally(_ range: NSRange, with text: String) {
    let length = (string as NSString).length
    let a = max(0, min(range.location, length)), b = max(a, min(range.location + range.length, length))
    vimUndo.cut()
    engineReplace(a, b, text)
    vimUndo.cut()
    flush()
  }

  /// Write.md: several replacements as one step of undo, each range in the text as it is before any of them, which
  /// must not overlap. Only what changes is replaced: a long text is not set again for a few small edits.
  public func replaceExternally(_ edits: [(range: NSRange, text: String)]) {
    vimUndo.cut()
    for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
      engineReplace(edit.range.location, edit.range.location + edit.range.length, edit.text)
    }
    vimUndo.cut()
    flush()
  }

  private func setMode(_ new: Mode) {
    guard new != mode else { return }
    mode = new
    onModeChange?(new)
  }

  /// A new text, with no undo history and the cursor at its start.
  // Write.md: open, so that the editor can style a loaded text at once.
  open func load(_ text: String) {
    vimUndo.disableUndoRegistration()
    engine {
      textStorage?.setAttributedString(NSAttributedString(string: text, attributes: typingAttributes))
    }
    vimUndo.enableUndoRegistration()
    vimUndo.removeAllActions()
    driver?.setCursor(0, 0)
    flush()
  }

  // MARK: keys

  open override func keyDown(with event: NSEvent) {
    inKey += 1
    defer { inKey -= 1 }
    if isTyping, !hasMarkedText(), VimTextView.movesCaret(event) { vimUndo.cut() }
    guard let driver, !event.modifierFlags.contains(.command), !hasMarkedText() else {
      super.keyDown(with: event)
      // Write.md: an input method's commit and what the key did after it reach vim now, in order, and the key ends
      // here as every other does
      if let swift = self.driver as? SwiftVimDriver {
        flush()
        swift.endTypedKey()
      }
      return
    }
    inEvent += 1
    if !isInserting { vimUndo.cut() }
    let handled = driver.handleKey(VimTextView.keyboardEvent(event))
    if !handled && (isInserting || VimTextView.isDeadKey(event)) { super.keyDown(with: event) }
    inEvent -= 1
    flush()
    (driver as? SwiftVimDriver)?.endTypedKey()
    if !isInserting { vimUndo.cut() }
  }

  /// Text that a key brings outside insert mode (a dead key's letter, an input method's commit) is keys for vim; text
  /// from elsewhere (dictation, Services, Writing Tools, the Character Viewer, an app's own call) is text.
  open override func insertText(_ string: Any, replacementRange: NSRange) {
    let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    if let driver, !isInserting, inKey > 0, engineCall == 0, !hasMarkedText() {
      for ch in text { _ = driver.handleKey(["key": String(ch), "code": ""]) }
      flush()
      return
    }
    /* an input method's commit replaces marked text the storage already holds, so its report is composing too; vim is
       told the committed text, which its dot repeat records */
    let committing = hasMarkedText() && engineCall == 0
    if committing { markingText = true }
    super.insertText(string, replacementRange: replacementRange)
    if committing {
      markingText = false
      driver?.commit(text)
      scheduleFlush()
    }
  }

  open override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    markingText = true
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    markingText = false
  }

  /// Return in insert mode keeps the indentation of the line it breaks, as CodeMirror's newlineAndIndent does.
  open override func insertNewline(_ sender: Any?) {
    guard driver != nil, isInserting else { super.insertNewline(sender); return }
    let ns = string as NSString, selection = selectedRange()
    let start = ns.lineRange(for: NSRange(location: selection.location, length: 0)).location
    var end = start
    while end < selection.location, [0x20, 0x09].contains(ns.character(at: end)) { end += 1 }
    insertText("\n" + ns.substring(with: NSRange(location: start, length: end - start)), replacementRange: selection)
  }

  open override func mouseDown(with event: NSEvent) {
    if isTyping, !hasMarkedText() { vimUndo.cut() }
    inEvent += 1
    super.mouseDown(with: event)
    inEvent -= 1
    flush()
  }

  /// From the VimBar; true when vim stopped it (preventDefault).
  @discardableResult
  func promptKey(_ type: String, event: [String: Any], value: String) -> Bool {
    vimUndo.cut()
    inEvent += 1
    let stopped = driver?.promptKey(type, event, value) ?? false
    inEvent -= 1
    flush()
    if !isInserting { vimUndo.cut() }
    return stopped
  }

  // MARK: where an insert's undo step is broken

  private var isTyping: Bool { driver == nil || isInserting }
  private var lastTyped: (from: Int, to: Int, at: TimeInterval)?
  /// CodeMirror's newGroupDelay.
  static let undoPause: TimeInterval = 0.5

  static func movesCaret(_ event: NSEvent) -> Bool {
    guard let key = event.specialKey else { return false }
    return [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .pageUp, .pageDown].contains(key)
  }

  /* never inside a composition: its marked text and commit are one change */
  open override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
    let now = ProcessInfo.processInfo.systemUptime
    if isTyping, !hasMarkedText(), !vimUndo.isUndoing, !vimUndo.isRedoing, let last = lastTyped,
       now - last.at > Self.undoPause || range.location > last.to || NSMaxRange(range) < last.from {
      vimUndo.cut()
    }
    if cutBeforeNextChange, !vimUndo.isUndoing, !vimUndo.isRedoing {
      cutBeforeNextChange = false
      vimUndo.cut()
    }
    inSingleChange += 1
    defer { inSingleChange -= 1 }
    guard super.shouldChangeText(in: range, replacementString: replacementString) else { return false }
    let length = (replacementString as NSString?)?.length ?? 0
    lastTyped = isTyping ? (range.location, range.location + length, now) : nil
    return true
  }

  /* Write.md: a change asked for by the ranges' list alone, not by way of the one range above, is the find bar's
     Replace or Replace All (and AppKit's other changes of several places at once). It is an undo step of its own, apart
     from what was typed before it and what is typed after it; Replace All is one step, whatever it changed. */
  private var inSingleChange = 0
  private var cutBeforeNextChange = false
  open override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
    if inSingleChange == 0, engineCall == 0, !hasMarkedText(), !vimUndo.isUndoing, !vimUndo.isRedoing {
      vimUndo.cut()
      lastTyped = nil
      cutBeforeNextChange = true
    }
    return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
  }

  // MARK: what the view did by itself, reported

  // Write.md: open, so that the markdown editor's view can count the changes to its characters.
  open func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                   range editedRange: NSRange, changeInLength delta: Int) {
    guard editedMask.contains(.editedCharacters) else { return }
    let text = (textStorage.string as NSString).substring(with: editedRange)
    onEdit?(NSRange(location: editedRange.location, length: editedRange.length - delta), text)
    guard let driver else { return }
    let origin = engineCall > 0 ? "" : markingText ? "*compose" : commandChange ? "+command" : "+input"
    driver.applyChange(editedRange.location, editedRange.length - delta, text, origin)
    if engineCall == 0 { scheduleFlush() }
  }

  open override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
    super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    onSelect?()
    guard engineCall == 0, let driver else { return }
    let flat = selectedRanges.flatMap { [$0.rangeValue.location, $0.rangeValue.length] }
    driver.nativeSelection(flat)
    scheduleFlush()
  }

  private func scheduleFlush() {
    guard inEvent == 0, !flushQueued else { return }
    flushQueued = true
    DispatchQueue.main.async { [weak self] in self?.flush() }
  }

  /// Where the engine fires CodeMirror's change and cursorActivity events.
  func flush() {
    flushQueued = false
    driver?.flush()
  }

  /// What the view does inside is not reported back to the engine as typing.
  func engine<T>(_ body: () -> T) -> T {
    engineCall += 1
    defer { engineCall -= 1 }
    return body()
  }

  // MARK: the block cursor

  /// Set by a view whose text has backgrounds; its layout manager then calls drawCursor() after drawing them.
  var cursorAfterBackgrounds = false
  open override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    if !cursorAfterBackgrounds { drawCursor() }
  }
  // Write.md: the block cursor's look is the view's to decide: how tall it is in a line taller than its letters,
  // and whether it is a tint over the letter or a solid block with the letter drawn in another colour on it.
  /// The block cursor's place in the text while there is one (normal and visual mode), else nil.
  public var blockCursorOffset: Int? { driver != nil && cursorStyle != "bar" ? cursorOffset : nil }
  /// Whether the cursor is the one typing goes to: the view has the keys of the key window.
  public var isBlockCursorActive: Bool { window?.isKeyWindow ?? false && window?.firstResponder === self }
  /// How strong the active block's fill and the idle block's outline are.
  open var blockCursorOpacity: (active: CGFloat, idle: CGFloat) { (0.4, 0.6) }
  /// The block to draw for the letter at `offset`, given the whole height of its line.
  open func blockCursorRect(_ rect: NSRect, at offset: Int) -> NSRect { rect }
  /// The block cursor moved, appeared, went, or changed between active and idle.
  open func blockCursorDidChange() {}

  func drawCursor() {
    guard driver != nil, cursorStyle != "bar" else { return }
    var r = blockCursorRect(caretRect(cursorOffset), at: cursorOffset)
    if cursorStyle == "half" { r.origin.y += r.height / 2; r.size.height /= 2 }
    if cursorStyle == "underline" { r.origin.y = r.maxY - 2; r.size.height = 2 }
    if isBlockCursorActive {
      blockCursorColor.withAlphaComponent(blockCursorOpacity.active).setFill()
      r.fill()
    } else {
      blockCursorColor.withAlphaComponent(blockCursorOpacity.idle).setStroke()
      NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
  }

  func setCursor(_ offset: Int, style: String) {
    guard offset != cursorOffset || style != cursorStyle else { return }
    let old = caretRect(cursorOffset)
    cursorOffset = offset
    if style != cursorStyle {
      cursorStyle = style
      insertionPointColor = style == "bar" ? barCursorColor : .clear
      updateInsertionPointStateAndRestartTimer(true)
    }
    setNeedsDisplay(old.insetBy(dx: -2, dy: -2))
    setNeedsDisplay(caretRect(offset).insetBy(dx: -2, dy: -2))
    blockCursorDidChange()
  }

  open override func becomeFirstResponder() -> Bool {
    setNeedsDisplay(caretRect(cursorOffset))
    let became = super.becomeFirstResponder()
    DispatchQueue.main.async { [weak self] in self?.blockCursorDidChange() }
    return became
  }
  open override func resignFirstResponder() -> Bool {
    setNeedsDisplay(caretRect(cursorOffset))
    let resigned = super.resignFirstResponder()
    DispatchQueue.main.async { [weak self] in self?.blockCursorDidChange() }
    return resigned
  }

  // MARK: geometry

  /* the line's own font, not the view's, which is its first character's and may be hidden markup at a tenth of a point */
  private func spaceWidth(at offset: Int) -> CGFloat {
    let length = textStorage?.length ?? 0
    var f: NSFont? = nil
    for at in [offset, offset - 1] where at >= 0 && at < length {
      if let g = textStorage?.attribute(.font, at: at, effectiveRange: nil) as? NSFont, g.pointSize >= 1 { f = g; break }
    }
    let face = f ?? (typingAttributes[.font] as? NSFont) ?? font ?? .systemFont(ofSize: 13)
    return (" " as NSString).size(withAttributes: [.font: face]).width.nonZero ?? 8
  }
  private static let measure = NSLayoutManager()
  /* the typing font, never the view's, which may be a hidden mark's tenth of a point */
  var textLineHeight: CGFloat {
    let face = [typingAttributes[.font] as? NSFont, font].compactMap { $0 }.first { $0.pointSize >= 1 } ?? .systemFont(ofSize: 13)
    return Self.measure.defaultLineHeight(for: face)
  }

  func textRange(_ r: NSRange) -> NSTextRange? {
    guard let tlm = textLayoutManager, let cm = tlm.textContentManager else { return nil }
    let doc = cm.documentRange.location
    guard let a = cm.location(doc, offsetBy: r.location), let b = cm.location(a, offsetBy: r.length) else { return nil }
    return NSTextRange(location: a, end: b)
  }
  func textOffset(_ l: NSTextLocation) -> Int {
    guard let tlm = textLayoutManager else { return 0 }
    return tlm.offset(from: tlm.documentRange.location, to: l)
  }

  /// In the view's coordinates; a space's width at a line's end.
  func caretRect(_ offset: Int) -> NSRect {
    if textLayoutManager != nil { return caretRect2(offset) }
    guard let lm = layoutManager, let tc = textContainer else { return .zero }
    let ns = string as NSString, length = ns.length, origin = textContainerOrigin
    var r: NSRect
    if length == 0 || (offset >= length && lm.extraLineFragmentTextContainer != nil) {
      /* the last line laid out, not all of it: the whole text laid out was 46 ms on 121,000 characters */
      if length == 0 { lm.ensureLayout(for: tc) } else { lm.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1)) }
      let extra = lm.extraLineFragmentRect
      r = NSRect(x: extra.minX + tc.lineFragmentPadding, y: extra.minY, width: spaceWidth(at: offset),
                 height: extra.height > 0 ? extra.height : textLineHeight)
    } else if offset >= length {
      let glyph = lm.glyphIndexForCharacter(at: length - 1)
      let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
      let box = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
      r = NSRect(x: box.maxX, y: fragment.minY, width: spaceWidth(at: offset), height: fragment.height)
    } else {
      let glyph = lm.glyphIndexForCharacter(at: max(0, offset))
      let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
      var box = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
      // Write.md: the letter's own place and advance. Its bounding box takes in the ink that hangs over, which in a
      // large serif or an italic is far wider than the letter and starts to its left.
      var effective = NSRange()
      _ = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &effective)
      let x = fragment.minX + lm.location(forGlyphAt: glyph).x
      if glyph + 1 < NSMaxRange(effective) {
        let next = fragment.minX + lm.location(forGlyphAt: glyph + 1).x
        if next > x { box = NSRect(x: x, y: box.minY, width: next - x, height: box.height) }
      } else if box.width >= 1 {
        box = NSRect(x: x, y: box.minY, width: max(1, box.maxX - x), height: box.height)
      }
      let newline = ns.character(at: offset) == 0x0A
      r = NSRect(x: box.minX, y: fragment.minY, width: newline || box.width < 1 ? spaceWidth(at: offset) : box.width, height: fragment.height)
    }
    return r.offsetBy(dx: origin.x, dy: origin.y)
  }

  private func caretRect2(_ offset: Int) -> NSRect {
    guard let tlm = textLayoutManager else { return .zero }
    let ns = string as NSString, length = ns.length, o = max(0, min(offset, length))
    guard let range = textRange(NSRange(location: o, length: o < length ? 1 : 0)) else { return .zero }
    /* on TextKit 2 a place is the sum of the heights above it, exact only when they are laid out */
    tlm.ensureLayout(for: NSTextRange(location: tlm.documentRange.location, end: range.endLocation) ?? range)
    var frame = NSRect.zero
    tlm.enumerateTextSegments(in: range, type: .standard, options: [.rangeNotRequired]) { _, f, _, _ in frame = f; return false }
    if frame.height <= 0 { frame.size.height = textLineHeight }
    if o >= length || ns.character(at: o) == 0x0A || frame.width < 1 { frame.size.width = spaceWidth(at: o) }
    return frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
  }

  func offset(at point: NSPoint) -> Int {
    if textLayoutManager != nil { return offset2(at: point) }
    guard let lm = layoutManager, let tc = textContainer else { return 0 }
    let ns = string as NSString, length = ns.length
    if length == 0 { return 0 }
    let p = NSPoint(x: max(0, point.x - textContainerOrigin.x), y: point.y - textContainerOrigin.y)
    /* not the whole text laid out: vim asks this at every j and k, and the whole was 46 ms on 121,000 characters */
    lm.ensureLayout(forBoundingRect: NSRect(x: 0, y: p.y, width: tc.size.width, height: 1), in: tc)
    lm.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1))
    if lm.extraLineFragmentTextContainer != nil && p.y >= lm.extraLineFragmentRect.minY { return length }
    let glyph = lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: nil)
    let index = lm.characterIndexForGlyph(at: glyph)
    if index >= length { return length }
    let box = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
    // only at the text's end: at a soft wrap the place after a visual line's last character is the next line's first
    if p.x >= box.maxX && index == length - 1 && ns.character(at: index) != 0x0A { return length }
    return index
  }
  /* TextKit 2 gives the nearest place between characters, not the character under the point */
  private func offset2(at point: NSPoint) -> Int {
    guard let tlm = textLayoutManager else { return 0 }
    let length = (string as NSString).length
    if length == 0 { return 0 }
    let p = NSPoint(x: max(0, point.x - textContainerOrigin.x), y: point.y - textContainerOrigin.y)
    tlm.ensureLayout(for: NSRect(x: 0, y: p.y - 1, width: textContainer?.size.width ?? bounds.width, height: 2))
    guard let fragment = tlm.textLayoutFragment(for: p) else {
      var last: NSTextLayoutFragment?
      tlm.enumerateTextLayoutFragments(from: tlm.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { f in last = f; return false }
      if let last, p.y < last.layoutFragmentFrame.minY { return 0 }
      return length
    }
    let start = textOffset(fragment.rangeInElement.location), frame = fragment.layoutFragmentFrame
    let local = NSPoint(x: p.x - frame.minX, y: p.y - frame.minY)
    let lines = fragment.textLineFragments
    guard let line = lines.first(where: { local.y < $0.typographicBounds.maxY }) ?? lines.last else { return start }
    let at = NSPoint(x: local.x - line.typographicBounds.minX, y: line.glyphOrigin.y)
    let lo = line.characterRange.location, hi = NSMaxRange(line.characterRange)
    var i = line.characterIndex(for: at)
    if i > lo && line.locationForCharacter(at: i).x > at.x { i -= 1 }
    if i >= hi { i = max(lo, hi - 1) }
    let index = start + i
    if index >= length - 1 && (string as NSString).character(at: length - 1) != 0x0A && i == hi - 1 && at.x >= line.locationForCharacter(at: hi).x { return length }
    return min(index, length)
  }

  /* called by the engine's driver */
  func engineStatus(mode: String, keys: String, cursor: Int, style: String) {
    setMode(Mode(rawValue: mode) ?? .normal)
    pendingKeys = keys
    setCursor(cursor, style: style)
    chrome?.vimStatus(mode: mode, keys: keys)
  }
  /// For the engine's suite; NaN leaves a dimension as it is.
  func engineSetSize(_ width: Double, _ height: Double) {
    guard let scrollView = enclosingScrollView else { return }
    var frame = scrollView.frame
    if !width.isNaN { frame.size.width = width }
    if !height.isNaN { frame.size.height = height }
    engine {
      scrollView.frame = frame
      if let tlm = textLayoutManager { tlm.ensureLayout(for: tlm.documentRange) }
      else if let lm = layoutManager, let tc = textContainer { lm.ensureLayout(for: tc) }
    }
  }
  func engineFocus() {
    guard let window, window.firstResponder !== self else { return }
    engine { _ = window.makeFirstResponder(self) }
  }

  func engineReplace(_ from: Int, _ to: Int, _ text: String) {
    let length = (string as NSString).length
    let a = max(0, min(from, length)), b = max(a, min(to, length))
    let range = NSRange(location: a, length: b - a)
    engine {
      if shouldChangeText(in: range, replacementString: text) {
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        didChangeText()
      }
    }
  }

  /// Anchor and head pairs; a view shows ranges, so an empty one beside others is dropped.
  func engineSelect(_ flat: [Any], _ primary: Int) {
    let numbers = flat.map { ($0 as? NSNumber)?.intValue ?? 0 }, length = (string as NSString).length
    var ranges: [NSRange] = []
    var i = 0
    while i + 1 < numbers.count {
      let a = min(max(0, numbers[i]), length), b = min(max(0, numbers[i + 1]), length)
      ranges.append(NSRange(location: min(a, b), length: abs(b - a)))
      i += 2
    }
    if ranges.count > 1 { ranges = ranges.filter { $0.length > 0 } }
    if ranges.isEmpty {
      let p = primary * 2 + 1 < numbers.count ? min(max(0, numbers[primary * 2 + 1]), length) : 0
      ranges = [NSRange(location: p, length: 0)]
    }
    engine { selectedRanges = ranges.map { NSValue(range: $0) } }
  }

  /// Clear of the clip view's content insets, which NSView's scrollToVisible counts as shown.
  func reveal(_ rect: NSRect) {
    guard let insets = enclosingScrollView?.contentView.contentInsets, insets.top > 0 || insets.bottom > 0 else { _ = scrollToVisible(rect); return }
    _ = scrollToVisible(NSRect(x: rect.minX, y: rect.minY - insets.top, width: rect.width, height: rect.height + insets.top + insets.bottom))
  }
  /// NSTextView's own goes through TextKit 1's layout manager for what is off screen, which a TextKit 2 view must never
  /// be asked for.
  open override func scrollRangeToVisible(_ range: NSRange) { reveal(range: range) }

  /// Scrolled to again until its line is shown: TextKit 1 estimates what is not laid out (non-contiguous layout), and a
  /// jump scrolled once missed its line on 5 to 6 of 10 jumps in Markdown thick with lists or formulas.
  func reveal(range: NSRange, margin: CGFloat = 0) {
    func box() -> NSRect { revealBox(range) }
    for _ in 0..<4 {
      reveal(box().insetBy(dx: 0, dy: -margin))
      layOutShown()
      let b = box(), insets = enclosingScrollView?.contentView.contentInsets ?? NSEdgeInsets()
      let shown = NSRect(x: visibleRect.minX, y: visibleRect.minY + insets.top, width: visibleRect.width, height: max(0, visibleRect.height - insets.top - insets.bottom))
      if b.minY >= shown.minY - 0.5 && b.maxY <= shown.maxY + 0.5 { break }
    }
  }
  /// Write.md: Vim's scroll to show its cursor, after G, n, a search: open, so that the editor can put the cursor's
  /// line where it keeps it (Typewriter Mode) in one move rather than at the edge of the pane first.
  open func revealForVim(_ offset: Int, margin: CGFloat) { reveal(range: NSRange(location: offset, length: 0), margin: margin) }
  /// Overridden by a subclass that draws its own text over some ranges.
  func revealBox(_ range: NSRange) -> NSRect { caretRect(range.location).union(caretRect(NSMaxRange(range))) }
  func layOutShown() {
    if let tlm = textLayoutManager { layOutDownTo(visibleRect.maxY); tlm.textViewportLayoutController.layoutViewport() }
    else if let lm = layoutManager, let tc = textContainer {
      lm.ensureLayout(forBoundingRect: visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y), in: tc)
    }
  }
  /// On TextKit 2 a paragraph's place is the sum of the heights above it
  /// (restyling lines dropped the layout of what follows: 17 of 166 paragraphs laid out after ten jumps).
  func layOutDownTo(_ y: CGFloat) {
    guard let tlm = textLayoutManager else { return }
    let bottom = y - textContainerOrigin.y
    tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { $0.layoutFragmentFrame.minY <= bottom }
  }
  open override func viewWillDraw() {
    if textLayoutManager != nil { layOutDownTo(visibleRect.maxY) }
    super.viewWillDraw()
  }

  func scrollInfo() -> [Double] {
    if let scrollView = enclosingScrollView {
      let visible = scrollView.documentVisibleRect
      return [visible.minX, visible.minY, bounds.width, bounds.height, visible.width, visible.height].map { Double($0) }
    }
    return [0, 0, bounds.width, bounds.height, bounds.width, bounds.height].map { Double($0) }
  }

  func engineScroll(_ x: Double, _ y: Double) {
    guard let scrollView = enclosingScrollView else { return }
    let visible = scrollView.documentVisibleRect
    // kept within the document, as a browser keeps scrollTop
    let maxX = max(0, bounds.width - visible.width), maxY = max(0, bounds.height - visible.height)
    let to = NSPoint(x: min(max(0, x.isNaN ? visible.minX : x), maxX), y: min(max(0, y.isNaN ? visible.minY : y), maxY))
    engine {
      scrollView.contentView.scroll(to: to)
      scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    vimScrolled()
  }

  /// Write.md: Vim scrolled the pane itself (<C-e>, <C-y>, zt, zb, <C-d>): the editor leaves it where Vim put it.
  open func vimScrolled() {}

  /// The search's matches, as [location, length] pairs, drawn on the text as a temporary background.
  func highlightMatches(_ flat: [Any]) {   /* not highlight(_:), which is NSTextView's Highlight action */
    let numbers = flat.map { ($0 as? NSNumber)?.intValue ?? 0 }
    mark(stride(from: 0, to: numbers.count - 1, by: 2).map { NSRange(location: numbers[$0], length: numbers[$0 + 1]) })
  }
  /// Each marking replaces the last. Only marks within a screen of what is shown are drawn: a temporary attribute costs a
  /// tenth of a millisecond, and ten thousand took more than a second.
  func mark(_ ranges: [NSRange]) {
    let length = (string as NSString).length
    marks = ranges.filter { NSMaxRange($0) <= length }.sorted { $0.location < $1.location }
    highlightCount = ranges.count
    unpaint()
    painted = nil
    if !marks.isEmpty { followScroll(); markShown() }
    didMark()
  }
  /// True when it painted again.
  @discardableResult func markShown(force: Bool = false) -> Bool {
    guard !marks.isEmpty else { return false }
    let seen = shownCharacters(screens: 0)
    if !force, let p = painted, seen.length == 0 || (seen.location >= p.location && NSMaxRange(seen) <= NSMaxRange(p)) { return false }
    unpaint()
    let span = shownCharacters(screens: 1)
    painted = span
    var lo = 0, hi = marks.count
    while lo < hi { let m = (lo + hi) / 2; if NSMaxRange(marks[m]) <= span.location { lo = m + 1 } else { hi = m } }
    var here: [NSRange] = []
    var i = lo
    while i < marks.count, marks[i].location <= NSMaxRange(span) { if paintsMark(marks[i]) { here.append(marks[i]) }; i += 1 }
    if let tlm = textLayoutManager {
      for r in here { if let tr = textRange(r) { tlm.addRenderingAttribute(.backgroundColor, value: Self.found, for: tr) } }
    } else if let lm = layoutManager {
      for r in here { lm.addTemporaryAttribute(.backgroundColor, value: Self.found, forCharacterRange: r) }
    }
    return true
  }
  private func unpaint() {
    let length = (string as NSString).length
    let r = painted.map { NSIntersectionRange($0, NSRange(location: 0, length: length)) } ?? NSRange(location: 0, length: length)
    if let tlm = textLayoutManager {
      let tr = painted == nil ? tlm.documentRange : textRange(r) ?? tlm.documentRange
      tlm.removeRenderingAttribute(.backgroundColor, for: tr)
    } else if let lm = layoutManager {
      lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r)
    }
  }
  private func shownCharacters(screens: CGFloat) -> NSRange {
    let length = (string as NSString).length
    let v = visibleRect, o = textContainerOrigin
    let r = NSRect(x: 0, y: v.minY - screens * v.height - o.y, width: max(1, bounds.width), height: v.height * (1 + 2 * screens))
    if let tlm = textLayoutManager {
      func at(_ y: CGFloat, _ end: Bool) -> Int {
        guard let f = tlm.textLayoutFragment(for: CGPoint(x: 0, y: y)) else { return y <= 0 ? 0 : length }
        return textOffset(end ? f.rangeInElement.endLocation : f.rangeInElement.location)
      }
      let a = at(max(0, r.minY), false), b = max(a, at(r.maxY, true))
      return NSRange(location: a, length: b - a)
    }
    guard let lm = layoutManager, let tc = textContainer else { return NSRange(location: 0, length: length) }
    let g = lm.glyphRange(forBoundingRect: NSRect(x: 0, y: max(0, r.minY), width: tc.size.width, height: r.height), in: tc)
    return lm.characterRange(forGlyphRange: g, actualGlyphRange: nil)
  }
  private func followScroll() {
    guard !followingScroll, let clip = enclosingScrollView?.contentView else { return }
    followingScroll = true
    clip.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(self, selector: #selector(scrolledForMarks), name: NSView.boundsDidChangeNotification, object: clip)
  }
  @objc private func scrolledForMarks() { markShown() }
  private var marks: [NSRange] = [], painted: NSRange?, followingScroll = false
  /// For a subclass that draws its own text over some ranges, told by `didMark` when the marks change.
  func marks(in r: NSRange) -> [NSRange] {
    var lo = 0, hi = marks.count
    while lo < hi { let m = (lo + hi) / 2; if NSMaxRange(marks[m]) <= r.location { lo = m + 1 } else { hi = m } }
    var out: [NSRange] = [], i = lo
    while i < marks.count, marks[i].location < NSMaxRange(r) { out.append(marks[i]); i += 1 }
    return out
  }
  func didMark() {}
  /// False where a subclass draws its own text and marks it itself: a painted mark would show through as a stray box.
  func paintsMark(_ r: NSRange) -> Bool { true }
  static var found: NSColor { .findHighlightColor.withAlphaComponent(0.45) }
  /// For the self-test.
  private(set) var highlightCount = 0

  // MARK: keys as a browser names them

  static func keyboardEvent(_ event: NSEvent) -> [String: Any] {
    let flags = event.modifierFlags
    var key = specialKeys[event.keyCode] ?? ""
    if key.isEmpty {
      let typed = flags.contains(.control) ? event.charactersIgnoringModifiers : event.characters
      key = typed ?? ""
      if key.isEmpty { key = "Dead" }
      else if let scalar = key.unicodeScalars.first, scalar.value < 0x20 || scalar.value == 0x7F {
        key = event.charactersIgnoringModifiers ?? key
      }
    }
    return ["key": key, "code": codes[event.keyCode] ?? "", "ctrlKey": flags.contains(.control),
            "altKey": flags.contains(.option), "metaKey": flags.contains(.command), "shiftKey": flags.contains(.shift)]
  }

  static func isDeadKey(_ event: NSEvent) -> Bool {
    specialKeys[event.keyCode] == nil && (event.characters ?? "").isEmpty
  }

  static let specialKeys: [UInt16: String] = [
    53: "Escape", 36: "Enter", 76: "Enter", 51: "Backspace", 117: "Delete", 48: "Tab",
    123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp",
    115: "Home", 119: "End", 116: "PageUp", 121: "PageDown", 114: "Insert",
  ]

  /// By macOS virtual key code: vim falls back on KeyboardEvent.code for a key whose letter is not ASCII (ф is KeyA).
  static let codes: [UInt16: String] = {
    var codes: [UInt16: String] = [49: "Space", 53: "Escape", 36: "Enter", 51: "Backspace", 48: "Tab"]
    let letters: [(String, UInt16)] = [("A", 0), ("S", 1), ("D", 2), ("F", 3), ("H", 4), ("G", 5), ("Z", 6), ("X", 7),
      ("C", 8), ("V", 9), ("B", 11), ("Q", 12), ("W", 13), ("E", 14), ("R", 15), ("Y", 16), ("T", 17), ("O", 31),
      ("U", 32), ("I", 34), ("P", 35), ("L", 37), ("J", 38), ("K", 40), ("N", 45), ("M", 46)]
    for (letter, code) in letters { codes[code] = "Key" + letter }
    let digits: [(String, UInt16)] = [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("9", 25),
      ("7", 26), ("8", 28), ("0", 29)]
    for (digit, code) in digits { codes[code] = "Digit" + digit }
    let others: [UInt16: String] = [24: "Equal", 27: "Minus", 30: "BracketRight", 33: "BracketLeft", 39: "Quote",
      41: "Semicolon", 42: "Backslash", 43: "Comma", 44: "Slash", 47: "Period", 50: "Backquote"]
    codes.merge(others) { a, _ in a }
    return codes
  }()
}

private extension CGFloat {
  var nonZero: CGFloat? { self > 0 ? self : nil }
}
