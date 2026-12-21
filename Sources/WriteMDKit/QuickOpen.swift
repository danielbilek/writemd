/* Quick Open (File > Quick Open..., ⇧⌘O): a palette over the window in front, in the profile's colours, centred near
   the top: a search field over a list of the recent files and of the Markdown and text files around the document in
   front (its folder, and the window's open folder or the folders just above), read off the main thread as it opens
   (QuickOpenFiles.swift). A file open in a window already is marked "open", and choosing it brings that window or tab
   to the front. Typing filters the list; Up and Down
   move, Return opens the file as ⌘O does, ⌘Return in a window of its own, Escape or a click outside closes the palette
   and gives the keys back to the text. One palette for the app, put in whichever window is in front. */
import AppKit

/// The palette's search field: a class of its own, so that the window gives it the palette's field editor.
final class QuickOpenSearchField: NSTextField {}

/// The list: a click on a line is told, and the keys stay with the field.
final class QuickOpenTableView: NSTableView {
  var onClick: ((Int) -> Void)?

  override var acceptsFirstResponder: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// A click anywhere in the list is the list's, not the label's under it.
  override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) && !isHidden ? self : nil }

  override func mouseDown(with event: NSEvent) {
    let row = row(at: convert(event.locationInWindow, from: nil))
    if row >= 0 { onClick?(row) }
  }
}

/// A line's look: the file the highlight is on has a faint background of the accent colour, with round corners.
final class QuickOpenRowView: NSTableRowView {
  /// The file the highlight is on; VoiceOver says it is the selected one.
  var current = false {
    didSet {
      guard current != oldValue else { return }
      needsDisplay = true
      setAccessibilitySelected(current)
    }
  }
  var fill: NSColor = .clear { didSet { needsDisplay = true } }

  override func drawBackground(in dirtyRect: NSRect) {
    guard current else { return }
    fill.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
  }
  override func drawSelection(in dirtyRect: NSRect) {}
}

/// A line: a file's name with the letters the query found marked, a small "open" when a window shows it already, and
/// its folder muted at the right; or a group's name, small and spaced out.
final class QuickOpenCellView: NSTableCellView {
  static let font = NSFont.systemFont(ofSize: 13), matchedFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
  static let folderFont = NSFont.systemFont(ofSize: 11), captionFont = NSFont.systemFont(ofSize: 10, weight: .semibold)

  let title = NSTextField(labelWithString: "")
  let folder = NSTextField(labelWithString: "")
  let caption = NSTextField(labelWithString: "")
  /// "open", after the name of a file a window shows already.
  /// Whether "open" is drawn after the name: a file a window shows already. It is drawn, not a view of its own, as
  /// the list is laid out again at each letter typed.
  private(set) var marksOpen = false
  private var markColor: NSColor = .tertiaryLabelColor
  /// Between the name and the folder: wider on a line marked open, for the mark.
  private var nameGap: NSLayoutConstraint!
  private static let markText = "open"
  private static var markWidth: CGFloat { (markText as NSString).size(withAttributes: [.font: captionFont]).width }

