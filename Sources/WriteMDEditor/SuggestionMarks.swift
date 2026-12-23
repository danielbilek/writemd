/* An agent's suggestion shown in the text: the text it would replace struck through in red, and what it would put there
   in green right after it, under one dotted line of the accent. Only drawn: the green text is not in the document. The
   layout manager leaves room for it by a kern on the last letter of the old text, which is an attribute of the
   storage's, never a character, so the text, the file, the word count and the undo know nothing of it. */
import AppKit

/// One suggestion as the editor draws it.
nonisolated public struct SuggestionMark: Equatable, Sendable {
  public var id: String
  /// The text it would replace, in the text as it is now.
  public var range: NSRange
  /// What it would put there; drawn after the old text, on one line.
  public var insert: String
  /// The one the popover or the Review view is on.
  public var selected: Bool

  public init(id: String, range: NSRange, insert: String, selected: Bool = false) {
    self.id = id; self.range = range; self.insert = insert; self.selected = selected
  }
}

/// The colours of the marks: quiet ones, so that a suggestion never shouts louder than the text's headings.
nonisolated public struct SuggestionColors: Equatable, Sendable {
  public var deleted: NSColor
  public var inserted: NSColor
  public var underline: NSColor
  /// How strong the faint box behind the old and the new text is: the alpha of their colours there.
  public var tint: CGFloat
  public init(deleted: NSColor, inserted: NSColor, underline: NSColor, tint: CGFloat = 0.09) {
    self.deleted = deleted; self.inserted = inserted; self.underline = underline; self.tint = tint
  }
  public static let standard = SuggestionColors(deleted: .systemRed, inserted: .systemGreen, underline: .systemOrange)
}

