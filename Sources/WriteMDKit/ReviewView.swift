/* The Review view of the sidebar (SidebarColumn.swift): an agent's suggestions to decide (Suggestions.swift), one card
   each in the order of their places in the text, under a header with Accept all and Dismiss all. A card says who made it
   and when, the agent's note, and the change, the old text struck through in red and the new in green, with Accept and
   Dismiss. A card chosen (a click, or ↑ and ↓ while the list has the keys) brings the text to its place; ⌘↩ accepts it
   and ⌫ dismisses it. A suggestion whose text the person changed since is outdated: its card is greyed, and it can only
   be dismissed. Its sizes are its own, as the outline's are. A switch under the caption shows, in place of the cards, the
   history of what agents changed in the document (HistoryView.swift). The popover the text shows over a suggestion is
   here too (SuggestionPopover). */
import AppKit
import WriteMDEditor

/// A small button with a rounded background, as the cards and the popover have them.
final class ReviewButton: NSButton {
  enum Kind { case accept, plain }
  let kind: Kind
  private var palette: Palette?

  init(_ title: String, kind: Kind, target: AnyObject?, action: Selector?) {
    self.kind = kind
    super.init(frame: .zero)
    self.title = title
    self.target = target
    self.action = action
    isBordered = false
    wantsLayer = true
    layer?.cornerRadius = 5
    layer?.borderWidth = 1
    refusesFirstResponder = true
    setContentHuggingPriority(.required, for: .horizontal)
  }
  required init?(coder: NSCoder) { fatalError() }

  override var isEnabled: Bool { didSet { restyle() } }
  override var intrinsicContentSize: NSSize {
    let size = super.intrinsicContentSize
    return NSSize(width: size.width + 14, height: 20)
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    restyle()
  }

  /// Accept: the accent, as a soft fill under a quiet outline and in its words; the other buttons neutral, an outline of
  /// the border's colour and the text's secondary colour. Nothing bright: the text stays what is looked at.
  private func restyle() {
    guard let p = palette else { return }
    let accept = kind == .accept
    let shade: CGFloat = isEnabled ? 1 : 0.4
    let fill = accept ? p.accent.withAlphaComponent(p.darkBackground ? 0.14 : 0.10) : .clear
    let edge = accept ? p.accent.withAlphaComponent(0.45) : p.border
    let ink = accept ? p.accent : p.textSecondary
    layer?.backgroundColor = fill.withAlphaComponent(fill.alphaComponent * shade).cgColor
    layer?.borderColor = edge.withAlphaComponent(edge.alphaComponent * shade).cgColor
    attributedTitle = NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 11, weight: .medium),
      .foregroundColor: ink.withAlphaComponent(ink.alphaComponent * (isEnabled ? 1 : 0.45)),
    ])
  }

  override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// The change, as the card and the popover show it: what is around it faint, the old text struck through in a muted red,
/// the new text in a muted green, each on a faint tint.
enum SuggestionChange {
  static func text(_ item: AgentSuggestion, before: String, after: String, palette: Palette, size: CGFloat = 12) -> NSAttributedString {
    let colors = DocumentWindowController.suggestionColors(palette)
    let font = NSFont.systemFont(ofSize: size)
    let shown = NSMutableAttributedString()
    shown.append(NSAttributedString(string: before, attributes: [.font: font, .foregroundColor: palette.textSecondary]))
    if !item.oldText.isEmpty {
      shown.append(NSAttributedString(string: CodeBackgroundLayoutManagerShown.oneLine(item.oldText), attributes: [
        .font: font, .foregroundColor: colors.deleted, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        .strikethroughColor: colors.deleted, .backgroundColor: colors.deleted.withAlphaComponent(colors.tint),
      ]))
    }
    if !item.newText.isEmpty {
      shown.append(NSAttributedString(string: CodeBackgroundLayoutManagerShown.oneLine(item.newText), attributes: [
        .font: font, .foregroundColor: colors.inserted, .backgroundColor: colors.inserted.withAlphaComponent(colors.tint),
      ]))
    }
    shown.append(NSAttributedString(string: after, attributes: [.font: font, .foregroundColor: palette.textSecondary]))
    return shown
  }

