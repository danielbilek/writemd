/* The History of the Review view (ReviewView.swift): what agents changed in the document (AgentHistory.swift), newest
   first, on a line down its left side. Each entry says when and which agent, has a tag for its kind (edit, whole text,
   accepted by you, dismissed, withdrawn, outdated), and the change: the old text struck through and the new, in the
   calm colours the suggestions have. A whole text written by an agent shows how many paragraphs or lines came and went,
   with Show to see the lines themselves. A click on an entry selects its text in the editor when it is still there, and
   says so when it is not. Clear History, under the list, asks first. */
import AppKit
import WriteMDEditor

/// The switch in the Review view's header row: its suggestions to decide, or the history of what agents changed. Two
/// parts on a faint rounded ground, the chosen one on a lighter piece of its own, as a small segmented control.
final class ReviewModeSwitch: NSView {
  enum Mode { case suggestions, history }
  /// One part: its words with a little room on each side.
  final class Part: NSButton {
    override var intrinsicContentSize: NSSize {
      let size = attributedTitle.size()
      return NSSize(width: ceil(size.width) + 10, height: ReviewModeSwitch.height - 2)
    }
  }
  static let height: CGFloat = 18
  let suggestionsButton = Part(title: "Suggestions", target: nil, action: nil)
  let historyButton = Part(title: "History", target: nil, action: nil)
  private(set) var mode: Mode = .suggestions
  /// How many suggestions are still to decide: told to VoiceOver; the line under the header shows it on screen.
  var count = 0 { didSet { restyle() } }
  var onChange: ((Mode) -> Void)?
  private var palette: Palette?

  override init(frame: NSRect) {
    super.init(frame: frame)
    let stack = NSStackView(views: [suggestionsButton, historyButton])
    stack.orientation = .horizontal
    stack.spacing = 2
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      heightAnchor.constraint(equalToConstant: Self.height),
    ])
    for button in [suggestionsButton, historyButton] {
      button.isBordered = false
      button.refusesFirstResponder = true
      button.target = self
      button.action = #selector(pressed(_:))
      button.setAccessibilityRole(.radioButton)
      button.setContentHuggingPriority(.required, for: .horizontal)
      button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.radioGroup)
    setAccessibilityLabel("Review")
    restyle()
  }
  required init?(coder: NSCoder) { fatalError() }

  func set(_ mode: Mode) {
    self.mode = mode
    restyle()
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    restyle()
  }

  /// The one chosen in the text's colour, the other in the secondary one, both at the header's small size.
  private func restyle() {
    let titles: [(NSButton, String, Mode)] = [
      (suggestionsButton, "Suggestions", .suggestions), (historyButton, "History", .history),
    ]
    for (button, title, which) in titles {
      let chosen = which == mode
      button.title = title
      button.attributedTitle = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: chosen ? .medium : .regular),
        .foregroundColor: chosen ? (palette?.text ?? .labelColor) : (palette?.textSecondary ?? .secondaryLabelColor),
      ])
      button.invalidateIntrinsicContentSize()
      button.setAccessibilityValue(NSNumber(value: chosen ? 1 : 0))
    }
    suggestionsButton.setAccessibilityLabel(count > 0 ? "Suggestions, \(count) to decide" : "Suggestions")
    needsDisplay = true
  }

  /// The ground, and the chosen part's piece on it, in the text's colour made faint, as the search field's ground is.
  override func draw(_ dirtyRect: NSRect) {
    guard let palette else { return }
    let dark = palette.darkBackground
    palette.text.withAlphaComponent(dark ? 0.08 : 0.06).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    let chosen = mode == .suggestions ? suggestionsButton : historyButton
    let frame = convert(chosen.bounds, from: chosen)
    palette.text.withAlphaComponent(dark ? 0.14 : 0.10).setFill()
    NSBezierPath(roundedRect: NSRect(x: frame.minX, y: 1, width: frame.width, height: bounds.height - 2), xRadius: 4, yRadius: 4).fill()
  }

  @objc private func pressed(_ sender: NSButton) {
    let chosen: Mode = sender === historyButton ? .history : .suggestions
    guard chosen != mode else { return }
    set(chosen)
    onChange?(chosen)
  }
}

/// The lines of a whole text's change, as Show lists them: the lines that went, struck through, and those that came,
/// in their order, with "…" where lines that stayed were left out.
enum HistoryDiff {
  enum Kind { case removed, added, gap }

