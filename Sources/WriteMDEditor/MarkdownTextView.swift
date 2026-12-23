/* Write.md's editor: a text view that shows a Markdown text styled and whole. Nothing is hidden or rendered; the marks
   are dimmed, and headings, emphasis, code and links take their look. Vim's keys come from VimTextView, which it is.
   On TextKit 1, which vim's keys are fast on. */
import AppKit
import VimMode

extension NSAttributedString.Key {
  /// On inline code and the lines of a code block: the layout manager draws the rounded background.
  nonisolated static let writeMDCode = NSAttributedString.Key("WriteMDCode")
  /// On every line of a code block, its fences and line breaks included: the layout manager draws one box behind all of it.
  nonisolated static let writeMDCodeBlock = NSAttributedString.Key("WriteMDCodeBlock")
  /// On `==highlighted==` text: the layout manager draws a faint box of the accent behind it.
  nonisolated static let writeMDHighlight = NSAttributedString.Key("WriteMDHighlight")
  /// On code and web addresses: not words, so the spelling check leaves them alone.
  nonisolated static let writeMDNoSpelling = NSAttributedString.Key("WriteMDNoSpelling")
  /// A temporary attribute: a match of the find panel, with its colour. A key of its own, drawn by the layout managers
  /// (drawFindMarks), so that vim's search marks (the background colour) and the panel's never clear each other.
  public nonisolated static let writeMDFindMark = NSAttributedString.Key("WriteMDFindMark")
}

nonisolated public extension NSLayoutManager {
  /// Draws the find panel's marks in `glyphsToShow`, a box behind each match as tall as its line. Called by a layout
  /// manager's drawBackground after its own backgrounds, the selection's among them, so that a selection does not hide
  /// the marks.
  func drawFindMarks(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    guard glyphsToShow.length > 0, let container = textContainers.first else { return }
    let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    var at = shown.location
    while at < NSMaxRange(shown) {
      var run = NSRange()
      let value = temporaryAttribute(.writeMDFindMark, atCharacterIndex: at, longestEffectiveRange: &run, in: shown)
      if let color = value as? NSColor, run.length > 0 {
        color.setFill()
        let glyphs = glyphRange(forCharacterRange: run, actualCharacterRange: nil)
        enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                in: container) { rect, _ in
          rect.offsetBy(dx: origin.x, dy: origin.y).fill(using: .sourceOver)
        }
      }
      at = max(NSMaxRange(run), at + 1)
    }
  }
}

/// A place in the text that a check found something at, with what it would put there instead.
nonisolated public struct EditorCorrection: Equatable, Sendable {
  public enum Kind: String, Sendable { case spelling, grammar, style }
  public var id: String
  public var range: NSRange
  public var message: String
  public var suggestions: [String]
  public var kind: Kind
  public var ruleID: String

  public init(id: String, range: NSRange, message: String, suggestions: [String], kind: Kind, ruleID: String) {
    self.id = id; self.range = range; self.message = message; self.suggestions = suggestions; self.kind = kind; self.ruleID = ruleID
  }
}

/// Draws the background of code: a rounded box as tall as the letters, not as the line.
nonisolated final class CodeBackgroundLayoutManager: NSLayoutManager {
  nonisolated(unsafe) var codeBackground = NSColor.clear
  /// Behind `==highlighted==` text.
  nonisolated(unsafe) var highlightBackground = NSColor.clear
  /// The wavy lines under what the checks found, each with its colour.
  nonisolated(unsafe) var squiggles: [(range: NSRange, color: NSColor)] = []

  /// Focus Mode: the characters drawn at full strength. The rest of the text, its marks and the wavy lines under it are
  /// drawn at `dimmedAlpha` of their colours. Nil: all of it at full strength. Only drawing changes, never the text's
  /// attributes, so the styling, the undo and the file know nothing of it.
  nonisolated(unsafe) var focusRange: NSRange?
  /// How much of its colour the text outside the focused block keeps.
  static let dimmedAlpha: CGFloat = 0.35

  /// The suggestions drawn in the text (SuggestionMarks.swift), in the order of their places.
  nonisolated(unsafe) var suggestionMarks: [SuggestionMark] = []
  nonisolated(unsafe) var suggestionColors = SuggestionColors.standard
  /// While set, the glyphs drawn are this colour, whatever their own: the old text of a suggestion.
  nonisolated(unsafe) var overrideGlyphColor: NSColor?

  func drawPlainGlyphs(_ glyphs: NSRange, at origin: NSPoint) { super.drawGlyphs(forGlyphRange: glyphs, at: origin) }

  override func showCGGlyphs(_ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<CGPoint>, count glyphCount: Int, font: NSFont,
                             textMatrix: CGAffineTransform, attributes: [NSAttributedString.Key: Any] = [:], in context: CGContext) {
    if let overrideGlyphColor { context.setFillColor(overrideGlyphColor.cgColor) }
    super.showCGGlyphs(glyphs, positions: positions, count: glyphCount, font: font, textMatrix: textMatrix, attributes: attributes, in: context)
  }

  override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    guard let focus = focusRange.map({ NSIntersectionRange($0, NSRange(location: 0, length: textStorage?.length ?? 0)) }),
          glyphsToShow.length > 0, let context = NSGraphicsContext.current?.cgContext else {
      drawGlyphsAndSquiggles(glyphsToShow, at: origin)
      return
    }
    // before the focused block, the block, after it: the parts outside it with the context's alpha lowered
    let focused = glyphRange(forCharacterRange: focus, actualCharacterRange: nil)
    let start = glyphsToShow.location, end = NSMaxRange(glyphsToShow)
    let from = min(max(focused.location, start), end), to = min(max(NSMaxRange(focused), from), end)
    func draw(_ part: NSRange, dimmed: Bool) {
      guard part.length > 0 else { return }
      if dimmed {
        context.saveGState()
        context.setAlpha(Self.dimmedAlpha)
      }
      drawGlyphsAndSquiggles(part, at: origin)
      if dimmed { context.restoreGState() }
    }
    for part in [NSRange(location: start, length: from - start), NSRange(location: to, length: end - to)] where part.length > 0 {
      // letters given a colour of their own for a solid box behind them (the find panel's current match, the block
      // cursor's letter) are not dimmed: at a third of that colour they would not read on the box
      let characters = characterRange(forGlyphRange: part, actualGlyphRange: nil)
      var at = characters.location
      while at < NSMaxRange(characters) {
        var run = NSRange()
        let recoloured = temporaryAttribute(.foregroundColor, atCharacterIndex: at, longestEffectiveRange: &run, in: characters) != nil
        draw(NSIntersectionRange(glyphRange(forCharacterRange: run, actualCharacterRange: nil), part), dimmed: !recoloured)
        at = max(NSMaxRange(run), at + 1)
      }
    }
    draw(NSRange(location: from, length: to - from), dimmed: false)
  }

  private func drawGlyphsAndSquiggles(_ glyphsToShow: NSRange, at origin: NSPoint) {
    drawGlyphsMarkingSuggestions(glyphsToShow, at: origin)
    defer { drawSuggestionMarks(glyphsToShow, at: origin) }
    guard !squiggles.isEmpty, let storage = textStorage, let container = textContainers.first else { return }
    let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    for squiggle in squiggles {
      let range = NSIntersectionRange(squiggle.range, NSRange(location: 0, length: storage.length))
      guard range.length > 0, NSIntersectionRange(range, shown).length > 0 else { continue }
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let part = NSIntersectionRange(glyphs, lineGlyphs)
        guard part.length > 0 else { return }
        let box = self.boundingRect(forGlyphRange: part, in: container)
        // CSS: a wavy underline, 3px under the baseline
        let y = fragment.minY + self.location(forGlyphAt: part.location).y + 3 + origin.y
        let path = NSBezierPath()
        var x = box.minX + origin.x
        let end = box.maxX + origin.x
        path.move(to: NSPoint(x: x, y: y))
        var up = true
        while x < end {
          let next = min(end, x + 2)
          path.line(to: NSPoint(x: next, y: y + (up ? 1.5 : 0)))
          up.toggle()
          x = next
        }
        path.lineWidth = 1
        path.lineJoinStyle = .round
        squiggle.color.setStroke()
        path.stroke()
      }
    }
  }

  override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    defer { drawFindMarks(forGlyphRange: glyphsToShow, at: origin) }   // over the code's boxes and the selection
    guard let storage = textStorage, let container = textContainers.first, glyphsToShow.length > 0 else { return }
    let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    codeBackground.setFill()
    // a code block: one box as wide as the column, its corners round where it begins and ends
    let whole = NSRange(location: 0, length: storage.length)
    storage.enumerateAttribute(.writeMDCodeBlock, in: shown) { value, range, _ in
      guard value != nil else { return }
      var block = NSRange()
      _ = storage.attribute(.writeMDCodeBlock, at: range.location, longestEffectiveRange: &block, in: whole)
      let blockGlyphs = glyphRange(forCharacterRange: block, actualCharacterRange: nil)
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let rect = NSRect(x: origin.x, y: fragment.minY + origin.y, width: container.size.width, height: fragment.height)
        Self.box(rect, roundTop: lineGlyphs.location <= blockGlyphs.location,
                 roundBottom: NSMaxRange(lineGlyphs) >= NSMaxRange(blockGlyphs)).fill()
      }
    }
    drawLetterBoxes(.writeMDHighlight, color: highlightBackground, in: shown, origin: origin)
    drawSuggestionBackgrounds(in: shown, origin: origin)
    codeBackground.setFill()
    storage.enumerateAttribute(.writeMDCode, in: shown) { value, range, _ in
      guard value != nil else { return }
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        var part = NSIntersectionRange(glyphs, lineGlyphs)
        // not the line break at the end of a line of a code block
        while part.length > 0 {
          let last = self.characterIndexForGlyph(at: NSMaxRange(part) - 1)
          guard last < storage.length, MarkdownHighlighter.isLineBreak((storage.string as NSString).character(at: last)) else { break }
          part.length -= 1
        }
        guard part.length > 0 else { return }
        let box = self.boundingRect(forGlyphRange: part, in: container)
        let index = self.characterIndexForGlyph(at: part.location)
        let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
        let baseline = fragment.minY + self.location(forGlyphAt: part.location).y
        // CSS: padding 1px 4px, radius 3px. The 4px is not room in the line here, so the box reaches 2px out.
        let rect = NSRect(x: box.minX - 2 + origin.x, y: baseline - font.ascender - 1 + origin.y,
                          width: box.width + 4, height: font.ascender - font.descender + 2)
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
      }
    }
  }
}

