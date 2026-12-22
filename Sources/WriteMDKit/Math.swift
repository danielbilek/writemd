/* Math: `$x$` in a line, and `$$x$$` as a block of its own, drawn by KaTeX, which the app carries (Resources/katex).

   Finding it. The dollars follow pandoc's rules, which GitHub's are close to: an opening `$` has no space after it, a
   closing one has no space before it and no digit after it, so "$5 and $10" stays text. `\$` is a dollar. Nothing is
   math in code, in a fenced or an indented code block, in a link's address or in an HTML tag. A formula does not go
   on past a blank line.

   Before the Markdown reader reads the text, each formula is put out of its reach: its characters are made control
   characters, U+0002 for the first and U+0001 for the others, byte for byte and line for line, so every place the
   reader gives (lines and columns in bytes) is still the place in the text. The pieces it gives back are then gone
   over: a U+0002 is the formula, the U+0001 after it and the line breaks it went over are taken out. A formula that
   lands in code after all is put back as it was written.

   Drawing it. KaTeX runs in the system's JavaScript engine, as the code colours do (CodeHighlighter.swift), and makes
   HTML. The preview's text cannot lay HTML out, so a page in WebKit, never shown, lays the formulas out with KaTeX's
   style sheet and fonts and writes them as one PDF; each formula is its part of that page, drawn as lines and letters,
   not pixels, at any size. Both are loaded only for a document that has math, and let go five minutes after the last
   formula. */
import AppKit
import JavaScriptCore
import WebKit

// MARK: finding

/// One formula of a text.
nonisolated final class MathSpan {
  /// The TeX between the dollars.
  let tex: String
  /// `$$`: a block of its own.
  let display: Bool
  /// As it is written, dollars and all.
  let original: String
  /// Where its first dollar is, as the Markdown reader counts: the line and the column in bytes, from 1.
  let line: Int, column: Int
  /// The parts of it on each line, as written, without the marks of the quote or list it is in: what is put back
  /// when it lands in code.
  let segments: [String]

  init(tex: String, display: Bool, original: String, line: Int, column: Int, segments: [String]) {
    self.tex = tex; self.display = display; self.original = original; self.line = line; self.column = column
    self.segments = segments
  }

  /// Whether `new` looks like `old` changed by typing: what they share at their start and their end is at least half
  /// of the shorter one. `x^2` and `x^3` are alike; `x` and `\sum_k k` are not.
  static func alike(_ old: String, _ new: String) -> Bool {
    let a = Array(old.unicodeScalars), b = Array(new.unicodeScalars)
    let shorter = min(a.count, b.count)
    guard shorter > 0 else { return false }
    var start = 0
    while start < shorter, a[start] == b[start] { start += 1 }
    var end = 0
    while end < shorter - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
    return 2 * (start + end) >= shorter
  }
}