  static func lines(old: String, new: String, limit: Int = 80) -> [(kind: Kind, text: String)] {
    let before = AgentHistoryEntry.lines(of: old), after = AgentHistoryEntry.lines(of: new)
    let removed: Set<Int>, inserted: Set<Int>
    if before.count <= 3000, after.count <= 3000 {
      var r = Set<Int>(), i = Set<Int>()
      for change in after.difference(from: before) {
        switch change {
        case .remove(let offset, _, _): r.insert(offset)
        case .insert(let offset, _, _): i.insert(offset)
        }
      }
      removed = r; inserted = i
    } else {
      removed = Set(before.indices); inserted = Set(after.indices)
    }
    var result: [(kind: Kind, text: String)] = []
    var a = 0, b = 0
    while a < before.count || b < after.count {
      if result.count >= limit { result.append((.gap, "…")); break }
      if a < before.count, removed.contains(a) {
        result.append((.removed, before[a])); a += 1
      } else if b < after.count, inserted.contains(b) {
        result.append((.added, after[b])); b += 1
      } else {
        if result.last?.kind != .gap, !result.isEmpty { result.append((.gap, "…")) }
        a += 1; b += 1
      }
    }
    // no blank lines and no gap at either end
    func blank(_ line: (kind: Kind, text: String)) -> Bool { line.kind == .gap || line.text.trimmingCharacters(in: .whitespaces).isEmpty }
    while let last = result.last, blank(last) { result.removeLast() }
    while let first = result.first, blank(first) { result.removeFirst() }
    return result
  }
}

/// A view drawn from the top down.
private final class TopDownView: NSView {
  override var isFlipped: Bool { true }
}

/// A small word on a rounded background: the entry's kind.
final class HistoryTag: NSTextField {
  convenience init(_ text: String) {
    self.init(labelWithString: text)
    wantsLayer = true
    layer?.cornerRadius = 4
    isSelectable = false
    alignment = .center
  }
  override var intrinsicContentSize: NSSize {
    let size = super.intrinsicContentSize
    return NSSize(width: size.width + 10, height: 15)
  }
}

/// One entry of the history.
final class HistoryEntryView: NSView {
  let entry: AgentHistoryEntry
  let when = NSTextField(labelWithString: "")
  let kindTag: HistoryTag
  let change = NSTextField(wrappingLabelWithString: "")
  let box = NSView()
  /// Show and Hide for a whole text; Show more and Show less for an edit too long to show whole at once.
  let showButton = NSButton(title: "Show", target: nil, action: nil)
  let diff = NSTextField(wrappingLabelWithString: "")
  let gone = NSTextField(wrappingLabelWithString: "No longer in the document.")
  /// Revert, for an edit, a whole text or a suggestion accepted that is not reverted yet; with the reason beside it
  /// when it cannot be done.
  let revertButton: ReviewButton
  let changedNote = NSTextField(labelWithString: "Text changed since")
  /// "reverted", beside the kind, once it was.
  let revertedTag = HistoryTag("reverted")
  private let revertRow: NSStackView
  var onClick: (() -> Void)?
  var onRevert: (() -> Void)?
  private(set) var expanded = false
  private var palette: Palette?

