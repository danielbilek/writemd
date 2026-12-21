/* Write.md's own Find and Replace: a small panel over the top right of the pane that has the keys, in the profile's
   colours, in place of the system's find bar. It finds in the editor or in the preview, marks every match in the text,
   and replaces through the editor as typing does, each Replace and each Replace All one step of undo. */
import AppKit
import VimMode
import WriteMDEditor

/// The panel: a search row (the chevron that shows the replace row, the search field with the count in it, match case,
/// regular expression, previous, next, close) and a replace row (the replace field, Replace, All).
final class FindPanel: NSView {
  static let width: CGFloat = 340

  let searchField = FindPanel.field("Find")
  let replaceField = FindPanel.field("Replace")
  let countLabel = NSTextField(labelWithString: "")
  let disclosureButton = FindPanel.iconButton("chevron.right", "Show Replace")
  let caseButton = FindPanel.textButton("Aa", "Match Case")
  let regexButton = FindPanel.textButton(".*", "Regular Expression", monospace: true)
  let previousButton = FindPanel.iconButton("arrow.up", "Previous Match")
  let nextButton = FindPanel.iconButton("arrow.down", "Next Match")
  let closeButton = FindPanel.iconButton("xmark", "Close")
  let replaceButton = FindPanel.plainButton("Replace")
  let replaceAllButton = FindPanel.plainButton("All")

  private let body = NSView()
  private let glass = NSVisualEffectView()
  private let tint = ColorView()
  private let searchBox = NSView(), replaceBox = NSView()
  private let replaceRow: NSStackView
  private let rowGap = NSView()
  private var palette: Palette?

  /// The replace row is shown.
  var showsReplace = false { didSet { replaceRow.isHidden = !showsReplace || !canReplace; colorControls() } }
  /// The text is editable: false in the preview, where the replace row and the chevron are off.
  var canReplace = true { didSet { replaceRow.isHidden = !showsReplace || !canReplace; disclosureButton.isEnabled = canReplace; colorControls() } }
  var matchCase = false { didSet { colorControls() } }
  var usesRegex = false { didSet { colorControls() } }
  /// The pattern cannot be read: the field is outlined in the error colour.
  var isInvalid = false { didSet { colorControls() } }

  override init(frame: NSRect) {
    // a gap as wide as the chevron, so that the two fields start in one line
    rowGap.translatesAutoresizingMaskIntoConstraints = false
    rowGap.widthAnchor.constraint(equalToConstant: 18).isActive = true
    replaceRow = NSStackView(views: [rowGap, replaceBox, replaceButton, replaceAllButton])
    super.init(frame: frame)
    wantsLayer = true
    layer?.shadowColor = NSColor.black.cgColor
    layer?.shadowOpacity = 0.28
    layer?.shadowRadius = 7
    layer?.shadowOffset = NSSize(width: 0, height: -3)

    body.wantsLayer = true
    body.layer?.cornerRadius = 8
    body.layer?.cornerCurve = .continuous
    body.layer?.masksToBounds = true
    body.layer?.borderWidth = 1
    glass.material = .popover
    glass.blendingMode = .withinWindow
    glass.state = .active
    for view in [body, glass, tint] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false }
    addSubview(body)
    body.addSubview(glass)
    body.addSubview(tint)