  /// "just now", "2 min ago", "3 h ago".
  static func ago(_ date: Date, now: Date = Date()) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    if seconds < 60 { return "just now" }
    if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
    return "\(Int(seconds / 3600)) h ago"
  }
}

/// Line breaks shown as ↵, as the text's own marks show them.
enum CodeBackgroundLayoutManagerShown {
  static func oneLine(_ text: String) -> String {
    text.replacingOccurrences(of: "\r\n", with: "↵").replacingOccurrences(of: "\n", with: "↵").replacingOccurrences(of: "\r", with: "↵")
  }
}

/// One suggestion's card.
final class SuggestionCard: NSView {
  let item: AgentSuggestion
  let who = NSTextField(labelWithString: "")
  let place = NSTextField(labelWithString: "")
  let note = NSTextField(wrappingLabelWithString: "")
  let change = NSTextField(wrappingLabelWithString: "")
  let accept: ReviewButton
  let dismiss: ReviewButton
  var onClick: (() -> Void)?
  var selected = false { didSet { restyle() } }
  private var palette: Palette?

  init(item: AgentSuggestion, index: Int, count: Int, before: String, after: String, palette: Palette?) {
    self.item = item
    accept = ReviewButton("Accept ⌘↩", kind: .accept, target: nil, action: nil)
    dismiss = ReviewButton("Dismiss ⌫", kind: .plain, target: nil, action: nil)
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1
    who.stringValue = item.agent + " · " + SuggestionChange.ago(item.created)
    let outdated = item.state == .outdated
    place.stringValue = outdated ? "outdated" : "\(index + 1) of \(count)"
    note.stringValue = outdated ? "You changed this text after the suggestion." : item.note
    note.isHidden = note.stringValue.isEmpty
    accept.isEnabled = !outdated
    for label in [who, place, note, change] {
      label.isSelectable = false
      label.translatesAutoresizingMaskIntoConstraints = false
    }
    note.maximumNumberOfLines = 4
    change.maximumNumberOfLines = 6
    for label in [note, change] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
    who.lineBreakMode = .byTruncatingTail
    who.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let top = NSStackView(views: [who, place])
    top.orientation = .horizontal
    top.distribution = .fill
    let buttons = NSStackView(views: [accept, dismiss, NSView()])
    buttons.orientation = .horizontal
    buttons.spacing = 6
    let stack = NSStackView(views: [top, note, change, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 5
    stack.setCustomSpacing(8, after: change)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 9),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
      top.widthAnchor.constraint(equalTo: stack.widthAnchor),
      note.widthAnchor.constraint(equalTo: stack.widthAnchor),
      change.widthAnchor.constraint(equalTo: stack.widthAnchor),
      buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    alphaValue = outdated ? 0.55 : 1
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Suggestion from \(item.agent): replace \(item.oldText) with \(item.newText)")
    self.palette = palette
    if let palette { apply(palette, before: before, after: after) }
  }
  required init?(coder: NSCoder) { fatalError() }

  var isOutdated: Bool { item.state == .outdated }

  func apply(_ palette: Palette, before: String, after: String) {
    self.palette = palette
    who.font = .systemFont(ofSize: 11)
    who.textColor = palette.textMuted
    place.font = .systemFont(ofSize: 11)
    place.textColor = palette.textMuted
    note.font = .systemFont(ofSize: 12)
    note.textColor = palette.text
    change.attributedStringValue = SuggestionChange.text(item, before: before, after: after, palette: palette)
    accept.apply(palette)
    dismiss.apply(palette)
    restyle()
  }

  private func restyle() {
    guard let p = palette else { return }
    layer?.backgroundColor = p.surfaceHover.cgColor
    layer?.borderColor = (selected ? p.accent.withAlphaComponent(0.6) : p.border).cgColor
    setAccessibilitySelected(selected)
  }

  override func mouseDown(with event: NSEvent) { onClick?() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The list's document: drawn from the top down.
private final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}

public final class ReviewView: NSView {
  let caption = NSTextField(labelWithString: "")
  /// Suggestions or History.
  let modes = ReviewModeSwitch()
  /// The history of what agents changed, shown in place of the cards.
  let history = HistoryListView()
  var mode: ReviewModeSwitch.Mode { modes.mode }
  /// After the switch chose the other.
  var onMode: ((ReviewModeSwitch.Mode) -> Void)?
  let header = NSTextField(labelWithString: "")
  let acceptAll: ReviewButton
  let dismissAll: ReviewButton
  let empty = NSTextField(wrappingLabelWithString: "No suggestions. An agent connected to Write.md can propose edits for you to accept or dismiss here.")
  let scrollView = NSScrollView()
  private let list = NSStackView()
  private var captionTop: NSLayoutConstraint!
  private var palette: Palette?
  /// The cards, in the order of their places in the text.
  private(set) var cards: [SuggestionCard] = []
  private(set) var selected: String?
  /// The text around each suggestion, for its card: given by the window.
  var context: ((AgentSuggestion) -> (before: String, after: String))?

  /// The text this decides for. ⌘Z and ⇧⌘Z pressed while the list has the keys are the text's undo and redo, as an
  /// Accept made here is a step of the text's undo: left to the window they reach its own undo manager, which the text
  /// never writes to.
  weak var editor: NSTextView?
  @objc func undo(_ sender: Any?) { TextUndo.perform(TextUndo.undo, in: editor, sender) }
  @objc func redo(_ sender: Any?) { TextUndo.perform(TextUndo.redo, in: editor, sender) }

  var onSelect: ((String) -> Void)?
  var onAccept: ((String) -> Void)?
  var onDismiss: ((String) -> Void)?
  var onAcceptAll: (() -> Void)?
  var onDismissAll: (() -> Void)?
  /// ⌥⌘] and ⌥⌘[ while the list has the keys.
  var onMove: ((Bool) -> Void)?

  override init(frame: NSRect) {
    acceptAll = ReviewButton("Accept all", kind: .accept, target: nil, action: nil)
    dismissAll = ReviewButton("Dismiss all", kind: .plain, target: nil, action: nil)
    super.init(frame: frame)
    acceptAll.target = self
    acceptAll.action = #selector(acceptAllPressed)
    dismissAll.target = self
    dismissAll.action = #selector(dismissAllPressed)
    caption.attributedStringValue = OutlineView.captionText("REVIEW", color: .tertiaryLabelColor)
    header.lineBreakMode = .byTruncatingTail
    header.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 8
    list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
    list.translatesAutoresizingMaskIntoConstraints = false
    let document = FlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(list)
    scrollView.documentView = document
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.scrollerStyle = .overlay
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentView.drawsBackground = false
    let actions = NSStackView(views: [acceptAll, dismissAll])
    actions.orientation = .horizontal
    actions.spacing = 6
    self.actions = actions
    modes.onChange = { [weak self] mode in
      guard let self else { return }
      self.showMode()
      self.onMode?(mode)
    }
    for view in [caption, modes, header, actions, scrollView, empty, history] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    let side = OutlineView.sideInset + 2
    captionTop = caption.topAnchor.constraint(equalTo: topAnchor, constant: 10)
    NSLayoutConstraint.activate([
      caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: OutlineView.sideInset + OutlineView.rowInset),
      captionTop,
      header.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      header.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -side),
      modes.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      modes.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -side),
      modes.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 4),
      history.leadingAnchor.constraint(equalTo: leadingAnchor),
      history.trailingAnchor.constraint(equalTo: trailingAnchor),
      history.topAnchor.constraint(equalTo: modes.bottomAnchor, constant: 10),
      history.bottomAnchor.constraint(equalTo: bottomAnchor),
      header.topAnchor.constraint(equalTo: modes.bottomAnchor, constant: 10),
      actions.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      actions.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: side),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -side),
      scrollView.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 10),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
      document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
      list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      list.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      list.topAnchor.constraint(equalTo: document.topAnchor),
      list.bottomAnchor.constraint(equalTo: document.bottomAnchor),
      empty.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      empty.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -side - OutlineView.rowInset),
      empty.topAnchor.constraint(equalTo: modes.bottomAnchor, constant: 12),
    ])
    setAccessibilityRole(.list)
    setAccessibilityLabel("Suggestions to review")
    show([])
  }
  required init?(coder: NSCoder) { fatalError() }

  private var actions: NSStackView?
  /// What the suggestions have, empty or not: kept to show them again when the switch comes back to them.
  private var hasSuggestions = false

  /// Suggestions or History, as the switch says.
  func set(mode: ReviewModeSwitch.Mode) {
    modes.set(mode)
    showMode()
  }

  private func showMode() {
    let onHistory = modes.mode == .history
    history.isHidden = !onHistory
    let none = !hasSuggestions
    for view in [header, scrollView] as [NSView] { view.isHidden = onHistory || none }
    actions?.isHidden = onHistory || none
    empty.isHidden = onHistory || !none
    setAccessibilityLabel(onHistory ? "Changes by agents" : "Suggestions to review")
    if onHistory, window?.firstResponder === self { window?.makeFirstResponder(nil) }
  }

  /// The caption as far from the top as the switch above it leaves room.
  func insetCaption(by top: CGFloat) { captionTop.constant = top }

  /// "3 suggestions from Claude", "1 suggestion from 2 agents".
  static func headerText(_ items: [AgentSuggestion]) -> String {
    let count = items.count
    let agents = Array(Set(items.map(\.agent))).sorted()
    let what = count == 1 ? "1 suggestion" : "\(count) suggestions"
    return agents.count == 1 ? "\(what) from \(agents[0])" : "\(what) from \(agents.count) agents"
  }

  /// The cards of the suggestions to decide, made again.
  func show(_ items: [AgentSuggestion]) {
    let sorted = items.sorted { $0.range.location < $1.range.location }
    cards.forEach { $0.removeFromSuperview() }
    let pendingCount = sorted.filter { $0.state == .pending }.count
    var index = 0
    cards = sorted.map { item in
      let around = context?(item) ?? (before: "", after: "")
      let card = SuggestionCard(item: item, index: index, count: pendingCount, before: around.before, after: around.after, palette: palette)
      if item.state == .pending { index += 1 }
      card.accept.target = self
      card.accept.action = #selector(acceptPressed(_:))
      card.dismiss.target = self
      card.dismiss.action = #selector(dismissPressed(_:))
      card.onClick = { [weak self] in
        self?.onSelect?(item.id)
        self?.takeKeys()
      }
      return card
    }
    for card in cards {
      list.addArrangedSubview(card)
      card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
    header.stringValue = sorted.isEmpty ? "" : Self.headerText(sorted)
    hasSuggestions = !sorted.isEmpty
    modes.count = sorted.count
    acceptAll.isEnabled = pendingCount > 0
    showMode()
    if let selected, !sorted.contains(where: { $0.id == selected }) { self.selected = nil }
    select(selected)
    if let palette { restyleHeader(palette) }
  }

  /// The card of `id` marked, and scrolled into sight.
  func select(_ id: String?) {
    selected = id
    for card in cards { card.selected = card.item.id == id }
    if let card = cards.first(where: { $0.item.id == id }) {
      layoutSubtreeIfNeeded()
      card.scrollToVisible(card.bounds)
    }
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    caption.attributedStringValue = OutlineView.captionText("REVIEW", color: palette.textMuted)
    modes.apply(palette)
    history.apply(palette)
    restyleHeader(palette)
    empty.font = .systemFont(ofSize: 12)
    empty.textColor = palette.textMuted
    acceptAll.apply(palette)
    dismissAll.apply(palette)
    for card in cards {
      let around = context?(card.item) ?? (before: "", after: "")
      card.apply(palette, before: around.before, after: around.after)
    }
  }

  private func restyleHeader(_ palette: Palette) {
    let text = NSMutableAttributedString(string: header.stringValue, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.textSecondary])
    if let space = header.stringValue.range(of: " from ") {
      let bold = NSRange(header.stringValue.startIndex..<space.lowerBound, in: header.stringValue)
      text.addAttributes([.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: palette.text], range: bold)
    }
    header.attributedStringValue = text
  }

  // MARK: the keys

  public override var acceptsFirstResponder: Bool { mode == .suggestions && !cards.isEmpty }
  var hasKeys: Bool { window?.firstResponder === self }
  func takeKeys() { if acceptsFirstResponder { window?.makeFirstResponder(self) } }

  public override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard hasKeys else { return super.performKeyEquivalent(with: event) }
    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
    // ⌘↩: accept the card chosen
    if modifiers == [.command], event.keyCode == 36 || event.keyCode == 76 {
      if let selected, cards.first(where: { $0.item.id == selected })?.isOutdated == false { onAccept?(selected) }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  public override func keyDown(with event: NSEvent) {
    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
    switch event.keyCode {
    case 51 where modifiers.isEmpty, 117 where modifiers.isEmpty:   // ⌫ and ⌦: dismiss the card chosen
      if let selected { onDismiss?(selected) }
    case 125 where modifiers.isEmpty, 126 where modifiers.isEmpty:  // ↓ and ↑: the next card, or the one before
      let ids = cards.map(\.item.id)
      guard !ids.isEmpty else { return }
      let at = selected.flatMap { ids.firstIndex(of: $0) }
      let next = event.keyCode == 125 ? min(ids.count - 1, (at ?? -1) + 1) : max(0, (at ?? ids.count) - 1)
      onSelect?(ids[next])
    case 53:                                 // Escape: the keys back to the text
      window?.makeFirstResponder(nil)
    default:
      super.keyDown(with: event)
    }
  }

  @objc private func acceptPressed(_ sender: NSButton) {
    guard let card = cards.first(where: { $0.accept === sender }) else { return }
    onAccept?(card.item.id)
  }
  @objc private func dismissPressed(_ sender: NSButton) {
    guard let card = cards.first(where: { $0.dismiss === sender }) else { return }
    onDismiss?(card.item.id)
  }
  @objc private func acceptAllPressed() { onAcceptAll?() }
  @objc private func dismissAllPressed() { onDismissAll?() }
}