  init() {
    super.init(frame: .zero)
    title.font = Self.font
    // the name gives way last: a long folder path loses its start, and takes at most half of the line
    title.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
    folder.font = Self.folderFont
    folder.alignment = .right
    folder.lineBreakMode = .byTruncatingHead
    folder.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
    folder.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    let half = folder.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.5)
    half.priority = .defaultHigh
    caption.font = Self.captionFont
    for label in [title, folder, caption] {
      label.maximumNumberOfLines = 1
      label.cell?.wraps = false
      label.translatesAutoresizingMaskIntoConstraints = false
      addSubview(label)
    }
    title.lineBreakMode = .byTruncatingMiddle
    nameGap = title.trailingAnchor.constraint(equalTo: folder.leadingAnchor, constant: -8)
    NSLayoutConstraint.activate([
      title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      nameGap,
      title.centerYAnchor.constraint(equalTo: centerYAnchor),
      folder.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      folder.centerYAnchor.constraint(equalTo: centerYAnchor),
      caption.leadingAnchor.constraint(equalTo: title.leadingAnchor),
      caption.centerYAnchor.constraint(equalTo: centerYAnchor),
      half,
    ])
  }
  required init?(coder: NSCoder) { fatalError() }

  func show(_ row: QuickOpenRow, isCurrent: Bool, isOpen: Bool = false, palette: Palette) {
    // set only when it changes: each change lays the line out again, and the list is made again at each letter
    let shown = isOpen && row.file != nil
    if marksOpen != shown {
      marksOpen = shown
      nameGap.constant = shown ? -(14 + Self.markWidth) : -8
      needsDisplay = true
    }
    if markColor != palette.textMuted {
      markColor = palette.textMuted
      if shown { needsDisplay = true }
    }
    switch row {
    case .group(let name):
      setAccessibilityValue(nil)
      title.stringValue = ""
      folder.stringValue = ""
      title.isHidden = true
      folder.isHidden = true
      caption.isHidden = false
      caption.attributedStringValue = NSAttributedString(string: name.uppercased(), attributes: [
        .font: Self.captionFont, .foregroundColor: palette.textMuted, .kern: 0.7])
      textField = caption
      toolTip = nil
      setAccessibilityLabel(name)
    case .file(let file, let marked):
      title.isHidden = false
      folder.isHidden = false
      caption.isHidden = true
      title.attributedStringValue = Self.name(file, marked: marked, isCurrent: isCurrent, palette: palette)
      folder.stringValue = file.folder
      folder.textColor = palette.textMuted
      textField = title
      toolTip = file.path
      setAccessibilityLabel(file.name + ", " + file.folder)
      // VoiceOver says it after the name and folder
      setAccessibilityValue(shown ? "open" : nil)
    }
    for label in [title, caption] { label.setAccessibilityLabel(accessibilityLabel()) }
  }

  /// "open", small and muted, just before the folder, on the name's line.
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard marksOpen, !folder.isHidden else { return }
    let attributes: [NSAttributedString.Key: Any] = [.font: Self.captionFont, .foregroundColor: markColor]
    let size = (Self.markText as NSString).size(withAttributes: attributes)
    let x = folder.frame.minX - 8 - size.width
    // centred on the line, as the folder is
    let y = folder.frame.midY - size.height / 2
    (Self.markText as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
  }

  /// The name as drawn: the letters the query found heavier, in the accent colour, or in the text's colour on the line
  /// the highlight is on.
  static func name(_ file: QuickOpenFile, marked: [Int], isCurrent: Bool, palette: Palette) -> NSAttributedString {
    let oneLine = NSMutableParagraphStyle()
    oneLine.lineBreakMode = .byTruncatingMiddle
    let text = NSMutableAttributedString(string: file.name, attributes: [
      .font: font, .foregroundColor: isCurrent ? palette.text : palette.textSecondary, .paragraphStyle: oneLine])
    // where each character of the name starts, in the units an attributed string counts
    let length = (file.name as NSString).length
    var starts: [Int] = []
    var at = 0
    for character in file.name {
      starts.append(at)
      at += character.utf16.count
    }
    let marks = [NSAttributedString.Key: Any](dictionaryLiteral: (.font, matchedFont), (.foregroundColor, isCurrent ? palette.text : palette.accent))
    // the marked characters, each run of neighbours together
    var run: [Int] = []
    func end(_ run: [Int]) {
      if let first = run.first, let last = run.last, last < starts.count {
        let location = starts[first], finish = last + 1 < starts.count ? starts[last + 1] : length
        text.addAttributes(marks, range: NSRange(location: location, length: finish - location))
      }
    }
    for index in Set(marked).sorted() {
      if let last = run.last, index == last + 1 {
        run.append(index)
      } else {
        end(run)
        run = [index]
      }
    }
    end(run)
    return text
  }
}

