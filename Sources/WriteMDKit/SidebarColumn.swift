/* The column at the window's left, between the strip at the top and the status bar: the sidebar, with one of its views
   in it, chosen by the switch at its top. The views are the outline of the text's headings (OutlineView.swift), the
   files of the open folder (FilesView.swift), the search in that folder (FolderSearchView.swift) and an agent's
   suggestions to review (ReviewView.swift). View > Show
   Outline, Show Files and Show Search choose a view and show the column; its
   right edge is dragged to size it (DocumentWindowController). A view is as wide and tall as the column, so the text
   starts where the column ends whatever the view; the switch sits over the top of both, in the profile's colours. A
   view added later is a case of SidebarViewKind (SettingsStore.swift): the switch and the View menu are made from all
   of them. */
import AppKit

final class SidebarColumnView: NSView {
  /// The switch at the top: how tall, and how far from the top and the sides.
  static let switchHeight: CGFloat = 22, switchTop: CGFloat = 8, switchSide: CGFloat = 10
  /// Where a view's caption starts, from the top: under the switch, with room for it.
  static let contentTop = switchTop + switchHeight + 6

  let outline = OutlineView()
  let files: FilesView
  let search = FolderSearchView()
  let review = ReviewView()
  /// One button for each view the sidebar can have, as VoiceOver names them ("Outline", "Files", "Search").
  private(set) var buttons: [NSButton] = []
  private let hairline = ColorView()
  private var palette: Palette?
  /// The view shown now.
  private(set) var shown: SidebarViewKind = .outline
  /// After the switch chose another view.
  var onSwitch: ((SidebarViewKind) -> Void)?

  init(store: SettingsStore) {
    files = FilesView(store: store)
    super.init(frame: .zero)
    for (index, kind) in SidebarViewKind.allCases.enumerated() {
      let button = NSButton(title: kind.title, target: self, action: #selector(switched(_:)))
      button.isBordered = false
      button.refusesFirstResponder = true
      button.tag = index
      button.setAccessibilityLabel(kind.title)
      button.setAccessibilityRole(.radioButton)
      buttons.append(button)
    }
    for view in [outline, files, search, review, hairline] + buttons as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    outline.insetCaption(by: Self.contentTop)
    files.insetCaption(by: Self.contentTop)
    search.insetCaption(by: Self.contentTop)
    review.insetCaption(by: Self.contentTop)
    var constraints: [NSLayoutConstraint] = [
      hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
      hairline.topAnchor.constraint(equalTo: topAnchor),
      hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
      hairline.widthAnchor.constraint(equalToConstant: 1),
    ]
    for view in [outline, files, search, review] as [NSView] {
      constraints += [
        view.leadingAnchor.constraint(equalTo: leadingAnchor),
        view.trailingAnchor.constraint(equalTo: trailingAnchor),
        view.topAnchor.constraint(equalTo: topAnchor),
        view.bottomAnchor.constraint(equalTo: bottomAnchor),
      ]
    }
    for (index, button) in buttons.enumerated() {
      constraints.append(button.heightAnchor.constraint(equalToConstant: Self.switchHeight))
      constraints.append(button.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.switchTop + Self.switchHeight / 2))
      if index == 0 {
        constraints.append(button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.switchSide))
      } else {
        // each as wide as its own name and an equal share of the room left: four names fit the narrowest sidebar
        constraints.append(button.leadingAnchor.constraint(equalTo: buttons[index - 1].trailingAnchor))
        constraints.append(button.widthAnchor.constraint(equalTo: buttons[0].widthAnchor,
                                                         constant: Self.titleWidth(button.title) - Self.titleWidth(buttons[0].title)))
      }
      if index == buttons.count - 1 { constraints.append(button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.switchSide)) }
    }
    NSLayoutConstraint.activate(constraints)
    setAccessibilityRole(.radioGroup)
    setAccessibilityLabel("Sidebar")
    show(.outline, visible: false)
  }
  required init?(coder: NSCoder) { fatalError() }

  /// A view's name as wide as the switch draws it when chosen.
  static func titleWidth(_ title: String) -> CGFloat {
    (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width.rounded(.up)
  }

  /// The view `kind` of the sidebar, when `visible` (the window is wide enough and the sidebar is shown); else none.
  /// The Files view watches the folder, and the Search view searches it, only while it can be seen.
  func show(_ kind: SidebarViewKind, visible: Bool) {
    shown = kind
    let wasShown = !files.isHidden, searchWasShown = !search.isHidden
    outline.isHidden = !visible || kind != .outline
    files.isHidden = !visible || kind != .files
    search.isHidden = !visible || kind != .search
    review.isHidden = !visible || kind != .review
    for button in buttons { button.isHidden = !visible }
    restyleButtons()
    needsDisplay = true
    if visible, !wasShown, kind == .files { files.becameVisible() }
    if !visible, wasShown { files.becameHidden() }
    if visible, !searchWasShown, kind == .search { search.becameVisible() }
    if searchWasShown, search.isHidden { search.becameHidden() }
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    hairline.color = palette.border
    outline.apply(palette)
    files.apply(palette)
    search.apply(palette)
    review.apply(palette)
    restyleButtons()
    needsDisplay = true
  }

  /// The track of the switch, and the pill of the view chosen on it.
  override func draw(_ dirtyRect: NSRect) {
    guard let palette, !buttons.isEmpty else { return }
    let track = switchRect
    palette.codeBg.setFill()
    NSBezierPath(roundedRect: track, xRadius: 7, yRadius: 7).fill()
    let index = SidebarViewKind.allCases.firstIndex(of: shown) ?? 0
    guard buttons.indices.contains(index) else { return }
    let button = buttons[index].frame
    palette.surfaceHover.setFill()
    NSBezierPath(roundedRect: NSRect(x: button.minX, y: track.minY + 2, width: button.width, height: track.height - 4), xRadius: 5, yRadius: 5).fill()
  }

  private var switchRect: NSRect {
    NSRect(x: Self.switchSide, y: bounds.height - Self.switchTop - Self.switchHeight, width: max(0, bounds.width - 2 * Self.switchSide), height: Self.switchHeight)
  }

  private func restyleButtons() {
    for (index, button) in buttons.enumerated() {
      let chosen = SidebarViewKind.allCases.indices.contains(index) && SidebarViewKind.allCases[index] == shown
      button.attributedTitle = NSAttributedString(string: button.title, attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: chosen ? .semibold : .medium),
        .foregroundColor: chosen ? (palette?.text ?? .labelColor) : (palette?.textMuted ?? .tertiaryLabelColor),
      ])
      button.setAccessibilityValue(NSNumber(value: chosen ? 1 : 0))
    }
  }

  @objc private func switched(_ sender: NSButton) {
    guard SidebarViewKind.allCases.indices.contains(sender.tag) else { return }
    onSwitch?(SidebarViewKind.allCases[sender.tag])
  }
}