/// The popover over a suggestion in the text: the agent's name and note, Accept, Dismiss and Next. A view in the window
/// over the text, not a window of its own. With the keys, ⌘↩ accepts, ⌫ dismisses and Escape closes it.
final class SuggestionPopover: NSView {
  let id: String
  let title = NSTextField(wrappingLabelWithString: "")
  let accept: ReviewButton
  let dismiss: ReviewButton
  let next: ReviewButton
  var onAccept: (() -> Void)?
  var onDismiss: (() -> Void)?
  var onNext: (() -> Void)?
  var onClose: (() -> Void)?
  /// The text this decides for: ⌘Z and ⇧⌘Z here are its undo and redo, as in the Review list.
  weak var editor: NSTextView?
  @objc func undo(_ sender: Any?) { TextUndo.perform(TextUndo.undo, in: editor, sender) }
  @objc func redo(_ sender: Any?) { TextUndo.perform(TextUndo.redo, in: editor, sender) }
  private var monitor: Any?
  static let width: CGFloat = 260

  init(item: AgentSuggestion, palette: Palette) {
    id = item.id
    accept = ReviewButton("Accept ⌘↩", kind: .accept, target: nil, action: nil)
    dismiss = ReviewButton("Dismiss ⌫", kind: .plain, target: nil, action: nil)
    next = ReviewButton("Next ⌥⌘]", kind: .plain, target: nil, action: nil)
    super.init(frame: .zero)
    for (button, action) in [(accept, #selector(acceptPressed)), (dismiss, #selector(dismissPressed)), (next, #selector(nextPressed))] {
      button.target = self
      button.action = action
      button.apply(palette)
    }
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1
    layer?.borderColor = palette.borderStrong.cgColor
    // opaque: the text under it does not show through
    let under = palette.bg.usingColorSpace(.sRGB)?.withAlphaComponent(1) ?? palette.bg
    layer?.backgroundColor = (palette.bgGlassStrong.blended(withFraction: 0.5, of: palette.darkBackground ? .black : .white)
      .flatMap { under.blended(withFraction: $0.alphaComponent, of: $0.withAlphaComponent(1)) } ?? under).cgColor
    shadow = NSShadow()
    layer?.shadowColor = NSColor.black.cgColor
    layer?.shadowOpacity = palette.darkBackground ? 0.45 : 0.18
    layer?.shadowRadius = 14
    layer?.shadowOffset = CGSize(width: 0, height: -6)
    let said = NSMutableAttributedString(string: item.agent, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: palette.text])
    if !item.note.isEmpty {
      said.append(NSAttributedString(string: " · " + item.note, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.textSecondary]))
    }
    title.attributedStringValue = said
    title.isSelectable = false
    title.maximumNumberOfLines = 4
    title.preferredMaxLayoutWidth = Self.width - 20
    let buttons = NSStackView(views: [accept, dismiss, next])
    buttons.orientation = .horizontal
    buttons.spacing = 6
    let stack = NSStackView(views: [title, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: Self.width),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 9),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
      title.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.popover)
    setAccessibilityLabel("Suggestion from \(item.agent)")
  }
  required init?(coder: NSCoder) { fatalError() }

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  var hasKeys: Bool { window?.firstResponder === self }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    guard let window else { return }
    // a press outside it closes it, and goes on to what it was on
    monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self, weak window] event in
      guard let self, event.window === window else { return event }
      if !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.onClose?() }
      return event
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard hasKeys else { return super.performKeyEquivalent(with: event) }
    if event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command], event.keyCode == 36 || event.keyCode == 76 {
      onAccept?()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func keyDown(with event: NSEvent) {
    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
    switch event.keyCode {
    case 51 where modifiers.isEmpty, 117 where modifiers.isEmpty: onDismiss?()
    case 53: onClose?()
    default: super.keyDown(with: event)
    }
  }

  override func removeFromSuperview() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    super.removeFromSuperview()
  }

  @objc private func acceptPressed() { onAccept?() }
  @objc private func dismissPressed() { onDismiss?() }
  @objc private func nextPressed() { onNext?() }
}


/// ⌘Z and ⇧⌘Z sent to the Review list or the popover, passed on to the text, as the preview does.
enum TextUndo {
  static let undo = Selector(("undo:")), redo = Selector(("redo:"))
  @MainActor static func perform(_ action: Selector, in editor: NSTextView?, _ sender: Any?) {
    _ = editor?.tryToPerform(action, with: sender)
  }
  @MainActor static func validate(_ item: NSValidatedUserInterfaceItem, in editor: NSTextView?) -> Bool? {
    guard item.action == undo || item.action == redo else { return nil }
    return editor?.validateUserInterfaceItem(item) ?? false
  }
}

extension ReviewView: NSUserInterfaceValidations {
  public func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    TextUndo.validate(item, in: editor) ?? true
  }
}

extension SuggestionPopover: NSUserInterfaceValidations {
  func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    TextUndo.validate(item, in: editor) ?? true
  }
}
