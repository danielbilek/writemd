/* Where the math of a text is: `$x$` in a line and `$$x$$` as a block, by pandoc's rules, which GitHub's are close to.
   The preview draws what this finds (WriteMDKit's Math.swift), and the editor and the outline read the same places as
   math, so `=` alone on a line of a `$$` block is no heading's underline in any of them.

   An opening `$` has no space after it, a closing one has no space before it and no digit after it, so "$5 and $10"
   stays text. `\$` is a dollar. Nothing is math in code, in a fenced or an indented code block, in a link's address or
   in an HTML tag. A formula does not go on past a blank line. */
import Foundation

nonisolated public enum MathFinder {
  /// Where each line starts and ends (before its line break), and the next one starts.
  public struct Lines {
    public var start: [Int] = [], end: [Int] = []
    public init(_ u: [unichar]) {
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
    public var count: Int { start.count }
    /// The line a place is on.
    public func index(of place: Int) -> Int {
      var low = 0, high = start.count - 1
      while low < high {
        let middle = (low + high + 1) / 2
        if start[middle] <= place { low = middle } else { high = middle - 1 }
      }
      return low
    }
    /// The marks of the quotes and lists a line is in: its spaces, tabs and up to `quotes` `>` at its start.
    public func prefix(of line: Int, in u: [unichar], quotes limit: Int = .max) -> (length: Int, quotes: Int) {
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

  /// The lines no formula is looked for in, nor goes over: blank lines, fenced code and indented code. `afterBlank` and
  /// `afterList` say what came before the first line, for a part of a text read on its own (the editor's lines).
  private static func stops(_ u: [unichar], _ lines: Lines, afterBlank: Bool, afterList: Bool) -> [Bool] {
    var stops = [Bool](repeating: false, count: lines.count)
    var fence: (unit: unichar, count: Int)?
    var indented = false
    var lastText: (indented: Bool, list: Bool)? = afterList ? (false, true) : nil   // the last line with text, before the blank ones
    var previousBlank = afterBlank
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
  public static func find(_ u: [unichar], _ lines: Lines, afterBlank: Bool = true, afterList: Bool = false)
    -> [(range: NSRange, display: Bool)] {
    let stop = stops(u, lines, afterBlank: afterBlank, afterList: afterList)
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
}