nonisolated enum MathScan {
  static let startMark: unichar = 0x02, filler: unichar = 0x01

  /// Most texts have no dollar at all, and cost nothing more.
  static func mayHaveMath(_ text: String) -> Bool { text.utf8.contains(0x24) }

  /// The text as the Markdown reader is to read it, and its formulas in their order; nil when it has none.
  static func substitute(_ markdown: String) -> (text: String, spans: [MathSpan])? {
    guard mayHaveMath(markdown) else { return nil }
    let ns = markdown as NSString
    let n = ns.length
    var u = [unichar](repeating: 0, count: n)
    ns.getCharacters(&u, range: NSRange(location: 0, length: n))
    let lines = Lines(u)
    let found = find(u, lines)
    guard !found.isEmpty else { return nil }
    var spans: [MathSpan] = []
    spans.reserveCapacity(found.count)
    for item in found {
      let first = lines.index(of: item.range.location)
      let last = lines.index(of: NSMaxRange(item.range) - 1)
      // the quote marks of the first line, which its other lines have too
      let quotes = lines.prefix(of: first, in: u).quotes
      var segments: [NSRange] = []
      for line in first...last {
        let from = line == first ? item.range.location : lines.start[line] + lines.prefix(of: line, in: u, quotes: quotes).length
        let to = line == last ? NSMaxRange(item.range) : lines.end[line]
        segments.append(NSRange(location: from, length: max(0, to - from)))
      }
      let written = segments.map { String(utf16CodeUnits: Array(u[$0.location..<NSMaxRange($0)]), count: $0.length) }
      var tex = written.joined(separator: "\n")
      let marks = item.display ? 2 : 1
      tex = String(tex.dropFirst(marks).dropLast(marks))
      if item.display { tex = tex.trimmingCharacters(in: .whitespacesAndNewlines) }
      let column = String(utf16CodeUnits: Array(u[lines.start[first]..<item.range.location]), count: item.range.location - lines.start[first]).utf8.count + 1
      spans.append(MathSpan(tex: tex, display: item.display, original: ns.substring(with: item.range), line: first + 1, column: column,
                            segments: written))
    }
    return (rebuild(u, found: found, spans: spans, lines: lines), spans)
  }

  /// The text with each formula's characters made marks, byte for byte, its quote and list marks and line breaks kept.
  private static func rebuild(_ u: [unichar], found: [(range: NSRange, display: Bool)], spans: [MathSpan], lines: Lines) -> String {
    var out: [unichar] = []
    out.reserveCapacity(u.count + 64)
    var at = 0
    func copy(to end: Int) {
      while at < end {
        let unit = u[at]
        out.append(unit == startMark || unit == filler ? 0x20 : unit)
        at += 1
      }
    }
    for (item, span) in zip(found, spans) {
      let first = lines.index(of: item.range.location)
      let quotes = lines.prefix(of: first, in: u).quotes
      var line = first
      var number = 0
      while true {
        let from = line == first ? item.range.location : lines.start[line] + lines.prefix(of: line, in: u, quotes: quotes).length
        let to = min(NSMaxRange(item.range), lines.end[line])
        copy(to: from)
        let bytes = span.segments[number].utf8.count
        for index in 0..<bytes { out.append(number == 0 && index == 0 ? startMark : filler) }
        at = to
        if to >= NSMaxRange(item.range) { break }
        line += 1
        number += 1
      }
    }
    copy(to: u.count)
    return String(utf16CodeUnits: out, count: out.count)
  }

  /// Where each line starts and ends (before its line break), and the next one starts.
  struct Lines {
    var start: [Int] = [], end: [Int] = []
    init(_ u: [unichar]) {
      var index = 0
      start.append(0)
      while index < u.count {
        let unit = u[index]
        if unit == 0x0A || unit == 0x0D {
          end.append(index)
          index += 1
          if unit == 0x0D, index < u.count, u[index] == 0x0A { index += 1 }
          start.append(index)
        } else {
          index += 1
        }
      }
      end.append(u.count)
    }
    var count: Int { start.count }
    /// The line a place is on.
    func index(of place: Int) -> Int {
      var low = 0, high = start.count - 1
      while low < high {
        let middle = (low + high + 1) / 2
        if start[middle] <= place { low = middle } else { high = middle - 1 }
      }
      return low
    }
    /// The marks of the quotes and lists a line is in: its spaces, tabs and up to `quotes` `>` at its start.
    func prefix(of line: Int, in u: [unichar], quotes limit: Int = .max) -> (length: Int, quotes: Int) {
      var index = start[line], quotes = 0
      while index < end[line] {
        let unit = u[index]
        if unit == 0x20 || unit == 0x09 { index += 1; continue }
        if unit == 0x3E, quotes < limit { quotes += 1; index += 1; continue }
        break
      }
      return (index - start[line], quotes)
    }
  }

  private static func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D }
  private static func isDigit(_ unit: unichar) -> Bool { unit >= 0x30 && unit <= 0x39 }

  /// The lines no formula is looked for in, nor goes over: blank lines, fenced code and indented code.
  private static func stops(_ u: [unichar], _ lines: Lines) -> [Bool] {
    var stops = [Bool](repeating: false, count: lines.count)
    var fence: (unit: unichar, count: Int)?
    var indented = false
    var lastText: (indented: Bool, list: Bool)?   // the last line with text, before the blank ones
    var previousBlank = true
    for line in 0..<lines.count {
      let prefix = lines.prefix(of: line, in: u)
      let from = lines.start[line] + prefix.length
      let blank = from >= lines.end[line]
      // a fence: three or more ` or ~, after up to three spaces (and a quote's marks)
      var run = 0
      if !blank, u[from] == 0x60 || u[from] == 0x7E {
        while from + run < lines.end[line], u[from + run] == u[from] { run += 1 }
      }
      if let open = fence {
        stops[line] = true
        if run >= open.count, u[from] == open.unit { fence = nil }
        continue
      }
      if run >= 3 {
        fence = (u[from], run)
        stops[line] = true
        indented = false
        previousBlank = false
        continue
      }
      if blank {
        stops[line] = true
        previousBlank = true
        continue
      }
      // indented code: four spaces after a blank line, not in a list's item
      var width = 0
      for index in lines.start[line]..<from { width += u[index] == 0x09 ? 4 : u[index] == 0x20 ? 1 : 0 }
      let codeIndent = width >= 4 && prefix.quotes == 0
      if codeIndent, indented || (previousBlank && !(lastText?.list ?? false) && !(lastText?.indented ?? false)) {
        stops[line] = true
        indented = true
        previousBlank = false
        continue
      }
      indented = false
      previousBlank = false
      let unit = u[from]
      var list = unit == 0x2D || unit == 0x2A || unit == 0x2B
      if list { list = from + 1 < lines.end[line] && isSpace(u[from + 1]) }
      if !list, isDigit(unit) {
        var index = from
        while index < lines.end[line], isDigit(u[index]) { index += 1 }
        list = index < lines.end[line] && (u[index] == 0x2E || u[index] == 0x29)
      }
      lastText = (width >= 2, list)
    }
    return stops
  }

  /// The formulas of a text: where each is, dollars and all, and whether it is a block.
  static func find(_ u: [unichar], _ lines: Lines) -> [(range: NSRange, display: Bool)] {
    let stop = stops(u, lines)
    var found: [(range: NSRange, display: Bool)] = []
    /// The place after `index` on line `line`, over a line break when the next line is not a stop.
    func next(_ index: Int, _ line: Int) -> (Int, Int)? {
      if index + 1 < lines.end[line] { return (index + 1, line) }
      var to = line + 1
      while to < lines.count, lines.start[to] == lines.end[to], !stop[to] { to += 1 }   // never: an empty line is a stop
      guard to < lines.count, !stop[to] else { return nil }
      return (lines.start[to], to)
    }
    var line = 0
    var i = 0
    while line < lines.count {
      if stop[line] || i >= lines.end[line] {
        line += 1
        if line < lines.count { i = lines.start[line] }
        continue
      }
      let unit = u[i]
      switch unit {
      case 0x5C:   // a backslash: the next character as it is
        i += 2
      case 0x60:   // code: a run of backticks to the same run
        var run = 0
        while i + run < lines.end[line], u[i + run] == 0x60 { run += 1 }
        var at: (Int, Int)? = (i + run - 1, line)
        var closed: (Int, Int)?
        while let (index, onLine) = at.flatMap({ next($0.0, $0.1) }) {
          if u[index] == 0x60 {
            var count = 0
            while index + count < lines.end[onLine], u[index + count] == 0x60 { count += 1 }
            if count == run { closed = (index + count, onLine); break }
            at = (index + count - 1, onLine)
          } else {
            at = (index, onLine)
          }
        }
        if let closed { i = closed.0; line = closed.1 } else { i += run }
      case 0x3C:   // an HTML tag or an address in <>
        var close = i + 1
        let opens = close < lines.end[line] && (isLetter(u[close]) || u[close] == 0x2F || u[close] == 0x21)
        while opens, close < lines.end[line], u[close] != 0x3E, u[close] != 0x3C { close += 1 }
        i = opens && close < lines.end[line] && u[close] == 0x3E ? close + 1 : i + 1
      case 0x5D where i + 1 < lines.end[line] && u[i + 1] == 0x28:   // a link's address
        var depth = 0, close = i + 1
        while close < lines.end[line] {
          if u[close] == 0x5C { close += 2; continue }
          if u[close] == 0x28 { depth += 1 } else if u[close] == 0x29 { depth -= 1; if depth == 0 { break } }
          close += 1
        }
        i = close < lines.end[line] ? close + 1 : i + 2
      case 0x24:
        if i + 1 < lines.end[line], u[i + 1] == 0x24 {
          // `$$`: to the next `$$`, with something in between
          var at: (Int, Int)? = (i + 1, line)
          var closed: (Int, Int)?
          var content = false
          while let (index, onLine) = at.flatMap({ next($0.0, $0.1) }) {
            if u[index] == 0x60 { break }   // code starts first: no formula
            if u[index] == 0x5C { content = true; at = next(index, onLine); continue }
            if u[index] == 0x24, index + 1 < lines.end[onLine], u[index + 1] == 0x24 { closed = (index, onLine); break }
            if !isSpace(u[index]) { content = true }
            at = (index, onLine)
          }
          if let closed, content {
            found.append((NSRange(location: i, length: closed.0 + 2 - i), true))
            i = closed.0 + 2
            line = closed.1
          } else {
            i += 2
          }
        } else {
          // `$`: something right after it, and a `$` with something right before it and no digit after it
          guard i + 1 < lines.end[line], !isSpace(u[i + 1]) else { i += 1; continue }
          var at: (Int, Int)? = (i, line)
          var closed: (Int, Int)?
          while let (index, onLine) = at.flatMap({ next($0.0, $0.1) }) {
            if u[index] == 0x60 { break }   // code starts first: no formula
            if u[index] == 0x5C { at = next(index, onLine); continue }
            if u[index] == 0x24, index > i + 1, !isSpace(u[index - 1]),
               !(index + 1 < lines.end[onLine] && isDigit(u[index + 1])) {
              closed = (index, onLine)
              break
            }
            at = (index, onLine)
          }
          if let closed {
            found.append((NSRange(location: i, length: closed.0 + 1 - i), false))
            i = closed.0 + 1
            line = closed.1
          } else {
            i += 1
          }
        }
      default:
        i += 1
      }
    }
    return found
  }

  private static func isLetter(_ unit: unichar) -> Bool { (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) }

  // MARK: the reader's pieces

  /// What a piece's text is made of, from the marks in it.
  enum Token { case text(String), start, filler }

  static func tokens(_ text: String) -> [Token] {
    var tokens: [Token] = []
    var plain: [unichar] = []
    var lastFiller = false
    for unit in text.utf16 {
      if unit == startMark || unit == filler {
        if !plain.isEmpty { tokens.append(.text(String(utf16CodeUnits: plain, count: plain.count))); plain.removeAll() }
        if unit == startMark { tokens.append(.start); lastFiller = true; continue }
        // a run of marks is one: the first is the formula's own, a run after other text is a line of one going on
        if !lastFiller { tokens.append(.filler) }
        lastFiller = true
      } else {
        plain.append(unit)
        lastFiller = false
      }
    }
    if !plain.isEmpty { tokens.append(.text(String(utf16CodeUnits: plain, count: plain.count))) }
    return tokens
  }

  /// The blocks' pieces with each formula made a piece of its own, the next of `spans` in their order (one the reader
  /// left out, in a link's definition, is passed over by its place). In code, the formula is put back as it was written.
  static func place(_ spans: [MathSpan], in blocks: inout [PreviewRenderer.Block]) {
    var cursor = 0
    var lines: [String] = []   // the lines still to come of the formula whose first was seen
    func span(for piece: PreviewRenderer.Piece) -> MathSpan? {
      while cursor < spans.count {
        let span = spans[cursor]
        cursor += 1
        if piece.line == 0 || span.line > Int(piece.line) || (span.line == Int(piece.line) && span.column >= Int(piece.column)) {
          return span
        }
      }
      return nil
    }
    for index in blocks.indices {
      let literal: Bool = { if case .code = blocks[index].kind { return true } else { return false } }()
      guard blocks[index].pieces.contains(where: { $0.text.utf16.contains { $0 == startMark || $0 == filler } }) else { continue }
      var out: [PreviewRenderer.Piece] = []
      for piece in blocks[index].pieces {
        let units = piece.text.utf16
        if !lines.isEmpty, !literal, piece.inline.contains(.softBreak) { continue }
        guard units.contains(where: { $0 == startMark || $0 == filler }) else { out.append(piece); continue }
        let code = literal || piece.inline.contains(.code) || piece.image != nil
        var text = ""
        func flush() {
          guard !text.isEmpty else { return }
          var made = piece
          made.text = text
          out.append(made)
          text = ""
        }
        for token in tokens(piece.text) {
          switch token {
          case .text(let plain):
            text += plain
          case .start:
            guard let found = span(for: piece) else { continue }
            lines = Array(found.segments.dropFirst())
            if code {
              text += found.segments[0]
            } else {
              flush()
              var made = piece
              made.text = found.original
              made.math = found
              out.append(made)
            }
          case .filler:
            guard !lines.isEmpty else { continue }
            let line = lines.removeFirst()
            if code { text += line }
          }
        }
        flush()
      }
      blocks[index].pieces = out
    }
  }
}