    for (box, field, extra) in [(searchBox, searchField, countLabel as NSView?), (replaceBox, replaceField, nil)] {
      box.wantsLayer = true
      box.layer?.cornerRadius = 5
      box.layer?.cornerCurve = .continuous
      let row = NSStackView(views: [field] + (extra.map { [$0] } ?? []))
      row.spacing = 4
      row.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
      row.translatesAutoresizingMaskIntoConstraints = false
      box.addSubview(row)
      NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: box.leadingAnchor), row.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        row.topAnchor.constraint(equalTo: box.topAnchor), row.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        box.heightAnchor.constraint(equalToConstant: 22),
      ])
      field.setContentHuggingPriority(.defaultLow, for: .horizontal)
      field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      box.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }
    countLabel.font = .systemFont(ofSize: 11)
    countLabel.setContentHuggingPriority(.required, for: .horizontal)
    countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    countLabel.alignment = .right

    let searchRow = NSStackView(views: [disclosureButton, searchBox, caseButton, regexButton, previousButton, nextButton, closeButton])
    for row in [searchRow, replaceRow] {
      row.orientation = .horizontal
      row.spacing = 2
      row.alignment = .centerY
    }
    replaceRow.spacing = 4
    replaceRow.setCustomSpacing(2, after: rowGap)
    replaceRow.isHidden = true
    let rows = NSStackView(views: [searchRow, replaceRow])
    rows.orientation = .vertical
    rows.spacing = 5
    rows.alignment = .leading
    rows.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
    rows.translatesAutoresizingMaskIntoConstraints = false
    body.addSubview(rows)
    NSLayoutConstraint.activate([
      body.leadingAnchor.constraint(equalTo: leadingAnchor), body.trailingAnchor.constraint(equalTo: trailingAnchor),
      body.topAnchor.constraint(equalTo: topAnchor), body.bottomAnchor.constraint(equalTo: bottomAnchor),
      glass.leadingAnchor.constraint(equalTo: body.leadingAnchor), glass.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      glass.topAnchor.constraint(equalTo: body.topAnchor), glass.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      tint.leadingAnchor.constraint(equalTo: body.leadingAnchor), tint.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      tint.topAnchor.constraint(equalTo: body.topAnchor), tint.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      rows.leadingAnchor.constraint(equalTo: body.leadingAnchor), rows.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      rows.topAnchor.constraint(equalTo: body.topAnchor), rows.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      searchRow.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -12),
      replaceRow.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -12),
    ])
  }

  required init?(coder: NSCoder) { fatalError() }

  // MARK: the pointer

  /// Over the panel the text under it does not set the pointer (MarkdownTextView.isCovered): the panel does, a hand over
  /// a button that can be pressed, the I-beam over a field, the arrow elsewhere.
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
  }

  override func cursorUpdate(with event: NSEvent) { pointer(for: event).set() }
  override func mouseMoved(with event: NSEvent) { pointer(for: event).set() }

  /// The pointer the panel shows where the event is.
  func pointer(for event: NSEvent) -> NSCursor {
    let point = superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
    var view = hitTest(point)
    while let current = view, current !== self {
      if let button = current as? NSButton { return button.isEnabled ? .pointingHand : .arrow }
      if current is NSTextField || current is NSTextView { return .iBeam }
      view = current.superview
    }
    return .arrow
  }

  // MARK: the look

  /// The profile's colours: its background, see-through and over glass when the profile is, its text and its accent.
  func apply(_ palette: Palette, seeThrough: Bool) {
    self.palette = palette
    appearance = NSAppearance(named: palette.darkBackground ? .darkAqua : .aqua)
    glass.isHidden = !seeThrough
    tint.color = palette.bgGlass.withAlphaComponent(seeThrough ? 0.62 : 0.94)
    body.layer?.borderColor = palette.borderStrong.cgColor
    for field in [searchField, replaceField] {
      field.textColor = palette.text
      // the hint is the word the field was made with, the one VoiceOver reads it by. It is not read back from the
      // field: once a hint is set with its colour the field no longer tells the word itself, and the panel is drawn
      // again for every change of the profile.
      let hint = field.accessibilityLabel() ?? ""
      field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [
        .foregroundColor: palette.textMuted, .font: field.font ?? .systemFont(ofSize: 12)])
    }
    for box in [searchBox, replaceBox] { box.layer?.backgroundColor = palette.text.withAlphaComponent(palette.darkBackground ? 0.08 : 0.06).cgColor }
    for button in [replaceButton, replaceAllButton] { button.layer?.backgroundColor = palette.text.withAlphaComponent(palette.darkBackground ? 0.1 : 0.07).cgColor }
    colorControls()
  }

  /// The toggles' on state in the accent colour, the rest in the text's secondary colour.
  private func colorControls() {
    guard let palette else { return }
    disclosureButton.image = NSImage(systemSymbolName: showsReplace && canReplace ? "chevron.down" : "chevron.right", accessibilityDescription: "Show Replace")?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
    disclosureButton.setAccessibilityValue(showsReplace && canReplace)
    for (button, on) in [(caseButton, matchCase), (regexButton, usesRegex)] {
      button.state = on ? .on : .off
      button.setAccessibilityValue(on)
      button.attributedTitle = NSAttributedString(string: button.title, attributes: [
        .foregroundColor: on ? palette.accent : palette.textSecondary, .font: button.font ?? .systemFont(ofSize: 12)])
    }
    for button in [disclosureButton, previousButton, nextButton, closeButton] { button.contentTintColor = palette.textSecondary }
    disclosureButton.alphaValue = canReplace ? 1 : 0.35
    for button in [replaceButton, replaceAllButton] {
      button.attributedTitle = NSAttributedString(string: button.title, attributes: [.foregroundColor: palette.text, .font: NSFont.systemFont(ofSize: 11)])
    }
    countLabel.textColor = isInvalid ? palette.error : palette.textSecondary
    searchBox.layer?.borderWidth = isInvalid ? 1 : 0
    searchBox.layer?.borderColor = palette.error.cgColor
  }

  // MARK: the controls

  private static func field(_ placeholder: String) -> NSTextField {
    let field = NSTextField(string: "")
    field.placeholderString = placeholder
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 12)
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.setAccessibilityLabel(placeholder)
    return field
  }

  private static func iconButton(_ symbol: String, _ label: String) -> NSButton {
    let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) ?? NSImage(), target: nil, action: nil)
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.setAccessibilityLabel(label)
    button.toolTip = label
    button.widthAnchor.constraint(equalToConstant: 22).isActive = true
    button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    return button
  }

  /// A toggle such as match case (Aa) and regular expression (.*); the search in the folder has the same two.
  static func textButton(_ title: String, _ label: String, monospace: Bool = false) -> NSButton {
    let button = NSButton(title: title, target: nil, action: nil)
    button.isBordered = false
    button.font = monospace ? .monospacedSystemFont(ofSize: 12, weight: .semibold) : .systemFont(ofSize: 12, weight: .medium)
    button.setButtonType(.toggle)
    button.setAccessibilityLabel(label)
    button.toolTip = label
    button.widthAnchor.constraint(equalToConstant: 24).isActive = true
    button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    return button
  }

  private static func plainButton(_ title: String) -> NSButton {
    let button = NSButton(title: title, target: nil, action: nil)
    button.isBordered = false
    button.wantsLayer = true
    button.layer?.cornerRadius = 4
    button.setAccessibilityLabel(title == "All" ? "Replace All" : title)
    button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: title == "All" ? 32 : 58).isActive = true
    return button
  }
}

