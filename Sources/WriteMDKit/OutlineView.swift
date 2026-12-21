/* The outline: the view of the sidebar (SidebarColumn.swift) with the text's headings, indented by level, the one the
   caret is in marked in the accent colour. A click on one takes the text there. Its rows are drawn as they are scrolled
   to and used again, so a text of thousands of headings costs the rows on screen. Its sizes are its own: the text's zoom
   does not reach it, as it does not reach the status bar. */
import AppKit

/// The rows: a click on one is told, and the keys stay with the text.
final class OutlineTableView: NSTableView {
  var onClick: ((Int) -> Void)?

  override var acceptsFirstResponder: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// A click anywhere in the list is the list's, not the label's under it.
  override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) && !isHidden ? self : nil }

  override func mouseDown(with event: NSEvent) {
    let row = row(at: convert(event.locationInWindow, from: nil))
    if row >= 0 { onClick?(row) }
  }

  override func resetCursorRects() {
    addCursorRect(visibleRect, cursor: .pointingHand)
  }
}

/// A row's look: the heading the caret is in has a faint background of the accent colour, with round corners.
final class OutlineRowView: NSTableRowView {
  /// The heading the caret is in; VoiceOver says it is the selected one.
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
    NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
  }
  override func drawSelection(in dirtyRect: NSRect) {}
}

final class OutlineCellView: NSTableCellView {
  let label = NSTextField(labelWithString: "")
  private var indent: NSLayoutConstraint!

  init() {
    super.init(frame: .zero)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.lineBreakMode = .byTruncatingTail
    label.cell?.truncatesLastVisibleLine = true
    label.maximumNumberOfLines = 1
    label.font = OutlineView.font
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addSubview(label)
    textField = label
    indent = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: OutlineView.rowInset)
    NSLayoutConstraint.activate([
      indent,
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -OutlineView.rowInset),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }

  func show(_ item: OutlineItem, color: NSColor) {
    label.stringValue = item.title
    label.textColor = color
    indent.constant = OutlineView.rowInset + CGFloat(max(0, item.level - 1)) * OutlineView.levelIndent
    // the whole title, when the column cuts it short
    toolTip = item.title
    let spoken = "\(item.title), heading level \(item.level)"
    setAccessibilityLabel(spoken)
    label.setAccessibilityLabel(spoken)
  }
}

public final class OutlineView: NSView, NSTableViewDataSource, NSTableViewDelegate {
  static let font = NSFont.systemFont(ofSize: 13)
  static let rowHeight: CGFloat = 26, rowInset: CGFloat = 10, levelIndent: CGFloat = 14, sideInset: CGFloat = 8

  let caption = NSTextField(labelWithString: "OUTLINE")
  let empty = NSTextField(labelWithString: "No headings")
  let scrollView = NSScrollView()
  let table = OutlineTableView()
  /// How far the caption is from the top: the sidebar's switch sits above it (SidebarColumnView).
  private var captionTop: NSLayoutConstraint!

  /// The headings shown.
  public private(set) var items: [OutlineItem] = []
  /// The row of the heading the caret is in; nil before the first heading.
  public private(set) var current: Int?
  /// A click on a heading, by its row.
  var onSelect: ((Int) -> Void)?
  private var palette: Palette?

