/* The headings of a text, for the outline at the window's left. They are read from the editor's own lines, which it
   keeps up to date as it is typed in (MarkdownHighlighter.rescan), so nothing is parsed again for them: a heading is a
   line the editor styles as one. Those in a code block or an HTML block are not, and are not listed. */
import Foundation
import WriteMDEditor

public struct OutlineItem: Equatable, Sendable {
  /// 1 to 6.
  public var level: Int
  /// The title as it reads: its marks, a link's target and the escapes taken out.
  public var title: String
  /// Where the heading's first line starts in the text.
  public var location: Int
  /// Where its title starts, after the hashes: the caret is put there.
  public var titleStart: Int
  /// The heading's first line, counted from 1, as the preview knows it.
  public var line: Int
}

public enum Outline {
  /// The headings of `text`, whose lines are `lines`, in their order.
  public static func headings(in text: NSString, lines: [MarkdownLine]) -> [OutlineItem] {
    var items: [OutlineItem] = []
    for index in lines.indices {
      switch lines[index].kind {
      case .heading(let level):
        let line = lines[index]
        // the title is between the opening hashes and the closing ones, as the editor styles it
        var from = line.contentStart, to = line.contentEnd
        if let open = line.marks.last(where: { $0.location == line.contentStart }) { from = NSMaxRange(open) }
        if line.marks.count > 1, let closing = line.marks.last, closing.location > from { to = closing.location }
        let title = plainTitle(text, lines: lines, lineRange: index..<(index + 1), segments: [NSRange(location: from, length: max(0, to - from))])
        guard !title.isEmpty else { continue }
        var start = from
        while start < to, [0x20, 0x09].contains(text.character(at: start)) { start += 1 }
        items.append(OutlineItem(level: level, title: title, location: line.range.location, titleStart: start, line: index + 1))
      case .setextUnderline(let level):
        // the paragraph above, which the underline makes a heading
        var first = index
        while first > 0, lines[first - 1].kind == .paragraph, lines[first - 1].setextLevel > 0 {
          first -= 1
          if lines[first].startsItem { break }
        }
        guard first < index else { continue }
        let segments = lines[first..<index].map { NSRange(location: $0.contentStart, length: $0.contentEnd - $0.contentStart) }
        let title = plainTitle(text, lines: lines, lineRange: first..<index, segments: segments)
        guard !title.isEmpty else { continue }
        items.append(OutlineItem(level: level, title: title, location: lines[first].range.location, titleStart: lines[first].contentStart, line: first + 1))
      default:
        continue
      }
    }
    return items
  }

  /// The words of `segments`, the parts of the title on each of its lines, without the Markdown in them: the marks the
  /// editor dims, a link's target, a backslash's escape and inline HTML's tags. The lines are joined by a space.
  static func plainTitle(_ text: NSString, lines: [MarkdownLine], lineRange: Range<Int>, segments: [NSRange]) -> String {
    let (base, styles) = MarkdownHighlighter.styles(text, lines: lines, lineRange: lineRange)
    var out: [unichar] = []
    for segment in segments {
      if !out.isEmpty { out.append(0x20) }
      var i = segment.location
      let end = NSMaxRange(segment)
      while i < end {
        let c = text.character(at: i)
        let offset = i - base.location
        let style = offset >= 0 && offset < styles.count ? styles[offset] : []
        if style.contains(.mark) || (style.contains(.link) && style.contains(.url)) { i += 1; continue }
        if c == 0x5C, !style.contains(.monospace), i + 1 < end, isASCIIPunctuation(text.character(at: i + 1)) {
          out.append(text.character(at: i + 1))
          i += 2
          continue
        }
        // a tag, `<b>` or `</span>`, where the editor reads one: not in code, not escaped (above), not an autolink
        if c == 0x3C, !style.contains(.monospace), !style.contains(.url), let close = tagEnd(text, from: i, to: end) {
          i = close
          continue
        }
        out.append(c)
        i += 1
      }
    }
    let title = String(utf16CodeUnits: out, count: out.count)
    return title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// Past the `>` of an HTML tag that starts at `from`, as the editor tells one: `<` and a letter, `/`, `!` or `?`,
  /// then no `<` before the `>`. Nil when there is none before `to`.
  private static func tagEnd(_ text: NSString, from: Int, to: Int) -> Int? {
    guard from + 1 < to else { return nil }
    let first = text.character(at: from + 1)
    let letter = (first >= 0x41 && first <= 0x5A) || (first >= 0x61 && first <= 0x7A)
    guard letter || first == 0x2F || first == 0x21 || first == 0x3F else { return nil }
    var j = from + 1
    while j < to {
      let c = text.character(at: j)
      if c == 0x3E { return j + 1 }
      if c == 0x3C { return nil }
      j += 1
    }
    return nil
  }

  private static func isASCIIPunctuation(_ c: unichar) -> Bool {
    (c >= 0x21 && c <= 0x2F) || (c >= 0x3A && c <= 0x40) || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E)
  }

  /// The index of the last item that starts at or before `location`; nil when the first starts after it.
  public static func item(at location: Int, in items: [OutlineItem]) -> Int? {
    var low = 0, high = items.count
    while low < high {
      let mid = (low + high) / 2
      if items[mid].location <= location { low = mid + 1 } else { high = mid }
    }
    return low > 0 ? low - 1 : nil
  }

  /// Where `seen`, a heading as it was before the headings were read again, is now: the item with its title and level
  /// nearest to `row`, where it was. Nil when there is none.
  public static func index(of seen: OutlineItem, near row: Int, in items: [OutlineItem]) -> Int? {
    func same(_ item: OutlineItem) -> Bool { item.title == seen.title && item.level == seen.level }
    if row < items.count, same(items[row]) { return row }
    return items.indices.filter { same(items[$0]) }.min { abs($0 - row) < abs($1 - row) }
  }

  /// The index of the last item whose first line is at or before `line`.
  public static func item(atLine line: Int, in items: [OutlineItem]) -> Int? {
    var low = 0, high = items.count
    while low < high {
      let mid = (low + high) / 2
      if items[mid].line <= line { low = mid + 1 } else { high = mid }
    }
    return low > 0 ? low - 1 : nil
  }
}
