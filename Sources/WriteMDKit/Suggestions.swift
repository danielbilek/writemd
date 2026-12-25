/* An agent's suggestions: edits an agent proposes with the suggest_edit tool, which change nothing until the person
   accepts them. Each is shown in the text (SuggestionMarks.swift in the editor), as a card in the sidebar's Review view
   (ReviewView.swift) and as a count in the status bar. They live with the window's document while it is open: they are
   not written to the file, and closing the document does not ask about them, since they are not the person's text.
   Accepting one changes the text as edit_document does, one step of undo; undoing it brings the suggestion back. */
import AppKit
import WriteMDEditor

/// Edit > Next Suggestion and Previous Suggestion: ⌥⌘] and ⌥⌘[, as Xcode's next and previous issue keys are made.
enum SuggestionKeys {
  static let next: (key: String, modifiers: NSEvent.ModifierFlags) = ("]", [.command, .option])
  static let previous: (key: String, modifiers: NSEvent.ModifierFlags) = ("[", [.command, .option])
}

/// One suggestion.
struct AgentSuggestion: Equatable {
  enum State: String { case pending, accepted, dismissed, outdated }
  let id: String
  /// The agent's name, as it gave it when it connected.
  let agent: String
  let created: Date
  /// The agent's short reason; may be empty.
  let note: String
  let oldText: String
  let newText: String
  /// Where the old text is in the text as it is now. Moved with the edits before it; once outdated, roughly where it was.
  var range: NSRange
  var state: State
  /// Still to be decided: pending, or outdated (the person changed its text since).
  var isOpen: Bool { state == .pending || state == .outdated }
}

/// The suggestions of one window's document, in the order they were made.
final class SuggestionList {
  private(set) var items: [AgentSuggestion] = []
  /// The one the Review view and the popover are on.
  var selected: String?
  /// The popover over the text, while one is open.
  var popover: SuggestionPopover?
  /// Tells of the editor's scrolling, which the popover follows.
  var scrolling: NSObjectProtocol?
  /// Ids are counted for the whole app, so that one names a single suggestion in any window.
  private static var counter = 0

  var open: [AgentSuggestion] { items.filter(\.isOpen) }
  var pending: [AgentSuggestion] { items.filter { $0.state == .pending } }
  func item(_ id: String) -> AgentSuggestion? { items.first { $0.id == id } }

  func add(agent: String, note: String, oldText: String, newText: String, range: NSRange, now: Date = Date()) -> AgentSuggestion {
    Self.counter += 1
    let made = AgentSuggestion(id: "s\(Self.counter)", agent: agent, created: now, note: note, oldText: oldText, newText: newText,
                               range: range, state: .pending)
    items.append(made)
    return made
  }

  func set(_ id: String, state: AgentSuggestion.State, range: NSRange? = nil) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    items[index].state = state
    if let range { items[index].range = range }
  }

  func remove(_ id: String) {
    items.removeAll { $0.id == id }
    if selected == id { selected = nil }
  }

  func removeAll() {
    items = []
    selected = nil
  }

  /// A change of the text: `range` of the old text replaced by `inserted` units. A pending suggestion before the change
  /// moves with it; one whose old text the change touched becomes outdated. The ids of those that did.
  @discardableResult
  func textEdited(_ range: NSRange, inserted: Int) -> [String] {
    guard !items.isEmpty else { return [] }
    let location = range.location, end = NSMaxRange(range), delta = inserted - range.length
    var outdated: [String] = []
    for index in items.indices where items[index].isOpen {
      let a = items[index].range.location, b = NSMaxRange(items[index].range)
      let touched = (location < b && end > a) || (range.length == 0 && location > a && location < b)
      if touched {
        if items[index].state == .pending { items[index].state = .outdated; outdated.append(items[index].id) }
        // roughly where it was: from the change's start to the end of what is left of it
        let from = min(a, location), to = max(from, b >= end ? b + delta : location + inserted)
        items[index].range = NSRange(location: from, length: to - from)
      } else if a >= end {
        items[index].range.location += delta
      }
    }
    return outdated
  }
}

extension DocumentWindowController {
  // MARK: what an agent does

