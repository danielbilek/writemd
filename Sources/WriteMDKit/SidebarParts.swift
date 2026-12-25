/* What the four views of the sidebar (SidebarColumn.swift) share, so that they look made by one hand: the header row,
   an uppercase label on the left and the view's own controls on the right, at one height and one inset; and what a view
   says when it has nothing to show, a title in the secondary colour and one hint line under it in the faint one. */
import AppKit
import WriteMDEditor

/// The row at the top of a sidebar view: its label, and a place on the right for its controls (Files' +, Review's switch).
final class SidebarHeader: NSView {
  /// The row's height, the same in every view.
  static let height: CGFloat = 20
  /// Where the label starts, and where the controls end, from the view's edges.
  static let leading = OutlineView.sideInset + OutlineView.rowInset
  static let trailing = OutlineView.sideInset + 2
  /// Between the label and the controls.
  static let gap: CGFloat = 6

  let label = NSTextField(labelWithString: "")
  private(set) var words: String
  private(set) var accessory: NSView?
  private var color: NSColor = .tertiaryLabelColor
  /// Leave the label out when the row cannot hold it whole beside the controls; otherwise it is cut short with "…".
  var hidesLabelWhenNarrow = false { didSet { needsLayout = true } }

  init(_ words: String) {
    self.words = words
    super.init(frame: .zero)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addSubview(label)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: Self.height),
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leading),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.trailing),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    restyle()
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The view's controls, on the right of the row, centred on the label.
  func setAccessory(_ view: NSView) {
    accessory?.removeFromSuperview()
    accessory = view
    view.translatesAutoresizingMaskIntoConstraints = false
    addSubview(view)
    NSLayoutConstraint.activate([
      view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailing),
      view.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(lessThanOrEqualTo: view.leadingAnchor, constant: -Self.gap),
    ])
  }

  func set(words: String) {
    self.words = words
    restyle()
  }

  func apply(_ palette: Palette) {
    color = palette.textMuted
    restyle()
  }

  private func restyle() {
    label.attributedStringValue = OutlineView.captionText(words, color: color)
    needsLayout = true
  }

  /// A row too narrow for the label and the controls whole (the Review switch in a sidebar at its narrowest) keeps the
  /// controls and leaves the label out, rather than cutting either.
  override func layout() {
    super.layout()
    guard hidesLabelWhenNarrow, let accessory else { label.isHidden = false; return }
    let room = bounds.width - Self.leading - Self.trailing - accessory.fittingSize.width - Self.gap
    label.isHidden = label.attributedStringValue.size().width > room
  }
}

/// What a sidebar view says when it has nothing to show: a title, and one line under it saying what to do.
final class SidebarEmptyState: NSView {
  static let titleSize: CGFloat = 13
  static let hintSize: CGFloat = 12

  let title = NSTextField(labelWithString: "")
  let hint = NSTextField(wrappingLabelWithString: "")

  init(title words: String = "", hint more: String = "") {
    super.init(frame: .zero)
    title.font = .systemFont(ofSize: Self.titleSize, weight: .medium)
    title.lineBreakMode = .byTruncatingTail
    hint.font = .systemFont(ofSize: Self.hintSize)
    hint.maximumNumberOfLines = 3
    for view in [title, hint] {
      view.translatesAutoresizingMaskIntoConstraints = false
      view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      title.leadingAnchor.constraint(equalTo: leadingAnchor),
      title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
      title.topAnchor.constraint(equalTo: topAnchor),
      hint.leadingAnchor.constraint(equalTo: leadingAnchor),
      hint.trailingAnchor.constraint(equalTo: trailingAnchor),
      hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
      hint.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    set(title: words, hint: more)
  }
  required init?(coder: NSCoder) { fatalError() }

  func set(title words: String, hint more: String) {
    title.stringValue = words
    hint.stringValue = more
    hint.isHidden = more.isEmpty
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(more.isEmpty ? words : "\(words). \(more)")
  }

  /// The hint wraps at the row's width, not at the width of its words before the row was laid out.
  override func layout() {
    super.layout()
    if hint.preferredMaxLayoutWidth != bounds.width {
      hint.preferredMaxLayoutWidth = bounds.width
      hint.invalidateIntrinsicContentSize()
    }
  }

  func apply(_ palette: Palette) {
    title.textColor = palette.textSecondary
    hint.textColor = palette.textMuted
  }

  /// Placed in `view` under `anchor`, at the header's inset on both sides.
  func place(in view: NSView, below anchor: NSLayoutYAxisAnchor, gap: CGFloat = 8) {
    translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(self)
    NSLayoutConstraint.activate([
      leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SidebarHeader.leading),
      trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -SidebarHeader.leading),
      topAnchor.constraint(equalTo: anchor, constant: gap),
    ])
  }
}
