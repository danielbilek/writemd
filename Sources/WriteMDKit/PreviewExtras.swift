/* The Markdown the system's reader does not know, for the preview: front matter at the top, footnotes, `==highlight==`,
   GitHub's callouts, `[toc]`, emoji shortcodes, and a few HTML tags that are safe to show. The reader reads the text with
   the front matter and the footnotes' notes made blank lines, so that the places it gives are still the places in the
   text; what it gives back is then gone over here, never inside code. A document with none of these is read as it
   is: nothing is copied and nothing is kept for it. */
import AppKit
import WriteMDEditor

extension NSAttributedString.Key {
  /// A place in the preview its own links scroll to: a heading, a footnote's note, a footnote's first reference. A
  /// String, its name.
  nonisolated static let previewAnchor = NSAttributedString.Key("WriteMDPreviewAnchor")
  /// `==highlighted==` and `<mark>` text: a faint box of the accent behind it.
  nonisolated static let previewHighlight = NSAttributedString.Key("WriteMDPreviewHighlight")
  /// `<kbd>`: a key cap drawn around it.
  nonisolated static let previewKey = NSAttributedString.Key("WriteMDPreviewKey")
  /// The colour of each quote bar in `previewQuoteBars`, as `[NSColor]`: a callout's is its kind's.
  nonisolated static let previewQuoteColors = NSAttributedString.Key("WriteMDPreviewQuoteColors")
  /// How far a run is raised above its line's letters, `<sup>` and a footnote's number, or lowered, `<sub>`, in points.
  nonisolated static let previewShift = NSAttributedString.Key("WriteMDPreviewShift")
}

/// The preview's own links, to a place in it, which a click scrolls to.
nonisolated enum PreviewAnchor {
  static let scheme = "writemd-anchor"
  static func url(_ name: String) -> URL { URL(string: "\(scheme):\(name)")! }
  /// The anchor a link is to; nil for any other link.
  static func name(of url: URL) -> String? {
    guard url.scheme == scheme else { return nil }
    return String(url.absoluteString.dropFirst(scheme.count + 1))
  }
}

/// How a piece of text is set besides what the reader gave it.
nonisolated struct PreviewDecoration: OptionSet, Equatable {
  let rawValue: Int
  static let highlight = PreviewDecoration(rawValue: 1 << 0)
  static let key = PreviewDecoration(rawValue: 1 << 1)
  static let superscript = PreviewDecoration(rawValue: 1 << 2)
  static let `subscript` = PreviewDecoration(rawValue: 1 << 3)
  static let underline = PreviewDecoration(rawValue: 1 << 4)
  static let small = PreviewDecoration(rawValue: 1 << 5)
  static let bold = PreviewDecoration(rawValue: 1 << 6)

  /// The HTML tags shown, and what each makes of its text.
  static let tags: [String: PreviewDecoration] = [
    "kbd": .key, "sup": .superscript, "sub": .subscript, "mark": .highlight, "u": .underline, "small": .small,
  ]
}

/// What the extras make of a piece of text. Never changed once made: a piece changed is given a new one.
nonisolated final class PieceExtra {
  let decoration: PreviewDecoration
  /// Its own colour: a callout's title.
  let color: NSColor?
  /// The name of an SF Symbol drawn in its place, in its colour.
  let symbol: String?
  /// A place the preview's own links scroll to: a footnote's first reference.
  let anchor: String?
  /// The formula the piece is (Math.swift); its text is the formula as written.
  let math: MathSpan?

  init(decoration: PreviewDecoration, color: NSColor?, symbol: String?, anchor: String?, math: MathSpan? = nil) {
    self.decoration = decoration; self.color = color; self.symbol = symbol; self.anchor = anchor; self.math = math
  }

  /// Nil when there is nothing to keep.
  static func made(_ decoration: PreviewDecoration, _ color: NSColor?, _ symbol: String?, _ anchor: String?,
                   _ math: MathSpan? = nil) -> PieceExtra? {
    decoration.isEmpty && color == nil && symbol == nil && anchor == nil && math == nil ? nil
      : PieceExtra(decoration: decoration, color: color, symbol: symbol, anchor: anchor, math: math)
  }
}