  override init(frame: NSRect) {
    super.init(frame: frame)
    caption.attributedStringValue = Self.captionText(color: .tertiaryLabelColor)
    empty.font = Self.font
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading"))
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
    table.dataSource = self
    table.delegate = self
    table.onClick = { [weak self] row in self?.select(row: row) }
    table.setAccessibilityLabel("Outline")
    table.setAccessibilityRoleDescription("list of headings")
    scrollView.documentView = table
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.scrollerStyle = .overlay
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentView.drawsBackground = false

    for view in [caption, scrollView, empty] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    captionTop = caption.topAnchor.constraint(equalTo: topAnchor, constant: 10)
    NSLayoutConstraint.activate([
      caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset + Self.rowInset),
      captionTop,
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
      scrollView.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 6),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      empty.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      empty.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 10),
    ])
    setAccessibilityElement(false)
    show([])
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The caption as far from the top as the switch above it leaves room.
  func insetCaption(by top: CGFloat) { captionTop.constant = top }

  /// "OUTLINE", small and spaced out, as a caption over a list; the Files view captions its folder the same way.
  static func captionText(_ words: String = "OUTLINE", color: NSColor) -> NSAttributedString {
    NSAttributedString(string: words, attributes: [.kern: 0.7, .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: color])
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    caption.attributedStringValue = Self.captionText(color: palette.textMuted)
    empty.textColor = palette.textMuted
    // the rows on screen; the others take the colours as they are made
    table.enumerateAvailableRowViews { rowView, row in
      if let rowView = rowView as? OutlineRowView { rowView.fill = palette.accent.withAlphaComponent(0.22) }
      self.restyle(row: row)
    }
  }

  /// The headings, and the list made again only when their levels or titles changed: typing moves their places, which
  /// change nothing that is drawn.
  func show(_ headings: [OutlineItem]) {
    let changed = headings.count != items.count || zip(headings, items).contains { $0.level != $1.level || $0.title != $1.title }
    items = headings
    empty.isHidden = !headings.isEmpty
    scrollView.isHidden = headings.isEmpty
    if changed {
      if let current, current >= items.count { self.current = nil }
      table.reloadData()
    }
  }

  /// Marks the heading at `row`, and scrolls the list to it when it is out of sight.
  func setCurrent(_ row: Int?) {
    guard row != current else { return }
    let old = current
    current = row
    for changed in [old, row].compactMap({ $0 }) where changed < table.numberOfRows { restyle(row: changed) }
    if let row, row < table.numberOfRows { table.scrollRowToVisible(row) }
  }

  func select(row: Int) {
    guard row >= 0, row < items.count else { return }
    onSelect?(row)
  }

  /// A change to the text from `location`, `removed` characters replaced by `inserted`: the places after it move with
  /// the text, those inside what was removed go to its start. Nothing is drawn again.
  func movePlaces(from location: Int, removed: Int, inserted: Int) {
    guard !items.isEmpty, removed != inserted || removed > 0 else { return }
    func moved(_ place: Int) -> Int {
      if place >= location + removed { return place + inserted - removed }
      return place > location ? location : place
    }
    for index in (Outline.item(at: location, in: items) ?? 0)..<items.count {
      items[index].location = moved(items[index].location)
      items[index].titleStart = moved(items[index].titleStart)
    }
  }

  private func restyle(row: Int) {
    guard let palette, row < items.count else { return }
    let isCurrent = row == current
    (table.rowView(atRow: row, makeIfNecessary: false) as? OutlineRowView)?.current = isCurrent
    (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? OutlineCellView)?
      .show(items[row], color: isCurrent ? palette.text : palette.textSecondary)
  }

  // MARK: the list

  public func numberOfRows(in tableView: NSTableView) -> Int { items.count }

  public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let id = NSUserInterfaceItemIdentifier("OutlineRow")
    let view = tableView.makeView(withIdentifier: id, owner: nil) as? OutlineRowView ?? {
      let made = OutlineRowView()
      made.identifier = id
      return made
    }()
    view.fill = (palette?.accent ?? .controlAccentColor).withAlphaComponent(0.22)
    view.current = row == current
    return view
  }

  public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("OutlineCell")
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? OutlineCellView ?? {
      let made = OutlineCellView()
      made.identifier = id
      return made
    }()
    if row < items.count {
      cell.show(items[row], color: row == current ? (palette?.text ?? .labelColor) : (palette?.textSecondary ?? .secondaryLabelColor))
    }
    return cell
  }

  public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

  /// For the tests: the row a heading is drawn in, in the window.
  func rectOfRow(_ row: Int) -> NSRect { table.convert(table.rect(ofRow: row), to: nil) }
}

/// The sidebar's right edge, which a drag moves: a strip a few points wide over the line, with the pointer for it.
final class OutlineEdgeHandle: NSView {
  static let width: CGFloat = 8
  /// While the edge is dragged: the width asked for.
  var onDrag: ((CGFloat) -> Void)?
  /// When it is let go.
  var onEnd: (() -> Void)?
  /// The outline's width now.
  var currentWidth: () -> CGFloat = { 0 }
  /// Where the drag started in the window, and the width then: the edge moves as far as the pointer, wherever on the
  /// strip it was taken.
  private var start: (x: CGFloat, width: CGFloat)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.splitter)
    setAccessibilityLabel("Sidebar width")
  }
  required init?(coder: NSCoder) { fatalError() }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { start = (event.locationInWindow.x, currentWidth()) }
  override func mouseDragged(with event: NSEvent) {
    guard let start else { return }
    onDrag?(start.width + event.locationInWindow.x - start.x)
  }
  override func mouseUp(with event: NSEvent) {
    guard let start else { return }
    onDrag?(start.width + event.locationInWindow.x - start.x)
    self.start = nil
    onEnd?()
  }
}