nonisolated extension CodeBackgroundLayoutManager {
  /// A rounded box as tall as the letters behind each run of text with `key`, on each line it is on.
  func drawLetterBoxes(_ key: NSAttributedString.Key, color: NSColor, in shown: NSRange, origin: NSPoint) {
    guard let storage = textStorage, let container = textContainers.first else { return }
    color.setFill()
    storage.enumerateAttribute(key, in: shown) { value, range, _ in
      guard value != nil else { return }
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let part = NSIntersectionRange(glyphs, lineGlyphs)
        guard part.length > 0 else { return }
        let box = self.boundingRect(forGlyphRange: part, in: container)
        let font = storage.attribute(.font, at: self.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
        let baseline = fragment.minY + self.location(forGlyphAt: part.location).y
        let rect = NSRect(x: box.minX - 1 + origin.x, y: baseline - font.ascender - 1 + origin.y,
                          width: box.width + 2, height: font.ascender - font.descender + 2)
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
      }
    }
  }

  /// How far a code block's lines are set in from the sides of its box, which is as wide as the column.
  static let blockInset: CGFloat = 12

  /// A box with its upper or lower corners round, in the text view's coordinates, where y grows downwards.
  static func box(_ rect: NSRect, roundTop: Bool, roundBottom: Bool, radius: CGFloat = 6) -> NSBezierPath {
    let top = roundTop ? radius : 0, bottom = roundBottom ? radius : 0
    let path = NSBezierPath()
    path.move(to: NSPoint(x: rect.minX + top, y: rect.minY))
    path.line(to: NSPoint(x: rect.maxX - top, y: rect.minY))
    if top > 0 { path.curve(to: NSPoint(x: rect.maxX, y: rect.minY + top), controlPoint1: NSPoint(x: rect.maxX, y: rect.minY), controlPoint2: NSPoint(x: rect.maxX, y: rect.minY)) }
    path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - bottom))
    if bottom > 0 { path.curve(to: NSPoint(x: rect.maxX - bottom, y: rect.maxY), controlPoint1: NSPoint(x: rect.maxX, y: rect.maxY), controlPoint2: NSPoint(x: rect.maxX, y: rect.maxY)) }
    path.line(to: NSPoint(x: rect.minX + bottom, y: rect.maxY))
    if bottom > 0 { path.curve(to: NSPoint(x: rect.minX, y: rect.maxY - bottom), controlPoint1: NSPoint(x: rect.minX, y: rect.maxY), controlPoint2: NSPoint(x: rect.minX, y: rect.maxY)) }
    path.line(to: NSPoint(x: rect.minX, y: rect.minY + top))
    if top > 0 { path.curve(to: NSPoint(x: rect.minX + top, y: rect.minY), controlPoint1: NSPoint(x: rect.minX, y: rect.minY), controlPoint2: NSPoint(x: rect.minX, y: rect.minY)) }
    path.close()
    return path
  }
}

/// Who answers the Edit menu's Find items for a text view, in place of the system's find bar: Write.md's find panel.
@MainActor public protocol FindActionHandler: AnyObject {
  func performFind(_ action: NSTextFinder.Action, for textView: NSTextView)
  func canPerformFind(_ action: NSTextFinder.Action, for textView: NSTextView) -> Bool
}

public enum FindActions {
  /// The Find item a menu item or a control stands for, by its tag, as the system's items carry it.
  public static func action(of sender: Any?) -> NSTextFinder.Action? {
    let tag = (sender as? NSValidatedUserInterfaceItem)?.tag ?? (sender as? NSControl)?.tag
    return tag.flatMap(NSTextFinder.Action.init(rawValue:))
  }
}

public extension NSView {
  /// Another view is over this one where the event is, such as the find panel floating over the text: that view picks
  /// the pointer there, and this one leaves it alone.
  func isCovered(at event: NSEvent) -> Bool {
    guard let content = window?.contentView else { return false }
    let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
    guard let hit = content.hitTest(point) else { return false }
    return hit !== self && !hit.isDescendant(of: self)
  }
}

open class MarkdownTextView: VimTextView {
  open override class var setsUpPlainTextLook: Bool { false }

  public var theme = EditorTheme.dark {
    didSet {
      guard theme != oldValue else { return }
      applyLook()
      restyleAll()
      // a new size of text moves the caret's line: back to the middle
      centerCaretLine(animated: false)
    }
  }

  /// The space around the text. The sides and the foot are the Electron app's (`.cm-content` and `.cm-line`); the top
  /// is less than its 60, now that the strip above the text is not empty.
  public static let topPadding: CGFloat = 24
  static let bottomPadding: CGFloat = 200, sidePadding: CGFloat = 42
  /// In a pane narrower than `narrowPane` the sides give way to the text: half the padding and no more.
  static let narrowSidePadding: CGFloat = 20, narrowPane: CGFloat = 400

  /// The column of text in a pane `available` wide: how wide it is and how far in from the pane's left it starts.
  /// At most `contentWidth` with the side padding counted in it, centred. The editor's and the preview's are the same.
  public static func column(contentWidth: CGFloat, available: CGFloat) -> (width: CGFloat, side: CGFloat) {
    let padding = available < narrowPane ? narrowSidePadding : sidePadding
    let width = max(80, min(contentWidth, available) - 2 * padding)
    return (width, max(padding, ((available - width) / 2).rounded(.down)))
  }

  private let storage = NSTextStorage()
  private let codeLayout = CodeBackgroundLayoutManager()

  /// What the checks found, drawn as wavy lines. Their places follow the text as it is typed in.
  public var corrections: [EditorCorrection] = [] { didSet { showCorrections() } }
  /// The colours of the three kinds of line.
  public var correctionColors: [EditorCorrection.Kind: NSColor] = [.spelling: .systemRed, .grammar: .systemBlue, .style: .systemOrange] {
    didSet { showCorrections() }
  }
  /// A click on a wavy line: what is under it, and where the click was, in the window.
  public var onCorrectionClick: ((EditorCorrection, NSPoint) -> Void)?

  private func showCorrections() {
    codeLayout.squiggles = corrections.filter { $0.range.length > 0 }.sorted { $0.range.location < $1.range.location }
      .map { ($0.range, correctionColors[$0.kind] ?? .systemRed) }
    setNeedsDisplay(visibleRect)
  }

  /// The correction at a place in the text, its ends counted in.
  public func correction(at location: Int) -> EditorCorrection? {
    corrections.first { location >= $0.range.location && location <= NSMaxRange($0.range) }
  }

  /// Puts `suggestion` in place of what a correction marks, with the caret after it. One step of undo.
  public func apply(_ correction: EditorCorrection, suggestion: String) {
    guard let current = corrections.first(where: { $0.id == correction.id }) else { return }
    insertText(suggestion, replacementRange: current.range)
    setSelectedRange(NSRange(location: current.range.location + (suggestion as NSString).length, length: 0))
    window?.makeFirstResponder(self)
  }

  /// A change of `removed` units at `location` to `inserted` units: each correction's ends move with the text around
  /// them, and one whose own text is gone is dropped.
  private func remapCorrections(location: Int, removed: Int, inserted: Int) {
    guard !corrections.isEmpty else { return }
    let end = location + removed
    func map(_ position: Int, after: Bool) -> Int {
      if position < location { return position }
      if position > end { return position + inserted - removed }
      if position == location, position == end { return after ? location + inserted : location }
      if position == location { return location }
      if position == end { return location + inserted }
      return after ? location + inserted : location
    }
    var kept: [EditorCorrection] = []
    for var correction in corrections {
      let from = map(correction.range.location, after: true)
      let to = map(NSMaxRange(correction.range), after: false)
      guard to > from else { continue }
      correction.range = NSRange(location: from, length: to - from)
      kept.append(correction)
    }
    corrections = kept
  }

  // MARK: suggestions

  /// An agent's suggestions, drawn in the text (SuggestionMarks.swift). Their places follow the text as it is typed in,
  /// and one whose old text is changed is no longer drawn; whoever set them sets them again after a change.
  public var suggestionMarks: [SuggestionMark] = [] {
    didSet {
      guard !remappingSuggestions, suggestionMarks != oldValue else { return }
      showSuggestionMarks(replacing: oldValue)
    }
  }
  public var suggestionColors = SuggestionColors.standard {
    didSet {
      codeLayout.suggestionColors = suggestionColors
      setNeedsDisplay(bounds)
    }
  }
  /// A click on a suggestion's marks: its id, and where the click was, in the window.
  public var onSuggestionClick: ((String, NSPoint) -> Void)?
  private var remappingSuggestions = false
  /// Where letters kept the room of a suggestion that is gone: their kern is taken off once the change is over.
  private var leftoverKerns: [Int] = []