nonisolated extension PreviewRenderer.Piece {
  var decoration: PreviewDecoration {
    get { extra?.decoration ?? [] }
    set { extra = .made(newValue, color, symbol, anchor, math) }
  }
  var color: NSColor? {
    get { extra?.color }
    set { extra = .made(decoration, newValue, symbol, anchor, math) }
  }
  var symbol: String? {
    get { extra?.symbol }
    set { extra = .made(decoration, color, newValue, anchor, math) }
  }
  var anchor: String? {
    get { extra?.anchor }
    set { extra = .made(decoration, color, symbol, newValue, math) }
  }
  var math: MathSpan? {
    get { extra?.math }
    set { extra = .made(decoration, color, symbol, anchor, newValue) }
  }

  /// A piece the extras made, with no place in the text.
  static func made(_ text: String, decoration: PreviewDecoration = [], color: NSColor? = nil, symbol: String? = nil) -> Self {
    Self(text: text, extra: .made(decoration, color, symbol, nil))
  }
}

/// GitHub's callouts: `> [!NOTE]` and the others on a quote's first line.
nonisolated enum CalloutKind: String, CaseIterable {
  case note, tip, important, warning, caution

  var title: String { rawValue.capitalized }

  var symbol: String {
    switch self {
    case .note: "info.circle"
    case .tip: "lightbulb"
    case .important: "exclamationmark.bubble"
    case .warning: "exclamationmark.triangle"
    case .caution: "exclamationmark.octagon"
    }
  }

  /// GitHub's colours for the kind, on a dark page and on a light one, moved towards white or black as far as they
  /// must be to read on the background as it is seen, by the palette's own rule.
  func color(_ palette: Palette) -> NSColor {
    let (dark, light): (String, String)
    switch self {
    case .note: (dark, light) = ("#4493f8", "#0969da")
    case .tip: (dark, light) = ("#3fb950", "#1a7f37")
    case .important: (dark, light) = ("#ab7df8", "#8250df")
    case .warning: (dark, light) = ("#d29922", "#9a6700")
    case .caution: (dark, light) = ("#f85149", "#d1242f")
    }
    let base = RGB(hex: palette.darkBackground ? dark : light) ?? RGB(0, 0, 0)
    return base.readable(on: palette.seenBackground, dark: palette.darkBackground, minimum: 3.5).color()
  }
}

/// What one rendering finds as it goes over the reader's blocks: the footnotes and their numbers, the callouts, the
/// headings for `[toc]`.
nonisolated final class PreviewExtras {
  /// Each footnote's note, as Markdown, by its label in lower case.
  var notes: [String: String] = [:]
  /// The labels of the notes referred to, in the order of their first reference: note 1 first.
  private(set) var used: [String] = []
  private var numbers: [String: Int] = [:]
  /// The callouts, by the identity of their quote.
  var callouts: [Int: CalloutKind] = [:]
  var headings: [(level: Int, text: String, anchor: String)] = []
  /// Whether any text was raised or lowered: only then are the baselines gone over for it.
  var shifted = false
  /// The places the preview's own links scroll to, by the identity of their block: the headings, for `[toc]`.
  var anchors: [Int: String] = [:]
  private var lastIdentity = -1_000_000

  /// The footnotes whose first reference has its anchor, which the note's arrow goes back to.
  var anchoredReferences = Set<String>()
  /// Whether the emoji table was asked for one.
  var askedForEmoji = false
  /// The formulas set so far, which number each one in the text.
  var mathCount = 0
  /// A first setting that only finds the formulas still to be drawn (`mathWanted`), away from the main thread; and
  /// the ones drawn for this rendering.
  var findingMath = false
  var mathWanted = Set<MathKey>()
  var mathDrawn: [MathKey: NSImage] = [:]

  /// A footnote's number: the next one at its first reference.
  func number(for label: String) -> Int {
    if let known = numbers[label] { return known }
    used.append(label)
    numbers[label] = used.count
    return used.count
  }

  /// An identity for a block made here, unlike the reader's.
  func identity() -> Int { lastIdentity -= 1; return lastIdentity }
}