  /// suggest_edit: one pending suggestion for each place `old` is at (every place with `all`), none of the text changed.
  /// Refused as edit_document refuses, and when a place is under a pending suggestion already.
  func suggest(old: String, new: String, all: Bool, note: String, agent: String) throws -> [AgentSuggestion] {
    let places = try AgentTools.places(of: old, in: textView.string as NSString, all: all)
    for place in places {
      if let other = suggestions.pending.first(where: { NSIntersectionRange($0.range, place).length > 0 }) {
        throw AgentTools.AgentError(message: "old_text overlaps suggestion \(other.id), which is still waiting for the person. "
          + "Withdraw it first with withdraw_suggestion, then suggest the change again.")
      }
    }
    let made = places.map { suggestions.add(agent: agent, note: note, oldText: old, newText: new, range: $0) }
    showSuggestions(reloadCards: true)
    return made
  }

  /// withdraw_suggestion: the agent takes back one that is still to be decided.
  func withdrawSuggestion(_ id: String) throws {
    guard let item = suggestions.item(id) else { throw AgentTools.AgentError(message: "No suggestion has the id \"\(id)\". list_suggestions gives them.") }
    guard item.isOpen else { throw AgentTools.AgentError(message: "Suggestion \(id) was \(item.state.rawValue) by the person already.") }
    if suggestions.popover?.id == id { closeSuggestionPopover() }
    recordSuggestion([item], as: .withdrawn)
    suggestions.remove(id)
    showSuggestions(reloadCards: true)
  }

  /// Suggestions decided, kept in the document's history, one entry each, with the line each is on.
  func recordSuggestion(_ items: [AgentSuggestion], as kind: AgentHistoryEntry.Kind) {
    guard !items.isEmpty else { return }
    let text = textView.string as NSString
    let lines = Self.lines(of: items.map { min($0.range.location, text.length) }, in: text)
    // for the ones accepted, the text around each as it is once all of them are in: what Revert finds them by
    var anchors: [String: HistoryAnchor] = [:]
    if kind == .accepted {
      let sorted = items.sorted { $0.range.location < $1.range.location }
      for (item, anchor) in zip(sorted, HistoryRevert.anchors(for: sorted.map { ($0.range, $0.newText) }, in: text)) { anchors[item.id] = anchor }
    }
    for (item, line) in zip(items, lines) {
      var entry = AgentHistoryEntry(kind: kind, agent: item.agent, oldText: item.oldText, newText: item.newText, line: line)
      entry.anchors = anchors[item.id].map { [$0] }
      recordAgentChange(entry)
    }
  }

  /// list_suggestions: each as the agent reads it, with the line it is on, counted from 1. The lines are counted in one
  /// pass over the text for all of them, not once for each.
  func describeSuggestions() -> [[String: Any]] {
    let items = suggestions.items
    let lines = Self.lines(of: items.map(\.range.location), in: textView.string as NSString)
    return zip(items, lines).map { item, line in
      ["id": item.id, "agent": item.agent, "old_text": item.oldText, "new_text": item.newText, "note": item.note,
       "state": item.state.rawValue, "line": line]
    }
  }

  /// The line each place is on, counted from 1, as AgentTools.lineAndColumn counts them: CR LF is one line break.
  static func lines(of places: [Int], in text: NSString) -> [Int] {
    let order = places.indices.sorted { places[$0] < places[$1] }
    var result = [Int](repeating: 1, count: places.count)
    var line = 1, at = 0
    for index in order {
      let place = min(max(0, places[index]), text.length)
      while at < place {
        let unit = text.character(at: at)
        // a CR before an LF is counted with the LF
        if MarkdownLineBreak.isOne(unit), !(unit == 0x0D && at + 1 < text.length && text.character(at: at + 1) == 0x0A) { line += 1 }
        at += 1
      }
      result[index] = line
    }
    return result
  }

  // MARK: what the person does

  /// Accept: the change made as edit_document makes it, one step of undo.
  func acceptSuggestion(_ id: String) {
    let next = neighbour(of: id, forward: true)
    let hadPopover = suggestions.popover != nil, wasSelected = suggestions.selected == id
    let popoverHadKeys = suggestions.popover?.hasKeys ?? false
    accept([id])
    // the next one to decide is chosen in its place, as Dismiss does
    if (hadPopover || wasSelected), suggestions.item(id)?.state == .accepted, let next { select(next, popover: popoverHadKeys) }
    keysBackToTheText(if: popoverHadKeys)
  }