/// The field editor of the panel's two fields: the Find menu's items go to the panel while one of them has the keys, and
/// it tells whether Shift was held for the Return it is given.
final class FindFieldEditor: NSTextView {
  weak var finder: FindController?
  private(set) var shiftHeld = false

  override func keyDown(with event: NSEvent) {
    shiftHeld = event.modifierFlags.contains(.shift)
    defer { shiftHeld = false }
    super.keyDown(with: event)
  }

  override func performTextFinderAction(_ sender: Any?) {
    guard let finder, let action = FindActions.action(of: sender), let target = finder.target else { return }
    finder.performFind(action, for: target)
  }

  override func centerSelectionInVisibleArea(_ sender: Any?) { finder?.target?.centerSelectionInVisibleArea(sender) }

  override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(performTextFinderAction(_:)) {
      guard let finder, let action = FindActions.action(of: item), let target = finder.target else { return false }
      return finder.canPerformFind(action, for: target)
    }
    if item.action == #selector(centerSelectionInVisibleArea(_:)) { return finder?.target != nil }
    return super.validateUserInterfaceItem(item)
  }
}

/// What a search found: the matches in order, at most `limit` of them, and whether there are more before the first of
/// them and after the last. Past the limit the matches kept are a window on all of them, which Find Next and Find
/// Previous move along.
nonisolated struct FindResult: Sendable {
  var ranges: [NSRange] = []
  var moreBefore = false
  var moreAfter = false
}

/// The search, the marks and the replacing, for the text the panel is over.
final class FindController: NSObject, NSTextFieldDelegate, FindActionHandler {
  /// The most matches counted and marked; past it the count says "10,000+".
  static let limit = 10_000
  /// How long the typing in the search field, or in the text, pauses before the search is made again.
  static let searchDelay: TimeInterval = 0.12, editDelay: TimeInterval = 0.3

  let panel = FindPanel(frame: .zero)
  let fieldEditor = FindFieldEditor(frame: .zero)
  private weak var window: NSWindow?
  /// The text searched: the editor's or the preview's.
  private(set) weak var target: NSTextView?
  /// The pane the panel is put over, for a text.
  var pane: (NSTextView) -> NSView? = { _ in nil }
  private var placement: [NSLayoutConstraint] = []
  private var palette: Palette?

  var isShown: Bool { !panel.isHidden }
  private(set) var query = ""
  private(set) var matches: [NSRange] = []
  private(set) var current: Int?
  /// There are matches before the first kept and after the last (FindResult).
  private var moreBefore = false, moreAfter = false
  private var invalid = false
  /// The matches are of an older text, or of an older search: searched again before they are used.
  private var stale = true
  /// Where the search as it is typed starts from: the selection when the panel was opened.
  private var anchor = 0
  /// The selection when the panel was opened, put back when it closes on no match.
  private var selectionBefore: NSRange?
  private var generation = 0
  /// Every change to the text's characters counts one: a search's result is used only if the text is still the one it
  /// read.
  private var edits = 0
  private var timer: Timer?
  /// What Replace All just did, shown in place of the count until the next search.
  private var note: String?
  /// The characters marked now.
  private var painted: NSRange?
  /// Changes made here, which ask for no search of their own.
  private var applying = false
  private var observers: [NSObjectProtocol] = []
  /// For the speed test: how long the main thread was held by the last search, in seconds, before it was handed off and
  /// once it came back, and how long the whole search took.
  private(set) var lastSearchCost: (start: Double, finish: Double, total: Double) = (0, 0, 0)
  private var searchStarted = 0.0