/// The palette: a rounded surface with a border and a shadow, the field over the list.
final class QuickOpenPanel: NSView {
  static let width: CGFloat = 420, padding: CGFloat = 8, fieldHeight: CGFloat = 30, rowHeight: CGFloat = 26
  /// The list is at most eleven lines tall; a window too short for that makes it shorter.
  static let maximumListHeight = 11 * rowHeight
  static let fieldFont = NSFont.systemFont(ofSize: 13)
  /// What the field says while it is empty. Kept here: once the field has its placeholder as attributes, it no longer
  /// tells the placeholder's text itself, and a second look must not blank it.
  static let placeholder = "Open a file"

  let searchField = QuickOpenSearchField(frame: .zero)
  let table = QuickOpenTableView()
  let empty = NSTextField(labelWithString: "")
  let scrollView = NSScrollView()
  private let body = NSView()
  private let glass = NSVisualEffectView()
  private let tint = ColorView()
  private let fieldBox = NSView()
  private var listHeight: NSLayoutConstraint!

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.shadowColor = NSColor.black.cgColor
    layer?.shadowRadius = 20
    layer?.shadowOffset = NSSize(width: 0, height: -14)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Quick Open")

    body.wantsLayer = true
    body.layer?.cornerRadius = 11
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

    searchField.placeholderString = Self.placeholder
    searchField.isBordered = false
    searchField.drawsBackground = false
    searchField.focusRingType = .none
    searchField.font = Self.fieldFont
    searchField.usesSingleLineMode = true
    searchField.cell?.isScrollable = true
    searchField.cell?.wraps = false
    searchField.setAccessibilityLabel("Search files")
    fieldBox.wantsLayer = true
    fieldBox.layer?.cornerRadius = 7
    fieldBox.layer?.cornerCurve = .continuous
    searchField.translatesAutoresizingMaskIntoConstraints = false
    fieldBox.addSubview(searchField)

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.headerView = nil
    table.style = .plain
    table.rowHeight = Self.rowHeight
    table.intercellSpacing = .zero
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .none
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.focusRingType = .none
    table.setAccessibilityLabel("Files")
    table.setAccessibilityRoleDescription("list of files")
    scrollView.documentView = table
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.scrollerStyle = .overlay
    scrollView.autohidesScrollers = true
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentView.drawsBackground = false
    empty.font = NSFont.systemFont(ofSize: 12)

    for view in [fieldBox, scrollView, empty] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      body.addSubview(view)
    }
    NSLayoutConstraint.activate([
      body.leadingAnchor.constraint(equalTo: leadingAnchor), body.trailingAnchor.constraint(equalTo: trailingAnchor),
      body.topAnchor.constraint(equalTo: topAnchor), body.bottomAnchor.constraint(equalTo: bottomAnchor),
      glass.leadingAnchor.constraint(equalTo: body.leadingAnchor), glass.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      glass.topAnchor.constraint(equalTo: body.topAnchor), glass.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      tint.leadingAnchor.constraint(equalTo: body.leadingAnchor), tint.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      tint.topAnchor.constraint(equalTo: body.topAnchor), tint.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      fieldBox.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: Self.padding),
      fieldBox.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -Self.padding),
      fieldBox.topAnchor.constraint(equalTo: body.topAnchor, constant: Self.padding),
      fieldBox.heightAnchor.constraint(equalToConstant: Self.fieldHeight),
      searchField.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 10),
      searchField.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -10),
      searchField.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor),
      scrollView.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: fieldBox.bottomAnchor, constant: 6),
      scrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -Self.padding),
      scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.rowHeight),
      empty.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 10),
      empty.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
    ])
    listHeight = scrollView.heightAnchor.constraint(equalToConstant: Self.rowHeight)
    listHeight.priority = .defaultHigh
    listHeight.isActive = true
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The profile's colours: its background, see-through and over glass when the profile is, its text and its accent.
  func apply(_ palette: Palette, seeThrough: Bool) {
    appearance = NSAppearance(named: palette.darkBackground ? .darkAqua : .aqua)
    glass.isHidden = !seeThrough
    tint.color = palette.bgGlassStrong.withAlphaComponent(seeThrough ? 0.9 : 0.97)
    body.layer?.borderColor = palette.borderStrong.cgColor
    layer?.shadowOpacity = palette.darkBackground ? 0.5 : 0.2
    fieldBox.layer?.backgroundColor = palette.text.withAlphaComponent(palette.darkBackground ? 0.07 : 0.06).cgColor
    searchField.textColor = palette.text
    searchField.placeholderAttributedString = NSAttributedString(string: Self.placeholder, attributes: [
      .foregroundColor: palette.textMuted, .font: Self.fieldFont])
    empty.textColor = palette.textMuted
  }

  /// How many lines the list has, and what it says when it has none: nothing (`nil`) while the files are still being
  /// read, the field alone over one line's room.
  func show(lines: Int, saying words: String?) {
    empty.stringValue = words ?? ""
    empty.isHidden = words == nil
    let height = lines > 0 ? min(CGFloat(lines) * Self.rowHeight, Self.maximumListHeight) : Self.rowHeight
    if listHeight.constant != height { listHeight.constant = height }
  }
}

