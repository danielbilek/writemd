/* What each character of a Markdown text is, for styling it while it is edited. Write.md's editor styles a text and
   never hides or replaces any of it, so this is all its Markdown: no tree is kept and nothing is rendered.

   The kinds follow the ones the Electron app's editor (CodeMirror with @lezer/markdown, GFM) gave its styles to:
   the syntax marks themselves, emphasis, strong, strikethrough, code, links, URLs and the heading sizes; levels 4 to 6,
   which it set as body text, have a look of their own here.
   Two of its habits are kept on purpose: any `[words]` is a link whether or not a `(target)` follows, and a style
   reaches everything inside it, marks included. */
import Foundation

nonisolated public struct MarkdownStyle: OptionSet, Sendable, Hashable {
  public let rawValue: UInt16
  public init(rawValue: UInt16) { self.rawValue = rawValue }
  /// A character of the syntax itself: `#`, `*`, `` ` ``, `>`, a list's bullet, a link's brackets, a table's pipes.
  public static let mark = MarkdownStyle(rawValue: 1 << 0)
  public static let emphasis = MarkdownStyle(rawValue: 1 << 1)
  public static let strong = MarkdownStyle(rawValue: 1 << 2)
  public static let strikethrough = MarkdownStyle(rawValue: 1 << 3)
  /// Inline code with its backticks, and the lines of a code block.
  public static let monospace = MarkdownStyle(rawValue: 1 << 4)
  /// A link or an image, brackets and target included.
  public static let link = MarkdownStyle(rawValue: 1 << 5)
  public static let url = MarkdownStyle(rawValue: 1 << 6)
  public static let heading1 = MarkdownStyle(rawValue: 1 << 7)
  public static let heading2 = MarkdownStyle(rawValue: 1 << 8)
  public static let heading3 = MarkdownStyle(rawValue: 1 << 9)
  public static let heading4 = MarkdownStyle(rawValue: 1 << 10)
  public static let heading5 = MarkdownStyle(rawValue: 1 << 11)
  public static let heading6 = MarkdownStyle(rawValue: 1 << 12)
  public static let anyHeading: MarkdownStyle = [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6]

  static func heading(_ level: Int) -> MarkdownStyle {
    switch level {
    case 1: return .heading1
    case 2: return .heading2
    case 3: return .heading3
    case 4: return .heading4
    case 5: return .heading5
    case 6: return .heading6
    default: return []
    }
  }

  /// The heading's level, 1 to 6; 0 for text that is not a heading.
  public var headingLevel: Int {
    [MarkdownStyle.heading1, .heading2, .heading3, .heading4, .heading5, .heading6].firstIndex { contains($0) }.map { $0 + 1 } ?? 0
  }
}

/// What a line is, once the quote marks and list marks at its start are taken off.
nonisolated public enum MarkdownLineKind: Equatable, Sendable {
  case blank
  case paragraph
  case heading(Int)
  /// The `===` or `---` under a paragraph that makes it a heading.
  case setextUnderline(Int)
  case fenceOpen
  case fenceClose
  /// A line inside a fenced code block.
  case fencedCode
  case indentedCode
  case thematicBreak
  case tableRow
  case tableDelimiter
  case html
  case linkReference
}

nonisolated public struct MarkdownLine: Equatable, Sendable {
  /// The whole line, its line break included.
  public var range: NSRange
  public var kind: MarkdownLineKind
  /// Where the line's own text starts, after the marks of what it is in.
  public var contentStart: Int
  /// The line's end, its line break left out.
  public var contentEnd: Int
  /// Quote marks, list marks, a heading's hashes, a fence, a table's pipes.
  public var marks: [NSRange] = []
  /// 1 or 2 for a paragraph line that a `===` or `---` below makes a heading.
  public var setextLevel = 0
  /// The line starts a list item: the text before it is not the same paragraph.
  public var startsItem = false
  var quoteDepth = 0
  /// What the scan knew after this line: where the scan can go on from, and what tells that the lines after a change
  /// are again the ones they were.
  var stateAfter = MarkdownScanState()
}

/// What the scan of the lines carries from one line to the next.
nonisolated struct MarkdownScanState: Equatable, Sendable {
  struct Fence: Equatable, Sendable { var char: unichar; var count: Int; var quoteDepth: Int }
  var fence: Fence?
  var inList = false, inTable = false, inHTML = false
  var tableLines = 0
}