/// The text the reader reads, and what was taken out of it.
nonisolated struct PreviewPrepared {
  /// The document, with the front matter and the footnotes' notes made blank lines: the same lines, the same places.
  var text: String
  /// The front matter's lines between its two fences.
  var frontMatter: String?
  /// Each footnote's note, by its label in lower case.
  var notes: [String: String] = [:]

  init(_ markdown: String) {
    text = markdown
    // most documents have neither: told from their bytes, without making the text another kind of string
    let dashes = markdown.utf8.starts(with: [0x2D, 0x2D, 0x2D]), caret = Self.contains(markdown, 0x5B, 0x5E)
    guard dashes || caret else { return }
    let ns = markdown as NSString
    var blanked: [NSRange] = []
    var start = 0
    if let range = MarkdownHighlighter.frontMatterRange(ns) {
      let first = ns.lineRange(for: NSRange(location: 0, length: 0))
      let close = ns.lineRange(for: NSRange(location: NSMaxRange(range) - 1, length: 0))
      let inside = ns.substring(with: NSRange(location: NSMaxRange(first), length: close.location - NSMaxRange(first)))
      // its lines as lines, whatever ends them: "\r\n" is one character to Swift, not a "\n"
      frontMatter = Self.lines(of: inside).joined(separator: "\n")
      var at = 0
      while at < NSMaxRange(range) {
        let line = ns.lineRange(for: NSRange(location: at, length: 0))
        blanked.append(line)
        at = NSMaxRange(line)
      }
      start = NSMaxRange(range)
    }
    if caret { findNotes(ns, from: start, blanking: &blanked) }
    if !blanked.isEmpty { text = Self.blank(ns, blanked) }
  }

  /// A text's lines, whether they end in "\n", "\r\n" or "\r"; nothing after a last line break.
  static func lines(of text: String) -> [String] {
    var lines: [String] = [], line = ""
    var units = text.unicodeScalars.makeIterator()
    var pending = units.next()
    while let unit = pending {
      pending = units.next()
      if unit == "\r" || unit == "\n" {
        lines.append(line)
        line = ""
        if unit == "\r", pending == "\n" { pending = units.next() }
      } else {
        line.unicodeScalars.append(unit)
      }
    }
    if !line.isEmpty { lines.append(line) }
    return lines
  }

  /// Whether the text has the byte `first` followed by `second`.
  private static func contains(_ text: String, _ first: UInt8, _ second: UInt8) -> Bool {
    var previous: UInt8 = 0
    for byte in text.utf8 {
      if byte == second, previous == first { return true }
      previous = byte
    }
    return false
  }

  /// The text with the lines `ranges` emptied, their line breaks kept.
  private static func blank(_ text: NSString, _ ranges: [NSRange]) -> String {
    let out = NSMutableString(capacity: text.length)
    var at = 0
    for line in ranges.sorted(by: { $0.location < $1.location }) where line.location >= at {
      out.append(text.substring(with: NSRange(location: at, length: line.location - at)))
      var end = NSMaxRange(line)
      while end > line.location, MarkdownHighlighter.isLineBreak(text.character(at: end - 1)) { end -= 1 }
      out.append(text.substring(with: NSRange(location: end, length: NSMaxRange(line) - end)))
      at = NSMaxRange(line)
    }
    out.append(text.substring(from: at))
    return out as String
  }

  /// `[^id]: note` at a line's start, as the editor reads it: its label and the note's first line.
  private static let definition = try! NSRegularExpression(pattern: #"^ {0,3}\[\^([^\]\s\[]+)\]:[ \t]?(.*)$"#)
  private static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})"#)
  /// What starts a block of its own, which a note's line does not go on into.
  private static let blockStart = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6}(\s|$)|>|`{3}|~{3}|[-*+][ \t]|\d{1,9}[.)][ \t])"#)

  /// The notes: a definition's line, the lines straight after it that go on with its paragraph, and the lines indented
  /// by four after a blank line, which are its further paragraphs. Their lines are made blank for the reader. Not in
  /// a fenced code block.
  private mutating func findNotes(_ text: NSString, from start: Int, blanking blanked: inout [NSRange]) {
    var at = start
    var fence: String?
    var note: (label: String, lines: [String], blanks: Int)?
    func finish() {
      if let done = note, notes[done.label] == nil { notes[done.label] = done.lines.joined(separator: "\n") }
      note = nil
    }
    while at < text.length {
      let line = text.lineRange(for: NSRange(location: at, length: 0))
      at = NSMaxRange(line)
      var end = NSMaxRange(line)
      while end > line.location, MarkdownHighlighter.isLineBreak(text.character(at: end - 1)) { end -= 1 }
      let content = text.substring(with: NSRange(location: line.location, length: end - line.location))
      let whole = NSRange(location: 0, length: (content as NSString).length)
      if let open = fence {
        if let match = Self.fence.firstMatch(in: content, range: whole) {
          let run = (content as NSString).substring(with: match.range(at: 1))
          if run.first == open.first, run.count >= open.count,
             content.dropFirst(match.range.length).allSatisfy({ $0 == " " || $0 == "\t" }) { fence = nil }
        }
        continue
      }
      let isBlank = content.allSatisfy { $0 == " " || $0 == "\t" }
      if var current = note {
        if isBlank { current.blanks += 1; note = current; continue }
        let indent = content.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        if current.blanks == 0, Self.definition.firstMatch(in: content, range: whole) == nil,
           Self.blockStart.firstMatch(in: content, range: whole) == nil {
          current.lines.append(content.trimmingCharacters(in: .whitespaces))
          note = current
          blanked.append(line)
          continue
        }
        if current.blanks > 0, indent >= 4 {
          current.lines += Array(repeating: "", count: current.blanks)
          current.lines.append(Self.dedent(content))
          current.blanks = 0
          note = current
          blanked.append(line)
          continue
        }
        finish()
      }
      if let match = Self.fence.firstMatch(in: content, range: whole) {
        fence = (content as NSString).substring(with: match.range(at: 1))
        continue
      }
      if let match = Self.definition.firstMatch(in: content, range: whole) {
        let label = (content as NSString).substring(with: match.range(at: 1)).lowercased()
        note = (label, [(content as NSString).substring(with: match.range(at: 2))], 0)
        blanked.append(line)
      }
    }
    finish()
  }

  /// A line of a note's further paragraph, its four spaces or tab of indentation taken off.
  private static func dedent(_ line: String) -> String {
    if line.hasPrefix("\t") { return String(line.dropFirst()) }
    var out = Substring(line), spaces = 0
    while spaces < 4, out.first == " " { out = out.dropFirst(); spaces += 1 }
    if spaces < 4, out.first == "\t" { out = out.dropFirst() }
    return String(out)
  }
}

/// GitHub's emoji shortcodes, by their names: the table of github/gemoji, read from the app's files the first time a
/// document has something that looks like a shortcode, and let go after five minutes without one, as the code
/// highlighter is.
nonisolated final class EmojiTable: @unchecked Sendable {
  static let shared = EmojiTable()
  /// Asked by the preview on the main thread and by an export or a copy on a thread of its own.
  private let lock = NSLock()
  private var loaded: [String: String]?
  private var failed = false
  /// How long the table is kept with nothing asking for it. A setting for tests.
  var idleSeconds: TimeInterval {
    get { lock.withLock { idle } }
    set { lock.withLock { idle = newValue } }
  }
  private var idle: TimeInterval = 300
  private var unload: DispatchWorkItem?
  /// True while the table is in memory. For tests.
  var isLoaded: Bool { lock.withLock { loaded != nil } }

  func emoji(named name: String) -> String? {
    lock.withLock {
      if loaded == nil, !failed {
        if let text = AppResources.text("emoji.txt") {
          var table: [String: String] = [:]
          table.reserveCapacity(2000)
          for line in text.split(separator: "\n") {
            guard let space = line.firstIndex(of: " ") else { continue }
            table[String(line[..<space])] = String(line[line.index(after: space)...])
          }
          loaded = table
        } else {
          failed = true
        }
      }
      return loaded?[name]
    }
  }

  /// How many times a timer was set to let the table go. For tests.
  var unloadsScheduled: Int { lock.withLock { scheduled } }
  private var scheduled = 0

  /// After a rendering that asked for emoji: the table is let go `idleSeconds` from now, unless another asks again.
  func keep() {
    lock.withLock {
      scheduled += 1
      unload?.cancel()
      let work = DispatchWorkItem { [weak self] in self?.letGo() }
      unload = work
      DispatchQueue.main.asyncAfter(deadline: .now() + idle, execute: work)
    }
  }

  private func letGo() { lock.withLock { loaded = nil } }
}

nonisolated extension PreviewRenderer {
  // MARK: going over the reader's blocks

  /// The blocks with what the reader left as text made what it is: callouts, `[toc]`, the inline extras, the HTML
  /// blocks of `<details>`. Changed in place: a document with none of these is not copied. `notes` for the footnotes'
  /// own blocks, whose headings are not in `[toc]`.
  func decorate(_ blocks: inout [Block], source: PreviewSource, notes: Bool = false) {
    var seenQuotes = Set<Int>()
    var headings: [Int] = [], toc = false, emptied = false
    for index in blocks.indices {
      var firstInQuote = false
      for parent in blocks[index].parents {
        if case .blockQuote = parent.kind {
          let new = seenQuotes.insert(parent.identity).inserted
          firstInQuote = new && parent.identity == blocks[index].parents.last?.identity
        }
      }
      switch blocks[index].kind {
      case .code, .rule, .frontMatter, .toc:
        continue
      case .html:
        if let made = htmlBlock(blocks[index]) {
          blocks[index] = made
          emptied = emptied || made.pieces.isEmpty
        }
        continue
      case .heading:
        if !notes { headings.append(index) }
      default:
        break
      }
      if Self.mayHaveExtras(blocks[index].pieces) { blocks[index].pieces = inlineExtras(blocks[index].pieces, source: source) }
      guard case .paragraph = blocks[index].kind else { continue }
      if firstInQuote, let quote = blocks[index].parents.last, let kind = calloutMarker(blocks[index], source: source) {
        extras.callouts[quote.identity] = kind
        let color = kind.color(palette)
        var title = [Piece.made("", color: color, symbol: kind.symbol), Piece.made(" " + kind.title, decoration: .bold, color: color)]
        let pieces = blocks[index].pieces
        let rest = Array(pieces.dropFirst(pieces.count > 1 ? 2 : 1))
        if !rest.isEmpty { title.append(Piece(text: "\u{2028}")) }
        blocks[index].pieces = title + rest
      } else if !notes, blocks[index].parents.isEmpty, isTOC(blocks[index], source: source) {
        blocks[index].kind = .toc
        toc = true
      }
    }
    // the headings, with a place for each to be scrolled to, only for a document that lists them
    if toc {
      for index in headings {
        guard case .heading(let level) = blocks[index].kind else { continue }
        let anchor = "h-\(extras.headings.count)"
        extras.anchors[blocks[index].identity] = anchor
        // its words, not the numbers of its footnotes
        let words = blocks[index].pieces.filter { $0.link.flatMap(PreviewAnchor.name(of:)) == nil }
          .map(\.text).joined().trimmingCharacters(in: .whitespaces)
        extras.headings.append((level, words, anchor))
      }
    }
    // an HTML block left with nothing to show, `</details>`, takes no room
    if emptied { blocks.removeAll { $0.kind == .html && $0.pieces.isEmpty } }
  }

  /// Whether a block's pieces may hold any of the inline extras: an HTML tag, `==`, `[^` or `:`. Most do not, and are
  /// left as they are.
  static func mayHaveExtras(_ pieces: [Piece]) -> Bool {
    pieces.contains { piece in
      if piece.inline.contains(.inlineHTML) { return true }
      guard isPlain(piece) else { return false }
      return piece.text.utf16.contains { $0 == 0x3D || $0 == 0x5E || $0 == 0x3A }
    }
  }

  /// Text the reader gave as text: not code, a picture, a break or HTML.
  static func isPlain(_ piece: Piece) -> Bool {
    piece.image == nil && piece.symbol == nil && piece.math == nil
      && piece.inline.isDisjoint(with: [.code, .inlineHTML, .softBreak, .lineBreak, .blockHTML])
  }

  /// `[^id]`, a footnote's reference.
  private static let footnoteReference = try! NSRegularExpression(pattern: #"\[\^[^\]\s\[]+\]"#)
  /// `:name:`, an emoji's shortcode.
  private static let emojiShortcode = try! NSRegularExpression(pattern: #":[a-z0-9_+\-]+:"#)
  /// `==`, not in a longer run of `=`.
  private static let highlightMark = try! NSRegularExpression(pattern: #"(?<!=)==(?!=)"#)

  private enum Edit { case highlight, footnote(String), emoji(String) }

  /// The pieces with the HTML tags shown, `==highlight==`, footnotes' references and emoji: the matches in each piece,
  /// less the ones written after a backslash, which the reader took out of the piece's text but are in the text it was
  /// read from. A piece whose matches cannot be paired with the written ones is left as it is.
  func inlineExtras(_ input: [Piece], source: PreviewSource) -> [Piece] {
    var pieces = Self.merged(input)
    pairTags(&pieces)
    var edits = [[(range: NSRange, edit: Edit)]](repeating: [], count: pieces.count)
    var marks: [(piece: Int, at: Int, open: Bool, close: Bool)] = []
    for (index, piece) in pieces.enumerated() where Self.isPlain(piece) {
      let text = piece.text as NSString
      if piece.link == nil, text.range(of: "[^", options: .literal).location != NSNotFound {
        for range in unescaped(Self.footnoteReference, in: piece, source: source) {
          let label = text.substring(with: NSRange(location: range.location + 2, length: range.length - 3)).lowercased()
          if extras.notes[label] != nil { edits[index].append((range, .footnote(label))) }
        }
      }
      if text.range(of: ":", options: .literal).location != NSNotFound {
        for range in unescaped(Self.emojiShortcode, in: piece, source: source) {
          let name = text.substring(with: NSRange(location: range.location + 1, length: range.length - 2))
          extras.askedForEmoji = true
          if let emoji = EmojiTable.shared.emoji(named: name) { edits[index].append((range, .emoji(emoji))) }
        }
      }
      if text.range(of: "==", options: .literal).location != NSNotFound {
        for range in unescaped(Self.highlightMark, in: piece, source: source) {
          let before = range.location > 0 ? text.character(at: range.location - 1) : Self.lastUnit(before: index, in: pieces)
          let after = NSMaxRange(range) < text.length ? text.character(at: NSMaxRange(range)) : Self.firstUnit(after: index, in: pieces)
          marks.append((index, range.location, !Self.isSpace(after), !Self.isSpace(before)))
        }
      }
    }
    // the marks in pairs, an opening one then a closing one
    var opener: (piece: Int, at: Int)?
    for mark in marks {
      if let open = opener, mark.close {
        edits[open.piece].append((NSRange(location: open.at, length: 2), .highlight))
        edits[mark.piece].append((NSRange(location: mark.at, length: 2), .highlight))
        opener = nil
      } else if mark.open {
        opener = (mark.piece, mark.at)
      }
    }
    guard edits.contains(where: { !$0.isEmpty }) else { return pieces.filter { !$0.text.isEmpty || $0.image != nil } }

    var out: [Piece] = []
    var highlighted = false
    for (index, piece) in pieces.enumerated() {
      func emit(_ text: String, _ base: Piece = piece) {
        guard !text.isEmpty else { return }
        var made = base
        made.text = text
        if highlighted, !made.inline.contains(.code) { made.decoration.insert(.highlight) }
        out.append(made)
      }
      let list = edits[index].sorted { $0.range.location < $1.range.location }
      guard !list.isEmpty else {
        if piece.text.isEmpty, piece.image == nil, piece.symbol == nil { continue }
        var made = piece
        if highlighted, Self.isPlain(made) || made.image != nil { made.decoration.insert(.highlight) }
        out.append(made)
        continue
      }
      let text = piece.text as NSString
      var from = 0
      for (range, edit) in list where range.location >= from {
        emit(text.substring(with: NSRange(location: from, length: range.location - from)))
        switch edit {
        case .highlight:
          highlighted.toggle()
        case .emoji(let emoji):
          emit(emoji)
        case .footnote(let label):
          let number = extras.number(for: label)
          let first = extras.anchoredReferences.insert(label).inserted
          var reference = piece
          reference.link = PreviewAnchor.url("fn-\(number)")
          reference.decoration.insert(.superscript)
          reference.anchor = first ? "fnref-\(number)" : nil
          emit("\(number)", reference)
        }
        from = NSMaxRange(range)
      }
      emit(text.substring(from: from))
    }
    return out
  }

  /// Plain pieces next to each other with the same look as one: the reader gives `[` of `[^1]` as a piece of its own.
  static func merged(_ pieces: [Piece]) -> [Piece] {
    var out: [Piece] = []
    out.reserveCapacity(pieces.count)
    for piece in pieces {
      if var last = out.last, isPlain(last), isPlain(piece), last.inline == piece.inline, last.link == piece.link,
         last.decoration == piece.decoration, last.line > 0, piece.line > 0 {
        last.text += piece.text
        last.endLine = piece.endLine
        last.endColumn = piece.endColumn
        out[out.count - 1] = last
      } else {
        out.append(piece)
      }
    }
    return out
  }

  /// The places in the piece's text of the matches written without a backslash before them.
  private func unescaped(_ pattern: NSRegularExpression, in piece: Piece, source: PreviewSource) -> [NSRange] {
    let found = pattern.matches(in: piece.text, range: NSRange(location: 0, length: (piece.text as NSString).length))
    guard !found.isEmpty,
          let written = source.range(of: piece)
    else { return [] }
    let writtenFound = pattern.matches(in: source.text as String, range: written)
    guard writtenFound.count == found.count else { return [] }
    return zip(found, writtenFound).filter { !source.isEscaped($0.1.range.location) }.map(\.0.range)
  }

  private static func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x2028 }
  private static func lastUnit(before index: Int, in pieces: [Piece]) -> unichar {
    guard index > 0, let last = pieces[index - 1].text.utf16.last else { return 0x20 }
    return last
  }
  private static func firstUnit(after index: Int, in pieces: [Piece]) -> unichar {
    guard index + 1 < pieces.count, let first = pieces[index + 1].text.utf16.first else { return 0x20 }
    return first
  }

  /// The HTML tags shown, as the reader gives them, each a piece of its own: an opening tag and its closing tag
  /// later in the same block set what is between them and are taken out; `<br>` is a line break. Any other tag, and
  /// a tag with nothing to pair with, stays as it is written.
  private func pairTags(_ pieces: inout [Piece]) {
    var open: [(name: String, index: Int)] = []
    var pairs: [(from: Int, to: Int, decoration: PreviewDecoration)] = []
    for index in pieces.indices where pieces[index].inline.contains(.inlineHTML) {
      guard let tag = Self.tag(pieces[index].text) else { continue }
      if tag.name == "br", !tag.closing {
        pieces[index].text = "\u{2028}"
        pieces[index].inline = []
        continue
      }
      guard let decoration = PreviewDecoration.tags[tag.name] else { continue }
      if !tag.closing {
        open.append((tag.name, index))
      } else if let at = open.lastIndex(where: { $0.name == tag.name }) {
        pairs.append((open[at].index, index, decoration))
        open.removeSubrange(at...)
      }
    }
    for pair in pairs {
      pieces[pair.from].text = ""
      pieces[pair.to].text = ""
      for index in (pair.from + 1)..<pair.to where !pieces[index].inline.contains(.code) {
        pieces[index].decoration.insert(pair.decoration)
      }
    }
  }

  private static let tagPattern = try! NSRegularExpression(pattern: #"^<(/?)([a-zA-Z][a-zA-Z0-9]*)\s*(/?)>$"#)

  /// A tag with no attributes: its name in lower case, and whether it closes.
  static func tag(_ text: String) -> (name: String, closing: Bool)? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
    guard let match = tagPattern.firstMatch(in: trimmed as String, range: NSRange(location: 0, length: trimmed.length)) else { return nil }
    return (trimmed.substring(with: match.range(at: 2)).lowercased(), match.range(at: 1).length > 0)
  }

  // MARK: callouts and [toc]

  /// The kind of the callout whose marker is the paragraph's first line, alone; nil for any other paragraph.
  private func calloutMarker(_ block: Block, source: PreviewSource) -> CalloutKind? {
    guard let first = block.pieces.first, Self.isPlain(first), first.link == nil, first.decoration.isEmpty else { return nil }
    if block.pieces.count > 1, block.pieces[1].inline.isDisjoint(with: [.softBreak, .lineBreak]) { return nil }
    let text = first.text.trimmingCharacters(in: .whitespaces).lowercased()
    guard text.hasPrefix("[!"), text.hasSuffix("]"), let kind = CalloutKind(rawValue: String(text.dropFirst(2).dropLast())),
          let place = source.start(of: first), place < source.text.length,
          source.text.character(at: place) == 0x5B else { return nil }
    return kind
  }

  private func isTOC(_ block: Block, source: PreviewSource) -> Bool {
    guard block.pieces.count == 1, let piece = block.pieces.first, Self.isPlain(piece), piece.link == nil,
          piece.text.trimmingCharacters(in: .whitespaces).lowercased() == "[toc]",
          let place = source.start(of: piece), place < source.text.length else { return false }
    return source.text.character(at: place) == 0x5B
  }

  // MARK: HTML blocks

  /// A tag: its closing slash, its name, its attributes, and the slash of a tag that closes itself, `<br />`.
  private static let blockTag = try! NSRegularExpression(pattern: #"<(/?)([a-zA-Z][a-zA-Z0-9]*)(\s[^<>]*?)?\s*(/?)>"#)

  /// An HTML block with `<details>`, `<summary>` or the inline tags shown: the details open, the summary in bold, the
  /// tags themselves taken out, and a line left with nothing but them gone. Any other tag stays as it is written. Nil
  /// when the block has none of these tags.
  private func htmlBlock(_ block: Block) -> Block? {
    let text = block.pieces.map(\.text).joined()
    let lower = text.lowercased()
    guard ["<details", "<summary", "</details", "</summary"].contains(where: lower.contains)
            || PreviewDecoration.tags.keys.contains(where: { lower.contains("<\($0)>") }) || lower.contains("<br") else { return nil }
    var made = block
    made.pieces = []
    var decoration: PreviewDecoration = []
    var lines: [[Piece]] = []
    var base = block.pieces.first ?? Piece(text: "")
    base.inline = []
    for line in PreviewPrepared.lines(of: text) {
      let ns = String(line) as NSString
      var pieces: [Piece] = [], at = 0, shownTag = false
      func add(_ words: String) {
        guard !words.isEmpty else { return }
        var piece = base
        piece.text = words
        piece.decoration = decoration
        pieces.append(piece)
      }
      for match in Self.blockTag.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)) {
        let name = ns.substring(with: match.range(at: 2)).lowercased()
        let closing = match.range(at: 1).length > 0
        let attributes = match.range(at: 3).location != NSNotFound
          && !ns.substring(with: match.range(at: 3)).allSatisfy(\.isWhitespace)
        // what the tag does: nothing for `<details>`, which is shown open; nil for a tag that is not shown
        var change: PreviewDecoration?
        switch name {
        case "details": change = []
        case "summary" where !attributes: change = .bold
        case "br" where !closing && !attributes: change = []
        default: if !attributes { change = PreviewDecoration.tags[name] }
        }
        guard let change else { continue }
        // the words before the tag are set as they were before it
        add(ns.substring(with: NSRange(location: at, length: match.range.location - at)))
        if name == "br" { pieces.append(Piece(text: "\u{2028}")) }
        if closing { decoration.subtract(change) } else { decoration.formUnion(change) }
        at = NSMaxRange(match.range)
        shownTag = true
      }
      add(ns.substring(from: at))
      let empty = pieces.allSatisfy { $0.text.allSatisfy(\.isWhitespace) }
      if shownTag && empty { continue }
      if !pieces.isEmpty || !shownTag { lines.append(pieces) }
    }
    while let last = lines.last, last.allSatisfy({ $0.text.allSatisfy(\.isWhitespace) }) { lines.removeLast() }
    for (index, line) in lines.enumerated() {
      if index > 0 { made.pieces.append(Piece(text: "\u{2028}")) }
      made.pieces.append(contentsOf: line)
    }
    return made
  }
}