/// The field editor of the palette's field: the keys that move and open go to the palette, and the Find menu's items
/// are not its while it has the keys.
final class QuickOpenFieldEditor: NSTextView {
  weak var quickOpen: QuickOpenController?

  override func keyDown(with event: NSEvent) {
    // a word still being chosen in an input method has the keys: Return commits it, Escape drops it
    guard !hasMarkedText() else {
      super.keyDown(with: event)
      return
    }
    switch event.keyCode {
    case 126: quickOpen?.move(-1)   // Up
    case 125: quickOpen?.move(1)    // Down
    case 36, 76: quickOpen?.openHighlighted(inNewWindow: event.modifierFlags.contains(.command))   // Return, Enter
    case 53: quickOpen?.close()     // Escape
    default: super.keyDown(with: event)
    }
  }

  override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(NSResponder.performTextFinderAction(_:)) || item.action == #selector(NSResponder.centerSelectionInVisibleArea(_:)) {
      return false
    }
    return super.validateUserInterfaceItem(item)
  }

  /// Text an input method shows before it is chosen is in the field too: the list is filtered by it as by typed text.
  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    quickOpen?.typed()
  }
}

/// Reads folders on a queue of its own, and hands what was found to the main thread.
nonisolated final class QuickOpenReader: @unchecked Sendable {
  /// A reading asked for. One asked for before its turn comes is cancelled, and never starts: the palette was opened
  /// again since, and waits for that one.
  final class Reading: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
      lock.lock()
      cancelled = true
      lock.unlock()
    }

    fileprivate func unlessCancelled(_ work: () -> Void) {
      lock.lock()
      let skip = cancelled
      lock.unlock()
      if !skip { work() }
    }
  }

  private static let queue = DispatchQueue(label: "app.writemd.quick-open", qos: .userInitiated)

  static func read(_ reading: Reading, scope: QuickOpenScope?, recent: [RecentFile], done: @escaping @MainActor (QuickOpenReading) -> Void) {
    queue.async {
      reading.unlessCancelled {
        let found = QuickOpenFiles.read(scope: scope, recent: recent)
        DispatchQueue.main.async { MainActor.assumeIsolated { done(found) } }
      }
    }
  }
}