  /// The popover had the keys and is gone with no next one in its place: the keys go back to the text, as after Escape,
  /// so that typing goes on where it was.
  func keysBackToTheText(if popoverHadKeys: Bool) {
    guard popoverHadKeys, suggestions.popover == nil else { return }
    window.makeFirstResponder(textView)
  }

  /// Accept all: every pending one, one step of undo. The outdated ones stay to be dismissed.
  func acceptAllSuggestions() {
    let popoverHadKeys = suggestions.popover?.hasKeys ?? false
    accept(suggestions.pending.map(\.id))
    closeSuggestionPopover()
    keysBackToTheText(if: popoverHadKeys)
  }

  func dismissSuggestion(_ id: String) {
    guard suggestions.item(id)?.isOpen == true else { return }
    let next = neighbour(of: id, forward: true)
    let hadPopover = suggestions.popover != nil, wasSelected = suggestions.selected == id
    let popoverHadKeys = suggestions.popover?.hasKeys ?? false
    if let item = suggestions.item(id) { recordSuggestion([item], as: .dismissed) }
    suggestions.set(id, state: .dismissed)
    if suggestions.popover?.id == id { closeSuggestionPopover() }
    if wasSelected { suggestions.selected = nil }
    showSuggestions(reloadCards: true)
    if hadPopover || wasSelected, let next { select(next, popover: popoverHadKeys) }
    keysBackToTheText(if: popoverHadKeys)
  }

  func dismissAllSuggestions() {
    let popoverHadKeys = suggestions.popover?.hasKeys ?? false
    recordSuggestion(suggestions.open, as: .dismissed)
    for item in suggestions.open { suggestions.set(item.id, state: .dismissed) }
    closeSuggestionPopover()
    keysBackToTheText(if: popoverHadKeys)
    suggestions.selected = nil
    showSuggestions(reloadCards: true)
  }

  /// Next and Previous Suggestion (⌥⌘] and ⌥⌘[): the next one to decide after the one selected, or after the caret,
  /// round at the ends; its place in sight and its popover open.
  func showNextSuggestion(forward: Bool) {
    let open = suggestions.open.sorted { $0.range.location < $1.range.location }
    guard !open.isEmpty else { return }
    let id: String?
    if let selected = suggestions.selected, open.contains(where: { $0.id == selected }) {
      id = neighbour(of: selected, forward: forward, wrapping: true)
    } else {
      let caret = textView.selectedRange().location
      id = (forward ? open.first { $0.range.location >= caret } : open.last { $0.range.location < caret })?.id
        ?? (forward ? open.first : open.last)?.id
    }
    select(id, popover: true)
  }

  /// The open suggestion after (or before) `id` in the text; nil when there is none, unless `wrapping`.
  private func neighbour(of id: String, forward: Bool, wrapping: Bool = false) -> String? {
    let open = suggestions.open.sorted { $0.range.location < $1.range.location }
    guard let index = open.firstIndex(where: { $0.id == id }) else { return open.first?.id }
    if open.count == 1 { return wrapping ? id : nil }
    let next = index + (forward ? 1 : -1)
    if open.indices.contains(next) { return open[next].id }
    if wrapping { return forward ? open.first?.id : open.last?.id }
    // at the end: the one before it, so that the Review view stays on a card
    return open.indices.contains(index - 1) ? open[index - 1].id : open.indices.contains(index + 1) ? open[index + 1].id : nil
  }

  /// A suggestion chosen (a card, Next, a click in the text): its place scrolled into sight and, with `popover`, its
  /// popover open over it with the keys.
  func select(_ id: String?, popover: Bool) {
    suggestions.selected = id
    showSuggestions(reloadCards: false)
    guard let id, let item = suggestions.item(id) else { closeSuggestionPopover(); return }
    if viewMode == .preview { show(viewMode: .unified) }
    window.contentView?.layoutSubtreeIfNeeded()
    let length = textView.textStorage?.length ?? 0
    let range = NSIntersectionRange(item.range, NSRange(location: 0, length: length))
    textView.scrollRangeToVisible(range)
    // from a card the list keeps the keys; from the text or Next the popover takes them
    showSuggestionPopover(id, keys: popover)
  }