  init(entry: AgentHistoryEntry, palette: Palette?, now: Date = Date()) {
    self.entry = entry
    var tagText = entry.kind.tag
    if entry.kind == .edit, entry.replacements > 1 { tagText += " · \(entry.replacements) places" }
    kindTag = HistoryTag(tagText)
    revertButton = ReviewButton("Revert", kind: .plain, target: nil, action: nil)
    revertRow = NSStackView(views: [revertButton, changedNote])
    super.init(frame: .zero)
    revertButton.target = self
    revertButton.action = #selector(revertPressed)
    revertRow.orientation = .horizontal
    revertRow.spacing = 6
    changedNote.isSelectable = false
    changedNote.isHidden = true
    revertedTag.isHidden = !entry.isReverted
    revertRow.isHidden = !entry.kind.changedText || entry.isReverted
    when.stringValue = Self.time(entry.date, now: now) + " · " + entry.agent
    when.lineBreakMode = .byTruncatingTail
    when.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for label in [when, change, diff, gone] as [NSTextField] {
      label.isSelectable = false
      label.translatesAutoresizingMaskIntoConstraints = false
    }
    // every line of the change: a long one is shortened by letters, with Show more, never cut at a number of lines
    change.maximumNumberOfLines = 0
    change.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    diff.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    gone.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    diff.isHidden = true
    gone.isHidden = true
    showButton.isBordered = false
    showButton.refusesFirstResponder = true
    showButton.target = self
    showButton.action = #selector(toggleShown)
    showButton.isHidden = entry.kind != .wholeText && !Self.isLong(entry)
    showButton.setContentHuggingPriority(.required, for: .horizontal)

    let top = NSStackView(views: [when, kindTag, revertedTag])
    top.orientation = .horizontal
    top.spacing = 5
    // Show beside a whole text's summary; Show more under an edit's words, which take the whole width
    let beside = entry.kind == .wholeText
    let line = NSStackView(views: beside ? [change, showButton] : [change])
    line.orientation = .horizontal
    line.alignment = .firstBaseline
    line.spacing = 4
    let inside = NSStackView(views: beside ? [line, diff] : [line, showButton, diff])
    inside.orientation = .vertical
    inside.alignment = .leading
    inside.spacing = 6
    inside.translatesAutoresizingMaskIntoConstraints = false
    box.wantsLayer = true
    box.layer?.cornerRadius = 6
    box.addSubview(inside)
    box.translatesAutoresizingMaskIntoConstraints = false
    let stack = NSStackView(views: [top, box, gone, revertRow])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textInset),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
      box.widthAnchor.constraint(equalTo: stack.widthAnchor),
      gone.widthAnchor.constraint(equalTo: stack.widthAnchor),
      inside.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
      inside.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),
      inside.topAnchor.constraint(equalTo: box.topAnchor, constant: 5),
      inside.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
      line.widthAnchor.constraint(equalTo: inside.widthAnchor),
      diff.widthAnchor.constraint(equalTo: inside.widthAnchor),
    ])
    if !beside { change.widthAnchor.constraint(equalTo: line.widthAnchor).isActive = true }
    // what was left as it was, faint
    box.alphaValue = entry.kind.changedText ? 1 : 0.55
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("\(entry.agent), \(entry.kind.tag): \(entry.oldText) to \(entry.newText)")
    if let palette { apply(palette) }
  }
  required init?(coder: NSCoder) { fatalError() }

  /// Where the words start: right of the line and its dots.
  static let textInset: CGFloat = 18

  override var isFlipped: Bool { true }

  /// "14:32" today; the day too before today.
  static func time(_ date: Date, now: Date = Date()) -> String {
    Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(date: .abbreviated, time: .shortened)
  }

  /// How much of an edit's old and new text, together, a card shows before Show more.
  static let shortLength = 400

  /// An edit, or a suggestion, too long to show whole at once: shown shortened, with Show more.
  static func isLong(_ entry: AgentHistoryEntry) -> Bool {
    entry.kind != .wholeText && (entry.oldText as NSString).length + (entry.newText as NSString).length > shortLength
  }

  /// Up to `length` units of `text`, never through the middle of a letter, and whether it was shortened.
  static func shortened(_ text: String, to length: Int) -> (String, Bool) {
    let units = text as NSString
    guard units.length > length else { return (text, false) }
    return (units.substring(to: units.rangeOfComposedCharacterSequence(at: length).location), true)
  }

  /// The words of the change: the old struck through and the new, or a whole text's summary. Not `whole`, a long one
  /// shows the start of each side.
  static func changeText(_ entry: AgentHistoryEntry, palette: Palette, whole: Bool = true) -> NSAttributedString {
    let font = NSFont.systemFont(ofSize: 12)
    if entry.kind == .wholeText {
      return NSAttributedString(string: entry.summary, attributes: [.font: font, .foregroundColor: palette.textSecondary])
    }
    let colors = DocumentWindowController.suggestionColors(palette)
    let shown = NSMutableAttributedString()
    let cut = NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: palette.textMuted])
    let side = whole || !isLong(entry) ? Int.max : shortLength / 2
    let (oldText, oldShort) = shortened(entry.oldText, to: side)
    let (newText, newShort) = shortened(entry.newText, to: side)
    if !entry.oldText.isEmpty {
      shown.append(NSAttributedString(string: CodeBackgroundLayoutManagerShown.oneLine(oldText), attributes: [
        .font: font, .foregroundColor: colors.deleted, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        .strikethroughColor: colors.deleted, .backgroundColor: colors.deleted.withAlphaComponent(colors.tint),
      ]))
      if entry.oldCut || oldShort { shown.append(cut) }
    }
    if !entry.newText.isEmpty {
      if shown.length > 0 { shown.append(NSAttributedString(string: " ", attributes: [.font: font])) }
      shown.append(NSAttributedString(string: CodeBackgroundLayoutManagerShown.oneLine(newText), attributes: [
        .font: font, .foregroundColor: colors.inserted, .backgroundColor: colors.inserted.withAlphaComponent(colors.tint),
      ]))
      if entry.newCut || newShort { shown.append(cut) }
    }
    return shown
  }

  /// A whole text's lines, as Show lists them.
  static func diffText(_ entry: AgentHistoryEntry, palette: Palette) -> NSAttributedString {
    let colors = DocumentWindowController.suggestionColors(palette)
    let font = NSFont.systemFont(ofSize: 11.5)
    let shown = NSMutableAttributedString()
    for (index, line) in HistoryDiff.lines(old: entry.oldText, new: entry.newText).enumerated() {
      if index > 0 { shown.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
      // a blank line is left blank, with no tint: a sliver of colour reads as a mark
      if line.text.trimmingCharacters(in: .whitespaces).isEmpty, line.kind != .gap { continue }
      switch line.kind {
      case .removed:
        shown.append(NSAttributedString(string: line.text, attributes: [
          .font: font, .foregroundColor: colors.deleted, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
          .strikethroughColor: colors.deleted, .backgroundColor: colors.deleted.withAlphaComponent(colors.tint),
        ]))
      case .added:
        shown.append(NSAttributedString(string: line.text, attributes: [
          .font: font, .foregroundColor: colors.inserted, .backgroundColor: colors.inserted.withAlphaComponent(colors.tint),
        ]))
      case .gap:
        shown.append(NSAttributedString(string: line.text, attributes: [.font: font, .foregroundColor: palette.textMuted]))
      }
    }
    if entry.oldCut || entry.newCut {
      shown.append(NSAttributedString(string: "\nLonger than shown: the history keeps the first few thousand letters.",
                                      attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: palette.textMuted]))
    }
    return shown
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    when.font = .systemFont(ofSize: 11)
    when.textColor = palette.textMuted
    kindTag.font = .systemFont(ofSize: 10)
    kindTag.textColor = palette.textSecondary
    kindTag.layer?.backgroundColor = palette.codeBg.cgColor
    revertedTag.font = .systemFont(ofSize: 10)
    revertedTag.textColor = palette.textSecondary
    revertedTag.layer?.backgroundColor = palette.codeBg.cgColor
    revertButton.apply(palette)
    changedNote.font = .systemFont(ofSize: 11)
    changedNote.textColor = palette.textMuted
    box.layer?.backgroundColor = palette.surfaceHover.cgColor
    change.attributedStringValue = Self.changeText(entry, palette: palette, whole: expanded)
    if expanded, entry.kind == .wholeText { diff.attributedStringValue = Self.diffText(entry, palette: palette) }
    gone.font = .systemFont(ofSize: 11)
    gone.textColor = palette.textMuted
    restyleShowButton()
    needsDisplay = true
  }

  private func restyleShowButton() {
    guard let palette else { return }
    let title = entry.kind == .wholeText ? (expanded ? "Hide" : "Show") : (expanded ? "Show less" : "Show more")
    showButton.title = title
    showButton.attributedTitle = NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.accent,
      .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: palette.accent.withAlphaComponent(0.5),
    ])
  }

  /// Show: the lines of a whole text, under its summary; Hide puts them away.
  @objc func toggleShown() {
    expanded.toggle()
    if entry.kind == .wholeText {
      if expanded, let palette { diff.attributedStringValue = Self.diffText(entry, palette: palette) }
      diff.isHidden = !expanded
    } else if let palette {
      change.attributedStringValue = Self.changeText(entry, palette: palette, whole: expanded)
    }
    restyleShowButton()
  }

  /// Says, under the entry, that its text is not in the document any more.
  func showGone(_ isGone: Bool) { gone.isHidden = !isGone }

  /// Whether Revert can be done now: when it cannot, it is turned off with "Text changed since" beside it.
  func setRevertable(_ can: Bool) {
    revertButton.isEnabled = can
    changedNote.isHidden = can
  }

  /// Whether the entry has Revert at all: an edit, a whole text or a suggestion accepted, not reverted already.
  var offersRevert: Bool { !revertRow.isHidden }

  @objc private func revertPressed() { onRevert?() }

  /// The line down the left, and a dot at the entry: the accent where the text was changed, faint where it was not.
  override func draw(_ dirtyRect: NSRect) {
    guard let palette else { return }
    palette.border.setFill()
    NSRect(x: 5, y: 0, width: 1.5, height: bounds.height).fill()
    (entry.kind.changedText ? palette.accent.withAlphaComponent(0.8) : palette.textMuted).setFill()
    NSBezierPath(ovalIn: NSRect(x: 1, y: 3, width: 9.5, height: 9.5)).fill()
  }

  override func mouseDown(with event: NSEvent) { onClick?() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The history list: a header, the entries newest first, and Clear History under them.
final class HistoryListView: NSView {
  let header = NSTextField(labelWithString: "")
  /// What is said when no agent changed the document yet (SidebarParts.swift).
  let emptyState = SidebarEmptyState(title: "No changes by agents", hint: "Edits an agent makes show here.")
  var empty: NSView { emptyState }
  let scrollView = NSScrollView()
  let clear: ReviewButton
  private let list = NSStackView()
  private(set) var views: [HistoryEntryView] = []
  private(set) var entries: [AgentHistoryEntry] = []
  private var palette: Palette?
  var onClick: ((AgentHistoryEntry) -> Void)?
  var onRevert: ((AgentHistoryEntry) -> Void)?
  var onClear: (() -> Void)?

  override init(frame: NSRect) {
    clear = ReviewButton("Clear History…", kind: .plain, target: nil, action: nil)
    super.init(frame: frame)
    clear.target = self
    clear.action = #selector(clearPressed)
    header.lineBreakMode = .byTruncatingTail
    header.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 0
    list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
    list.translatesAutoresizingMaskIntoConstraints = false
    let document = TopDownView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(list)
    scrollView.documentView = document
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.scrollerStyle = .overlay
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentView.drawsBackground = false
    for view in [header, scrollView, clear] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    let side = OutlineView.sideInset + 2
    NSLayoutConstraint.activate([
      header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: OutlineView.sideInset + OutlineView.rowInset),
      header.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -side),
      header.topAnchor.constraint(equalTo: topAnchor),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: side),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -side),
      scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
      scrollView.bottomAnchor.constraint(equalTo: clear.topAnchor, constant: -8),
      clear.leadingAnchor.constraint(equalTo: header.leadingAnchor),
      clear.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
      document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
      document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
      list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      list.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      list.topAnchor.constraint(equalTo: document.topAnchor),
      list.bottomAnchor.constraint(equalTo: document.bottomAnchor),
    ])
    emptyState.place(in: self, below: topAnchor, gap: 0)
    setAccessibilityRole(.list)
    setAccessibilityLabel("Changes by agents")
    show([])
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The entries, given oldest first as they are kept, listed newest first.
  func show(_ entries: [AgentHistoryEntry], gone: Set<String> = [], revertable: [String: Bool] = [:]) {
    self.entries = entries
    views.forEach { $0.removeFromSuperview() }
    let now = Date()
    views = entries.reversed().map { entry in
      let view = HistoryEntryView(entry: entry, palette: palette, now: now)
      view.showGone(gone.contains(entry.id))
      view.onClick = { [weak self] in self?.onClick?(entry) }
      view.onRevert = { [weak self] in self?.onRevert?(entry) }
      view.setRevertable(revertable[entry.id] ?? false)
      return view
    }
    for view in views {
      list.addArrangedSubview(view)
      view.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
    let none = entries.isEmpty
    empty.isHidden = !none
    header.isHidden = none
    scrollView.isHidden = none
    clear.isHidden = none
    header.stringValue = Self.headerText(entries.count)
    if let palette { restyleHeader(palette) }
  }

  /// "12 changes by agents".
  static func headerText(_ count: Int) -> String { count == 1 ? "1 change by agents" : "\(count) changes by agents" }

  func view(for id: String) -> HistoryEntryView? { views.first { $0.entry.id == id } }

  /// Which entries can be reverted now, by id.
  func setRevertable(_ revertable: [String: Bool]) {
    for view in views where view.offersRevert { view.setRevertable(revertable[view.entry.id] ?? false) }
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    emptyState.apply(palette)
    clear.apply(palette)
    restyleHeader(palette)
    views.forEach { $0.apply(palette) }
  }

  private func restyleHeader(_ palette: Palette) {
    let text = header.stringValue
    let shown = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.textSecondary])
    if let space = text.range(of: " ") {
      shown.addAttributes([.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: palette.text],
                          range: NSRange(text.startIndex..<space.lowerBound, in: text))
    }
    header.attributedStringValue = shown
  }

  @objc private func clearPressed() { onClear?() }
}