  private func showSuggestionMarks(replacing old: [SuggestionMark]) {
    // not in the middle of a change to the storage: after it
    guard storage.editedMask.isEmpty else {
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        MainActor.assumeIsolated { self?.showSuggestionMarks(replacing: old) }
      }
      return
    }
    storage.beginEditing()
    for mark in old {
      if let anchor = codeLayout.anchor(of: mark.range) { storage.removeAttribute(.kern, range: anchor) }
    }
    codeLayout.suggestionMarks = suggestionMarks.sorted { $0.range.location < $1.range.location }
    addSuggestionKerns(in: NSRange(location: 0, length: storage.length))
    storage.endEditing()
    setNeedsDisplay(bounds)
  }

  /// The room for each suggestion's green text whose last old letter is in `range`: a kern on that letter.
  private func addSuggestionKerns(in range: NSRange) {
    guard !suggestionMarks.isEmpty else { return }
    let limit = (textContainer?.size.width ?? 600) * CodeBackgroundLayoutManager.insertWidthShare
    for mark in suggestionMarks where !mark.insert.isEmpty {
      guard let anchor = codeLayout.anchor(of: mark.range), anchor.location >= range.location, anchor.location < NSMaxRange(range) else { continue }
      let font = storage.attribute(.font, at: anchor.location, effectiveRange: nil) as? NSFont ?? bodyFont
      storage.addAttribute(.kern, value: CodeBackgroundLayoutManager.insertRoom(mark.insert, font: font, limit: limit), range: anchor)
    }
  }

  /// A change of `removed` units at `location` to `inserted` units: each suggestion's place moves with the text around
  /// it, and one whose old text the change touched is no longer drawn.
  private func remapSuggestions(location: Int, removed: Int, inserted: Int) {
    guard !suggestionMarks.isEmpty else { return }
    let end = location + removed, delta = inserted - removed
    var kept: [SuggestionMark] = []
    for var mark in suggestionMarks {
      let a = mark.range.location, b = NSMaxRange(mark.range)
      let touched = (location < b && end > a) || (removed == 0 && location > a && location < b)
      if touched {
        // its letter with the room, where it is now, when the change did not take it
        if let anchor = codeLayout.anchor(of: mark.range) {
          if anchor.location >= end { leftoverKerns.append(anchor.location + delta) } else if anchor.location < location { leftoverKerns.append(anchor.location) }
        }
        continue
      }
      if a >= end { mark.range.location += delta }
      kept.append(mark)
    }
    leftoverKerns = leftoverKerns.map { $0 >= end ? $0 + delta : $0 }
    remappingSuggestions = true
    suggestionMarks = kept
    remappingSuggestions = false
    codeLayout.suggestionMarks = kept.sorted { $0.range.location < $1.range.location }
  }

  private func dropLeftoverKerns() {
    guard !leftoverKerns.isEmpty else { return }
    let length = storage.length, text = storage.string as NSString
    let places = leftoverKerns
    leftoverKerns = []
    storage.beginEditing()
    for place in places where place >= 0 && place < length {
      let letter = text.rangeOfComposedCharacterSequence(at: place)
      // not the room of a suggestion still shown
      guard !codeLayout.suggestionMarks.contains(where: { codeLayout.anchor(of: $0.range) == letter }) else { continue }
      storage.removeAttribute(.kern, range: letter)
    }
    storage.endEditing()
  }

  // MARK: cursors

  /// The letters' own height in the middle of a line's height: a line here is 1.75 times as tall as its letters, and a
  /// cursor as tall as the line looked too large beside the Electron app's, which was as tall as the letters.
  private func letterRect(_ rect: NSRect, at offset: Int) -> NSRect {
    let length = storage.length
    var font = typingAttributes[.font] as? NSFont ?? bodyFont
    for at in [offset, offset - 1] where at >= 0 && at < length {
      // the font of a line's own break is that line's; the letter before is the better guide at a line's end
      if let found = storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont { font = found; break }
    }
    let height = min(rect.height, (font.ascender - font.descender).rounded(.up))
    return NSRect(x: rect.minX, y: rect.minY + ((rect.height - height) / 2).rounded(.down), width: rect.width, height: height)
  }

  open override func blockCursorRect(_ rect: NSRect, at offset: Int) -> NSRect { letterRect(rect, at: offset) }
  /// A solid block when it has the keys, an outline when it has not, as the Electron app's.
  open override var blockCursorOpacity: (active: CGFloat, idle: CGFloat) { (1, 1) }

  private var cursorLetter: NSRange?
  /// The letter under the solid block is drawn in the colour that reads on it.
  public var blockCursorLetterColor = NSColor.white { didSet { blockCursorDidChange() } }

  open override func blockCursorDidChange() {
    if let old = cursorLetter, NSMaxRange(old) <= storage.length {
      codeLayout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: old)
    }
    cursorLetter = nil
    guard let offset = blockCursorOffset, isBlockCursorActive, offset < storage.length else { return }
    let range = (storage.string as NSString).rangeOfComposedCharacterSequence(at: offset)
    codeLayout.addTemporaryAttribute(.foregroundColor, value: blockCursorLetterColor, forCharacterRange: range)
    cursorLetter = range
  }

  private var keyObservers: [NSObjectProtocol] = []
  open override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    keyObservers.forEach(NotificationCenter.default.removeObserver(_:))
    keyObservers = []
    guard let window else { return }
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      keyObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.blockCursorDidChange()
          self?.setNeedsDisplay(self?.visibleRect ?? .zero)
        }
      })
    }
  }

  /// The line cursor: AppKit makes it as tall as the line; it is set to the letters' height each time AppKit places it.
  open override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
    super.updateInsertionPointStateAndRestartTimer(restartFlag)
    guard let indicator = subviews.first(where: { $0 is NSTextInsertionIndicator }) else { return }
    let fitted = letterRect(indicator.frame, at: selectedRange().location)
    if fitted.height < indicator.frame.height - 0.5 { indicator.frame = fitted }
  }

  // MARK: Focus Mode and Typewriter Mode

  /// Focus Mode: the block the caret is in at full strength, the rest of the text dimmed. Drawn so, the text's own
  /// attributes untouched.
  public var focusMode = false {
    didSet {
      guard focusMode != oldValue else { return }
      updateFocus()
    }
  }

  /// The characters of the blocks the selection is in, their line breaks included: a paragraph, a list item, a heading
  /// line, a whole quote, a table or a fenced code block, or a blank line alone. Found from the lines the highlighter
  /// keeps, so it costs a search and the lines of those blocks, not the text.
  func focusBlock(for selection: NSRange) -> NSRange? {
    guard !lines.isEmpty else { return nil }
    let length = storage.length
    let start = min(selection.location, length)
    let end = min(max(start, NSMaxRange(selection) - (selection.length > 0 ? 1 : 0)), length)
    let first = blockLines(at: lineIndex(at: start, in: lines)).lowerBound
    let last = blockLines(at: lineIndex(at: end, in: lines)).upperBound
    let from = lines[first].range.location
    return NSRange(location: from, length: NSMaxRange(lines[last].range) - from)
  }

  /// What block a line belongs to, as far as which lines go together: a quote is one block, whatever is in it.
  private enum BlockKind: Equatable { case text, alone, setext, fence, table, quote, frontMatter, blank }

  private func blockKind(_ line: MarkdownLine) -> BlockKind {
    if line.kind == .frontMatter { return .frontMatter }
    if line.quoteDepth > 0 { return .quote }
    // a heading's lines over its `===` or `---`, and that line: a heading, not the paragraph under it
    if line.setextLevel > 0 { return .setext }
    switch line.kind {
    case .setextUnderline: return .setext
    case .blank: return .blank
    case .heading, .thematicBreak: return .alone
    case .fenceOpen, .fencedCode, .fenceClose: return .fence
    case .tableRow, .tableDelimiter: return .table
    default: return .text
    }
  }

  /// The lines of the block line `index` is in.
  private func blockLines(at index: Int) -> ClosedRange<Int> {
    let kind = blockKind(lines[index])
    var first = index, last = index
    switch kind {
    case .blank, .alone:
      break
    case .fence:
      // up to its opening fence and down to its closing one, not into a code block next to it
      while first > 0, lines[first].kind != .fenceOpen, blockKind(lines[first - 1]) == .fence { first -= 1 }
      while last < lines.count - 1, lines[last].kind != .fenceClose, blockKind(lines[last + 1]) == .fence { last += 1 }
    case .setext:
      // up to the heading's first line and down to its underline, not into a heading next to it
      while first > 0, blockKind(lines[first - 1]) == .setext, !Self.isUnderline(lines[first - 1]) { first -= 1 }
      while last < lines.count - 1, !Self.isUnderline(lines[last]), blockKind(lines[last + 1]) == .setext { last += 1 }
    case .text:
      // a paragraph's lines; a list item's from the line with its mark to the next item
      while first > 0, !lines[first].startsItem, blockKind(lines[first - 1]) == .text { first -= 1 }
      while last < lines.count - 1, blockKind(lines[last + 1]) == .text, !lines[last + 1].startsItem { last += 1 }
    case .table, .quote, .frontMatter:
      while first > 0, blockKind(lines[first - 1]) == kind { first -= 1 }
      while last < lines.count - 1, blockKind(lines[last + 1]) == kind { last += 1 }
    }
    return first...last
  }

  private static func isUnderline(_ line: MarkdownLine) -> Bool {
    if case .setextUnderline = line.kind { return true }
    return false
  }

  /// The focused block found again for the selection: when it changed, the old block and the new one are drawn again,
  /// and nothing else. Turned on or off, what is on screen is drawn again.
  private func updateFocus() {
    let selection = selectedRanges.map(\.rangeValue)
    let new = focusMode ? selection.first.flatMap { first in
      focusBlock(for: NSUnionRange(first, selection.last ?? first))
    } : nil
    let old = codeLayout.focusRange
    guard new != old else { return }
    codeLayout.focusRange = new
    guard let old, let new else {
      // all of it, not the visible part alone: AppKit keeps what it drew around the pane, ahead of a scroll
      setNeedsDisplay(bounds)
      return
    }
    let whole = NSRange(location: 0, length: storage.length)
    for range in [old, new] {
      let shown = NSIntersectionRange(range, whole)
      if shown.length > 0 { codeLayout.invalidateDisplay(forCharacterRange: shown) }
    }
  }

  /// Follows the focused block through a change of `removed` units at `location` to `inserted` units, until the
  /// selection finds it again: so that the place it was drawn at is the one drawn again.
  private func remapFocus(location: Int, removed: Int, inserted: Int) {
    guard var focus = codeLayout.focusRange else { return }
    let oldEnd = location + removed
    if oldEnd <= focus.location {
      focus.location += inserted - removed
    } else if location < NSMaxRange(focus) {
      let end = max(NSMaxRange(focus), oldEnd) + inserted - removed
      focus.location = min(focus.location, location)
      focus.length = max(0, end - focus.location)
    }
    codeLayout.focusRange = focus
  }

  /// Typewriter Mode: the caret's line is kept at the middle of the pane while typing and moving with keys, and the text
  /// has room enough at its end for its last line to come up to the middle. Scrolling with the mouse is free; the next
  /// key brings the caret's line back.
  public var typewriterMode = false {
    didSet {
      guard typewriterMode != oldValue else { return }
      layOutColumn()
      if typewriterMode { centerCaretLine(animated: false) }
    }
  }

  /// How long the scroll to the middle takes, when the window is on screen.
  public static var typewriterScrollDuration: TimeInterval = 0.15

  /// Typewriter Mode: the caret's line scrolled to the middle of the pane. Nothing when the mode is off.
  public func centerCaretLine(animated: Bool = true) {
    guard typewriterMode else { return }
    let selection = selectedRange()
    // a selection made upwards with the keys: the end that moves is the one followed
    let moving = selectionAffinity == .upstream ? selection.location : NSMaxRange(selection)
    centerLine(at: selection.length > 0 ? moving : selection.location, animated: animated)
  }

  /// Scrolls so that the line `location` is on is at the middle of the pane, as far as the text reaches, and at least
  /// `clearance` below its top (where the find panel is). The place of the line is asked for again after the text
  /// around it is laid out: the layout guesses the height of what it has not laid out yet.
  public func centerLine(at location: Int, animated: Bool, clearance: CGFloat = 0) {
    guard let scroll = enclosingScrollView, let layout = layoutManager, let container = textContainer else { return }
    let clip = scroll.contentView
    var target = clip.bounds.origin
    for _ in 0..<3 {
      guard let line = lineRect(at: location) else { return }
      let middle = line.midY + textContainerOrigin.y
      var bounds = clip.bounds
      bounds.origin.y = min((middle - bounds.height / 2).rounded(), (line.minY + textContainerOrigin.y - clearance).rounded())
      let next = clip.constrainBoundsRect(bounds).origin
      let shown = NSRect(origin: next, size: bounds.size)
      layout.ensureLayout(forBoundingRect: shown.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y), in: container)
      if abs(next.y - target.y) < 0.5 { break }
      target = next
    }
    centredAt = target.y
    // already on its way there: Vim's scroll and the end of the key ask for the same place
    if let moving = scrollingTo, abs(moving - target.y) < 0.5 { return }
    guard abs(target.y - clip.bounds.origin.y) >= 0.5 else { return }
    if animated, Self.typewriterScrollDuration > 0, window?.isVisible == true {
      scrolls += 1
      let this = scrolls
      scrollingTo = target.y
      NSAnimationContext.runAnimationGroup { context in
        context.duration = Self.typewriterScrollDuration
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        clip.animator().setBoundsOrigin(target)
      } completionHandler: { [weak self] in
        MainActor.assumeIsolated {
          scroll.reflectScrolledClipView(clip)
          if self?.scrolls == this { self?.scrollingTo = nil }
        }
      }
    } else {
      scrollingTo = nil
      clip.scroll(to: target)
      scroll.reflectScrolledClipView(clip)
    }
  }

  /// Where the smooth scroll to the middle is going, while it goes; and how many were started, so that the end of an
  /// older one does not forget a newer one's.
  private var scrollingTo: CGFloat?
  private var scrolls = 0
  /// Where the last scroll to the middle put the pane: while it is still there, the pane follows the caret, and a change
  /// of the pane's height (Vim's command line opening under it) brings the caret's line to the new middle.
  private var centredAt: CGFloat?

  /// The line fragment `location` is on, in the container's coordinates: the empty line after a last line break too.
  private func lineRect(at location: Int) -> NSRect? {
    guard let layout = layoutManager else { return nil }
    let text = storage.string as NSString
    let length = text.length
    let at = min(max(0, location), length)
    if at == length, length == 0 || MarkdownHighlighter.isLineBreak(text.character(at: length - 1)) {
      if length > 0 { layout.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1)) }
      let extra = layout.extraLineFragmentRect
      if extra.height > 0 { return extra }
    }
    guard length > 0 else { return nil }
    let character = min(at, length - 1)
    layout.ensureLayout(forCharacterRange: NSRange(location: character, length: 1))
    return layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: character), effectiveRange: nil)
  }

  /// In Typewriter Mode a scroll to show a place puts its line in the middle: after a paste, dictation, a drop. While a
  /// key is handled it is left out: the key's end puts the caret's line there, in one smooth move rather than a jump
  /// and then a move.
  open override func scrollRangeToVisible(_ range: NSRange) {
    guard typewriterMode else { super.scrollRangeToVisible(range); return }
    if isHandlingKey { return }
    centerLine(at: range.location, animated: true)
  }

  /// Vim's own scroll to its cursor (G, gg, n, a search) goes to the middle too, straight, not to the pane's edge first;
  /// unless Vim scrolled the pane itself in the same key (<C-e> moves the cursor on with the text), which stays so.
  open override func revealForVim(_ offset: Int, margin: CGFloat) {
    guard typewriterMode, !keyScrolled else { super.revealForVim(offset, margin: margin); return }
    centerLine(at: offset, animated: true)
  }

  /// How much more room is under the text in Typewriter Mode than without it: the scroll sync with the preview leaves
  /// it out, so that the preview reaches its end where the editor's text does.
  public var typewriterRoom: CGFloat { bottomRoom - Self.bottomPadding }

  /// The room under the text: in Typewriter Mode at least half the pane, so that the last line reaches its middle.
  private var bottomRoom: CGFloat {
    guard typewriterMode else { return Self.bottomPadding }
    let pane = enclosingScrollView?.contentSize.height ?? visibleRect.height
    return max(Self.bottomPadding, (pane / 2).rounded(.up))
  }

  /// The pane's height changes with the window's, and with vim's line under it: the room under the text with it. Told
  /// by a selector, which the notification centre lets go of with the view.
  private func observeClip() {
    NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
    guard let clip = superview as? NSClipView else { return }
    clip.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(self, selector: #selector(clipFrameChanged(_:)), name: NSView.frameDidChangeNotification, object: clip)
  }

  @objc private func clipFrameChanged(_ notification: Notification) {
    let clip = notification.object as? NSClipView
    let height = clip?.bounds.height ?? 0
    let changed = abs(height - clipHeight) >= 0.5
    clipHeight = height
    layOutColumn()
    // a pane that followed the caret keeps its line in the middle when it gets taller or shorter; one scrolled away with
    // the mouse stays where it was scrolled to
    guard typewriterMode, changed, let clip, let centredAt,
          scrollingTo != nil || abs(clip.bounds.origin.y - centredAt) < 0.5 else { return }
    centerCaretLine(animated: false)
  }

  /// The pane's height when it last changed.
  private var clipHeight: CGFloat = 0

  // MARK: lists and quotes as they are typed

  /// What a line starts with: the quote marks, then a list's mark with its task box, then the line's own text.
  struct LinePrefix: Equatable {
    var quotes = ""       // "> > ", with the spaces before and between
    var indent = ""       // spaces before a list's mark
    var bullet: String?   // "-", "*" or "+"
    var number: Int?
    var delimiter = ""    // "." or ")"
    var gap = ""          // the space after the mark
    var task: String?     // "[ ] " or "[x] "
    var length = 0        // of all of it, in UTF-16 units

    var isList: Bool { bullet != nil || number != nil }
    var marker: String { bullet ?? (number.map { "\($0)\(delimiter)" } ?? "") }
  }

  static func prefix(of line: String) -> LinePrefix? {
    let pattern = /^((?:[ \t]{0,3}>[ ]?)*)([ \t]*)(?:(?:([-*+])|(\d{1,9})([.)]))([ \t]+)(\[[ xX]\][ \t]+)?)?/
    guard let match = line.prefixMatch(of: pattern) else { return nil }
    var prefix = LinePrefix()
    prefix.quotes = String(match.1)
    if match.3 != nil || match.4 != nil {
      prefix.indent = String(match.2)
      prefix.bullet = match.3.map(String.init)
      prefix.number = match.4.flatMap { Int($0) }
      prefix.delimiter = match.5.map(String.init) ?? ""
      prefix.gap = match.6.map(String.init) ?? " "
      prefix.task = match.7.map(String.init)
      prefix.length = String(match.0).utf16.count
    } else {
      prefix.length = prefix.quotes.utf16.count
    }
    return prefix.quotes.isEmpty && !prefix.isList ? nil : prefix
  }

  /// Return in a list item or a quote starts the next one; in an empty one it ends the list or the quote.
  open override func insertNewline(_ sender: Any?) {
    let selection = selectedRange()
    let text = string as NSString
    guard selection.length == 0, !hasMarkedText(), lines.isEmpty || lineKind(at: selection.location) != .fencedCode else {
      super.insertNewline(sender)
      return
    }
    let lineRange = text.lineRange(for: NSRange(location: selection.location, length: 0))
    var end = NSMaxRange(lineRange)
    while end > lineRange.location, MarkdownHighlighter.isLineBreak(text.character(at: end - 1)) { end -= 1 }
    let line = text.substring(with: NSRange(location: lineRange.location, length: end - lineRange.location))
    guard let prefix = Self.prefix(of: line), selection.location >= lineRange.location + prefix.length else {
      super.insertNewline(sender)
      return
    }
    let rest = (line as NSString).substring(from: prefix.length)
    if rest.allSatisfy({ $0 == " " || $0 == "\t" }) {
      // an empty item: its mark goes, and with it the list or the innermost quote
      let keep = prefix.isList ? prefix.quotes : String(prefix.quotes.dropLast(prefix.quotes.hasSuffix(" ") ? 2 : 1))
      let kept = prefix.isList ? keep : Self.trimmedQuote(keep)
      insertText(kept, replacementRange: NSRange(location: lineRange.location, length: end - lineRange.location))
      setSelectedRange(NSRange(location: lineRange.location + kept.utf16.count, length: 0))
      return
    }
    var next = prefix.quotes + prefix.indent
    if let bullet = prefix.bullet { next += bullet + prefix.gap } else if let number = prefix.number { next += "\(number + 1)\(prefix.delimiter)\(prefix.gap)" }
    if prefix.task != nil { next += "[ ] " }
    insertText("\n" + next, replacementRange: selection)
    let caret = selection.location + 1 + next.utf16.count
    setSelectedRange(NSRange(location: caret, length: 0))   // the caret is not always left after what was put in
    if let number = prefix.number { renumber(after: caret, from: number + 2, like: prefix) }
  }

  private static func trimmedQuote(_ quotes: String) -> String {
    // "> > " with its last mark off is "> "
    var out = quotes
    while out.hasSuffix(" ") { out.removeLast() }
    if out.hasSuffix(">") { out += " " }
    return out
  }

  /// The numbered items that follow, counted on from `number`.
  private func renumber(after location: Int, from number: Int, like prefix: LinePrefix) {
    var next = number
    var position = NSMaxRange((string as NSString).lineRange(for: NSRange(location: location, length: 0)))
    while position < (string as NSString).length {
      let text = string as NSString
      let lineRange = text.lineRange(for: NSRange(location: position, length: 0))
      let line = text.substring(with: lineRange)
      guard let other = Self.prefix(of: line), let old = other.number, other.quotes == prefix.quotes, other.indent == prefix.indent,
            other.delimiter == prefix.delimiter else { break }
      let start = lineRange.location + (other.quotes + other.indent).utf16.count
      let digits = String(old).utf16.count
      if old != next {
        let caret = selectedRange()
        insertText(String(next), replacementRange: NSRange(location: start, length: digits))
        setSelectedRange(caret)
      }
      position = NSMaxRange((string as NSString).lineRange(for: NSRange(location: start, length: 0)))
      next += 1
    }
  }

  /// Backspace straight after a list's mark or a quote's takes the mark away, not one space of it. Straight after an
  /// opening bracket or quote the editor put in with its partner, the two untouched, it takes both.
  open override func deleteBackward(_ sender: Any?) {
    let selection = selectedRange()
    let text = string as NSString
    if selection.length == 0, selection.location > 0, !hasMarkedText(), !hasVim || isInserting,
       typedPairs.contains(where: { $0.open == selection.location - 1 && $0.close == selection.location }) {
      typingRemovedPartner()
      insertText("", replacementRange: NSRange(location: selection.location - 1, length: 2))
      return
    }
    if selection.length == 0, selection.location > 0, !hasMarkedText(), lineKind(at: selection.location) != .fencedCode {
      let lineRange = text.lineRange(for: NSRange(location: selection.location, length: 0))
      let line = text.substring(with: NSRange(location: lineRange.location, length: selection.location - lineRange.location))
      if let prefix = Self.prefix(of: line), prefix.length == (line as NSString).length, prefix.length > 0 {
        let keep = prefix.isList ? prefix.quotes : Self.trimmedQuote(String(prefix.quotes.dropLast(prefix.quotes.hasSuffix(" ") ? 2 : 1)))
        insertText(keep, replacementRange: NSRange(location: lineRange.location, length: prefix.length))
        setSelectedRange(NSRange(location: lineRange.location + keep.utf16.count, length: 0))
        return
      }
    }
    super.deleteBackward(sender)
  }

  private func lineKind(at location: Int) -> MarkdownLineKind? {
    guard !lines.isEmpty else { return nil }
    return lines[lineIndex(at: location, in: lines)].kind
  }

  // MARK: pairs as they are typed

  /// What typing an opening bracket or quote puts after the caret.
  static let pairs: [unichar: unichar] = [0x28: 0x29, 0x5B: 0x5D, 0x7B: 0x7D, 0x22: 0x22, 0x27: 0x27]   // () [] {} "" ''
  /// Typed over a selection, these Markdown marks go on both sides of it, as the brackets and quotes of `pairs` do.
  /// Typed alone, they are only themselves.
  static let wrappingMarks: Set<unichar> = [0x2A, 0x5F, 0x60, 0x7E, 0x3D]   // * _ ` ~ =
  /// After these a quote ends something, or is in a word ("don't", 5", **Bob**'s): it is put in alone.
  static let closingBeforeQuote: Set<unichar> = [0x29, 0x5D, 0x7D, 0x2A, 0x5F, 0x7E, 0x60]   // ) ] } * _ ~ `
  static func isQuote(_ unit: unichar) -> Bool { unit == 0x22 || unit == 0x27 }
  static func isClosingBracket(_ unit: unichar) -> Bool { unit == 0x29 || unit == 0x5D || unit == 0x7D }

  static func isWordCharacter(_ unit: unichar) -> Bool {
    guard let scalar = Unicode.Scalar(unit) else { return false }
    return CharacterSet.alphanumerics.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar)
  }

  /// Whether a place is in code: a line of a fenced code block, or after an odd number of backticks on its line, which
  /// is inside inline code, closed or still being typed.
  private func isInCode(at location: Int) -> Bool {
    if lineKind(at: location) == .fencedCode { return true }
    let text = string as NSString
    let line = text.lineRange(for: NSRange(location: location, length: 0))
    var ticks = 0
    for index in line.location..<min(location, text.length) where text.character(at: index) == 0x60 { ticks += 1 }
    return ticks % 2 == 1
  }

  /// The pairs the editor put in as they were typed, the places of the opening character and its partner, followed
  /// through later changes. Only these are stepped over and taken by backspace, and only while the caret is between
  /// them: a pair is forgotten once the caret leaves it or either character is changed.
  private var typedPairs: [(open: Int, close: Int)] = []

  /// Follows the typed pairs through a change of `removed` units at `location` to `inserted` units.
  private func remapTypedPairs(location: Int, removed: Int, inserted: Int) {
    guard !typedPairs.isEmpty else { return }
    func map(_ position: Int) -> Int? {
      if position < location { return position }
      if position >= location + removed { return position + inserted - removed }
      return nil
    }
    typedPairs = typedPairs.compactMap { pair in
      guard let open = map(pair.open), let close = map(pair.close) else { return nil }
      return (open, close)
    }
  }

  open override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
    super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    if focusMode { updateFocus() }
    guard !typedPairs.isEmpty else { return }
    let selection = selectedRange()
    typedPairs.removeAll { selection.location <= $0.open || NSMaxRange(selection) > $0.close }
  }

  /// Whether the key being handled was pressed while text was marked.
  private var keyStartedComposed = false

  open override func insertText(_ string: Any, replacementRange: NSRange) {
    let typed = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    if typePair(typed, replacementRange: replacementRange) { return }
    super.insertText(string, replacementRange: replacementRange)
  }

  /// A character typed with a key (never an input method's text, nor text put in any other way): an opening bracket or
  /// quote with its partner, a partner the editor put in stepped over, a bracket, quote or Markdown mark around the
  /// selection. False when it is to be put in as it is.
  private func typePair(_ typed: String, replacementRange: NSRange) -> Bool {
    guard isHandlingKey, !hasMarkedText(), !hasVim || isInserting, isEditable, selectedRanges.count == 1,
          typed.utf16.count == 1, let unit = typed.utf16.first else { return false }
    let selection = selectedRange()
    guard replacementRange.location == NSNotFound || replacementRange == selection else { return false }
    let text = self.string as NSString
    let location = selection.location
    // a partner the editor put in, typed next to it: the caret steps over it. This one also for a key that ended an
    // input method's syllable (Korean: the syllable is marked until the next key).
    if selection.length == 0, location < text.length, text.character(at: location) == unit,
       typedPairs.contains(where: { $0.close == location }) {
      caretSteppedOver(to: location + 1)
      setSelectedRange(NSRange(location: location + 1, length: 0))
      return true
    }
    // a key pressed while text was marked is part of that composition: nothing it opens is paired
    guard !keyStartedComposed else { return false }
    if selection.length > 0 {
      // asked for by selecting first, so quotes wrap in code too
      guard Self.wrappingMarks.contains(unit) || Self.pairs[unit] != nil else { return false }
      // a step of undo of its own, as the Format menu's, however the selection was made
      let closing = Self.pairs[unit].map { String(utf16CodeUnits: [$0], count: 1) } ?? typed
      replaceAsCommand(selection, with: typed + text.substring(with: selection) + closing,
                       selecting: NSRange(location: location + 1, length: selection.length))
      return true
    }
    guard let partner = Self.pairs[unit], !(Self.isQuote(unit) && isInCode(at: location)) else { return false }
    // only where nothing would be closed off by it: before a space, the line's end or a closing bracket
    let next: unichar? = location < text.length ? text.character(at: location) : nil
    if let next, !Self.isClosingBracket(next), !(Unicode.Scalar(next).map(CharacterSet.whitespacesAndNewlines.contains) ?? false) {
      return false
    }
    if Self.isQuote(unit), location > 0 {
      let before = text.character(at: location - 1)
      if Self.isWordCharacter(before) || Self.closingBeforeQuote.contains(before) { return false }
    }
    let pair = typed + String(utf16CodeUnits: [partner], count: 1)
    typingPutsInPair(pair)
    super.insertText(pair, replacementRange: selection)
    typedPairs.append((location, location + 1))
    setSelectedRange(NSRange(location: location + 1, length: 0))
    return true
  }

  // MARK: the Format menu

  /// A mark the Format menu puts around text.
  enum InlineFormat {
    case bold, italic, strikethrough, code

    var mark: String {
      switch self {
      case .bold: "**"
      case .italic: "*"
      case .strikethrough: "~~"
      case .code: "`"
      }
    }

    /// The style of a span of this format, as the highlighter finds it.
    var style: MarkdownStyle {
      switch self {
      case .bold: .strong
      case .italic: .emphasis
      case .strikethrough: .strikethrough
      case .code: .monospace
      }
    }

    /// Whether the marks just before and just after an empty place are this format's own, an empty pair: `**|**`.
    func isEmptyPair(before: String, after: String) -> Bool {
      switch self {
      case .bold: return (before.hasSuffix("**") && after.hasPrefix("**")) || (before.hasSuffix("__") && after.hasPrefix("__"))
      case .italic:
        return (before.hasSuffix("*") && after.hasPrefix("*") && !(before.hasSuffix("**") && after.hasPrefix("**")))
          || (before.hasSuffix("_") && after.hasPrefix("_") && !(before.hasSuffix("__") && after.hasPrefix("__")))
      case .strikethrough: return before.hasSuffix("~~") && after.hasPrefix("~~")
      case .code: return before.hasSuffix("`") && after.hasPrefix("`")
      }
    }
  }

  @objc open func formatBold(_ sender: Any?) { toggle(.bold) }
  @objc open func formatItalic(_ sender: Any?) { toggle(.italic) }
  @objc open func formatStrikethrough(_ sender: Any?) { toggle(.strikethrough) }
  @objc open func formatInlineCode(_ sender: Any?) { toggle(.code) }

  /// What a command of the Format menu acts on, and the caret's place when it is the word under the caret or the caret
  /// alone (nil for a selection). A selection is taken line by line, each line's part without its list, quote or
  /// heading marks, its line break or the spaces at its ends; vim's selection in visual mode likewise, block by block
  /// line. In vim's normal mode it is the word under the cursor, or nothing when the cursor is not on a word.
  private func formattingTarget() -> (parts: [NSRange], caret: Int?)? {
    let text = string as NSString
    let selection = selectedRange()
    if hasVim, !isInserting, !mode.isVisual {
      let cursor = blockCursorOffset ?? selection.location
      guard cursor < text.length, isInWord(cursor) else { return nil }
      return ([word(around: cursor)], cursor)
    }
    if selection.length == 0, selectedRanges.count == 1 {
      let at = selection.location
      if isInWord(at - 1), isInWord(at) { return ([word(around: at)], at) }
      return ([selection], at)
    }
    var parts: [NSRange] = []
    let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
    // a selection of several lines: lines that are not text (code, a table) are left as they are
    let severalLines = ranges.count > 1 || ranges.contains { range in
      var end = NSMaxRange(range)
      while end > range.location, MarkdownHighlighter.isLineBreak(text.character(at: end - 1)) { end -= 1 }
      return text.rangeOfCharacter(from: .newlines, range: NSRange(location: range.location, length: end - range.location)).location != NSNotFound
    }
    for range in ranges {
      var at = range.location
      while at < NSMaxRange(range) {
        let line = text.lineRange(for: NSRange(location: at, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, MarkdownHighlighter.isLineBreak(text.character(at: end - 1)) { end -= 1 }
        var part = NSIntersectionRange(range, NSRange(location: line.location, length: end - line.location))
        if let kind = lineKind(at: line.location), !Self.isFormattable(kind, severalLines: severalLines, part: text.substring(with: part)) {
          at = NSMaxRange(line)
          continue
        }
        if range.location == part.location || part.length > 0 {
          let contentStart = line.location + markLength(ofLine: text.substring(with: NSRange(location: line.location, length: end - line.location)))
          if part.location < contentStart { part = NSIntersectionRange(part, NSRange(location: contentStart, length: max(0, end - contentStart))) }
        }
        while part.length > 0, Self.isSpace(text.character(at: part.location)) { part.location += 1; part.length -= 1 }
        while part.length > 0, Self.isSpace(text.character(at: NSMaxRange(part) - 1)) { part.length -= 1 }
        if part.length > 0 { parts.append(part) }
        at = NSMaxRange(line)
      }
    }
    return parts.isEmpty ? nil : (parts, nil)
  }

  private static func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 }

  /// Whether a line of this kind takes a format's marks. A fence, a table's delimiter row, a thematic break or a setext
  /// heading's underline never does: marks would make them something else. Code, HTML, a link reference and a table's
  /// row do not when several lines are selected; a table's row does when what is chosen is inside one cell.
  private static func isFormattable(_ kind: MarkdownLineKind, severalLines: Bool, part: String) -> Bool {
    switch kind {
    case .fenceOpen, .fenceClose, .tableDelimiter, .thematicBreak, .setextUnderline: return false
    case .fencedCode, .indentedCode, .html, .linkReference, .frontMatter: return !severalLines
    case .tableRow: return !severalLines && !part.contains("|")
    default: return true
    }
  }

  /// How long a line's list, quote and heading marks are, with the spaces after them.
  private func markLength(ofLine line: String) -> Int {
    let prefix = Self.prefix(of: line)?.length ?? 0
    let rest = (line as NSString).substring(from: prefix)
    if let heading = rest.prefixMatch(of: /#{1,6}(?:[ \t]+|$)/) { return prefix + String(heading.0).utf16.count }
    return prefix
  }

  /// A letter or digit, or an apostrophe or underscore between two, which are part of a word (don't, foo_bar).
  private func isInWord(_ index: Int) -> Bool {
    let text = string as NSString
    guard index >= 0, index < text.length else { return false }
    let unit = text.character(at: index)
    if unit == 0x27 || unit == 0x2019 || unit == 0x5F {
      return index > 0 && index + 1 < text.length && Self.isWordCharacter(text.character(at: index - 1))
        && Self.isWordCharacter(text.character(at: index + 1))
    }
    return Self.isWordCharacter(unit)
  }

  /// The word with the character at `location` or just before it in it.
  private func word(around location: Int) -> NSRange {
    var start = location, end = location
    while isInWord(start - 1) { start -= 1 }
    while isInWord(end) { end += 1 }
    return NSRange(location: start, length: end - start)
  }

  /// Puts a format's marks around each part of the target, or takes them off when every part has them already: as
  /// marks at a selection's ends that pair, or as a span of that format the part is in, as the highlighter reads it.
  /// The same text stays selected, and the caret stays on its letter. One step of undo.
  private func toggle(_ format: InlineFormat) {
    guard isEditable, let (parts, caret) = formattingTarget() else { return }
    let text = string as NSString
    var spansByLine: [Int: [MarkdownHighlighter.Span]] = [:]
    func spans(at location: Int) -> [MarkdownHighlighter.Span] {
      guard !lines.isEmpty else { return [] }
      let index = lineIndex(at: location, in: lines)
      if let found = spansByLine[index] { return found }
      let found = MarkdownHighlighter.spans(text, lines: lines, line: index).filter { $0.style == format.style }
      spansByLine[index] = found
      return found
    }
    /// The span of this format that a part is already in, with its marks at the part's ends or around it.
    func existing(_ part: NSRange) -> MarkdownHighlighter.Span? {
      let found = spans(at: part.location)
      // marks at the part's own ends, or with only other marks between them and its ends (`***x***` is bold in italic)
      func onlyMarks(_ range: NSRange) -> Bool {
        range.length >= 0 && (text.substring(with: range) as String).allSatisfy { "*_~`".contains($0) }
      }
      if let exact = found.filter({
        $0.open.location >= part.location && NSMaxRange($0.close) <= NSMaxRange(part)
          && onlyMarks(NSRange(location: part.location, length: $0.open.location - part.location))
          && onlyMarks(NSRange(location: NSMaxRange($0.close), length: NSMaxRange(part) - NSMaxRange($0.close)))
      }).max(by: { NSUnionRange($0.open, $0.close).length < NSUnionRange($1.open, $1.close).length }) { return exact }
      return found.filter { $0.content.location <= part.location && NSMaxRange(part) <= NSMaxRange($0.content) }
        .min { $0.content.length < $1.content.length }
    }
    var edits: [(range: NSRange, text: String)] = []
    let found = parts.map(existing)
    if parts.count == 1, parts[0].length == 0, found[0] == nil {
      // the caret alone: an empty pair there comes out, else one goes in
      let at = parts[0].location, length = format.mark.utf16.count
      let before = text.substring(with: NSRange(location: max(0, at - 2), length: min(2, at)))
      let after = text.substring(with: NSRange(location: at, length: min(2, text.length - at)))
      if format.isEmptyPair(before: before, after: after) {
        let mark = format == .italic || format == .code ? 1 : 2
        replaceAsCommand(NSRange(location: at - mark, length: 2 * mark), with: "", selecting: NSRange(location: at - mark, length: 0))
      } else {
        replaceAsCommand(parts[0], with: format.mark + format.mark, selecting: NSRange(location: at + length, length: 0))
      }
      return
    }
    if found.allSatisfy({ $0 != nil }) {
      var seen = Set<Int>()
      for span in found.compactMap({ $0 }) where seen.insert(span.open.location).inserted {
        edits.append((span.open, ""))
        edits.append((span.close, ""))
      }
    } else {
      for (part, span) in zip(parts, found) where span == nil {
        edits.append((NSRange(location: part.location, length: 0), format.mark))
        edits.append((NSRange(location: NSMaxRange(part), length: 0), format.mark))
      }
    }
    edits.sort { $0.range.location < $1.range.location || ($0.range.location == $1.range.location && $0.range.length < $1.range.length) }
    let from = edits.first!.range.location, to = edits.map { NSMaxRange($0.range) }.max()!
    var replacement = "", at = from
    for edit in edits {
      replacement += text.substring(with: NSRange(location: at, length: edit.range.location - at)) + edit.text
      at = NSMaxRange(edit.range)
    }
    replacement += text.substring(with: NSRange(location: at, length: to - at))
    /// A place in the text as it will be. Marks put in at the place itself go before it, unless it is the end of a part.
    func map(_ position: Int, isEnd: Bool) -> Int {
      var moved = position
      for edit in edits {
        let length = (edit.text as NSString).length
        if edit.range.length == 0 {
          if edit.range.location < position || (edit.range.location == position && !isEnd) { moved += length }
        } else if position >= NSMaxRange(edit.range) {
          moved -= edit.range.length
        } else if position > edit.range.location {
          moved -= position - edit.range.location
        }
      }
      return moved
    }
    let selected: NSRange
    if let caret {
      selected = NSRange(location: map(caret, isEnd: false), length: 0)
    } else {
      let start = map(parts.first!.location, isEnd: false), end = map(NSMaxRange(parts.last!), isEnd: true)
      selected = NSRange(location: start, length: max(0, end - start))
    }
    replaceAsCommand(NSRange(location: from, length: to - from), with: replacement, selecting: selected)
  }

  /// The selected text, or the word under the caret, as a link's text: `[text](|)` with the caret in the parentheses,
  /// or with the web address on the clipboard as the link's target, `[text](address)` with the text selected. With
  /// nothing selected, the caret goes between the brackets when there is an address and between the parentheses when
  /// there is none. The clipboard is only read when the system says it holds a web address, so that asking does not
  /// show the paste alert for anything else.
  @objc open func formatLink(_ sender: Any?) {
    guard isEditable else { return }
    let pasteboard = VimTextView.pasteboard
    if #available(macOS 15.4, *), Self.asksBeforeReading(pasteboard) {
      // the pasteboard is only asked, not changed, from here and from the main thread
      nonisolated(unsafe) let board = pasteboard
      // what is to become the link is taken now, when ⌘K is pressed; if the text changes before the clipboard
      // answers, nothing is done
      guard let target = linkTarget() else { return }
      let edits = editCount
      Task { @MainActor [weak self] in
        let found = (try? await board.detectedPatterns(for: [\NSPasteboard.DetectedValues.probableWebURL])) ?? []
        guard let self, self.editCount == edits else { return }
        self.makeLink(target, address: found.contains(\NSPasteboard.DetectedValues.probableWebURL) ? Self.webAddress(on: board) : nil)
      }
    } else if let target = linkTarget() {
      makeLink(target, address: Self.webAddress(on: pasteboard))
    }
  }

  /// How many changes the text has had: a change made while the clipboard is asked stops a link.
  private var editCount = 0

  /// Whether the clipboard is asked what it holds before it is read: unless the person let the app read it always. The
  /// tests ask it always.
  static var asksBeforeReading: (NSPasteboard) -> Bool = { pasteboard in
    if #available(macOS 15.4, *) { return pasteboard.accessBehavior != .alwaysAllow }
    return false
  }

  /// The text a link is made of: the selection, or the word under the caret, or the caret.
  private func linkTarget() -> NSRange? {
    guard isEditable, let (parts, _) = formattingTarget() else { return nil }
    return NSUnionRange(parts.first!, parts.last!)
  }

  private func makeLink(_ range: NSRange, address: String?) {
    guard isEditable, NSMaxRange(range) <= (string as NSString).length else { return }
    let label = (string as NSString).substring(with: range)
    let length = (label as NSString).length
    if let address {
      replaceAsCommand(range, with: "[\(label)](\(address))", selecting: NSRange(location: range.location + 1, length: length))
    } else {
      replaceAsCommand(range, with: "[\(label)]()", selecting: NSRange(location: range.location + length + 3, length: 0))
    }
  }

  /// The clipboard's text when it is one web or mail address and nothing else, ready for a link's parentheses: in angle
  /// brackets when its own parentheses do not pair, which would end the link early.
  static func webAddress(on pasteboard: NSPasteboard) -> String? {
    guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
          text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, !text.contains("<"), !text.contains(">"),
          let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
    switch scheme {
    case "http", "https", "ftp": guard url.host?.isEmpty == false else { return nil }
    case "mailto": guard text.count > 7 else { return nil }
    default: return nil
    }
    var depth = 0, balanced = true
    for character in text {
      if character == "(" { depth += 1 }
      if character == ")" { depth -= 1; if depth < 0 { balanced = false } }
    }
    return balanced && depth == 0 ? text : "<\(text)>"
  }

  // MARK: pictures and files, pasted and dropped

  /// Writes pictures where the document keeps them, away from the main thread, then hands back the Markdown of each,
  /// `![name](path)`, in their order, leaving out any it could not write (and telling the person of those). Returns
  /// false when none could even be begun. Without it, pictures are pasted and dropped as AppKit does it.
  public var storePictures: (([PictureSource], @escaping @MainActor ([String]) -> Void) -> Bool)?
  /// Opens Markdown and text files dropped on the editor, each as ⌘O would. Without it they are AppKit's.
  public var openDocuments: (([URL]) -> Void)?
  /// Links files dragged from the app's Files view where they are dropped: handed the files, it gives the Markdown of
  /// each (a link to the file), or nothing to link none. Without it they are AppKit's.
  public var linkFiles: (([URL]) -> [String])?
  /// Whether pictures pasted or dropped are still being written, their links not yet put in.
  public var isWritingPictures: Bool { !pendingPictures.isEmpty }

  /// Where the links of pictures still being written go: what was selected when they were pasted, or the place they
  /// were dropped at, followed through the changes made meanwhile. Each by its own number.
  private var pendingPictures: [Int: (range: NSRange, onLinesOfTheirOwn: Bool)] = [:]
  private var nextPending = 0

  /// Follows the places of pictures being written through a change of `removed` units at `location` to `inserted`.
  /// Text put in where a picture's link is to go goes after it; a change inside a selection a paste is to replace
  /// leaves the place where the change began.
  private func remapPendingPictures(location: Int, removed: Int, inserted: Int) {
    guard !pendingPictures.isEmpty else { return }
    for (id, pending) in pendingPictures {
      var range = pending.range
      if location >= NSMaxRange(range) {
        // after it, or put in right where it is: it stays
      } else if location + removed <= range.location {
        range.location += inserted - removed
      } else {
        range = NSRange(location: min(range.location, location), length: 0)
      }
      pendingPictures[id] = (range, pending.onLinesOfTheirOwn)
    }
  }

  /// Pictures handed to `storePictures`, their links put in at `range` once they are written. False when none could
  /// be begun.
  private func writePictures(_ sources: [PictureSource], at range: NSRange, onLinesOfTheirOwn: Bool) -> Bool {
    guard let storePictures else { return false }
    let id = nextPending
    nextPending += 1
    pendingPictures[id] = (range, onLinesOfTheirOwn)
    let begun = storePictures(sources) { [weak self] links in self?.picturesWritten(id, links: links) }
    if !begun { pendingPictures[id] = nil }
    return begun
  }

  /// The links of pictures now written, put in where they were to go as one step of undo. The caret goes after them
  /// when it has not moved since; else it stays by the letters it is by.
  private func picturesWritten(_ id: Int, links: [String]) {
    guard let pending = pendingPictures.removeValue(forKey: id), !links.isEmpty,
          NSMaxRange(pending.range) <= (string as NSString).length else { return }
    let selection = selectedRange()
    put(links, at: pending.range, onLinesOfTheirOwn: pending.onLinesOfTheirOwn, keeping: selection == pending.range ? nil : selection)
  }

  /// ⌘V: pictures on the clipboard (a screenshot, a picture copied, picture files copied in Finder) are kept with the
  /// document and linked at the caret; text, and anything else, is pasted as it always was. In every vim mode alike.
  open override func paste(_ sender: Any?) {
    let pasteboard = VimTextView.pasteboard
    if isEditable, storePictures != nil {
      let sources = PastedContent(pasteboard).pastedPictures(from: pasteboard)
      if !sources.isEmpty {
        // pictures that cannot be kept are told of, never pasted as AppKit would paste them (a file's name)
        _ = writePictures(sources, at: selectedRange(), onLinesOfTheirOwn: false)
        return
      }
    }
    // the clipboard vim's + register is: the Mac's, or one of the tests' own
    if pasteboard.name == .general { super.paste(sender) } else { _ = readSelection(from: pasteboard) }
  }

  /// Paste is there for a clipboard that holds a picture and no text, which the text view alone would not take. Only
  /// the clipboard's types are asked, which does not show the paste alert.
  private var clipboardHasPictures: Bool {
    storePictures != nil && VimTextView.pasteboard.availableType(from: [.fileURL] + PastedContent.pictureDataTypes) != nil
  }

  open override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
    var types = super.acceptableDragTypes
    for type in PastedContent.draggedTypes where !types.contains(type) { types.append(type) }
    return types
  }

  /// What a drop brings that the editor takes itself.
  private struct DropPlan {
    var documents: [URL]
    var pictures: [PictureSource]
    var links: [URL]
    var webAddress: URL?
  }

  private func plan(for pasteboard: NSPasteboard) -> DropPlan? {
    guard isEditable else { return nil }
    let content = PastedContent(pasteboard)
    let documents = openDocuments == nil ? [] : content.documents
    let pictures = storePictures == nil ? [] : content.droppedPictures(from: pasteboard)
    let links = linkFiles == nil ? [] : content.linkedFiles
    // a picture's web address alone, dragged from a browser: linked, and nothing downloaded
    let webAddress = content.hasFiles || content.pictureData != nil ? nil : content.webAddress
    guard !documents.isEmpty || !pictures.isEmpty || !links.isEmpty || webAddress != nil else { return nil }
    return DropPlan(documents: documents, pictures: pictures, links: links, webAddress: webAddress)
  }

  /// Whether a drop of what `pasteboard` holds is one the editor takes itself: pictures, Markdown files, a web address.
  public func takesDrop(_ pasteboard: NSPasteboard) -> Bool { plan(for: pasteboard) != nil }

  /// Takes a drop: its Markdown and text files are opened, and its pictures are kept with the document and linked,
  /// each on a line of its own, at `location`, or at the caret when it is nil (a drop on the preview), once they are
  /// written. One step of undo. False, with nothing done, when the drop is not one the editor takes, or when none of
  /// its pictures could be begun and it brings nothing else.
  @discardableResult
  public func takeDrop(_ pasteboard: NSPasteboard, at location: Int?) -> Bool {
    guard let plan = plan(for: pasteboard) else { return false }
    let at = NSRange(location: min(location ?? selectedRange().location, (string as NSString).length), length: 0)
    var taken = false
    if !plan.pictures.isEmpty { taken = writePictures(plan.pictures, at: at, onLinesOfTheirOwn: true) }
    // files from the app's Files view: linked where they are dropped, in the line
    if !plan.links.isEmpty, let linkFiles {
      let links = linkFiles(plan.links)
      if !links.isEmpty {
        put(links, at: at, onLinesOfTheirOwn: false)
        taken = true
      }
    }
    if let address = plan.webAddress {
      let target = address.absoluteString
      put(["![](\(target.contains("(") || target.contains(")") ? "<\(target)>" : target))"], at: at, onLinesOfTheirOwn: true)
      taken = true
    }
    if !plan.documents.isEmpty {
      openDocuments?(plan.documents)
      taken = true
    }
    return taken
  }

  /// Pictures' Markdown put in at `range` as one step of undo, by the path the app's own commands take (vim's too),
  /// with the caret after the last, or `keeping` a selection where it is, moved with the text. A drop's go on lines of
  /// their own; a paste's go where the caret is, one to a line when there are several.
  private func put(_ links: [String], at range: NSRange, onLinesOfTheirOwn: Bool, keeping kept: NSRange? = nil) {
    let text = string as NSString
    let body = links.joined(separator: "\n")
    var before = "", after = ""
    if onLinesOfTheirOwn {
      if range.location > 0, !MarkdownHighlighter.isLineBreak(text.character(at: range.location - 1)) { before = "\n" }
      if NSMaxRange(range) < text.length, !MarkdownHighlighter.isLineBreak(text.character(at: NSMaxRange(range))) { after = "\n" }
    }
    let inserted = before + body + after
    var selection = NSRange(location: range.location + (before + body).utf16.count, length: 0)
    if var kept {
      if kept.location >= NSMaxRange(range) { kept.location += inserted.utf16.count - range.length }
      selection = kept
    }
    replaceAsCommand(range, with: inserted, selecting: selection)
  }

  private func isOwnDrag(_ sender: NSDraggingInfo) -> Bool { (sender.draggingSource as AnyObject?) === self }

  open override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let operation = super.draggingEntered(sender)
    return isOwnDrag(sender) || !takesDrop(sender.draggingPasteboard) ? operation : .copy
  }

  open override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    let operation = super.draggingUpdated(sender)
    return isOwnDrag(sender) || !takesDrop(sender.draggingPasteboard) ? operation : .copy
  }

  open override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    if !isOwnDrag(sender), takesDrop(sender.draggingPasteboard) { return true }
    return super.prepareForDragOperation(sender)
  }

  open override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard !isOwnDrag(sender), takesDrop(sender.draggingPasteboard) else { return super.performDragOperation(sender) }
    return takeDrop(sender.draggingPasteboard, at: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)))
  }

  // the pointer: the text's I-beam, but not where another view is over the text (the find panel picks its own there)
  open override func mouseMoved(with event: NSEvent) {
    if isCovered(at: event) { return }
    super.mouseMoved(with: event)
  }

  open override func cursorUpdate(with event: NSEvent) {
    if isCovered(at: event) { return }
    super.cursorUpdate(with: event)
  }

  open override func mouseDown(with event: NSEvent) {
    let down = characterIndex(atWindowPoint: event.locationInWindow)
    super.mouseDown(with: event)   // returns when the button is let go
    guard event.clickCount == 1, event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
          let window, let down else { return }
    let upPoint = window.mouseLocationOutsideOfEventStream
    guard let up = characterIndex(atWindowPoint: upPoint) else { return }
    if let onCorrectionClick, let hit = correction(at: up), correction(at: down)?.id == hit.id {
      onCorrectionClick(hit, upPoint)
      return
    }
    if let onSuggestionClick, let id = suggestionID(at: up), suggestionID(at: down) == id { onSuggestionClick(id, upPoint) }
  }

  /// The place in the text under a point of the window, or nil when the point is not on a line of text.
  private func characterIndex(atWindowPoint point: NSPoint) -> Int? {
    guard let container = textContainer, let layout = layoutManager else { return nil }
    var local = convert(point, from: nil)
    local.x -= textContainerOrigin.x
    local.y -= textContainerOrigin.y
    var fraction: CGFloat = 0
    let glyph = layout.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
    guard glyph < layout.numberOfGlyphs, layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
      .insetBy(dx: -2, dy: -4).contains(local) else { return nil }
    return layout.characterIndexForGlyph(at: glyph) + (fraction > 0.5 ? 1 : 0)
  }
  public private(set) var lines: [MarkdownLine] = []

  /// Where the front matter at the text's top ends, its closing line's break included, as the lines found it; 0 when
  /// the text has none. Read from the lines, not from the text: a long text is not gone over for it again.
  public var frontMatterEnd: Int {
    guard lines.first?.kind == .frontMatter else { return 0 }
    for line in lines.dropFirst() where line.kind == .frontMatter && !line.stateAfter.inFrontMatter { return NSMaxRange(line.range) }
    return 0
  }

  /// Answers the Find menu's items for this text.
  public weak var findHandler: FindActionHandler?

  open override func performTextFinderAction(_ sender: Any?) {
    guard let findHandler, let action = FindActions.action(of: sender) else { super.performTextFinderAction(sender); return }
    findHandler.performFind(action, for: self)
  }

  open override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if [#selector(formatBold(_:)), #selector(formatItalic(_:)), #selector(formatStrikethrough(_:)), #selector(formatInlineCode(_:)),
        #selector(formatLink(_:))].contains(item.action) {
      return isEditable
    }
    if item.action == #selector(paste(_:)), isEditable, clipboardHasPictures { return true }
    if item.action == #selector(performTextFinderAction(_:)), let findHandler {
      guard let action = FindActions.action(of: item) else { return false }
      return findHandler.canPerformFind(action, for: self)
    }
    return super.validateUserInterfaceItem(item)
  }

  public override init(frame: NSRect) {
    let container = NSTextContainer(size: NSSize(width: max(0, frame.width), height: .greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    storage.addLayoutManager(codeLayout)
    codeLayout.addTextContainer(container)
    codeLayout.allowsNonContiguousLayout = true
    super.init(frame: frame, textContainer: container)
    isRichText = false
    importsGraphics = false
    // not the system's find bar: Write.md's own find panel answers the Find menu (findHandler)
    usesFindBar = false
    allowsUndo = true
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticTextReplacementEnabled = false
    isAutomaticSpellingCorrectionEnabled = false
    isContinuousSpellCheckingEnabled = false
    isGrammarCheckingEnabled = false
    isAutomaticLinkDetectionEnabled = false
    isAutomaticDataDetectionEnabled = false
    smartInsertDeleteEnabled = false
    isVerticallyResizable = true
    isHorizontallyResizable = false
    autoresizingMask = [.width]
    drawsBackground = false
    minSize = NSSize(width: 0, height: 0)
    maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    applyLook()
    lines = MarkdownHighlighter.scan("")
  }

  public required init?(coder: NSCoder) { fatalError("MarkdownTextView is made in code") }

  /// The editor in a scroll view that shows through to what is behind it.
  public static func scrollable(frame: NSRect = NSRect(x: 0, y: 0, width: 720, height: 480)) -> (scrollView: NSScrollView, textView: MarkdownTextView) {
    let scroll = NSScrollView(frame: frame)
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.drawsBackground = false
    scroll.scrollerStyle = .overlay
    let view = MarkdownTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
    scroll.documentView = view
    return (scroll, view)
  }

  // MARK: look

  private func applyLook() {
    codeLayout.codeBackground = theme.codeBackground
    codeLayout.highlightBackground = theme.accent.withAlphaComponent(theme.accent.alphaComponent * 0.22)
    blockCursorColor = theme.cursor ?? theme.accent
    barCursorColor = theme.cursor ?? theme.text
    selectedTextAttributes = [.backgroundColor: theme.selection]
    typingAttributes = attributes(for: [], lineHeight: bodyLineHeight, lineFont: bodyFont)
    font = bodyFont
    layOutColumn()
  }

  private var bodyFont: NSFont { theme.font(size: theme.fontSize, weight: .regular, italic: false, monospace: false) }
  private var bodyLineHeight: CGFloat { (theme.lineHeight * theme.fontSize).rounded() }

  /// The text in a column of at most `contentWidth`, centred, with the app's padding around it.
  private func layOutColumn() {
    guard let container = textContainer else { return }
    let width = enclosingScrollView?.contentSize.width ?? bounds.width
    let (column, side) = Self.column(contentWidth: theme.contentWidth, available: width)
    let inset = NSSize(width: side, height: (Self.topPadding + bottomRoom) / 2)
    if container.size.width != column { container.size = NSSize(width: column, height: .greatestFiniteMagnitude) }
    if textContainerInset != inset { textContainerInset = inset }
  }

  /// The inset is the same above and below; the text starts at the top padding and the rest is left under it.
  open override var textContainerOrigin: NSPoint {
    NSPoint(x: super.textContainerOrigin.x, y: Self.topPadding)
  }

  open override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layOutColumn()
  }

  open override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    observeClip()
    layOutColumn()
  }

  // MARK: styling

  private func attributes(for style: MarkdownStyle, lineHeight: CGFloat, lineFont: NSFont, hangingIndent: CGFloat = 0,
                          inCodeBlock: Bool = false) -> [NSAttributedString.Key: Any] {
    let style = inCodeBlock ? style.union(.monospace) : style
    let level = style.headingLevel
    let scale = Self.headingScale(level)
    // a formula is set in the code's font, without inline code's box
    let monospace = style.contains(.monospace) || style.contains(.math)
    let weight: EditorTheme.Weight = style.contains(.strong) || level == 1 ? .bold : level > 1 ? .semibold : .regular
    let font = theme.font(size: theme.fontSize * scale * (monospace ? 0.9 : 1), weight: weight,
                          italic: style.contains(.emphasis), monospace: monospace)
    // as the app's CSS, where the rule written last decides: a URL's 0.7, then strikethrough's 0.6, then a mark's 0.35
    // a mark with a colour chosen for it is that colour whole, whatever it is a mark of
    let chosenMark = style.contains(.mark) && !style.contains(.url) ? theme.mark : nil
    let isHeading = level > 0
    var alpha: CGFloat = chosenMark != nil ? 1 : style.contains(.url) ? 0.7 : style.contains(.strikethrough) ? 0.6 : style.contains(.mark) ? 0.35 : 1
    // the front matter is muted, its `---` lines dimmed as marks are
    if style.contains(.frontMatter), !style.contains(.mark) { alpha = 0.6 }
    if level == 6, chosenMark == nil { alpha *= Self.headingSixAlpha }
    let color = chosenMark ?? (style.contains(.link) || style.contains(.url) ? theme.link ?? theme.accent
      : isHeading ? theme.heading ?? theme.text : theme.text)
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    // what does not fit on the line goes on under the text, not under the mark before it
    paragraph.headIndent = hangingIndent
    if inCodeBlock {
      paragraph.firstLineHeadIndent = CodeBackgroundLayoutManager.blockInset
      paragraph.headIndent = CodeBackgroundLayoutManager.blockInset
      paragraph.tailIndent = -CodeBackgroundLayoutManager.blockInset
    }
    // the letters in the middle of the line's height, as CSS sets them, not at its foot
    let natural = codeLayout.defaultLineHeight(for: lineFont)
    var attributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: alpha < 1 ? color.withAlphaComponent(color.alphaComponent * alpha) : color,
      .paragraphStyle: paragraph,
      .baselineOffset: ((lineHeight - natural) / 2).rounded(.down),
    ]
    if style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
    if style.contains(.highlight) { attributes[.writeMDHighlight] = true }
    if style.contains(.monospace) || inCodeBlock { attributes[inCodeBlock ? .writeMDCodeBlock : .writeMDCode] = true }
    if monospace || style.contains(.url) { attributes[.writeMDNoSpelling] = true }
    return attributes
  }

  /// How much larger than the body each heading level is, the preview's too: 4 a little, 5 and 6 not at all, set apart
  /// by their weight, and 6 by a fainter colour as well.
  nonisolated public static func headingScale(_ level: Int) -> CGFloat {
    switch level {
    case 1: return 2
    case 2: return 1.5
    case 3: return 1.25
    case 4: return 1.125
    default: return 1
    }
  }
  /// How much of its colour a heading of level 6 keeps.
  nonisolated public static let headingSixAlpha: CGFloat = 0.7

  /// A heading's line is as tall as its own size asks: 1.3 for the largest, the body's multiple for the others.
  private func metrics(for line: MarkdownLine) -> (lineHeight: CGFloat, font: NSFont) {
    var level = line.setextLevel
    if case .heading(let l) = line.kind { level = l }
    if case .setextUnderline(let l) = line.kind { level = l }
    switch level {
    case 1:
      let size = theme.fontSize * 2
      return ((1.3 * size).rounded(), theme.font(size: size, weight: .bold, italic: false, monospace: false))
    case 2, 3, 4:
      let size = theme.fontSize * Self.headingScale(level)
      return ((theme.lineHeight * size).rounded(), theme.font(size: size, weight: .semibold, italic: false, monospace: false))
    case 5, 6:
      return (bodyLineHeight, theme.font(size: theme.fontSize, weight: .semibold, italic: false, monospace: false))
    default:
      return (bodyLineHeight, bodyFont)
    }
  }

  private func apply(_ lineRange: Range<Int>) {
    let text = storage.string as NSString
    let (range, styles) = MarkdownHighlighter.styles(text, lines: lines, lineRange: lineRange)
    guard range.length > 0 else { return }
    for index in lineRange {
      let line = lines[index]
      guard line.range.length > 0 else { continue }
      let (lineHeight, lineFont) = metrics(for: line)
      let hang = hangingIndent(of: line, in: text)
      var inCodeBlock = false
      switch line.kind {
      case .fenceOpen, .fenceClose, .fencedCode, .indentedCode, .frontMatter: inCodeBlock = true
      default: break
      }
      var from = line.range.location - range.location
      let end = NSMaxRange(line.range) - range.location
      while from < end {
        var to = from + 1
        while to < end, styles[to] == styles[from] { to += 1 }
        storage.setAttributes(attributes(for: styles[from], lineHeight: lineHeight, lineFont: lineFont, hangingIndent: hang,
                                         inCodeBlock: inCodeBlock),
                              range: NSRange(location: range.location + from, length: to - from))
        from = to
      }
    }
    // the room for the suggestions' green text, which the styling has just taken off
    if !suggestionMarks.isEmpty, let first = lineRange.first, let last = lineRange.last {
      addSuggestionKerns(in: NSRange(location: lines[first].range.location, length: NSMaxRange(lines[last].range) - lines[first].range.location))
    }
  }

  /// How far in a line's own text starts, after the marks of the list or quote it is in: where its next lines start
  /// too when it is too long for one. Nothing for a line with a tab before its text, or with half the column before it.
  private func hangingIndent(of line: MarkdownLine, in text: NSString) -> CGFloat {
    guard line.kind == .paragraph, line.contentStart > line.range.location, line.contentStart < line.contentEnd else { return 0 }
    let prefix = text.substring(with: NSRange(location: line.range.location, length: line.contentStart - line.range.location))
    guard !prefix.contains("\t") else { return 0 }
    let width = (prefix as NSString).size(withAttributes: [.font: bodyFont]).width.rounded(.up)
    return width <= (textContainer?.size.width ?? 0) / 2 ? width : 0
  }

  /// False for a place in code or in a web address, which the spelling check does not mark.
  public func isSpellChecked(_ range: NSRange) -> Bool {
    let range = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
    guard range.length > 0 else { return true }
    var checked = true
    storage.enumerateAttribute(.writeMDNoSpelling, in: range) { value, _, stop in
      if value != nil { checked = false; stop.pointee = true }
    }
    return checked
  }

  public func restyleAll() {
    lines = MarkdownHighlighter.scan(storage.string as NSString)
    storage.beginEditing()
    apply(0..<lines.count)
    storage.endEditing()
  }

  private func lineIndex(at location: Int, in lines: [MarkdownLine]) -> Int {
    var lo = 0, hi = lines.count - 1
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if lines[mid].range.location <= location { lo = mid } else { hi = mid - 1 }
    }
    return max(0, lo)
  }

  /// The characters whose style is out of date, in the text as it is now.
  private var staleStyles: NSRange?

  /// After a change to the characters: which lines must be styled again is worked out here, and they are styled once
  /// the change is over (`flushStyles`). Styling them inside the change would make it look, to the text view, as if
  /// the whole of those lines had been typed, and it would put the caret at their end.
  @objc(textStorage:willProcessEditing:range:changeInLength:)
  public func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions,
                          range editedRange: NSRange, changeInLength delta: Int) {
    guard editedMask.contains(.editedCharacters) else { return }
    remapCorrections(location: editedRange.location, removed: editedRange.length - delta, inserted: editedRange.length)
    remapTypedPairs(location: editedRange.location, removed: editedRange.length - delta, inserted: editedRange.length)
    remapPendingPictures(location: editedRange.location, removed: editedRange.length - delta, inserted: editedRange.length)
    remapFocus(location: editedRange.location, removed: editedRange.length - delta, inserted: editedRange.length)
    remapSuggestions(location: editedRange.location, removed: editedRange.length - delta, inserted: editedRange.length)
    editCount += 1
    // what was stale before this change, moved with the text
    if var stale = staleStyles {
      let oldEnd = editedRange.location + editedRange.length - delta
      if stale.location >= oldEnd {
        stale.location += delta
      } else if NSMaxRange(stale) > editedRange.location {
        let end = max(NSMaxRange(stale) + delta, NSMaxRange(editedRange))
        stale.location = min(stale.location, editedRange.location)
        stale.length = max(0, end - stale.location)
      }
      staleStyles = stale
    }
    // only the lines around the change are scanned again; after them the lines are what they were, moved
    let scanned = MarkdownHighlighter.rescan(textStorage.string as NSString, lines: &lines, edited: editedRange, delta: delta)
    guard !lines.isEmpty else { return }
    var first = lineIndex(at: editedRange.location, in: lines)
    var last = lineIndex(at: max(editedRange.location, NSMaxRange(editedRange) - 1), in: lines)
    // the lines the change made something else, a code block opened or closed further on, say
    last = max(last, scanned.upperBound - 1)
    // out to the blank lines around them, and further where the change turned later lines into something else
    while first > 0, lines[first - 1].kind != .blank { first -= 1 }
    while last < lines.count - 1, lines[last + 1].kind != .blank { last += 1 }
    let range = NSRange(location: lines[first].range.location, length: NSMaxRange(lines[last].range) - lines[first].range.location)
    staleStyles = staleStyles.map { NSUnionRange($0, range) } ?? range
    // when nothing else styles them first, before the window is next drawn
    RunLoop.main.perform(inModes: [.common]) { [weak self] in
      MainActor.assumeIsolated { self?.flushStyles() }
    }
  }

  /// Styles the lines a change left stale. Called when a change is over: after typing, a key of vim's, an undo, a load.
  public func flushStyles() {
    defer { dropLeftoverKerns() }
    guard let stale = staleStyles, !lines.isEmpty else { return }
    staleStyles = nil
    let length = storage.length
    let from = min(stale.location, length), to = min(NSMaxRange(stale), length)
    let first = lineIndex(at: from, in: lines)
    let last = lineIndex(at: max(from, to - 1), in: lines)
    storage.beginEditing()
    apply(first..<(last + 1))
    storage.endEditing()
  }

  open override func didChangeText() {
    flushStyles()
    super.didChangeText()
    // a change that did not move the selection can still make its block another: a blank line put in by an agent
    if focusMode { updateFocus() }
    // a change not typed (a paste, dictation, an agent's edit): the caret's line back to the middle; a key's own
    // change is followed at the key's end
    if typewriterMode, !isHandlingKey { centerCaretLine() }
  }

  open override func load(_ text: String) {
    // pictures still being written for the text that was here are not put into this one
    pendingPictures.removeAll()
    super.load(text)
    flushStyles()
    if focusMode { updateFocus() }
  }

  open override func keyDown(with event: NSEvent) {
    // a key pressed while an input method or a dead key has text marked is part of that composition, even once AppKit
    // has ended it: nothing it puts in is paired
    let wasComposing = keyStartedComposed
    keyStartedComposed = hasMarkedText()
    defer { keyStartedComposed = wasComposing }
    let selection = selectedRanges, edits = editCount
    let scrolled = keyScrolled
    keyScrolled = false
    defer { keyScrolled = scrolled }
    super.keyDown(with: event)
    flushStyles()
    // only a key that moved the caret or changed the text, and did not scroll the pane itself: Page Down, End, Vim's
    // zt and <C-e> scroll, and the text stays where they put it
    if typewriterMode, !keyScrolled, selectedRanges != selection || editCount != edits { centerCaretLine() }
  }

  /// Whether Vim scrolled the pane itself during the key being handled.
  private var keyScrolled = false

  open override func vimScrolled() {
    if isHandlingKey { keyScrolled = true }
  }

  open override func undo(_ sender: Any?) {
    super.undo(sender)
    flushStyles()
    centerCaretLine()
  }

  open override func redo(_ sender: Any?) {
    super.redo(sender)
    flushStyles()
    centerCaretLine()
  }
}
