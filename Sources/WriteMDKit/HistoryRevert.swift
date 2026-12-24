/* Revert, from the History (HistoryView.swift): an agent's edit, a whole text it wrote, or a suggestion the person
   accepted, undone on its own. The old text goes back only where the entry's new text still is, unchanged, nearest the
   line it was on, as a click on the entry finds it; for a whole text, each part of it (a run of lines that changed) that
   is still there, and only those. It is one step of undo through the same path as edit_document, so ⌘Z brings the
   agent's text back, and it takes the entry's "reverted" mark away again. A revert is the person's, not an agent's: it
   makes no entry of its own. */
import AppKit
import WriteMDEditor

/// The line each place of a text is on, counted from 1 as AgentTools.lineAndColumn counts them (CR LF is one line
/// break): the starts of the lines found in one pass, then each place's line by a binary search.
nonisolated struct LineIndex {
  /// Where each line after the first starts.
  private var starts: [Int] = []
  private let length: Int

  init(_ text: NSString) {
    let length = text.length
    self.length = length
    // read a chunk at a time: one call for each letter of a 5 MB text is most of the time this takes
    let size = 65_536
    var buffer = [unichar](repeating: 0, count: size + 1)
    var at = 0
    while at < length {
      let count = min(size, length - at)
      // one unit more when there is one, to see an LF after a CR at the chunk's end
      let read = min(count + 1, length - at)
      buffer.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: NSRange(location: at, length: read)) }
      for offset in 0..<count {
        let unit = buffer[offset]
        guard unit == 0x0A || unit == 0x0D || unit == 0x2028 || unit == 0x2029 || unit == 0x85 else { continue }
        if unit == 0x0D, offset + 1 < read, buffer[offset + 1] == 0x0A { continue }
        starts.append(at + offset + 1)
      }
      at += count
    }
  }

  /// Where line `line` starts, counted from 1; the text's end past its last line.
  func start(ofLine line: Int) -> Int {
    if line <= 1 { return 0 }
    return line - 2 < starts.count ? starts[line - 2] : length
  }

  func line(of place: Int) -> Int {
    var low = 0, high = starts.count
    while low < high {
      let mid = (low + high) / 2
      if starts[mid] <= place { low = mid + 1 } else { high = mid }
    }
    return low + 1
  }
}

nonisolated enum HistoryRevert {
  /// How far from the line it was on a text is looked for: "near" is this many lines above or below it. A search of a
  /// part of the text, not the whole of it, so that working out 200 entries in a long text takes milliseconds.
  static let nearLines = 500

  /// Where `wanted` is in `text` near `line`, the `count` places nearest it; with `atLineStart`, only places a line
  /// starts at. nil when it is there fewer times.
  static func nearest(_ wanted: String, to line: Int, in text: NSString, lines: LineIndex, count: Int = 1,
                      atLineStart: Bool = false) -> [NSRange]? {
    guard !wanted.isEmpty else { return nil }
    var found: [NSRange] = []
    var from = lines.start(ofLine: line - nearLines)
    let end = min(text.length, lines.start(ofLine: line + nearLines + 1) + (wanted as NSString).length)
    while from < end, found.count < 5000 {
      let hit = text.range(of: wanted, options: [.literal], range: NSRange(location: from, length: end - from))
      if hit.location == NSNotFound { break }
      if !atLineStart || hit.location == 0 || MarkdownLineBreak.isOne(text.character(at: hit.location - 1)) { found.append(hit) }
      from = hit.location + 1
    }
    // places that overlap are one: the first of them
    var apart: [NSRange] = []
    for hit in found where apart.last.map({ NSMaxRange($0) <= hit.location }) ?? true { apart.append(hit) }
    guard apart.count >= count else { return nil }
    let distances = apart.map { abs(lines.line(of: $0.location) - line) }
    let order = apart.indices.sorted { distances[$0] < distances[$1] || (distances[$0] == distances[$1] && $0 < $1) }
    return order.prefix(count).map { apart[$0] }.sorted { $0.location < $1.location }
  }

  /// What a revert of `entry` changes in `text`: each place and the old text that goes there. nil when it cannot be
  /// done: a kind that changed nothing, one reverted already, a text cut in the history, or none of its new text left.
  static func plan(_ entry: AgentHistoryEntry, in text: NSString, lines: LineIndex) -> [(range: NSRange, text: String)]? {
    guard entry.kind.changedText, !entry.isReverted, !entry.oldCut, !entry.newCut else { return nil }
    if entry.kind != .wholeText {
      guard let places = nearest(entry.newText, to: entry.line, in: text, lines: lines, count: max(1, entry.replacements)) else { return nil }
      return places.map { ($0, entry.oldText) }
    }
    let old = linesWithEnds(entry.oldText), new = linesWithEnds(entry.newText)
    var changes: [(range: NSRange, text: String)] = []
    for hunk in hunks(old: old, new: new) {
      let before = old[hunk.old].joined(), after = new[hunk.new].joined()
      let expected = entry.line + hunk.new.lowerBound
      var change: (range: NSRange, text: String)?
      if !after.isEmpty {
        if let place = nearest(after, to: expected, in: text, lines: lines, atLineStart: true)?.first { change = (place, before) }
      } else if hunk.new.lowerBound < new.count {
        // lines only removed: put back before the line that came after them, if it is still there
        if let place = nearest(new[hunk.new.lowerBound], to: expected, in: text, lines: lines, atLineStart: true)?.first {
          change = (NSRange(location: place.location, length: 0), before)
        }
      } else if hunk.new.lowerBound > 0 {
        // at the end: after the line that came before them
        if let place = nearest(new[hunk.new.lowerBound - 1], to: expected - 1, in: text, lines: lines, atLineStart: true)?.first {
          change = (NSRange(location: NSMaxRange(place), length: 0), before)
        }
      }
      guard let change else { continue }
      // never two over the same text
      if changes.contains(where: { NSIntersectionRange($0.range, change.range).length > 0
        || ($0.range.location == change.range.location && ($0.range.length == 0 || change.range.length == 0)) }) { continue }
      changes.append(change)
    }
    return changes.isEmpty ? nil : changes
  }

  /// The lines of a text, each with its line break.
  static func linesWithEnds(_ text: String) -> [String] {
    var lines: [String] = []
    (text as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (text as NSString).length), options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
      lines.append((text as NSString).substring(with: enclosing))
    }
    return lines
  }

  /// The runs of lines that changed: the old lines and the new lines of each, by their places.
  static func hunks(old: [String], new: [String]) -> [(old: Range<Int>, new: Range<Int>)] {
    var removed = Set<Int>(), inserted = Set<Int>()
    if old.count <= 3000, new.count <= 3000 {
      for change in new.difference(from: old) {
        switch change {
        case .remove(let offset, _, _): removed.insert(offset)
        case .insert(let offset, _, _): inserted.insert(offset)
        }
      }
    } else {
      removed = Set(old.indices); inserted = Set(new.indices)
    }
    var result: [(old: Range<Int>, new: Range<Int>)] = []
    var a = 0, b = 0
    while a < old.count || b < new.count {
      let changed = (a < old.count && removed.contains(a)) || (b < new.count && inserted.contains(b))
      guard changed else { a += 1; b += 1; continue }
      let a0 = a, b0 = b
      while true {
        if a < old.count, removed.contains(a) { a += 1 } else if b < new.count, inserted.contains(b) { b += 1 } else { break }
      }
      result.append((a0..<a, b0..<b))
    }
    return result
  }
}