/// The palette, what it lists, and its keys. `openFile` opens a file as WriteMDApp.open(path:from:visibly:how:) does:
/// in a tab of the window in front, or in a window of its own with ⌘Return.
final class QuickOpenController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
  /// The palette's top is this far under the strip at the top of the window.
  static let topSpacing: CGFloat = 22
  /// Between the palette's foot and the window's: the status bar, and a little more.
  static let bottomSpacing: CGFloat = 48

  let panel = QuickOpenPanel(frame: .zero)
  let fieldEditor = QuickOpenFieldEditor(frame: .zero)
  /// The lines of the list as it is now.
  private(set) var rows: [QuickOpenRow] = []
  /// The line the highlight is on; nil while there is no file to open.
  private(set) var current: Int?
  /// The last reading, shown at once the next time the palette opens over a document in the same folder.
  private(set) var reading: QuickOpenReading?
  /// How many readings were taken since the app started; for the tests.
  private(set) var reads = 0
  /// The reading waited for now, if any.
  private var pending: QuickOpenReader.Reading?

  private var fileRows: [Int] = []
  /// The person moved the highlight with Up or Down: a list made again keeps it on the file they chose.
  private var highlightMoved = false
  private var isReading = false
  private var generation = 0
  private var palette: Palette?
  private weak var window: NSWindow?
  private weak var controller: DocumentWindowController?
  private var placement: [NSLayoutConstraint] = []
  private var observers: [NSObjectProtocol] = []
  private var clickMonitor: Any?
  private let store: SettingsStore
  private let openFile: (String, WriteMDApp.Opening, DocumentWindowController?, Bool) -> DocumentWindowController?
  /// The files open in a window now, each by its path as given and with links followed: each is marked "open".
  /// Asked once each time the palette opens.
  var openPaths: () -> Set<String> = { [] }
  /// The same, as they were when the list was last made.
  private var open: Set<String> = []

  init(store: SettingsStore, openFile: @escaping (String, WriteMDApp.Opening, DocumentWindowController?, Bool) -> DocumentWindowController?) {
    self.store = store
    self.openFile = openFile
    super.init()
    fieldEditor.isFieldEditor = true
    // a field to look something up by: what is typed is what is looked for, with no smart quotes or dashes put in
    // its place, no replacement, and no spelling check
    fieldEditor.isAutomaticQuoteSubstitutionEnabled = false
    fieldEditor.isAutomaticDashSubstitutionEnabled = false
    fieldEditor.isAutomaticTextReplacementEnabled = false
    fieldEditor.isAutomaticSpellingCorrectionEnabled = false
    fieldEditor.isAutomaticLinkDetectionEnabled = false
    fieldEditor.isGrammarCheckingEnabled = false
    fieldEditor.isContinuousSpellCheckingEnabled = false
    fieldEditor.quickOpen = self
    panel.isHidden = true
    panel.translatesAutoresizingMaskIntoConstraints = false
    panel.table.dataSource = self
    panel.table.delegate = self
    // a click on a line opens the file, as Return does
    panel.table.onClick = { [weak self] row in self?.open(row: row, inNewWindow: false) }
    panel.searchField.delegate = self
  }

  var isShown: Bool { !panel.isHidden && panel.superview != nil }
  /// What is typed in the field.
  var query: String { panel.searchField.stringValue }

  /// The field editor for `field`, when it is the palette's; nil for any other field.
  func fieldEditor(for field: NSView) -> NSTextView? { field === panel.searchField ? fieldEditor : nil }

  // MARK: showing and closing

  /// Opens the palette over `controller`'s window, its field empty and with the keys. The files are read again as it
  /// opens; what the last reading of this folder found is shown until that is back.
  func show(in controller: DocumentWindowController) {
    attach(to: controller)
    panel.isHidden = false
    panel.searchField.stringValue = ""
    highlightMoved = false
    readAgain()
    refresh(keeping: nil)
    panel.superview?.layoutSubtreeIfNeeded()
    window?.makeFirstResponder(panel.searchField)
    if clickMonitor == nil { watchClicks() }
  }

  /// Closes the palette and gives the keys back to the text.
  func close() {
    guard isShown else { return }
    panel.isHidden = true
    rows = []
    fileRows = []
    current = nil
    panel.table.reloadData()
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    clickMonitor = nil
    window?.makeFirstResponder(controller?.textToReturnTo)
  }

  private func attach(to controller: DocumentWindowController) {
    if self.controller === controller, window === controller.window { return }
    detach()
    self.controller = controller
    window = controller.window
    let root = controller.window.contentView!
    root.addSubview(panel)
    let width = panel.widthAnchor.constraint(equalToConstant: QuickOpenPanel.width)
    width.priority = .defaultHigh
    placement = [
      panel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      panel.topAnchor.constraint(equalTo: root.topAnchor, constant: controller.headerHeight + Self.topSpacing),
      panel.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -Self.bottomSpacing),
      panel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -24),
      width,
    ]
    NSLayoutConstraint.activate(placement)
    applyPalette()
    let window = controller.window
    // another window coming to the front, or this one closing: the palette goes with the window's keys
    observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.close() }
    })
    observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.close()
        DispatchQueue.main.async { self?.detach() }
      }
    })
    observers.append(NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: store, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.applyPalette() }
    })
  }

  /// The palette out of the window it was in.
  private func detach() {
    NSLayoutConstraint.deactivate(placement)
    placement = []
    panel.removeFromSuperview()
    observers.forEach(NotificationCenter.default.removeObserver(_:))
    observers = []
    controller = nil
    window = nil
  }

  private func applyPalette() {
    guard let controller else { return }
    let theme = controller.palette.theme
    let seeThrough = theme.backdropMode == .glass || theme.backgroundMedia != nil || theme.backgroundOpacity < 0.95
    palette = controller.palette
    panel.apply(controller.palette, seeThrough: seeThrough)
    fieldEditor.insertionPointColor = controller.palette.cursor
    restyle()
  }

  // MARK: the files

  /// Where the files are read for the document in front: its folder, and the window's open folder around it or the
  /// folders just above; nil for an untitled text.
  private var scopeOfDocument: QuickOpenScope? { QuickOpenFiles.scope(document: controller?.path, openFolder: controller?.folder) }
  /// The scope's key as the palette opened: the document and its folder do not change while it is open.
  private var scopeKey: String?

  /// The folder of the document in front and the recent files, read off the main thread. A reading still waiting to
  /// start is cancelled, and one that comes back after the palette was opened again is dropped: it is of another moment.
  private func readAgain() {
    generation += 1
    let generation = self.generation
    let scope = scopeOfDocument
    scopeKey = scope?.key
    open = openPaths()
    let recent = store.recentFiles
    isReading = true
    pending?.cancel()
    let pending = QuickOpenReader.Reading()
    self.pending = pending
    QuickOpenReader.read(pending, scope: scope, recent: recent) { [weak self] found in
      guard let self, generation == self.generation else { return }
      self.pending = nil
      self.reads += 1
      self.isReading = false
      self.reading = found
      // the highlight stays on the file the person chose; otherwise it goes to the first, as it would have on the new list
      if self.isShown { self.refresh(keeping: self.highlightMoved ? self.highlightedPath : nil) }
    }
  }

  /// The file the highlight is on, while it is still listed.
  private var highlightedPath: String? {
    guard let current, rows.indices.contains(current) else { return nil }
    return rows[current].file?.path
  }

  /// The list for what is typed: the highlight on `path` when that is still listed, else on the first file.
  private func refresh(keeping path: String?) {
    let query = self.query
    // what was read last, if it was read for the folders of the document in front; another folder's list is never shown
    let last = reading.flatMap { $0.scope == scopeKey ? $0 : nil }
    rows = last.map { QuickOpenFiles.rows(for: query, of: $0) } ?? []
    fileRows = rows.indices.filter { rows[$0].file != nil }
    let kept = path.flatMap { path in fileRows.first { rows[$0].file?.path == path } }
    current = kept ?? fileRows.first
    guard isShown else { return }
    // the table asks for each line it shows, so the list is on screen once this is back
    panel.table.reloadData()
    if let current { panel.table.scrollRowToVisible(current) }
    panel.show(lines: rows.count, saying: rows.isEmpty ? (isReading ? nil : query.isEmpty ? "No recent files" : "No matching files") : nil)
  }

  // MARK: the keys

  /// Up (`step` -1) or Down (1): the highlight to the file before or after the one it is on, stopping at the ends.
  func move(_ step: Int) {
    guard !fileRows.isEmpty else { return }
    let index = current.flatMap { fileRows.firstIndex(of: $0) } ?? (step > 0 ? -1 : 0)
    highlightMoved = true
    select(fileRows[min(max(0, index + step), fileRows.count - 1)])
  }

  private func select(_ row: Int?) {
    let before = current
    current = row
    for changed in [before, row].compactMap({ $0 }) { restyle(row: changed) }
    if let row { panel.table.scrollRowToVisible(row) }
  }

  /// Return, or ⌘Return with `inNewWindow`: the file the highlight is on opens in a tab of the window in front after
  /// its current tab, or in a window of its own, and the palette closes. A file that cannot be read opens nothing.
  func openHighlighted(inNewWindow: Bool) {
    guard let current else { return }
    open(row: current, inNewWindow: inNewWindow)
  }

  func open(row: Int, inNewWindow: Bool) {
    guard rows.indices.contains(row), let file = rows[row].file else { return }
    let visibly = window?.isVisible ?? false
    close()
    openFile(file.path, inNewWindow ? .inItsOwnWindow : .inATab, controller, visibly)
  }

  /// A press outside the palette closes it; the press itself goes on to what it was on. Whether it was outside.
  @discardableResult
  func pressOutside(_ event: NSEvent) -> Bool {
    guard isShown, let window, event.window.map({ $0 === window }) ?? (event.windowNumber == window.windowNumber) else { return false }
    let inside = panel.convert(event.locationInWindow, from: nil)
    guard !panel.bounds.contains(inside) else { return false }
    close()
    return true
  }

  private func watchClicks() {
    clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
      _ = self?.pressOutside(event)
      return event
    } as Any
  }

  func controlTextDidChange(_ notification: Notification) {
    guard (notification.object as? NSTextField) === panel.searchField else { return }
    typed()
  }

  /// Something was typed, or shown by an input method: the list is for what the field holds now.
  func typed() {
    highlightMoved = false
    refresh(keeping: nil)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      // with a word still being chosen, Return keeps the word as typed and opens nothing
      if textView.hasMarkedText() { textView.unmarkText() } else { openHighlighted(inNewWindow: false) }
      return true
    case #selector(NSResponder.cancelOperation(_:)):
      close()
      return true
    default:
      return false
    }
  }

  // MARK: the list

  private func restyle() {
    panel.table.enumerateAvailableRowViews { _, row in restyle(row: row) }
  }

  private func restyle(row: Int) {
    guard row < rows.count, row < panel.table.numberOfRows, let palette else { return }
    let isCurrent = row == current
    (panel.table.rowView(atRow: row, makeIfNecessary: false) as? QuickOpenRowView)?.current = isCurrent
    (panel.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? QuickOpenCellView)?.show(rows[row], isCurrent: isCurrent, isOpen: isOpen(rows[row]), palette: palette)
  }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let id = NSUserInterfaceItemIdentifier("QuickOpenRow")
    let view = tableView.makeView(withIdentifier: id, owner: nil) as? QuickOpenRowView ?? {
      let made = QuickOpenRowView()
      made.identifier = id
      return made
    }()
    view.fill = (palette?.accent ?? .controlAccentColor).withAlphaComponent(0.25)
    view.current = row == current
    return view
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("QuickOpenCell")
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? QuickOpenCellView ?? {
      let made = QuickOpenCellView()
      made.identifier = id
      return made
    }()
    if row < rows.count, let palette { cell.show(rows[row], isCurrent: row == current, isOpen: isOpen(rows[row]), palette: palette) }
    return cell
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

  /// Whether a window shows the file of `row` already.
  private func isOpen(_ row: QuickOpenRow) -> Bool {
    guard let file = row.file, !open.isEmpty else { return false }
    return open.contains(file.path)
  }
}