  private func accept(_ ids: [String]) {
    let text = textView.string as NSString
    var chosen: [AgentSuggestion] = [], outdated: [AgentSuggestion] = []
    for id in ids {
      guard let item = suggestions.item(id), item.state == .pending else { continue }
      // what is there must still be the old text, or it is outdated and left alone
      guard NSMaxRange(item.range) <= text.length, text.substring(with: item.range) == item.oldText else {
        suggestions.set(id, state: .outdated)
        outdated.append(item)
        continue
      }
      chosen.append(item)
    }
    recordSuggestion(outdated, as: .outdated)
    guard !chosen.isEmpty else { showSuggestions(reloadCards: true); return }
    chosen.sort { $0.range.location < $1.range.location }
    recordSuggestion(chosen, as: .accepted)
    // their places before and after, for the undo and the redo: undo puts back the text as it was at this moment
    let before = chosen.map { ($0.id, $0.range) }
    var shift = 0
    var after: [(String, NSRange)] = []
    for item in chosen {
      let length = (item.newText as NSString).length
      after.append((item.id, NSRange(location: item.range.location + shift, length: length)))
      shift += length - item.range.length
    }
    for item in chosen { suggestions.set(item.id, state: .accepted) }
    AgentTools.replace(chosen.map { ($0.range, $0.newText) }, in: textView) { [weak self] undo in
      self?.registerReopen(before: before, after: after, on: undo)
    }
    for (id, range) in after { suggestions.set(id, state: .accepted, range: range) }
    if let selected = suggestions.selected, ids.contains(selected) { suggestions.selected = nil }
    if let popover = suggestions.popover?.id, ids.contains(popover) { closeSuggestionPopover() }
    showSuggestions(reloadCards: true)
  }

  /// Undo of an accept: the suggestions pending again where their old text is back. Registered before the text is
  /// changed, so that the text's own undo has put the old text back when it runs.
  private func registerReopen(before: [(String, NSRange)], after: [(String, NSRange)], on undo: UndoManager) {
    undo.registerUndo(withTarget: self) { controller in
      let text = controller.textView.string as NSString
      for (id, range) in before {
        guard let item = controller.suggestions.item(id) else { continue }
        let back = NSMaxRange(range) <= text.length && text.substring(with: range) == item.oldText
        controller.suggestions.set(id, state: back ? .pending : .outdated, range: range)
      }
      controller.showSuggestions(reloadCards: true)
      controller.registerReaccept(before: before, after: after, on: undo)
    }
  }

  /// Redo of an accept: accepted again before the text's own redo changes the text, so that the change does not make
  /// them outdated.
  private func registerReaccept(before: [(String, NSRange)], after: [(String, NSRange)], on undo: UndoManager) {
    undo.registerUndo(withTarget: self) { controller in
      for (id, range) in after { controller.suggestions.set(id, state: .accepted, range: range) }
      controller.closeSuggestionPopover()
      controller.showSuggestions(reloadCards: true)
      controller.registerReopen(before: before, after: after, on: undo)
    }
  }

  // MARK: what is shown