// MARK: KaTeX

/// KaTeX in the system's JavaScript engine: the HTML or MathML of a formula, or what is wrong with it. Used by the
/// preview on the main thread and by an export or a copy on a thread of its own, one at a time, behind a lock. Loaded
/// the first time a formula is asked for, and let go on the main thread's clock five minutes after the last one.
nonisolated final class MathTeX: @unchecked Sendable {
  static let shared = MathTeX()
  private let lock = NSRecursiveLock()

  enum Output: String { case html, mathml, htmlAndMathml }
  enum Result: Equatable { case html(String), error(String) }

  /// KaTeX's fonts, as the app carries them: only the `.woff2` of each.
  static let fontFiles = [
    "KaTeX_AMS-Regular", "KaTeX_Caligraphic-Bold", "KaTeX_Caligraphic-Regular", "KaTeX_Fraktur-Bold", "KaTeX_Fraktur-Regular",
    "KaTeX_Main-Bold", "KaTeX_Main-BoldItalic", "KaTeX_Main-Italic", "KaTeX_Main-Regular", "KaTeX_Math-BoldItalic",
    "KaTeX_Math-Italic", "KaTeX_SansSerif-Bold", "KaTeX_SansSerif-Italic", "KaTeX_SansSerif-Regular", "KaTeX_Script-Regular",
    "KaTeX_Size1-Regular", "KaTeX_Size2-Regular", "KaTeX_Size3-Regular", "KaTeX_Size4-Regular", "KaTeX_Typewriter-Regular",
  ].map { $0 + ".woff2" }

  private var loaded: JSContext?
  private var failed = false
  private var idle: TimeInterval = 300
  private var unload: DispatchWorkItem?
  private var unloadPending = false
  /// When a formula was last asked for, on the clock of `ProcessInfo.systemUptime`: KaTeX is let go `idle` seconds after
  /// that, not after the last formula it had to make.
  private var lastUse: TimeInterval = 0
  /// What KaTeX made, in two generations: what the preview's pass now asks for, and what its last pass asked for. A
  /// pass that asks for one of the last pass's moves it to this one; what no pass asked for since the last one is let
  /// go when the pass ends (`passEnded`). So every formula of a long document is kept, however many it has, and a
  /// formula deleted is let go two passes later.
  private var cache: [String: Result] = [:]
  private var previous: [String: Result] = [:]
  /// A limit for what is kept between two passes, for the exports and copies that ask with no preview pass.
  static let keptBetweenPasses = 100_000

  /// How long KaTeX is kept with no formula to make. A setting for tests.
  var idleSeconds: TimeInterval {
    get { lock.withLock { idle } }
    set { lock.withLock { idle = newValue } }
  }
  /// True while KaTeX is in memory. For tests.
  var isLoaded: Bool { lock.withLock { loaded != nil } }
  /// How many times KaTeX was read, and how many formulas it made (not found already made). For tests.
  private(set) var loads = 0
  var made: Int { lock.withLock { madeCount } }
  private var madeCount = 0

  private var context: JSContext? {
    if let loaded { return loaded }
    guard !failed else { return nil }
    guard let source = AppResources.text("katex/katex.min.js"), let made = JSContext() else { failed = true; return nil }
    loads += 1
    made.evaluateScript(source)
    made.evaluateScript("""
      function __writemdMath(tex, display, output) {
        try {
          return 'ok:' + katex.renderToString(tex, { displayMode: display, output: output, throwOnError: true, strict: 'ignore',
                                                     trust: false, maxSize: 200, maxExpand: 1000 });
        } catch (e) {
          return 'error:' + ((e && e.message) || String(e));
        }
      }
      """)
    guard made.objectForKeyedSubscript("katex")?.isUndefined == false else { failed = true; return nil }
    loaded = made
    return made
  }

  /// The formula as KaTeX writes it: its HTML for the preview, MathML for a copy, both for a page.
  func render(_ tex: String, display: Bool, output: Output = .html) -> Result {
    lock.lock()
    defer { lock.unlock() }
    let key = output.rawValue + (display ? "D" : "I") + tex
    lastUse = ProcessInfo.processInfo.systemUptime
    if let known = cache[key] { return known }
    if let known = previous.removeValue(forKey: key) {
      cache[key] = known
      return known
    }
    let result: Result
    madeCount += 1
    if let value = context?.objectForKeyedSubscript("__writemdMath")?.call(withArguments: [tex, display, output.rawValue]),
       value.isString, let text = value.toString() {
      result = text.hasPrefix("ok:") ? .html(String(text.dropFirst(3))) : .error(String(text.dropFirst(6)))
    } else {
      result = .error("Math cannot be shown: KaTeX is missing from the app.")
    }
    if loaded != nil, !unloadPending { scheduleUnload(after: idle) }
    if cache.count >= Self.keptBetweenPasses { previous = cache; cache = [:] }
    cache[key] = result
    return result
  }

  /// The end of one setting of the preview's page with math: what it did not ask for, and its last pass did not
  /// either, is let go.
  func passEnded() {
    lock.withLock {
      previous = cache
      cache = [:]
    }
  }

  private func scheduleUnload(after delay: TimeInterval) {
    unload?.cancel()
    unloadPending = true
    let work = DispatchWorkItem { [weak self] in self?.unloadIfIdle() }
    unload = work
    DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, delay), execute: work)
  }

  /// When the timer fires: KaTeX let go if nothing asked for a formula for `idle` seconds, or the timer set again for
  /// the time left. One timer at a time, whatever the number of formulas asked for.
  private func unloadIfIdle() {
    lock.withLock {
      unloadPending = false
      guard loaded != nil else { return }
      let quiet = ProcessInfo.processInfo.systemUptime - lastUse
      if quiet >= idle {
        loaded = nil
        cache.removeAll()
        previous.removeAll()
        unload = nil
      } else {
        scheduleUnload(after: idle - quiet)
      }
    }
  }

  /// KaTeX out of memory, and what it made with it. The next formula loads it again.
  func letGo() {
    lock.withLock {
      loaded = nil
      cache.removeAll()
      previous.removeAll()
      unload?.cancel()
      unload = nil
      unloadPending = false
    }
  }

  // MARK: the style sheet

  /// KaTeX's style sheet with its fonts in it as data, nothing fetched: for a page that has `html` (only the fonts its
  /// classes can ask for), or for all of KaTeX when `html` is nil.
  static func styleSheet(for html: String?) -> String? {
    guard let css = AppResources.text("katex/katex.min.css") else { return nil }
    var used: Set<String>? = nil
    if let html { used = families(usedBy: html, css: css) }
    var out = ""
    for rule in css.components(separatedBy: "}") where !rule.isEmpty {
      guard rule.hasPrefix("@font-face") else { out += rule + "}"; continue }
      guard let family = value(of: "font-family", in: rule), used?.contains(family) ?? true,
            let file = rule.range(of: #"fonts/[A-Za-z0-9_-]+\.woff2"#, options: .regularExpression),
            let url = AppResources.url("katex/" + rule[file]), let data = try? Data(contentsOf: url),
            let source = rule.range(of: #"src:[^;}]*"#, options: .regularExpression) else { continue }
      var face = rule
      face.replaceSubrange(source, with: "src:url(data:font/woff2;base64,\(data.base64EncodedString())) format(\"woff2\")")
      out += face + "}"
    }
    return out
  }

  /// The font families KaTeX's rules give the classes of `html`: KaTeX's own always, any other when every class a
  /// rule names is there.
  static func families(usedBy html: String, css: String) -> Set<String> {
    var classes = Set<String>()
    let attribute = try! NSRegularExpression(pattern: #"class="([^"]*)""#)
    let ns = html as NSString
    for match in attribute.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
      for name in ns.substring(with: match.range(at: 1)).split(separator: " ") { classes.insert(String(name)) }
    }
    var used: Set<String> = ["KaTeX_Main"]
    let className = try! NSRegularExpression(pattern: #"\.([A-Za-z0-9_-]+)"#)
    for rule in css.components(separatedBy: "}") where !rule.hasPrefix("@") {
      guard let family = value(of: "font-family", in: rule), let brace = rule.firstIndex(of: "{") else { continue }
      for selector in rule[..<brace].split(separator: ",") {
        let text = String(selector) as NSString
        let names = className.matches(in: String(selector), range: NSRange(location: 0, length: text.length))
          .map { text.substring(with: $0.range(at: 1)) }.filter { $0 != "katex" }
        if !names.isEmpty, names.allSatisfy(classes.contains) { used.insert(family) }
      }
    }
    return used
  }

  /// A declaration's value in a rule: its first font for `font-family`, without quotes.
  private static func value(of property: String, in rule: String) -> String? {
    guard let range = rule.range(of: property + ":") else { return nil }
    let rest = rule[range.upperBound...]
    let end = rest.firstIndex(where: { $0 == ";" || $0 == "," || $0 == "}" }) ?? rest.endIndex
    return rest[..<end].trimmingCharacters(in: CharacterSet(charactersIn: "\" '"))
  }
}

// MARK: drawing

/// A formula as the preview asks for it: the same TeX in another colour is another picture. Its address is a
/// picture's, so that the preview, printing and copying wait for it and keep it as they do a picture.
nonisolated struct MathKey: Hashable {
  static let scheme = "writemd-math"
  var tex: String
  var display: Bool
  /// A CSS colour.
  var color: String

  var url: URL {
    var parts = URLComponents()
    parts.scheme = Self.scheme
    parts.path = display ? "display" : "inline"
    parts.queryItems = [URLQueryItem(name: "color", value: color), URLQueryItem(name: "tex", value: tex)]
    return parts.url!
  }

  init(tex: String, display: Bool, color: String) { self.tex = tex; self.display = display; self.color = color }

  init?(_ url: URL) {
    guard url.scheme == Self.scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let tex = parts.queryItems?.first(where: { $0.name == "tex" })?.value,
          let color = parts.queryItems?.first(where: { $0.name == "color" })?.value else { return nil }
    self.init(tex: tex, display: parts.path == "display", color: color)
  }
}

/// One formula drawn: its part of the PDF page WebKit wrote, as lines and letters. Its size is in points at the
/// drawing's own size (`MathPictures.referenceSize`); `depth` is how far it goes below the line the letters stand on.
nonisolated final class MathImageRep: NSImageRep, @unchecked Sendable {
  let page: CGPDFPage
  /// Its place on the page, from the page's bottom left, as PDF counts.
  let box: CGRect
  let depth: CGFloat

  init(page: CGPDFPage, box: CGRect, depth: CGFloat) {
    self.page = page
    self.box = box
    self.depth = depth
    super.init()
    size = box.size
  }
  required init?(coder: NSCoder) { fatalError() }

  override func draw() -> Bool {
    guard let context = NSGraphicsContext.current?.cgContext else { return false }
    context.saveGState()
    context.clip(to: CGRect(origin: .zero, size: box.size))
    context.translateBy(x: -box.minX, y: -box.minY)
    context.drawPDFPage(page)
    context.restoreGState()
    return true
  }

  /// The formula as a picture of `scale` pixels to a point, for apps that take pictures (rich text).
  func png(scale: CGFloat) -> Data? {
    let width = Int((box.width * scale).rounded(.up)), height = Int((box.height * scale).rounded(.up))
    guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: -box.minX, y: -box.minY)
    context.drawPDFPage(page)
    guard let picture = context.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: picture)
    rep.size = box.size
    return rep.representation(using: .png, properties: [:])
  }
}