extension DocumentWindowController {
  /// Which entries of the list can be reverted now, worked out against the text as it is.
  func revertableEntries() -> [String: Bool] {
    let candidates = history.entries.filter { $0.kind.changedText && !$0.isReverted }
    guard !candidates.isEmpty else { return [:] }
    let text = textView.string as NSString
    let lines = LineIndex(text)
    var result: [String: Bool] = [:]
    for entry in candidates { result[entry.id] = HistoryRevert.plan(entry, in: text, lines: lines) != nil }
    return result
  }

  /// The list's Revert buttons, on and off as the text is now.
  func refreshRevertable() {
    history.revertTimer?.invalidate()
    history.revertTimer = nil
    guard review.mode == .history, !history.entries.isEmpty else { return }
    review.history.setRevertable(revertableEntries())
  }

  /// After an edit of the text, while the History is on screen: the Revert buttons are worked out again once the typing
  /// stops, not after each key.
  func historyTextEdited() {
    guard review.mode == .history, isReviewVisible, !history.entries.isEmpty else { return }
    history.revertTimer?.invalidate()
    history.revertTimer = Timer.scheduledTimer(withTimeInterval: Self.outlineDelay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshRevertable() }
    }
  }

  /// Revert: the old text back where the entry's new text still is, as one step of undo, and the entry marked
  /// reverted. False, and nothing changed, when it cannot be done.
  @discardableResult
  func revertHistoryEntry(_ entry: AgentHistoryEntry) -> Bool {
    guard let place = history.place,
          let current = history.entries.first(where: { $0.id == entry.id }) ?? Optional(entry),
          let changes = HistoryRevert.plan(current, in: textView.string as NSString, lines: LineIndex(textView.string as NSString)) else {
      refreshRevertable()
      return false
    }
    if viewMode == .preview { show(viewMode: .unified) }
    let id = entry.id
    AgentTools.replace(changes, in: textView) { [weak self] undo in
      self?.registerUnrevert(id, at: place, on: undo)
    }
    historyStore.setReverted(id, true, at: place)
    window.makeFirstResponder(textView)
    return true
  }

  /// Undo of a revert: the entry is not reverted any more, as the agent's text is back; redo marks it again.
  private func registerUnrevert(_ id: String, at place: HistoryPlace, on undo: UndoManager) {
    undo.registerUndo(withTarget: self) { controller in
      controller.historyStore.setReverted(id, false, at: place)
      controller.registerRerevert(id, at: place, on: undo)
    }
  }

  private func registerRerevert(_ id: String, at place: HistoryPlace, on undo: UndoManager) {
    undo.registerUndo(withTarget: self) { controller in
      controller.historyStore.setReverted(id, true, at: place)
      controller.registerUnrevert(id, at: place, on: undo)
    }
  }
}