nonisolated extension CodeBackgroundLayoutManager {
  /// Room on each side of the green text, inside its box.
  static let insertPadding: CGFloat = 3
  /// The green text is cut with "…" at this share of the column, so that a long one does not run past the column.
  static let insertWidthShare: CGFloat = 0.5

  /// What is drawn for `insert`: one line, its line breaks shown as ↵.
  static func shown(_ insert: String) -> String {
    insert.replacingOccurrences(of: "\r\n", with: "↵").replacingOccurrences(of: "\n", with: "↵").replacingOccurrences(of: "\r", with: "↵")
  }

  /// How wide the room for `insert` is in `font`, its padding counted, at most `limit`.
  static func insertRoom(_ insert: String, font: NSFont, limit: CGFloat) -> CGFloat {
    guard !insert.isEmpty else { return 0 }
    let width = (shown(insert) as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    return min(width, max(20, limit)) + 2 * insertPadding
  }

  /// The last letter of a suggestion's old text that is not a line break: the green text goes after it. Nil when the old
  /// text is line breaks only, which leaves no place on a line for it.
  func anchor(of range: NSRange) -> NSRange? {
    guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return nil }
    let text = storage.string as NSString
    var end = NSMaxRange(range)
    while end > range.location, MarkdownHighlighter.isLineBreak(text.character(at: end - 1)) { end -= 1 }
    guard end > range.location else { return nil }
    return text.rangeOfComposedCharacterSequence(at: end - 1)
  }

  /// The old text's glyphs drawn in the deleted colour, the rest as they are.
  func drawGlyphsMarkingSuggestions(_ glyphsToShow: NSRange, at origin: NSPoint) {
    let marks = suggestionMarks
    guard !marks.isEmpty, glyphsToShow.length > 0 else {
      drawPlainGlyphs(glyphsToShow, at: origin)
      return
    }
    var at = glyphsToShow.location
    let end = NSMaxRange(glyphsToShow)
    let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    for mark in marks where NSIntersectionRange(mark.range, shown).length > 0 {
      let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil), glyphsToShow)
      guard glyphs.length > 0, glyphs.location >= at else { continue }
      if glyphs.location > at { drawPlainGlyphs(NSRange(location: at, length: glyphs.location - at), at: origin) }
      overrideGlyphColor = suggestionColors.deleted
      drawPlainGlyphs(glyphs, at: origin)
      overrideGlyphColor = nil
      at = NSMaxRange(glyphs)
    }
    if at < end { drawPlainGlyphs(NSRange(location: at, length: end - at), at: origin) }
  }

  /// The strike through the old text, the green text after it, and the dotted line under both, for the marks in `glyphsToShow`.
  func drawSuggestionMarks(_ glyphsToShow: NSRange, at origin: NSPoint) {
    let marks = suggestionMarks
    guard !marks.isEmpty, glyphsToShow.length > 0, let storage = textStorage, let container = textContainers.first else { return }
    let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    for mark in marks where NSMaxRange(mark.range) <= storage.length && NSIntersectionRange(mark.range, shown).length > 0 {
      let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil), glyphsToShow)
      guard glyphs.length > 0 else { continue }
      let anchor = self.anchor(of: mark.range)
      let anchorGlyph = anchor.map { glyphIndexForCharacter(at: $0.location) }
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let part = NSIntersectionRange(glyphs, lineGlyphs)
        guard part.length > 0 else { return }
        let font = storage.attribute(.font, at: self.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
        let baseline = fragment.minY + self.location(forGlyphAt: part.location).y + origin.y
        let left = fragment.minX + self.location(forGlyphAt: part.location).x + origin.x
        var right = self.boundingRect(forGlyphRange: part, in: container).maxX + origin.x
        var insertEnd: CGFloat?
        if let anchor, let anchorGlyph, NSLocationInRange(anchorGlyph, part), !mark.insert.isEmpty {
          // where the anchor letter ends without its kern: the green text goes there
          let letterFont = storage.attribute(.font, at: anchor.location, effectiveRange: nil) as? NSFont ?? font
          let letter = (storage.string as NSString).substring(with: anchor)
          let x = fragment.minX + self.location(forGlyphAt: anchorGlyph).x + origin.x
            + (letter as NSString).size(withAttributes: [.font: letterFont]).width
          // the room the kern on the letter left, as wide as the text was when it was given
          let room = (storage.attribute(.kern, at: anchor.location, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) }
            ?? Self.insertRoom(mark.insert, font: letterFont, limit: container.size.width * Self.insertWidthShare)
          let anchorBaseline = fragment.minY + self.location(forGlyphAt: anchorGlyph).y + origin.y
          let box = NSRect(x: x, y: anchorBaseline - letterFont.ascender - 1, width: room, height: letterFont.ascender - letterFont.descender + 2)
          self.suggestionColors.inserted.withAlphaComponent(self.suggestionColors.tint).setFill()
          NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
          let style = NSMutableParagraphStyle()
          style.lineBreakMode = .byTruncatingTail
          let text = NSAttributedString(string: Self.shown(mark.insert), attributes: [
            .font: letterFont, .foregroundColor: self.suggestionColors.inserted, .paragraphStyle: style,
          ])
          text.draw(with: NSRect(x: x + Self.insertPadding, y: anchorBaseline - letterFont.ascender, width: room - 2 * Self.insertPadding,
                                 height: letterFont.ascender - letterFont.descender),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
          right = x
          insertEnd = x + room
        }
        // the strike, through the middle of the small letters
        let strike = NSBezierPath()
        strike.move(to: NSPoint(x: left, y: (baseline - font.xHeight / 2).rounded() + 0.5))
        strike.line(to: NSPoint(x: right, y: (baseline - font.xHeight / 2).rounded() + 0.5))
        strike.lineWidth = 1
        self.suggestionColors.deleted.setStroke()
        strike.stroke()
        // the dotted line under the old and the new text; solid for the one being looked at
        let under = NSBezierPath()
        let y = (baseline + max(2, -font.descender * 0.6)).rounded() + 0.5
        under.move(to: NSPoint(x: left, y: y))
        under.line(to: NSPoint(x: insertEnd ?? right, y: y))
        under.lineWidth = mark.selected ? 2 : 1.5
        if !mark.selected { under.setLineDash([1.5, 2.5], count: 2, phase: 0) }
        self.suggestionColors.underline.setStroke()
        under.stroke()
      }
    }
  }

  /// A faint red tint behind each old text, as tall as its letters.
  func drawSuggestionBackgrounds(in shown: NSRange, origin: NSPoint) {
    let marks = suggestionMarks
    guard !marks.isEmpty, let storage = textStorage, let container = textContainers.first else { return }
    suggestionColors.deleted.withAlphaComponent(suggestionColors.tint).setFill()
    for mark in marks where NSMaxRange(mark.range) <= storage.length && NSIntersectionRange(mark.range, shown).length > 0 {
      var end = NSMaxRange(mark.range)
      if let anchor = anchor(of: mark.range) { end = NSMaxRange(anchor) }
      let glyphs = glyphRange(forCharacterRange: NSRange(location: mark.range.location, length: end - mark.range.location), actualCharacterRange: nil)
      let anchorGlyph = anchor(of: mark.range).map { glyphIndexForCharacter(at: $0.location) }
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let part = NSIntersectionRange(glyphs, lineGlyphs)
        guard part.length > 0 else { return }
        let font = storage.attribute(.font, at: self.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
        let baseline = fragment.minY + self.location(forGlyphAt: part.location).y + origin.y
        let left = fragment.minX + self.location(forGlyphAt: part.location).x + origin.x
        var right = self.boundingRect(forGlyphRange: part, in: container).maxX + origin.x
        if let anchorGlyph, NSLocationInRange(anchorGlyph, part), !mark.insert.isEmpty, let anchor = self.anchor(of: mark.range) {
          let letter = (storage.string as NSString).substring(with: anchor)
          let letterFont = storage.attribute(.font, at: anchor.location, effectiveRange: nil) as? NSFont ?? font
          right = fragment.minX + self.location(forGlyphAt: anchorGlyph).x + origin.x + (letter as NSString).size(withAttributes: [.font: letterFont]).width
        }
        guard right > left else { return }
        NSBezierPath(roundedRect: NSRect(x: left - 1, y: baseline - font.ascender - 1, width: right - left + 2, height: font.ascender - font.descender + 2),
                     xRadius: 3, yRadius: 3).fill()
      }
    }
  }
}

extension MarkdownTextView {
  /// The suggestion whose marks are at `location`, its ends counted in.
  public func suggestionID(at location: Int) -> String? {
    suggestionMarks.first { location >= $0.range.location && location <= NSMaxRange($0.range) }?.id
  }
}