nonisolated public enum MarkdownHighlighter {
  // MARK: lines

  public static func scan(_ text: NSString) -> [MarkdownLine] {
    var lines: [MarkdownLine] = []
    _ = scanLines(text, from: 0, state: MarkdownScanState(), before: nil, into: &lines, stop: nil)
    appendEndLine(text, to: &lines)
    return lines
  }

  /// The empty line after the last line break, where the caret can be.
  private static func appendEndLine(_ text: NSString, to lines: inout [MarkdownLine]) {
    let length = text.length
    if length == 0 || endsWithLineBreak(text) {
      lines.append(MarkdownLine(range: NSRange(location: length, length: 0), kind: .blank, contentStart: length, contentEnd: length))
    }
  }

  /// `lines`, the lines of the text before a change, made the lines of `text` as it is after it. `edited` is what the
  /// change put in, in `text`, and `delta` how much longer it made the text. Only the lines from the blank line before
  /// the change, to where the lines are again what they were, are scanned; the ones after are moved by `delta`. A
  /// typed letter in a long text is a few lines scanned, not the whole text. Returns the lines that were scanned.
  @discardableResult
  public static func rescan(_ text: NSString, lines: inout [MarkdownLine], edited: NSRange, delta: Int) -> Range<Int> {
    guard !lines.isEmpty else { lines = scan(text); return 0..<lines.count }
    let (start, segment, resume) = segment(text, old: lines, edited: edited, delta: delta)
    lines.replaceSubrange(start..<resume, with: segment)
    let moved = start + segment.count
    if delta != 0 {
      for index in moved..<lines.count {
        lines[index].range.location += delta
        lines[index].contentStart += delta
        lines[index].contentEnd += delta
        for mark in lines[index].marks.indices { lines[index].marks[mark].location += delta }
      }
    }
    return start..<moved
  }

  /// The lines scanned anew for a change, the index of the old line they start at, and the index of the first old line
  /// that is the same again after them. `old` is a parameter of its own, let go when this returns, so that `rescan`
  /// changes its lines in place and does not copy them.
  private static func segment(_ text: NSString, old: [MarkdownLine], edited: NSRange, delta: Int)
    -> (start: Int, lines: [MarkdownLine], resume: Int) {
    // the old line the change starts in; the positions before the change are the same in the old text and the new
    var low = 0, high = old.count - 1
    while low < high { let mid = (low + high + 1) / 2; if old[mid].range.location <= edited.location { low = mid } else { high = mid - 1 } }
    // back to after the blank line before it: a `===` under a paragraph changes the paragraph's lines above it, and a
    // line looks at the line under it for a table
    var blank = low - 1
    while blank >= 0, old[blank].kind != .blank { blank -= 1 }
    let start = blank + 1
    let before = blank >= 0 ? old[blank] : nil
    let from = start < old.count ? old[start].range.location : 0
    let editEnd = NSMaxRange(edited)
    var segment: [MarkdownLine] = []
    var next = start
    let stopped = scanLines(text, from: from, state: before?.stateAfter ?? MarkdownScanState(), before: before, into: &segment) { location, state, last in
      guard location >= editEnd else { return false }
      let oldLocation = location - delta
      while next < old.count, old[next].range.location < oldLocation { next += 1 }
      guard next >= 1, next < old.count, old[next].range.location == oldLocation, let last else { return false }
      let previous = old[next - 1]
      // the scan comes to this line as it came to it before: what it carries, and the line before it, alike; not after
      // a paragraph, which a `===` further on could still make a heading
      return state == previous.stateAfter && last.kind == previous.kind && last.kind != .paragraph && last.quoteDepth == previous.quoteDepth
    }
    if stopped { return (start, segment, next) }
    appendEndLine(text, to: &segment)
    return (start, segment, old.count)
  }

  /// Scans the lines from `start` on, with `state` as the scan had it there and `before` the line before, into
  /// `lines`. Stops before a line where `stop` says so, and then returns true.
  private static func scanLines(_ text: NSString, from start: Int, state initial: MarkdownScanState, before: MarkdownLine?,
                                into lines: inout [MarkdownLine],
                                stop: ((_ location: Int, _ state: MarkdownScanState, _ last: MarkdownLine?) -> Bool)?) -> Bool {
    let length = text.length
    var state = initial
    var location = start
    while location < length {
      if let stop, stop(location, state, lines.last ?? before) { return true }
      let whole = text.lineRange(for: NSRange(location: location, length: 0))
      var end = NSMaxRange(whole)
      while end > whole.location, isLineBreak(text.character(at: end - 1)) { end -= 1 }
      var line = MarkdownLine(range: whole, kind: .paragraph, contentStart: whole.location, contentEnd: end)
      let previous = lines.last ?? before
      defer {
        line.stateAfter = state
        lines.append(line)
        location = NSMaxRange(whole)
      }

      var p = whole.location
      func char(_ i: Int) -> unichar { i < end ? text.character(at: i) : 0 }

      if let open = state.fence {
        // the quote marks the block was opened under
        var depth = 0
        while depth < open.quoteDepth {
          var q = p
          while char(q) == 0x20 { q += 1 }
          guard char(q) == 0x3E else { break }
          line.marks.append(NSRange(location: q, length: 1))
          p = q + 1
          if char(p) == 0x20 { p += 1 }
          depth += 1
        }
        var q = p
        while char(q) == 0x20 { q += 1 }
        var run = 0
        while char(q + run) == open.char { run += 1 }
        var rest = q + run
        while char(rest) == 0x20 || char(rest) == 0x09 { rest += 1 }
        line.contentStart = p
        if run >= open.count, rest >= end, q - p <= 3 {
          line.kind = .fenceClose
          line.marks.append(NSRange(location: q, length: run))
          state.fence = nil
        } else {
          line.kind = .fencedCode
        }
        continue
      }

      // what the line is in: quotes and list items, in any nesting
      var indent = 0, firstIndent = -1, sawPrefix = false
      while true {
        var q = p
        indent = 0
        while char(q) == 0x20 || char(q) == 0x09 { indent += char(q) == 0x09 ? 4 : 1; q += 1 }
        if firstIndent < 0 { firstIndent = indent }
        let c = char(q)
        if c == 0x3E, indent <= 3 || sawPrefix || state.inList {
          line.marks.append(NSRange(location: q, length: 1))
          p = q + 1
          if char(p) == 0x20 { p += 1 }
          line.quoteDepth += 1
          sawPrefix = true
          continue
        }
        if indent <= 3 || state.inList || sawPrefix, let marker = listMarker(text, at: q, end: end),
           !isThematicBreak(text, from: q, to: end),
           !(previous?.kind == .paragraph && previous?.quoteDepth == line.quoteDepth && !sawPrefix
             && setextLevel(text, from: q, to: end) != nil) {
          line.marks.append(NSRange(location: q, length: marker))
          p = q + marker
          if char(p) == 0x20 || char(p) == 0x09 { p += 1 }
          // a task's box is part of the item, and is not styled
          var t = p
          while char(t) == 0x20 { t += 1 }
          if char(t) == 0x5B, [0x20, 0x78, 0x58].contains(char(t + 1)), char(t + 2) == 0x5D,
             char(t + 3) == 0x20 || char(t + 3) == 0x09 || t + 3 >= end {
            p = min(end, t + 4)
          }
          line.startsItem = true
          state.inList = true
          sawPrefix = true
          continue
        }
        p = q
        break
      }
      line.contentStart = p
      let c = char(p)

      if p >= end {
        line.kind = .blank
        state.inTable = false
        state.inHTML = false
        continue
      }
      if !sawPrefix, firstIndent == 0, previous?.kind == .blank || previous == nil { state.inList = false }

      if state.inHTML { line.kind = .html; continue }
      if state.inTable {
        if state.tableLines == 1, isDelimiterRow(text, from: p, to: end) {
          line.kind = .tableDelimiter
          line.marks.append(NSRange(location: p, length: end - p))
          state.tableLines += 1
          continue
        }
        if startsBlock(text, at: p, end: end) { state.inTable = false } else {
          line.kind = .tableRow
          line.marks.append(contentsOf: pipes(text, from: p, to: end))
          state.tableLines += 1
          continue
        }
      }

      // a fenced code block
      if c == 0x60 || c == 0x7E, indent <= 3 || sawPrefix || state.inList {
        var run = 0
        while char(p + run) == c { run += 1 }
        if run >= 3, c == 0x7E || !contains(text, 0x60, from: p + run, to: end) {
          line.kind = .fenceOpen
          line.marks.append(NSRange(location: p, length: run))
          state.fence = MarkdownScanState.Fence(char: c, count: run, quoteDepth: line.quoteDepth)
          continue
        }
      }
      // code by indentation, which a paragraph's own continuation line is not
      if !sawPrefix, firstIndent >= 4, !state.inList, previous == nil || previous?.kind == .blank || previous?.kind == .indentedCode {
        line.kind = .indentedCode
        line.contentStart = whole.location
        continue
      }
      // # heading
      if c == 0x23 {
        var level = 0
        while char(p + level) == 0x23 { level += 1 }
        let after = char(p + level)
        if level <= 6, after == 0x20 || after == 0x09 || p + level >= end {
          line.kind = .heading(level)
          line.marks.append(NSRange(location: p, length: level))
          // closing hashes
          var e = end
          while e > p + level, char(e - 1) == 0x20 || char(e - 1) == 0x09 { e -= 1 }
          var h = e
          while h > p + level, char(h - 1) == 0x23 { h -= 1 }
          if h < e, h > p + level, char(h - 1) == 0x20 || char(h - 1) == 0x09 { line.marks.append(NSRange(location: h, length: e - h)) }
          continue
        }
      }
      // === or --- under a paragraph
      if let level = setextLevel(text, from: p, to: end), let previous, previous.kind == .paragraph,
         previous.quoteDepth == line.quoteDepth, !line.startsItem {
        line.kind = .setextUnderline(level)
        line.marks.append(NSRange(location: p, length: end - p))
        var i = lines.count - 1
        while i >= 0, lines[i].kind == .paragraph, lines[i].quoteDepth == line.quoteDepth {
          lines[i].setextLevel = level
          if lines[i].startsItem { break }
          i -= 1
        }
        continue
      }
      if isThematicBreak(text, from: p, to: end) { line.kind = .thematicBreak; continue }
      // a table: a row with a line of dashes and pipes under it
      if contains(text, 0x7C, from: p, to: end), previous?.kind != .paragraph || line.startsItem,
         isTableDelimiter(text, lineAfter: whole) {
        line.kind = .tableRow
        line.marks.append(contentsOf: pipes(text, from: p, to: end))
        state.inTable = true
        state.tableLines = 1
        continue
      }
      if c == 0x3C, previous?.kind != .paragraph, startsHTMLBlock(text, at: p, end: end) {
        line.kind = .html
        state.inHTML = true
        continue
      }
      if c == 0x5B, previous?.kind != .paragraph, let reference = linkReference(text, at: p, end: end) {
        line.kind = .linkReference
        line.marks.append(contentsOf: reference.marks)
        line.marks.append(reference.url)   // read back as the URL by `styles`
        continue
      }
      line.kind = .paragraph
    }
    return false
  }

  private static func endsWithLineBreak(_ text: NSString) -> Bool {
    text.length > 0 && isLineBreak(text.character(at: text.length - 1))
  }
  static func isLineBreak(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029 || c == 0x85 }

  private static func contains(_ text: NSString, _ c: unichar, from: Int, to: Int) -> Bool {
    var i = from
    while i < to { if text.character(at: i) == c { return true }; i += 1 }
    return false
  }

  /// The length of a list's mark at `at`: a bullet, or digits with `.` or `)`.
  private static func listMarker(_ text: NSString, at: Int, end: Int) -> Int? {
    guard at < end else { return nil }
    let c = text.character(at: at)
    var length = 0
    if c == 0x2D || c == 0x2A || c == 0x2B {
      length = 1
    } else if c >= 0x30, c <= 0x39 {
      var i = at
      while i < end, i - at < 9, text.character(at: i) >= 0x30, text.character(at: i) <= 0x39 { i += 1 }
      guard i < end, text.character(at: i) == 0x2E || text.character(at: i) == 0x29 else { return nil }
      length = i - at + 1
    } else {
      return nil
    }
    let after = at + length
    guard after >= end || text.character(at: after) == 0x20 || text.character(at: after) == 0x09 else { return nil }
    return length
  }

  private static func isThematicBreak(_ text: NSString, from: Int, to: Int) -> Bool {
    guard from < to else { return false }
    let c = text.character(at: from)
    guard c == 0x2A || c == 0x2D || c == 0x5F else { return false }
    var count = 0, i = from
    while i < to {
      let x = text.character(at: i)
      if x == c { count += 1 } else if x != 0x20 && x != 0x09 { return false }
      i += 1
    }
    return count >= 3
  }

  private static func setextLevel(_ text: NSString, from: Int, to: Int) -> Int? {
    guard from < to else { return nil }
    let c = text.character(at: from)
    guard c == 0x3D || c == 0x2D else { return nil }
    var i = from
    while i < to, text.character(at: i) == c { i += 1 }
    while i < to, text.character(at: i) == 0x20 || text.character(at: i) == 0x09 { i += 1 }
    return i == to ? (c == 0x3D ? 1 : 2) : nil
  }

  private static func isDelimiterRow(_ text: NSString, from: Int, to: Int) -> Bool {
    var dashes = 0, pipesSeen = 0, i = from
    while i < to {
      switch text.character(at: i) {
      case 0x2D: dashes += 1
      case 0x7C: pipesSeen += 1
      case 0x3A, 0x20, 0x09: break
      default: return false
      }
      i += 1
    }
    return dashes > 0 && pipesSeen > 0
  }

  private static func isTableDelimiter(_ text: NSString, lineAfter line: NSRange) -> Bool {
    let start = NSMaxRange(line)
    guard start < text.length else { return false }
    let next = text.lineRange(for: NSRange(location: start, length: 0))
    var from = next.location, to = NSMaxRange(next)
    while to > from, isLineBreak(text.character(at: to - 1)) { to -= 1 }
    while from < to, [0x20, 0x09, 0x3E].contains(text.character(at: from)) { from += 1 }
    return isDelimiterRow(text, from: from, to: to)
  }

  /// A table's pipes: not the ones escaped with a backslash.
  private static func pipes(_ text: NSString, from: Int, to: Int) -> [NSRange] {
    var out: [NSRange] = [], i = from
    while i < to {
      let c = text.character(at: i)
      if c == 0x5C { i += 2; continue }
      if c == 0x7C { out.append(NSRange(location: i, length: 1)) }
      i += 1
    }
    return out
  }

  /// What ends a table without a blank line.
  private static func startsBlock(_ text: NSString, at: Int, end: Int) -> Bool {
    let c = text.character(at: at)
    if c == 0x23 || c == 0x3E { return true }
    if c == 0x60 || c == 0x7E {
      var run = 0
      while at + run < end, text.character(at: at + run) == c { run += 1 }
      return run >= 3
    }
    return isThematicBreak(text, from: at, to: end)
  }

  private static let htmlBlockTags: Set<String> = [
    "address", "article", "aside", "blockquote", "body", "center", "details", "dialog", "dd", "div", "dl", "dt",
    "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr",
    "html", "iframe", "li", "link", "main", "menu", "nav", "ol", "p", "pre", "script", "section", "style", "summary",
    "table", "tbody", "td", "tfoot", "th", "thead", "title", "tr", "ul",
  ]

  private static func startsHTMLBlock(_ text: NSString, at: Int, end: Int) -> Bool {
    var i = at + 1
    guard i < end else { return false }
    if text.character(at: i) == 0x21 || text.character(at: i) == 0x3F { return true }   // <!-- and <?
    if text.character(at: i) == 0x2F { i += 1 }
    let start = i
    while i < end, isASCIILetterOrDigit(text.character(at: i)) { i += 1 }
    guard i > start else { return false }
    return htmlBlockTags.contains(text.substring(with: NSRange(location: start, length: i - start)).lowercased())
  }

  /// `[label]: target`.
  private static func linkReference(_ text: NSString, at: Int, end: Int) -> (marks: [NSRange], url: NSRange)? {
    var i = at + 1
    while i < end, text.character(at: i) != 0x5D {
      if text.character(at: i) == 0x5C { i += 1 }
      i += 1
    }
    guard i < end, i > at + 1, i + 1 < end, text.character(at: i + 1) == 0x3A else { return nil }
    let close = i
    var u = close + 2
    while u < end, text.character(at: u) == 0x20 || text.character(at: u) == 0x09 { u += 1 }
    var e = u
    while e < end, text.character(at: e) != 0x20, text.character(at: e) != 0x09 { e += 1 }
    guard e > u else { return nil }
    return ([NSRange(location: at, length: 1), NSRange(location: close, length: 1), NSRange(location: close + 1, length: 1)],
            NSRange(location: u, length: e - u))
  }

  static func isASCIILetterOrDigit(_ c: unichar) -> Bool {
    (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)
  }

  // MARK: styles

  /// The style of each UTF-16 unit of `lines[lineRange]`, starting at the first of those lines.
  public static func styles(_ text: NSString, lines: [MarkdownLine], lineRange: Range<Int>) -> (range: NSRange, styles: [MarkdownStyle]) {
    guard !lineRange.isEmpty else { return (NSRange(location: 0, length: 0), []) }
    let base = lines[lineRange.lowerBound].range.location
    let length = NSMaxRange(lines[lineRange.upperBound - 1].range) - base
    var out = [MarkdownStyle](repeating: [], count: length)
    func add(_ style: MarkdownStyle, _ range: NSRange) {
      let from = max(0, range.location - base), to = min(length, NSMaxRange(range) - base)
      guard from < to else { return }
      for i in from..<to { out[i].insert(style) }
    }

    walk(text, lines: lines, lineRange: lineRange, add: add, span: nil)
    return (NSRange(location: base, length: length), out)
  }

  /// A span of inline Markdown, emphasis, strong, strikethrough or code, with the ranges of its opening and closing
  /// marks in the text.
  public struct Span: Equatable, Sendable {
    public var style: MarkdownStyle
    public var open: NSRange
    public var close: NSRange
    /// What is between the marks.
    public var content: NSRange { NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)) }
  }

  /// The spans of the paragraph, heading or table row that holds the line `index`, as they are styled.
  public static func spans(_ text: NSString, lines: [MarkdownLine], line index: Int) -> [Span] {
    guard index >= 0, index < lines.count else { return [] }
    var first = index
    // back to the paragraph's first line: its lines are read together
    while first > 0, lines[first].kind == .paragraph, !lines[first].startsItem, lines[first - 1].kind == .paragraph,
          lines[first - 1].quoteDepth == lines[first].quoteDepth {
      first -= 1
    }
    var found: [Span] = []
    walk(text, lines: lines, lineRange: first..<(first + 1), add: { _, _ in }, span: { found.append(Span(style: $0, open: $1, close: $2)) })
    return found
  }

  private static func walk(_ text: NSString, lines: [MarkdownLine], lineRange: Range<Int>, add: (MarkdownStyle, NSRange) -> Void,
                           span: ((MarkdownStyle, NSRange, NSRange) -> Void)?) {
    var i = lineRange.lowerBound
    while i < lineRange.upperBound {
      let line = lines[i]
      switch line.kind {
      case .blank, .thematicBreak, .html:
        break
      case .fencedCode:
        add(.monospace, NSRange(location: line.contentStart, length: line.contentEnd - line.contentStart))
      case .indentedCode:
        add(.monospace, NSRange(location: line.contentStart, length: line.contentEnd - line.contentStart))
      case .fenceOpen, .fenceClose, .tableDelimiter:
        break
      case .heading(let level):
        let style = MarkdownStyle.heading(level)
        add(style, NSRange(location: line.contentStart, length: line.contentEnd - line.contentStart))
        var from = line.contentStart, to = line.contentEnd
        if let first = line.marks.last(where: { $0.location == line.contentStart }) { from = NSMaxRange(first) }
        if let closing = line.marks.last, closing.location > from { to = closing.location }
        inline(text, segments: [NSRange(location: from, length: max(0, to - from))], add: add, span: span)
      case .setextUnderline(let level):
        add(.heading(level), NSRange(location: line.contentStart, length: line.contentEnd - line.contentStart))
      case .tableRow:
        var from = line.contentStart
        for pipe in line.marks where pipe.location >= line.contentStart && pipe.length == 1 && text.character(at: pipe.location) == 0x7C {
          if pipe.location > from { inline(text, segments: [NSRange(location: from, length: pipe.location - from)], add: add, span: span) }
          from = NSMaxRange(pipe)
        }
        if line.contentEnd > from { inline(text, segments: [NSRange(location: from, length: line.contentEnd - from)], add: add, span: span) }
      case .linkReference:
        if let url = line.marks.last { add(.url, url) }
      case .paragraph:
        // the lines of one paragraph are read together: emphasis and links run over its line breaks
        var segments: [NSRange] = []
        var j = i
        while j < lines.count, lines[j].kind == .paragraph, j == i || (!lines[j].startsItem && lines[j].quoteDepth == line.quoteDepth) {
          segments.append(NSRange(location: lines[j].contentStart, length: lines[j].contentEnd - lines[j].contentStart))
          if lines[j].setextLevel > 0 {
            add(.heading(lines[j].setextLevel), NSRange(location: lines[j].contentStart, length: lines[j].contentEnd - lines[j].contentStart))
          }
          j += 1
        }
        inline(text, segments: segments, add: add, span: span)
        for k in i..<min(j, lineRange.upperBound) { marks(of: lines[k], add: add) }
        i = j
        continue
      }
      marks(of: line, add: add)
      i += 1
    }
  }

  private static func marks(of line: MarkdownLine, add: (MarkdownStyle, NSRange) -> Void) {
    let marks = line.kind == .linkReference ? Array(line.marks.dropLast()) : line.marks
    for mark in marks { add(.mark, mark) }
  }

  // MARK: within a paragraph

  private struct Delimiter {
    var char: unichar
    var start: Int
    var length: Int
    let original: Int
    let canOpen: Bool
    let canClose: Bool
  }

  private struct Bracket {
    let position: Int
    let image: Bool
    var active: Bool
    /// The delimiters above this one belong to the bracket's text.
    let delimiters: Int
  }

  private static let punctuation = CharacterSet.punctuationCharacters.union(.symbols)
  private static func isPunctuation(_ c: unichar) -> Bool {
    guard let scalar = Unicode.Scalar(c) else { return false }
    return punctuation.contains(scalar)
  }
  private static func isSpace(_ c: unichar) -> Bool { c == 0 || c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0 }
  private static func isASCIIPunctuation(_ c: unichar) -> Bool {
    (c >= 0x21 && c <= 0x2F) || (c >= 0x3A && c <= 0x40) || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E)
  }

  /// `segments` are the pieces of one paragraph in the text, read as if joined by line breaks.
  /// `span`, when given, hears of each span with its two marks, as places in the text.
  private static func inline(_ text: NSString, segments: [NSRange], add: (MarkdownStyle, NSRange) -> Void,
                             span: ((MarkdownStyle, NSRange, NSRange) -> Void)? = nil) {
    var chars: [unichar] = [], map: [Int] = []
    for (index, segment) in segments.enumerated() where segment.length > 0 || segments.count > 1 {
      if index > 0, !chars.isEmpty { chars.append(0x0A); map.append(max(0, segment.location - 1)) }
      var buffer = [unichar](repeating: 0, count: segment.length)
      if segment.length > 0 { text.getCharacters(&buffer, range: segment) }
      chars.append(contentsOf: buffer)
      map.append(contentsOf: segment.location..<NSMaxRange(segment))
    }
    let n = chars.count
    guard n > 0 else { return }
    /* a run of the buffer as runs of the text: the line breaks between segments are not in a segment */
    func emit(_ style: MarkdownStyle, _ from: Int, _ to: Int) {
      var a = max(0, from)
      let end = min(n, to)
      while a < end {
        var b = a + 1
        while b < end, map[b] == map[b - 1] + 1, chars[b - 1] != 0x0A { b += 1 }
        if chars[a] != 0x0A || b - a > 1 || segments.count == 1 { add(style, NSRange(location: map[a], length: b - a)) }
        a = b
      }
    }
    func at(_ i: Int) -> unichar { i >= 0 && i < n ? chars[i] : 0 }

    var delimiters: [Delimiter] = []
    var brackets: [Bracket] = []

    func resolve(above bottom: Int) {
      var ci = bottom
      while ci < delimiters.count {
        let closer = delimiters[ci]
        guard closer.canClose, closer.length > 0 else { ci += 1; continue }
        var oi = ci - 1, found = -1
        while oi >= bottom {
          let opener = delimiters[oi]
          if opener.length > 0, opener.canOpen, opener.char == closer.char {
            let odd = (opener.canClose || closer.canOpen) && (opener.original + closer.original) % 3 == 0
              && !(opener.original % 3 == 0 && closer.original % 3 == 0)
            if closer.char == 0x7E || !odd { found = oi; break }
          }
          oi -= 1
        }
        guard found >= 0 else { ci += 1; continue }
        let opener = delimiters[found]
        let use = closer.char == 0x7E ? 2 : (opener.length >= 2 && closer.length >= 2 ? 2 : 1)
        let openStart = opener.start + opener.length - use
        let style: MarkdownStyle = closer.char == 0x7E ? .strikethrough : (use == 2 ? .strong : .emphasis)
        emit(style, openStart, closer.start + use)
        emit(.mark, openStart, openStart + use)
        emit(.mark, closer.start, closer.start + use)
        span?(style, NSRange(location: map[openStart], length: use), NSRange(location: map[closer.start], length: use))
        delimiters[found].length -= use
        delimiters[ci].start += use
        delimiters[ci].length -= use
        for k in (found + 1)..<ci { delimiters[k].length = 0 }
        if delimiters[ci].length == 0 { ci += 1 }
      }
    }

    var i = 0
    while i < n {
      let c = chars[i]
      switch c {
      case 0x5C:   // a backslash takes the meaning off what follows
        if isASCIIPunctuation(at(i + 1)) { i += 2 } else if at(i + 1) == 0x0A { emit(.mark, i, i + 1); i += 2 } else { i += 1 }

      case 0x60:   // code
        var run = 1
        while at(i + run) == 0x60 { run += 1 }
        var j = i + run, close = -1
        while j < n {
          if chars[j] == 0x60 {
            var r = 1
            while at(j + r) == 0x60 { r += 1 }
            if r == run { close = j; break }
            j += r
          } else {
            j += 1
          }
        }
        if close >= 0 {
          emit(.monospace, i, close + run)
          emit(.mark, i, i + run)
          emit(.mark, close, close + run)
          span?(.monospace, NSRange(location: map[i], length: run), NSRange(location: map[close], length: run))
          i = close + run
        } else {
          i += run
        }

      case 0x3C:   // <https://…>, <name@host>, or a tag, which is left alone
        var j = i + 1
        while j < n, chars[j] != 0x3E, chars[j] != 0x3C, chars[j] != 0x0A { j += 1 }
        if j < n, chars[j] == 0x3E, j > i + 1 {
          if isAutolink(chars, i + 1, j) {
            emit(.url, i, j + 1)
            emit(.mark, i, i + 1)
            emit(.mark, j, j + 1)
          }
          if isAutolink(chars, i + 1, j) || looksLikeTag(chars, i + 1, j) { i = j + 1; break }
        }
        i += 1

      case 0x21 where at(i + 1) == 0x5B:
        brackets.append(Bracket(position: i, image: true, active: true, delimiters: delimiters.count))
        i += 2

      case 0x5B:
        brackets.append(Bracket(position: i, image: false, active: true, delimiters: delimiters.count))
        i += 1

      case 0x5D:
        guard let open = brackets.popLast() else { i += 1; break }
        let textStart = open.position + (open.image ? 2 : 1)
        var blankInside = true
        var k = textStart
        while k < i { if !isSpace(chars[k]) { blankInside = false; break }; k += 1 }
        let next = at(i + 1)
        guard open.active, !(blankInside && next != 0x28 && next != 0x5B) else { i += 1; break }
        var end = i + 1
        var extra: [(Int, Int)] = [], url: (Int, Int)?
        if next == 0x28, let target = linkTarget(chars, i + 1) {
          end = target.end
          extra = [(i + 1, i + 2), (target.end - 1, target.end)]
          url = target.url
        } else if next == 0x5B {
          var j = i + 2
          while j < n, chars[j] != 0x5D, chars[j] != 0x5B { if chars[j] == 0x5C { j += 1 }; j += 1 }
          if j < n, chars[j] == 0x5D { end = j + 1 }
        }
        resolve(above: open.delimiters)
        delimiters.removeSubrange(open.delimiters...)
        emit(.link, open.position, end)
        emit(.mark, open.position, textStart)
        emit(.mark, i, i + 1)
        for mark in extra { emit(.mark, mark.0, mark.1) }
        if let url, url.1 > url.0 { emit(.url, url.0, url.1) }
        // a link holds no link
        if !open.image { for b in brackets.indices where !brackets[b].image { brackets[b].active = false } }
        i = end

      case 0x2A, 0x5F:
        var run = 1
        while at(i + run) == c { run += 1 }
        let before = at(i - 1), after = at(i + run)
        let left = !isSpace(after) && (!isPunctuation(after) || isSpace(before) || isPunctuation(before))
        let right = !isSpace(before) && (!isPunctuation(before) || isSpace(after) || isPunctuation(after))
        let canOpen = c == 0x2A ? left : left && (!right || isPunctuation(before))
        let canClose = c == 0x2A ? right : right && (!left || isPunctuation(after))
        delimiters.append(Delimiter(char: c, start: i, length: run, original: run, canOpen: canOpen, canClose: canClose))
        i += run

      case 0x7E where at(i + 1) == 0x7E && at(i + 2) != 0x7E && at(i - 1) != 0x7E:
        let before = at(i - 1), after = at(i + 2)
        let sBefore = isSpace(before), sAfter = isSpace(after)
        let pBefore = isPunctuation(before), pAfter = isPunctuation(after)
        delimiters.append(Delimiter(char: c, start: i, length: 2, original: 2,
                                    canOpen: !sAfter && (!pAfter || sBefore || pBefore),
                                    canClose: !sBefore && (!pBefore || sAfter || pAfter)))
        i += 2

      default:
        if let end = bareURL(chars, i) {
          emit(.url, i, end)
          i = end
        } else {
          i += 1
        }
      }
    }
    resolve(above: 0)
  }

  /// `scheme:rest` or `name@host`, with no space in it.
  private static func isAutolink(_ chars: [unichar], _ from: Int, _ to: Int) -> Bool {
    var i = from
    while i < to, isASCIILetterOrDigit(chars[i]) || chars[i] == 0x2B || chars[i] == 0x2E || chars[i] == 0x2D { i += 1 }
    if i > from + 1, i < to, chars[i] == 0x3A {
      for k in i..<to where chars[k] == 0x20 { return false }
      return isASCIILetter(chars[from])
    }
    var seenAt = false
    for k in from..<to {
      if chars[k] == 0x40 { if seenAt || k == from || k == to - 1 { return false }; seenAt = true }
      else if chars[k] == 0x20 { return false }
    }
    return seenAt
  }
  private static func isASCIILetter(_ c: unichar) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }

  private static func looksLikeTag(_ chars: [unichar], _ from: Int, _ to: Int) -> Bool {
    let c = chars[from]
    return isASCIILetter(c) || c == 0x2F || c == 0x21 || c == 0x3F
  }

  /// After `]`: `(target "title")`. `at` is the `(`; `end` is past the `)`.
  private static func linkTarget(_ chars: [unichar], _ at: Int) -> (end: Int, url: (Int, Int))? {
    let n = chars.count
    var i = at + 1
    func skipSpace() { while i < n, chars[i] == 0x20 || chars[i] == 0x09 || chars[i] == 0x0A { i += 1 } }
    skipSpace()
    var url = (i, i)
    if i < n, chars[i] == 0x3C {
      var j = i + 1
      while j < n, chars[j] != 0x3E, chars[j] != 0x0A { if chars[j] == 0x5C { j += 1 }; j += 1 }
      guard j < n, chars[j] == 0x3E else { return nil }
      url = (i, j + 1)
      i = j + 1
    } else {
      var depth = 0
      let start = i
      while i < n {
        let c = chars[i]
        if c == 0x5C { i += 2; continue }
        if c == 0x20 || c == 0x09 || c == 0x0A { break }
        if c == 0x28 { depth += 1 } else if c == 0x29 { if depth == 0 { break }; depth -= 1 }
        i += 1
      }
      i = min(i, n)
      url = (start, i)
    }
    skipSpace()
    if i < n, chars[i] == 0x22 || chars[i] == 0x27 || chars[i] == 0x28 {
      let close: unichar = chars[i] == 0x28 ? 0x29 : chars[i]
      var j = i + 1
      while j < n, chars[j] != close { if chars[j] == 0x5C { j += 1 }; j += 1 }
      guard j < n else { return nil }
      i = j + 1
      skipSpace()
    }
    guard i < n, chars[i] == 0x29 else { return nil }
    return (i + 1, url)
  }

  /// A URL written out with no brackets: `http://`, `https://` or `www.` at the start of a word.
  private static func bareURL(_ chars: [unichar], _ i: Int) -> Int? {
    let c = chars[i]
    guard c == 0x68 || c == 0x77 else { return nil }   // h, w
    if i > 0, isASCIILetterOrDigit(chars[i - 1]) || chars[i - 1] == 0x2F { return nil }
    func has(_ s: String) -> Bool {
      let u = Array(s.utf16)
      guard i + u.count <= chars.count else { return false }
      for k in 0..<u.count where chars[i + k] != u[k] { return false }
      return true
    }
    let prefix = has("https://") ? 8 : has("http://") ? 7 : has("www.") ? 4 : 0
    guard prefix > 0 else { return nil }
    var end = i + prefix
    while end < chars.count, !isSpace(chars[end]), chars[end] != 0x3C { end += 1 }
    guard end > i + prefix else { return nil }
    // the punctuation a sentence ends with is not the URL's
    while end > i + prefix {
      let last = chars[end - 1]
      if [0x3F, 0x21, 0x2E, 0x2C, 0x3A, 0x2A, 0x5F, 0x7E, 0x27, 0x22].contains(last) { end -= 1; continue }
      if last == 0x29 {
        var open = 0, close = 0
        for k in i..<end { if chars[k] == 0x28 { open += 1 } else if chars[k] == 0x29 { close += 1 } }
        if close > open { end -= 1; continue }
      }
      break
    }
    // a host needs a dot
    var dot = false
    for k in (i + prefix)..<end where chars[k] == 0x2E { dot = true }
    return dot || prefix == 4 ? end : nil
  }
}