  /// The editor told of each change of the text: the places move, and the cards change when one became outdated.
  func suggestionsTextEdited(_ range: NSRange, inserted: Int) {
    historyTextEdited()
    guard !suggestions.items.isEmpty else { return }
    let outdated = suggestions.textEdited(range, inserted: inserted)
    if !outdated.isEmpty {
      if let popover = suggestions.popover?.id, suggestions.item(popover)?.state != .pending { closeSuggestionPopover() }
      // after the change is over: the editor's storage is still being changed now
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.recordSuggestion(outdated.compactMap { self.suggestions.item($0) }, as: .outdated)
        self.showSuggestions(reloadCards: true)
      }
    }
  }

  /// A new text in the window (a file opened in it): its suggestions were for the text that was there.
  func dropSuggestions() {
    closeSuggestionPopover()
    guard !suggestions.items.isEmpty else { return }
    suggestions.removeAll()
    showSuggestions(reloadCards: true)
  }

  /// The marks in the text, the count in the status bar and, with `reloadCards`, the Review view's cards.
  func showSuggestions(reloadCards: Bool) {
    let selected = suggestions.selected
    textView.suggestionMarks = suggestions.pending.map {
      SuggestionMark(id: $0.id, range: $0.range, insert: $0.newText, selected: $0.id == selected)
    }
    let open = suggestions.open
    statusBar.suggestionCount = open.count
    if reloadCards { review.show(open) }
    review.select(selected)
  }

  func applySuggestionLook() {
    textView.suggestionColors = Self.suggestionColors(palette)
    review.apply(palette)
    if let id = suggestions.popover?.id { showSuggestionPopover(id, keys: suggestions.popover?.hasKeys ?? false) }
  }

  /// A muted red and a muted green: each mixed with the profile's text colour, so that they sit in the text as its own
  /// colours do and are no louder than its headings and links; the faint tint behind them, and the accent, softened, for
  /// the dotted line under them.
  static func suggestionColors(_ palette: Palette) -> SuggestionColors {
    let red = palette.darkBackground ? palette.error : NSColor(srgbRed: 0.78, green: 0.13, blue: 0.11, alpha: 1)
    let green = palette.darkBackground ? palette.success : NSColor(srgbRed: 0.10, green: 0.50, blue: 0.20, alpha: 1)
    return SuggestionColors(deleted: calm(red, toward: palette.text), inserted: calm(green, toward: palette.text),
                            underline: palette.accent.withAlphaComponent(0.55), tint: 0.09)
  }

  /// How much of the text colour goes into the red and the green.
  static let suggestionMix: CGFloat = 0.45

  static func calm(_ color: NSColor, toward text: NSColor) -> NSColor {
    guard let c = color.usingColorSpace(.sRGB), let t = text.usingColorSpace(.sRGB) else { return color }
    return c.blended(withFraction: suggestionMix, of: t.withAlphaComponent(1)) ?? c
  }

  func wireSuggestions() {
    textView.onSuggestionClick = { [weak self] id, _ in self?.select(id, popover: true) }
    if let clip = textView.enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      suggestions.scrolling = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.placeSuggestionPopover() }
      }
    }
    statusBar.onSuggestionsClick = { [weak self] in
      // the count is of suggestions: they are shown, not the history
      self?.review.set(mode: .suggestions)
      self?.showReview()
    }
    review.editor = textView
    review.onSelect = { [weak self] id in self?.select(id, popover: false) }
    review.onAccept = { [weak self] id in self?.acceptSuggestion(id) }
    review.onDismiss = { [weak self] id in self?.dismissSuggestion(id) }
    review.onAcceptAll = { [weak self] in self?.acceptAllSuggestions() }
    review.onDismissAll = { [weak self] in self?.dismissAllSuggestions() }
    review.onMove = { [weak self] forward in self?.showNextSuggestion(forward: forward) }
    review.context = { [weak self] item in self?.around(item) ?? ("", "") }
    wireHistory()
  }

  /// A few words of the line around a suggestion, for its card: "…one thing well " and ".".
  func around(_ item: AgentSuggestion, room: Int = 28) -> (before: String, after: String) {
    let text = textView.string as NSString
    guard item.state == .pending, NSMaxRange(item.range) <= text.length else { return ("", "") }
    let line = text.lineRange(for: NSRange(location: item.range.location, length: 0))
    let from = max(line.location, item.range.location - room)
    var lineEnd = NSMaxRange(text.lineRange(for: NSRange(location: max(item.range.location, NSMaxRange(item.range) - 1), length: 0)))
    while lineEnd > NSMaxRange(item.range), MarkdownLineBreak.isOne(text.character(at: lineEnd - 1)) { lineEnd -= 1 }
    let to = min(lineEnd, NSMaxRange(item.range) + room)
    func whole(_ range: NSRange) -> String { text.substring(with: text.rangeOfComposedCharacterSequences(for: range)) }
    var before = item.range.location > from ? whole(NSRange(location: from, length: item.range.location - from)) : ""
    var after = to > NSMaxRange(item.range) ? whole(NSRange(location: NSMaxRange(item.range), length: to - NSMaxRange(item.range))) : ""
    // whole words: cut at a space
    if from > line.location { before = "…" + (before.firstIndex(of: " ").map { String(before[before.index(after: $0)...]) } ?? before) }
    if to < lineEnd { after = (after.lastIndex(of: " ").map { String(after[..<$0]) } ?? after) + "…" }
    return (before, after)
  }

  /// The status bar's count clicked: the sidebar on the Review view, the first card chosen when none is.
  func showReview() {
    store.setSidebarView(.review)
    applySidebar()
    window.contentView?.layoutSubtreeIfNeeded()
    if suggestions.selected == nil, let first = suggestions.open.sorted(by: { $0.range.location < $1.range.location }).first {
      select(first.id, popover: false)
    }
    if isReviewVisible { review.takeKeys() }
  }

  /// Whether the sidebar shows the Review view now.
  var isReviewVisible: Bool { isSidebarVisible && store.sidebarView == .review }

  // MARK: the popover

  func showSuggestionPopover(_ id: String, keys: Bool) {
    closeSuggestionPopover()
    guard let item = suggestions.item(id), item.state == .pending, let root = window.contentView else { return }
    let popover = SuggestionPopover(item: item, palette: palette)
    popover.editor = textView
    popover.onAccept = { [weak self] in self?.acceptSuggestion(id) }
    popover.onDismiss = { [weak self] in self?.dismissSuggestion(id) }
    popover.onNext = { [weak self] in self?.showNextSuggestion(forward: true) }
    popover.onClose = { [weak self] in
      guard let self else { return }
      let hadKeys = self.suggestions.popover?.hasKeys ?? false
      self.closeSuggestionPopover()
      if hadKeys { self.window.makeFirstResponder(self.textView) }
    }
    root.addSubview(popover, positioned: .above, relativeTo: nil)
    suggestions.popover = popover
    placeSuggestionPopover()
    if keys { window.makeFirstResponder(popover) }
  }

  /// The popover under the suggestion's last line, at the start of the suggestion; above its first line when there is no
  /// room under it in the editor's visible part. Never over the suggestion itself, old and new text. Again after each
  /// scroll of the editor, so that it stays with its text.
  func placeSuggestionPopover() {
    guard let popover = suggestions.popover, let item = suggestions.item(popover.id), let root = window.contentView,
          let layout = textView.layoutManager, let container = textView.textContainer else { return }
    let length = textView.textStorage?.length ?? 0
    let range = NSIntersectionRange(item.range, NSRange(location: 0, length: length))
    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    // the lines the suggestion is on, as wide as what it covers on them (the room for its new text counted, which the
    // kern on its last letter gives)
    var covered = NSRect.null
    layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                   in: container) { rect, _ in covered = covered.union(rect) }
    if covered.isNull { covered = layout.boundingRect(forGlyphRange: glyphs, in: container) }
    covered.origin.x += textView.textContainerOrigin.x
    covered.origin.y += textView.textContainerOrigin.y
    let around = root.convert(covered, from: textView)
    let start = root.convert(NSPoint(x: layout.location(forGlyphAt: glyphs.location).x + textView.textContainerOrigin.x
                                        + (layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil).minX), y: 0), from: textView).x
    let visible = textView.enclosingScrollView.map { root.convert($0.bounds, from: $0) } ?? root.bounds
    popover.frame = root.backingAlignedRect(Self.suggestionPopoverFrame(size: popover.fittingSize, around: around, startX: start, in: visible),
                                            options: .alignAllEdgesNearest)
  }

  /// Where the popover goes, in a view that is not flipped: under `around` (the suggestion's lines) by a small gap, or
  /// above it when there is no room under it in `visible`; at `startX`, kept inside `visible` across. When there is no
  /// room on either side, on the side with more, still off the suggestion.
  nonisolated static func suggestionPopoverFrame(size: NSSize, around: NSRect, startX: CGFloat, in visible: NSRect, gap: CGFloat = 6,
                                                 margin: CGFloat = 8) -> NSRect {
    let x = max(visible.minX + margin, min(startX, visible.maxX - size.width - margin))
    let under = around.minY - gap - size.height, over = around.maxY + gap
    let roomUnder = around.minY - gap - (visible.minY + margin), roomOver = (visible.maxY - margin) - (around.maxY + gap)
    let y = roomUnder >= size.height || (roomOver < size.height && roomUnder >= roomOver) ? under : over
    return NSRect(x: x, y: y, width: size.width, height: size.height)
  }

  func closeSuggestionPopover() {
    suggestions.popover?.removeFromSuperview()
    suggestions.popover = nil
  }
}
