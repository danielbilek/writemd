/* Revert, from the History (HistoryView.swift): an agent's edit, a whole text it wrote, or a suggestion the person
   accepted, undone on its own. The old text goes back only where the entry's new text still is, unchanged, with the
   text that was around it when it was put (its anchor), near the line it was on; for a whole text, each part of it (a
   run of lines that changed) that is still there with the unchanged lines around it, and only those. Two places as
   near as each other, or nothing but blank lines to go by, and it is not done. What it put back is selected. It is one step of undo through the same path as edit_document, so ⌘Z brings the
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

/// The text right before and right after a place an agent's new text was put, as the text was just after the change.
/// Revert takes a place only where both are still around the new text, so that the same words elsewhere, even on the
/// same line, are never changed instead.
nonisolated struct HistoryAnchor: Codable, Equatable, Sendable {
  var before: String
  var after: String
}

nonisolated enum HistoryRevert {
  /// How far from the line it was on a text is looked for: "near" is this many lines above or below it. A search of a
  /// part of the text, not the whole of it, so that working out 200 entries in a long text takes milliseconds.
  static let nearLines = 500
  /// How much text on each side of a change is kept to find it by, in UTF-16 units.
  static let anchorLength = 24

  /// Where `wanted` is in `text` near `line`, the `count` places nearest it; with `atLineStart`, only places a line
  /// starts at. nil when it is there fewer times. Used by a click on an entry.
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

  /// The most places an edit keeps anchors for: past it, the entry has none and cannot be reverted, so that a
  /// replace_all of a common word keeps a small entry (the 4000-unit sides are bounded the same way).
  static let anchoredPlaces = 100

  /// The anchors of `changes` made in `old`: the text around each new text in the text as it is after all of them. Each
  /// is read off `old` and the new texts of the changes next to it, without copying or changing the text: a few
  /// dozen units for each change, however long the text is.
  static func anchors(for changes: [(range: NSRange, text: String)], in old: NSString) -> [HistoryAnchor] {
    let sorted = changes.sorted { $0.range.location < $1.range.location }
    // one unit more than kept, so that a letter of two units cut at the far end is seen and left out
    let wanted = anchorLength + 1
    return sorted.indices.map { index in
      // before: back from the change, through the old text between changes and the new texts of the ones before
      var before = "", need = wanted, at = sorted[index].range.location, previous = index - 1
      while need > 0 {
        let gapStart = previous >= 0 ? NSMaxRange(sorted[previous].range) : 0
        let take = min(need, at - gapStart)
        before = old.substring(with: NSRange(location: at - take, length: take)) + before
        need -= take
        guard need > 0, previous >= 0 else { break }
        let text = sorted[previous].text as NSString
        let part = min(need, text.length)
        before = text.substring(from: text.length - part) + before
        need -= part
        at = sorted[previous].range.location
        previous -= 1
      }
      // after: on from the change, the same way forward
      var after = ""
      need = wanted; at = NSMaxRange(sorted[index].range)
      var next = index + 1
      while need > 0 {
        let gapEnd = next < sorted.count ? sorted[next].range.location : old.length
        let take = min(need, gapEnd - at)
        after += old.substring(with: NSRange(location: at, length: take))
        need -= take
        guard need > 0, next < sorted.count else { break }
        let text = sorted[next].text as NSString
        let part = min(need, text.length)
        after += text.substring(to: part)
        need -= part
        at = NSMaxRange(sorted[next].range)
        next += 1
      }
      let b = before as NSString
      return HistoryAnchor(before: paragraphOnly(before: suffix(of: b, before: b.length)),
                           after: paragraphOnly(after: prefix(of: after as NSString, from: 0)))
    }
  }

  /// The breaks between paragraphs, as a text has them.
  private static let paragraphBreaks = ["\n\n", "\r\n\r\n", "\r\r"]

  /// The text before a change, from the paragraph break before it on, when there is one: a change of the paragraph
  /// before, an agent's or the person's, is not a change of this one's text.
  static func paragraphOnly(before text: String) -> String {
    let units = text as NSString
    var start = 0
    for mark in paragraphBreaks {
      let found = units.range(of: mark, options: [.literal, .backwards])
      if found.location != NSNotFound { start = max(start, found.location) }
    }
    return units.substring(from: start)
  }

  /// The text after a change, up to and with the paragraph break after it, when there is one.
  static func paragraphOnly(after text: String) -> String {
    let units = text as NSString
    var end = units.length
    for mark in paragraphBreaks {
      let found = units.range(of: mark, options: .literal)
      if found.location != NSNotFound { end = min(end, NSMaxRange(found)) }
    }
    return units.substring(to: end)
  }

  /// Up to `anchorLength` units of `text` ending at `end`, never through the middle of a letter.
  static func suffix(of text: NSString, before end: Int) -> String {
    var from = max(0, end - anchorLength)
    if from > 0, from < text.length {
      let letter = text.rangeOfComposedCharacterSequence(at: from)
      if letter.location < from { from = min(end, NSMaxRange(letter)) }
    }
    return text.substring(with: NSRange(location: from, length: end - from))
  }

  /// Up to `anchorLength` units of `text` from `start`, never through the middle of a letter.
  static func prefix(of text: NSString, from start: Int) -> String {
    var to = min(text.length, start + anchorLength)
    if to < text.length, to > start {
      let letter = text.rangeOfComposedCharacterSequence(at: to)
      if letter.location < to { to = max(start, letter.location) }
    }
    return text.substring(with: NSRange(location: start, length: to - start))
  }

  /// Where `middle` is in `text` with `anchor` around it, nearest `line`: the range of `middle` alone. nil when it is
  /// not there, when two places are as near as each other, or when the anchor and `middle` are only blanks, which are
  /// everywhere in Markdown.
  static func find(_ middle: String, _ anchor: HistoryAnchor, near line: Int, in text: NSString, lines: LineIndex) -> NSRange? {
    let wanted = anchor.before + middle + anchor.after
    guard wanted.contains(where: { !$0.isWhitespace }) else { return nil }
    let before = (anchor.before as NSString).length, length = (middle as NSString).length
    var from = lines.start(ofLine: line - nearLines)
    let end = min(text.length, lines.start(ofLine: line + nearLines + 1) + (wanted as NSString).length)
    var best: (place: Int, distance: Int, twice: Bool)?
    var tried = 0
    while from < end, tried < 5000 {
      let hit = text.range(of: wanted, options: [.literal], range: NSRange(location: from, length: end - from))
      if hit.location == NSNotFound { break }
      tried += 1
      let place = hit.location + before
      let distance = abs(lines.line(of: place) - line)
      if let found = best, found.distance <= distance {
        if found.distance == distance { best?.twice = true }
      } else {
        best = (place, distance, false)
      }
      from = hit.location + 1
    }
    guard let best, !best.twice else { return nil }
    return NSRange(location: best.place, length: length)
  }

  /// What a revert of `entry` changes in `text`: each place and the old text that goes there. nil when it cannot be
  /// done: a kind that changed nothing, one reverted already, a text cut in the history, one kept without anchors, or
  /// none of its new text left as it was put.
  static func plan(_ entry: AgentHistoryEntry, in text: NSString, lines: LineIndex) -> [(range: NSRange, text: String)]? {
    guard entry.kind.changedText, !entry.isReverted, !entry.oldCut, !entry.newCut, let anchors = entry.anchors else { return nil }
    if entry.kind != .wholeText {
      guard anchors.count == max(1, entry.replacements) else { return nil }
      var places: [NSRange] = []
      for anchor in anchors {
        guard let place = find(entry.newText, anchor, near: entry.line, in: text, lines: lines) else { return nil }
        places.append(place)
      }
      places.sort { $0.location < $1.location }
      for (a, b) in zip(places, places.dropFirst()) where NSMaxRange(a) > b.location || a.location == b.location { return nil }
      return places.map { ($0, entry.oldText) }
    }
    guard let outer = anchors.first else { return nil }
    let old = linesWithEnds(entry.oldText), new = linesWithEnds(entry.newText)
    let parts = hunks(old: old, new: new)
    var changes: [(range: NSRange, text: String)] = []
    for (index, hunk) in parts.enumerated() {
      let before = old[hunk.old].joined(), after = new[hunk.new].joined()
      // the unchanged lines between this part and the ones next to it, or the text around the whole, not the lines of
      // another part: the person may have changed those, and this part can still be taken back alone
      let previousEnd = index > 0 ? parts[index - 1].new.upperBound : 0
      let nextStart = index + 1 < parts.count ? parts[index + 1].new.lowerBound : new.count
      let above = (index > 0 ? "" : outer.before) + new[previousEnd..<hunk.new.lowerBound].joined()
      let below = new[hunk.new.upperBound..<nextStart].joined() + (index + 1 < parts.count ? "" : outer.after)
      let anchor = HistoryAnchor(before: suffix(of: above as NSString, before: (above as NSString).length),
                                 after: prefix(of: below as NSString, from: 0))
      guard let place = find(after, anchor, near: entry.line + hunk.new.lowerBound, in: text, lines: lines) else { continue }
      // never two over the same text
      if changes.contains(where: { NSIntersectionRange($0.range, place).length > 0 || $0.range.location == place.location }) { continue }
      changes.append((place, before))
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
    recheckGone()
  }

  /// "No longer in the document." taken away from the entries whose text is back (an undo, a redo, the person's
  /// typing): a click said it was gone, and it is not any more. Only the few a click marked are looked for.
  func recheckGone() {
    guard !history.gone.isEmpty else { return }
    let text = textView.string as NSString
    for entry in history.entries where history.gone.contains(entry.id) && Self.place(of: entry, in: text) != nil {
      history.gone.remove(entry.id)
      review.history.view(for: entry.id)?.showGone(false)
    }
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
      self?.registerUnrevert(id, on: undo)
    }
    historyStore.setReverted(id, true, at: place)
    // what was put back, selected and scrolled to, so that the person sees where it went
    let sorted = changes.sorted { $0.range.location < $1.range.location }
    var shift = 0, first = 0, last = 0
    for (index, change) in sorted.enumerated() {
      let start = change.range.location + shift, length = (change.text as NSString).length
      if index == 0 { first = start }
      last = start + length
      shift += length - change.range.length
    }
    let changed = NSRange(location: first, length: max(0, last - first))
    textView.setSelectedRange(changed)
    textView.scrollRangeToVisible(changed)
    window.makeFirstResponder(textView)
    return true
  }

  /// Undo of a revert: the entry is not reverted any more, as the agent's text is back; redo marks it again. In the
  /// history the window has when the undo runs: the file may have been renamed or saved as another since.
  private func registerUnrevert(_ id: String, on undo: UndoManager) {
    undo.registerUndo(withTarget: self) { controller in
      if let place = controller.history.place { controller.historyStore.setReverted(id, false, at: place) }
      controller.registerRerevert(id, on: undo)
    }
  }

  private func registerRerevert(_ id: String, on undo: UndoManager) {
    undo.registerUndo(withTarget: self) { controller in
      if let place = controller.history.place { controller.historyStore.setReverted(id, true, at: place) }
      controller.registerUnrevert(id, on: undo)
    }
  }
}