/// A formula in a rendering: its picture, and its TeX as written, for plain text.
nonisolated final class MathDrawn: NSObject {
  let image: NSImage
  let source: String
  init(image: NSImage, source: String) { self.image = image; self.source = source }
  var rep: MathImageRep? { image.representations.first as? MathImageRep }
}

/// The page in WebKit, never shown, that lays out formulas KaTeX has written: all the formulas asked for in one turn of
/// the app at once, on one page written as one PDF. Made the first time a formula is asked for, let go five minutes
/// after the last.
final class MathPictures: NSObject, WKNavigationDelegate {
  static let shared = MathPictures()
  /// The size of the letters a formula is drawn at, in points; the preview scales it to its own.
  nonisolated static let referenceSize: CGFloat = 20
  /// How many formulas one page lays out.
  static let batch = 150

  /// How long the page is kept with no formula to draw. A setting for tests.
  var idleSeconds: TimeInterval = 300
  /// True while the page is in memory. For tests.
  var isLoaded: Bool { web != nil }
  /// How many pages were laid out. For tests.
  private(set) var pagesLaidOut = 0

  private var web: WKWebView?
  private var window: NSWindow?
  private var ready = false
  private var working = false
  private var scheduled = false
  private var waiting: [(key: MathKey, done: @MainActor (NSImage?) -> Void)] = []
  private var unload: DispatchWorkItem?