  init(window: NSWindow) {
    self.window = window
    super.init()
    fieldEditor.isFieldEditor = true
    fieldEditor.finder = self
    panel.isHidden = true
    panel.translatesAutoresizingMaskIntoConstraints = false
    panel.searchField.delegate = self
    panel.replaceField.delegate = self
    let actions: [(NSButton, Selector)] = [
      (panel.disclosureButton, #selector(toggleReplace(_:))), (panel.caseButton, #selector(toggleCase(_:))),
      (panel.regexButton, #selector(toggleRegex(_:))), (panel.previousButton, #selector(previous(_:))),
      (panel.nextButton, #selector(next(_:))), (panel.closeButton, #selector(closeAction(_:))),
      (panel.replaceButton, #selector(replaceAction(_:))), (panel.replaceAllButton, #selector(replaceAllAction(_:))),
    ]
    for (button, action) in actions { button.target = self; button.action = action }
  }

  func apply(_ palette: Palette, seeThrough: Bool) {
    self.palette = palette
    panel.apply(palette, seeThrough: seeThrough)
    if isShown { paint() }
  }

  // MARK: the menu's items

  func performFind(_ action: NSTextFinder.Action, for textView: NSTextView) {
    switch action {
    case .showFindInterface: show(for: textView, replace: false)
    case .showReplaceInterface: show(for: textView, replace: true)
    case .nextMatch: move(forward: true, in: textView)
    case .previousMatch: move(forward: false, in: textView)
    case .setSearchString: useSelection(of: textView)
    case .hideFindInterface: close()
    case .replace, .replaceAndFind: if target === textView { replaceCurrent() }
    case .replaceAll: if target === textView { replaceAll() }
    default: break
    }
  }

  func canPerformFind(_ action: NSTextFinder.Action, for textView: NSTextView) -> Bool {
    switch action {
    case .showFindInterface: return true
    case .showReplaceInterface, .replace, .replaceAndFind, .replaceAll: return textView.isEditable
    case .nextMatch, .previousMatch: return !query.isEmpty
    case .setSearchString: return textView.selectedRange().length > 0
    case .hideFindInterface: return isShown
    default: return false
    }
  }

  // MARK: showing and closing

  /// Opens the panel over the pane of `textView`, its search field with the keys and its text selected. ⌘F while it is
  /// open selects the search text again.
  func show(for textView: NSTextView, replace: Bool) {
    let moved = attach(to: textView)
    panel.canReplace = textView.isEditable
    if replace { panel.showsReplace = true }
    if !isShown || moved {
      panel.isHidden = false
      // a selection would be drawn over the marks: it goes while the panel is open, and comes back if nothing is found
      let selection = textView.selectedRange()
      anchor = selection.location
      selectionBefore = selection
      if selection.length > 0 { textView.setSelectedRange(NSRange(location: selection.location, length: 0)) }
    }
    panel.superview?.layoutSubtreeIfNeeded()
    window?.makeFirstResponder(panel.searchField)
    panel.searchField.currentEditor()?.selectAll(nil)
    if !query.isEmpty { search(select: false) }
  }

  /// Closes the panel: its marks go, and the keys go back to the text, with the match it was on selected (in vim, normal
  /// mode at the match's start, as after vim's own search).
  func close() {
    guard isShown else { return }
    // closed from the panel (Escape, its close button): the keys go back to the text, at the match. Closed while the
    // text has the keys (a click put them there, then the menu): the caret stays where the person put it.
    let fromPanel = window?.firstResponder === fieldEditor
    timer?.invalidate()
    generation += 1   // a search still running is not used: its result would select with the panel closed
    panel.isHidden = true
    unpaint()
    guard let target else { return }
    defer { selectionBefore = nil }
    guard fromPanel else { return }
    window?.makeFirstResponder(target)
    let vim = (target as? MarkdownTextView)?.hasVim == true
    if let range = currentRange {
      target.setSelectedRange(vim ? NSRange(location: range.location, length: 0) : range)
    } else if let before = selectionBefore, !vim, NSMaxRange(before) <= (target.textStorage?.length ?? 0) {
      target.setSelectedRange(before)
    }
  }

  /// The match the panel is on.
  var currentRange: NSRange? { current.flatMap { $0 < matches.count ? matches[$0] : nil } }

  /// The text searched from now on, and the panel over its pane. True when that is another text than before.
  @discardableResult
  private func attach(to textView: NSTextView) -> Bool {
    guard target !== textView else { return false }
    unpaint()
    observers.forEach(NotificationCenter.default.removeObserver(_:))
    observers = []
    target = textView
    stale = true
    generation += 1
    panel.canReplace = textView.isEditable   // the preview is not edited
    if let storage = textView.textStorage {
      observers.append(NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { [weak self] note in
        guard let storage = note.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else { return }
        let edited = storage.editedRange, delta = storage.changeInLength
        MainActor.assumeIsolated { self?.textEdited(edited, delta: delta) }
      })
    }
    if let clip = textView.enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.scrolled() }
      })
    }
    NSLayoutConstraint.deactivate(placement)
    guard let pane = pane(textView) else { placement = []; return true }
    // at the top right of the pane, just under the strip, 12 points in from its right edge
    let width = panel.widthAnchor.constraint(equalToConstant: FindPanel.width)
    width.priority = .defaultHigh
    placement = [
      panel.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -12),
      panel.topAnchor.constraint(equalTo: pane.topAnchor, constant: 6),
      panel.widthAnchor.constraint(lessThanOrEqualTo: pane.widthAnchor, constant: -24),
      width,
    ]
    NSLayoutConstraint.activate(placement)
    return true
  }

  /// The text the panel searched is shown no more (the view was switched): the panel closes.
  func paneHidden() {
    guard isShown, let target, target.isHiddenOrHasHiddenAncestor else { return }
    close()
  }

  // MARK: the fields

  func controlTextDidChange(_ notification: Notification) {
    guard (notification.object as? NSTextField) === panel.searchField else { return }
    query = panel.searchField.stringValue
    note = nil
    scheduleSearch(after: Self.searchDelay, select: true)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      if control === panel.replaceField { replaceCurrent() } else { move(forward: !fieldEditor.shiftHeld, in: target) }
      return true
    case #selector(NSResponder.cancelOperation(_:)):
      close()
      return true
    default:
      return false
    }
  }

  @objc func toggleReplace(_ sender: Any?) {
    panel.showsReplace.toggle()
    window?.makeFirstResponder(panel.showsReplace ? panel.replaceField : panel.searchField)
  }
  @objc func toggleCase(_ sender: Any?) { panel.matchCase.toggle(); note = nil; search(select: true) }
  @objc func toggleRegex(_ sender: Any?) { panel.usesRegex.toggle(); note = nil; search(select: true) }
  @objc func previous(_ sender: Any?) { move(forward: false, in: target) }
  @objc func next(_ sender: Any?) { move(forward: true, in: target) }
  @objc func closeAction(_ sender: Any?) { close() }
  @objc func replaceAction(_ sender: Any?) { replaceCurrent() }
  @objc func replaceAllAction(_ sender: Any?) { replaceAll() }

  /// ⌘E: the selected text is what is looked for.
  private func useSelection(of textView: NSTextView) {
    let range = textView.selectedRange()
    guard range.length > 0 else { return }
    attach(to: textView)
    let selected = (textView.string as NSString).substring(with: range)
    query = panel.usesRegex ? NSRegularExpression.escapedPattern(for: selected) : selected
    panel.searchField.stringValue = query
    anchor = range.location
    note = nil
    search(select: false)
  }

  // MARK: searching

  /// The pattern for what is typed, or nil when it cannot be read as a regular expression.
  private var pattern: (String, NSRegularExpression.Options)? {
    Self.pattern(for: query, matchCase: panel.matchCase, usesRegex: panel.usesRegex)
  }

  /// The pattern a search is made with: the text itself, or a regular expression whose ^ and $ are a line's ends; nil
  /// when it cannot be read as one. The search in the folder (FolderSearch.swift) matches by the same rules.
  nonisolated static func pattern(for query: String, matchCase: Bool, usesRegex: Bool) -> (String, NSRegularExpression.Options)? {
    let options: NSRegularExpression.Options = matchCase ? [] : [.caseInsensitive]
    guard usesRegex else { return (NSRegularExpression.escapedPattern(for: query), options) }
    guard (try? NSRegularExpression(pattern: query, options: options)) != nil else { return nil }
    return (query, options.union(.anchorsMatchLines))
  }

  /// How the matches are looked for: the text around the part searched is seen by the pattern (a line's start, a
  /// word's edge), and its ends are not taken for the text's.
  nonisolated static let matching: NSRegularExpression.MatchingOptions = [.withTransparentBounds, .withoutAnchoringBounds]

  /// The search in the folder chose a match of `query` in `textView` (FolderSearchView): the panel opens over it with
  /// the same search and options, that match its current one, so that Find Next and Find Previous go on from there. The
  /// keys go to the text, with the match selected and scrolled into sight (to the middle in Typewriter Mode).
  func showMatch(of query: String, matchCase: Bool, usesRegex: Bool, at range: NSRange, in textView: NSTextView) {
    attach(to: textView)
    panel.canReplace = textView.isEditable
    panel.matchCase = matchCase
    panel.usesRegex = usesRegex
    self.query = query
    panel.searchField.stringValue = query
    note = nil
    panel.isHidden = false
    anchor = range.location
    selectionBefore = nil
    // the panel's own match before this one is not where it goes on from
    matches = []
    current = nil
    panel.superview?.layoutSubtreeIfNeeded()
    search(select: false)
    window?.makeFirstResponder(textView)
    let vim = (textView as? MarkdownTextView)?.hasVim == true
    if let range = currentRange {
      textView.setSelectedRange(vim ? NSRange(location: range.location, length: 0) : range)
      reveal(range)
    }
  }

  /// The matches of `pattern` in `text`, empty ones left out, at most `limit` of them: the first ones from `start`, or,
  /// with `end`, the last ones before it. Off the main thread, or on it for a window moved by Find Next.
  nonisolated static func findAll(in text: String, pattern: String, options: NSRegularExpression.Options, limit: Int,
                                  from start: Int = 0, upTo end: Int? = nil) -> FindResult {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return FindResult() }
    let length = (text as NSString).length
    let lo = min(max(0, start), length), hi = min(max(lo, end ?? length), length)
    // the text around the part searched is seen by the pattern (a line's start, a word's edge), and its ends are not
    // taken for the text's
    let bounds: NSRegularExpression.MatchingOptions = [.withTransparentBounds, .withoutAnchoringBounds]
    func any(_ range: NSRange) -> Bool {
      range.length > 0 && regex.firstMatch(in: text, options: bounds, range: range).map { $0.range.length > 0 } == true
    }
    var result = FindResult()
    if end == nil {
      regex.enumerateMatches(in: text, options: bounds, range: NSRange(location: lo, length: hi - lo)) { match, _, stop in
        guard let range = match?.range, range.length > 0 else { return }
        if result.ranges.count == limit { result.moreAfter = true; stop.pointee = true; return }
        result.ranges.append(range)
      }
      result.moreBefore = any(NSRange(location: 0, length: lo))
    } else {
      var all: [NSRange] = []
      regex.enumerateMatches(in: text, options: bounds, range: NSRange(location: lo, length: hi - lo)) { match, _, _ in
        if let range = match?.range, range.length > 0 { all.append(range) }
      }
      result.ranges = Array(all.suffix(limit))
      result.moreBefore = all.count > limit || any(NSRange(location: 0, length: lo))
      result.moreAfter = any(NSRange(location: hi, length: length - hi))
    }
    return result
  }

  /// The matches from `start`, or the last ones before `end`, searched now in the text as it is.
  private func window(from start: Int = 0, upTo end: Int? = nil) -> FindResult? {
    guard let target, let (pattern, options) = pattern else { return nil }
    return Self.findAll(in: target.string, pattern: pattern, options: options, limit: Self.limit, from: start, upTo: end)
  }

  private func adopt(_ result: FindResult) {
    matches = result.ranges
    moreBefore = result.moreBefore
    moreAfter = result.moreAfter
  }

  /// The first match at or after `location`, the window moved there when it is past the matches kept; round to the very
  /// first when there is none after it.
  private func firstMatch(atOrAfter location: Int) -> Int {
    if let index = matches.firstIndex(where: { $0.location >= location }) { return index }
    if moreAfter, let found = window(from: location), !found.ranges.isEmpty { adopt(found); return 0 }
    if moreBefore, let found = window(from: 0), !found.ranges.isEmpty { adopt(found) }
    return 0
  }

  private func scheduleSearch(after delay: TimeInterval, select: Bool) {
    timer?.invalidate()
    let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.search(select: select, inBackground: true) }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// Searches the text again. `select`: the first match from where the search started is selected and shown, as when
  /// typing in the search field; otherwise the match the panel was on stays the one it is on.
  private func search(select: Bool, inBackground: Bool = false) {
    timer?.invalidate()
    timer = nil
    generation += 1
    guard let target else { return }
    invalid = false
    guard !query.isEmpty else { finish(FindResult(), select: false); return }
    guard let (pattern, options) = pattern else {
      invalid = true
      finish(FindResult(), select: false)
      return
    }
    let started = ProcessInfo.processInfo.systemUptime
    searchStarted = started
    // a copy of the text as it is now, which the search reads off the main thread while the text goes on changing
    let text = (target.textStorage?.mutableString.copy() as? NSString ?? "") as String, limit = Self.limit
    lastSearchCost.start = ProcessInfo.processInfo.systemUptime - started
    guard inBackground else {
      finish(Self.findAll(in: text, pattern: pattern, options: options, limit: limit), select: select)
      return
    }
    let generation = generation, edits = edits
    Task.detached(priority: .userInitiated) { [weak self] in
      let found = FindController.findAll(in: text, pattern: pattern, options: options, limit: limit)
      await self?.finish(found, select: select, generation: generation, edits: edits)
    }
  }

  /// Takes in what a search found. A result from off the main thread is dropped when another search was asked for
  /// since, when the panel closed, or when the text changed after the copy it read: its places would be wrong.
  private func finish(_ found: FindResult, select: Bool, generation: Int? = nil, edits: Int? = nil) {
    if let generation, generation != self.generation { return }
    if let edits, edits != self.edits { return }
    if generation != nil, !isShown { return }
    let started = ProcessInfo.processInfo.systemUptime
    defer {
      let now = ProcessInfo.processInfo.systemUptime
      lastSearchCost.finish = now - started
      lastSearchCost.total = now - searchStarted
    }
    let before = current.flatMap { $0 < matches.count ? matches[$0] : nil }
    adopt(found)
    stale = false
    if matches.isEmpty {
      current = nil
    } else if select {
      current = firstMatch(atOrAfter: anchor)
    } else {
      current = firstMatch(atOrAfter: before?.location ?? anchor)
    }
    if select, let current { show(current) }
    paint()
    updateCount()
  }

  /// The matches as they are now, searched again at once when the text or the search changed since.
  private func freshen() {
    if stale || timer != nil { search(select: false) }
  }

  /// Find Next and Find Previous: from the match the panel is on, or from the selection; the panel need not be open.
  private func move(forward: Bool, in textView: NSTextView?) {
    guard let textView, !query.isEmpty else { return }
    attach(to: textView)
    freshen()
    guard !matches.isEmpty else { updateCount(); return }
    let selection = textView.selectedRange()
    let from = current.flatMap { $0 < matches.count && (isShown || matches[$0] == selection) ? $0 : nil }
    var index: Int
    if forward {
      let next = from.map { $0 + 1 } ?? matches.firstIndex { $0.location > selection.location }
      if let next, next < matches.count {
        index = next
      } else {
        // past the matches kept: on from there, or round to the very first
        index = firstMatch(atOrAfter: (from.map { matches[$0].location } ?? selection.location) + 1)
      }
    } else {
      let previous = from.map { $0 - 1 } ?? matches.lastIndex { $0.location < selection.location }
      if let previous, previous >= 0 {
        index = previous
      } else {
        let upTo = from.map { matches[$0].location } ?? selection.location
        // before the matches kept: back from there, or round to the very last
        if moreBefore, let found = window(upTo: upTo), !found.ranges.isEmpty {
          adopt(found)
        } else if moreAfter, let found = window(upTo: target?.textStorage?.length ?? 0), !found.ranges.isEmpty {
          adopt(found)
        }
        index = matches.count - 1
      }
    }
    current = index
    note = nil
    show(index)
    paint()
    updateCount()
  }

  /// Scrolls a match into sight, clear of the panel. With the panel open it is shown by its mark alone, the selection
  /// left where it was until the panel closes (a selection drawn over the mark would hide it, and would put vim in
  /// visual mode); with the panel closed (Find Next from the menu) it is selected, as in every Mac app.
  private func show(_ index: Int) {
    guard let target, index < matches.count, NSMaxRange(matches[index]) <= (target.textStorage?.length ?? 0) else { return }
    let range = matches[index]
    if !isShown { target.setSelectedRange(range) }
    reveal(range)
  }

  // MARK: replacing

  /// The text that replaces the match at `range`: the replace field's, with $1 and the like filled in for a regular
  /// expression. Nil when the match is not one any more.
  private func replacement(at range: NSRange, in text: String) -> String? {
    let template = panel.replaceField.stringValue
    guard let (pattern, options) = pattern, let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
    let string = text as NSString
    guard NSMaxRange(range) <= string.length else { return nil }
    // the text at the place is still a match, whether the search is a pattern or plain text
    let match = regex.firstMatch(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds],
                                 range: NSRange(location: range.location, length: string.length - range.location))
    guard let match, match.range == range else { return nil }
    return panel.usesRegex ? regex.replacementString(for: match, in: text, offset: 0, template: template) : template
  }

  /// Replace: the match the panel is on, then on to the next. One step of undo.
  func replaceCurrent() {
    guard let target, target.isEditable, !query.isEmpty else { return }
    freshen()
    guard let current, current < matches.count else { updateCount(); return }
    let range = matches[current]
    guard let replacement = replacement(at: range, in: target.string) else { search(select: false); return }
    apply([range], [replacement], in: target)
    anchor = range.location + (replacement as NSString).length
    search(select: true)
  }

  /// Replace All: every match, all of them one step of undo.
  func replaceAll() {
    guard let target, target.isEditable, !query.isEmpty, let (pattern, options) = pattern,
          let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
    let text = target.string
    let template = panel.replaceField.stringValue
    var ranges: [NSRange] = [], strings: [String] = []
    regex.enumerateMatches(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds],
                           range: NSRange(location: 0, length: (text as NSString).length)) { match, _, _ in
      guard let match, match.range.length > 0 else { return }
      ranges.append(match.range)
      strings.append(panel.usesRegex ? regex.replacementString(for: match, in: text, offset: 0, template: template) : template)
    }
    guard !ranges.isEmpty else { return }
    apply(ranges, strings, in: target)
    search(select: false)
    note = ranges.count == 1 ? "1 replaced" : "\(ranges.count.formatted()) replaced"
    updateCount()
  }

  /// Changes the text as typing does: asked for first, then made, then told, so that the editor styles the lines again,
  /// counts the words, checks the spelling, marks the text unsaved and saves it. All of it is one step of undo.
  private func apply(_ ranges: [NSRange], _ strings: [String], in textView: NSTextView) {
    guard let storage = textView.textStorage,
          textView.shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: strings) else { return }
    applying = true
    defer { applying = false }
    unpaint()
    storage.beginEditing()
    for (range, string) in zip(ranges, strings).reversed() { storage.replaceCharacters(in: range, with: string) }
    storage.endEditing()
    textView.didChangeText()
  }

  // MARK: after a change to the text

  /// Called for every change to the characters, while a key is typed: only remembers that the matches are old, and
  /// searches again once the typing pauses.
  private func textEdited(_ edited: NSRange, delta: Int) {
    if var shown = painted {
      // the marks move with the text: where they are now
      let oldEnd = edited.location + edited.length - delta
      if shown.location >= oldEnd {
        shown.location += delta
      } else if NSMaxRange(shown) > edited.location {
        let end = max(NSMaxRange(shown) + delta, NSMaxRange(edited))
        shown.location = min(shown.location, edited.location)
        shown.length = max(0, end - shown.location)
      }
      painted = shown
    }
    stale = true
    edits += 1
    generation += 1   // a search running now read the text before this change
    guard !applying, isShown, !query.isEmpty else { return }
    note = nil
    scheduleSearch(after: Self.editDelay, select: false)
  }

  // MARK: the count

  private func updateCount() {
    panel.isInvalid = invalid
    let text: String
    if invalid { text = "Invalid pattern" }
    else if let note { text = note }
    else if query.isEmpty { text = "" }
    else if matches.isEmpty { text = "No results" }
    // past the limit, after the window was moved on: where it is among them all is not known
    else if moreBefore { text = "\(Self.limit.formatted())+" }
    else { text = "\((current ?? 0) + 1) of \(matches.count.formatted())\(moreAfter ? "+" : "")" }
    panel.countLabel.stringValue = text
    panel.countLabel.isHidden = text.isEmpty
  }

  /// What the count says, for the tests.
  var countText: String { panel.countLabel.isHidden ? "" : panel.countLabel.stringValue }

  // MARK: the marks

  /// Every match in the accent colour, faint, and the one the panel is on solid, its letters in the colour that reads on
  /// it. Only those within a screen of what is shown: a mark costs a little, and thousands of them a second. The marks
  /// are a temporary attribute of their own, which the layout manager draws (drawFindMarks).
  private func paint() {
    unpaint()
    guard isShown, let target, let layout = target.layoutManager, let palette, !matches.isEmpty else { return }
    let span = shownCharacters(screens: 1)
    painted = span
    let length = target.textStorage?.length ?? 0
    var lo = 0, hi = matches.count
    while lo < hi { let mid = (lo + hi) / 2; if NSMaxRange(matches[mid]) <= span.location { lo = mid + 1 } else { hi = mid } }
    let soft = palette.accent.withAlphaComponent(0.28)
    var index = lo
    while index < matches.count, matches[index].location <= NSMaxRange(span) {
      let range = matches[index]
      if NSMaxRange(range) <= length {
        if index == current {
          layout.addTemporaryAttribute(.writeMDFindMark, value: palette.accent, forCharacterRange: range)
          layout.addTemporaryAttribute(.foregroundColor, value: palette.accentForeground, forCharacterRange: range)
        } else {
          layout.addTemporaryAttribute(.writeMDFindMark, value: soft, forCharacterRange: range)
        }
        layout.invalidateDisplay(forCharacterRange: range)
      }
      index += 1
    }
  }

  private func unpaint() {
    guard let shown = painted else { return }
    painted = nil
    guard let target, let layout = target.layoutManager else { return }
    let range = NSIntersectionRange(shown, NSRange(location: 0, length: target.textStorage?.length ?? 0))
    if range.length > 0 {
      layout.removeTemporaryAttribute(.writeMDFindMark, forCharacterRange: range)
      layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
      layout.invalidateDisplay(forCharacterRange: range)
    }
    // the block cursor's letter is a mark of the same kind: put back
    (target as? MarkdownTextView)?.blockCursorDidChange()
  }

  /// Scrolled: marked again when what is shown goes past what was marked.
  private func scrolled() {
    guard isShown, !matches.isEmpty else { return }
    let seen = shownCharacters(screens: 0)
    if let shown = painted, seen.location >= shown.location, NSMaxRange(seen) <= NSMaxRange(shown) { return }
    paint()
  }

  /// The characters on screen, and on `screens` screens above and below.
  private func shownCharacters(screens: CGFloat) -> NSRange {
    guard let target, let layout = target.layoutManager, let container = target.textContainer else { return NSRange() }
    let visible = target.visibleRect, origin = target.textContainerOrigin
    let rect = NSRect(x: 0, y: max(0, visible.minY - screens * visible.height - origin.y), width: container.size.width,
                      height: visible.height * (1 + 2 * screens))
    let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
    return layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
  }

  // MARK: scrolling

  /// How far down from the top of the text's scroll view the panel reaches, and a little room under it.
  private var panelClearance: CGFloat {
    guard isShown, let scroll = target?.enclosingScrollView, panel.superview != nil else { return 0 }
    let panelBox = panel.convert(panel.bounds, to: nil), scrollBox = scroll.convert(scroll.bounds, to: nil)
    return max(0, scrollBox.maxY - panelBox.minY) + 8
  }

  /// Scrolls `range` into sight, below the panel and not at the very foot of the pane. Its place is asked for again after
  /// each scroll: the editor guesses the height of what it has not laid out yet.
  func reveal(_ range: NSRange) {
    // in Typewriter Mode the match's line goes to the middle, where the caret's line is kept
    if let editor = target as? MarkdownTextView, editor.typewriterMode {
      editor.centerLine(at: range.location, animated: true, clearance: panelClearance)
      return
    }
    guard let target, let scroll = target.enclosingScrollView, let layout = target.layoutManager,
          let container = target.textContainer else { return }
    let clearance = panelClearance
    for _ in 0..<4 {
      layout.ensureLayout(forCharacterRange: range)
      let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
        .offsetBy(dx: target.textContainerOrigin.x, dy: target.textContainerOrigin.y)
      let visible = scroll.documentVisibleRect
      if box.minY >= visible.minY + clearance, box.maxY <= visible.maxY - 24 { break }
      let room = max(0, visible.height - clearance)
      let wanted = box.minY - clearance - (room * 0.3).rounded()
      let y = min(max(0, wanted), max(0, target.frame.height - visible.height))
      scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: y))
      scroll.reflectScrolledClipView(scroll.contentView)
      layout.ensureLayout(forBoundingRect: scroll.documentVisibleRect.offsetBy(dx: -target.textContainerOrigin.x, dy: -target.textContainerOrigin.y), in: container)
    }
  }

  // MARK: for the tests

  /// The background mark at a place in the searched text, if any.
  func markForTests(at index: Int) -> NSColor? {
    target?.layoutManager?.temporaryAttribute(.writeMDFindMark, atCharacterIndex: index, effectiveRange: nil) as? NSColor
  }

  /// Starts a search off the main thread now, as the pause after typing does, for the tests that change the text while
  /// it runs.
  func startBackgroundSearchForTests(select: Bool) { search(select: select, inBackground: true) }

  func tearDown() {
    timer?.invalidate()
    observers.forEach(NotificationCenter.default.removeObserver(_:))
    observers = []
  }
}