  /// Draws a formula KaTeX can make; `done` is given its picture, or nil when it could not be drawn.
  func draw(_ key: MathKey, _ done: @escaping @MainActor (NSImage?) -> Void) {
    waiting.append((key, done))
    unload?.cancel()
    guard !scheduled else { return }
    scheduled = true
    // what one rendering asks for, laid out together
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.scheduled = false
      self.pump()
    }
  }

  /// From a thread of its own, the formulas `keys` drawn on the main thread, waited for at most `timeout` seconds:
  /// a rendering away from the main thread (printing, an export, a copy) that needs ones the window has not drawn.
  nonisolated static func drawWaiting(_ keys: [MathKey], timeout: TimeInterval) -> [MathKey: NSImage] {
    guard !keys.isEmpty, !Thread.isMainThread else { return [:] }
    final class Box: @unchecked Sendable { let lock = NSLock(); var images: [MathKey: NSImage] = [:]; var left = 0 }
    let box = Box()
    box.left = keys.count
    let finished = DispatchSemaphore(value: 0)
    let wanted = keys
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        for key in wanted {
          MathPictures.shared.draw(key) { image in
            box.lock.withLock {
              if let image { box.images[key] = image }
              box.left -= 1
              if box.left == 0 { finished.signal() }
            }
          }
        }
      }
    }
    _ = finished.wait(timeout: .now() + timeout)
    return box.lock.withLock { box.images }
  }

  private func pump() {
    guard !working else { return }
    guard !waiting.isEmpty else { scheduleUnload(); return }
    let web = page()
    guard ready else { return }   // the page is loading: it pumps when it is in
    working = true
    let batch = Array(waiting.prefix(Self.batch))
    waiting.removeFirst(batch.count)
    var items: [[String: Any]] = []
    var drawn: [(key: MathKey, done: @MainActor (NSImage?) -> Void)] = []
    for entry in batch {
      guard case .html(let html) = MathTeX.shared.render(entry.key.tex, display: entry.key.display) else { entry.done(nil); continue }
      items.append(["html": html, "color": entry.key.color, "display": entry.key.display])
      drawn.append(entry)
    }
    guard !items.isEmpty else { working = false; pump(); return }
    pagesLaidOut += 1
    web.callAsyncJavaScript(Self.layOut, arguments: ["items": items], in: nil, in: .page) { [weak self] result in
      guard let self else { return }
      guard case .success(let value) = result, let json = value as? String, let data = json.data(using: .utf8),
            let laid = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let width = (laid["width"] as? NSNumber)?.doubleValue, let height = (laid["height"] as? NSNumber)?.doubleValue,
            let boxes = laid["items"] as? [[Double]], boxes.count == drawn.count, width > 0, height > 0 else {
        self.finish(drawn, with: nil)
        return
      }
      web.frame = NSRect(x: 0, y: 0, width: Self.pageWidth, height: max(height, 1))
      let configuration = WKPDFConfiguration()
      configuration.rect = CGRect(x: 0, y: 0, width: Self.pageWidth, height: height)
      web.createPDF(configuration: configuration) { [weak self] made in
        guard let self else { return }
        guard case .success(let pdf) = made, let provider = CGDataProvider(data: pdf as CFData),
              let document = CGPDFDocument(provider), let page = document.page(at: 1) else {
          self.finish(drawn, with: nil)
          return
        }
        let media = page.getBoxRect(.mediaBox)
        // CSS pixels to the page's points, which are the same unless WebKit scaled the page to fit
        let scale = media.height / height
        var images: [NSImage?] = []
        for item in boxes {
          guard item.count == 5 else { images.append(nil); continue }
          let (left, top, right, bottom, baseline) = (item[0], item[1], item[2], item[3], item[4])
          let box = CGRect(x: left * scale, y: media.maxY - bottom * scale, width: (right - left) * scale, height: (bottom - top) * scale)
          guard box.width > 0, box.height > 0 else { images.append(nil); continue }
          let rep = MathImageRep(page: page, box: box, depth: (bottom - baseline) * scale)
          let image = NSImage(size: box.size)
          image.addRepresentation(rep)
          images.append(image)
        }
        self.finish(drawn, with: images)
      }
    }
  }

  private func finish(_ drawn: [(key: MathKey, done: @MainActor (NSImage?) -> Void)], with images: [NSImage?]?) {
    for (index, entry) in drawn.enumerated() { entry.done(images?[index] ?? nil) }
    working = false
    pump()
  }

  private func scheduleUnload() {
    unload?.cancel()
    let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { _ = self?.letGo() } }
    unload = work
    DispatchQueue.main.asyncAfter(deadline: .now() + idleSeconds, execute: work)
  }

  /// The page out of memory. Formulas asked for later load it again; ones waiting now are told they were not drawn.
  func letGo() {
    unload?.cancel()
    unload = nil
    web?.navigationDelegate = nil
    web?.stopLoading()
    web = nil
    window = nil
    ready = false
    let left = waiting
    waiting = []
    working = false
    for entry in left { entry.done(nil) }
  }

  static let pageWidth: CGFloat = 3000

  /// The page, loaded with KaTeX's style sheet and fonts the first time.
  private func page() -> WKWebView {
    if let web { return web }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let made = WKWebView(frame: NSRect(x: 0, y: 0, width: Self.pageWidth, height: 200), configuration: configuration)
    made.navigationDelegate = self
    // no page colour behind the formulas, in the PDF either
    made.setValue(false, forKey: "drawsBackground")
    // in a window that is never shown, which WebKit draws in
    let holder = NSWindow(contentRect: made.frame, styleMask: .borderless, backing: .buffered, defer: true)
    holder.isReleasedWhenClosed = false
    holder.contentView = made
    web = made
    window = holder
    ready = false
    let sheet = MathTeX.styleSheet(for: nil) ?? ""
    let size = HTMLLook.number(Self.referenceSize)
    made.loadHTMLString("""
      <!DOCTYPE html><html><head><meta charset="utf-8"><style>\(sheet)
      html, body { margin: 0; padding: 0; background: transparent; }
      body { font-size: \(size)px; font-family: KaTeX_Main, serif; }
      #all { width: \(HTMLLook.number(Self.pageWidth))px; }
      .m { display: block; white-space: nowrap; padding: 8px 12px; line-height: 1.2; }
      .m .katex-display { display: inline-block; margin: 0; text-align: left; }
      .m .katex-display > .katex { display: inline-block; text-align: left; }
      .m .katex-display > .katex > .katex-html { display: inline-block; }
      .m .katex-display > .katex > .katex-html > .katex-tag { position: static; margin-left: 1.5em; }
      .b { display: inline-block; width: 0; height: 0; }
      </style></head><body><div id="all"></div></body></html>
      """, baseURL: nil)
    return made
  }

  nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    MainActor.assumeIsolated {
      guard webView === web else { return }
      ready = true
      pump()
    }
  }

  nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    MainActor.assumeIsolated { if webView === web { letGo() } }
  }

  nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    MainActor.assumeIsolated { if webView === web { letGo() } }
  }

  nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    MainActor.assumeIsolated { if webView === web { letGo() } }
  }

  /// Puts the formulas on the page, waits for their fonts, and gives each one's box (left, top, right, bottom, and the
  /// line its letters stand on), with a little room around it for letters that lean out, and the page's size.
  static let layOut = """
    const all = document.getElementById('all');
    all.innerHTML = '';
    for (const item of items) {
      const line = document.createElement('div');
      line.className = 'm';
      line.style.color = item.color;
      line.innerHTML = '<span class="w">' + item.html + '<span class="b"></span></span>';
      all.appendChild(line);
    }
    void all.offsetHeight;
    await document.fonts.ready;
    void all.offsetHeight;
    const out = [];
    for (const line of all.children) {
      const w = line.firstElementChild;
      const em = parseFloat(getComputedStyle(w.querySelector('.katex') || w).fontSize) || 24;
      let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
      for (const part of w.querySelectorAll('.katex-base, .katex-tag')) {
        const q = part.getBoundingClientRect();
        if (q.width <= 0 && q.height <= 0) continue;
        l = Math.min(l, q.left); t = Math.min(t, q.top); r = Math.max(r, q.right); b = Math.max(b, q.bottom);
      }
      if (l === Infinity) { const q = w.getBoundingClientRect(); l = q.left; t = q.top; r = q.right; b = q.bottom; }
      const base = w.querySelector(':scope > .b').getBoundingClientRect().top;
      const x = 0.04 * em, y = 0.08 * em;
      out.push([l - x, t - y, r + x, b + y, base]);
    }
    return JSON.stringify({ width: all.scrollWidth, height: all.scrollHeight, items: out });
    """
}
