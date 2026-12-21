/* The tabs of a window, drawn by the app in the strip at the top, beside the window's three buttons, where the file's
   name is while the window has one tab. Each tab is a window of a real tab group (App.swift): the system's own tab bar
   is kept hidden, and this strip shows the group in the profile's colours. Many tabs do not break it: the tabs narrow
   down to a least width, their names losing their middle, and past that the strip scrolls sideways, keeping the
   selected tab in view, with its cut edges faded.
   A tab never moves or changes size under the pointer. At its left is a slot that is always kept: the dot of a text
   with unsaved changes, or, while the pointer is on the tab, the × that closes it, fading in. The pointer changes
   only colours: the pill a little lighter, the round background behind the × when the pointer is on the × itself, the
   × dimmed while it is pressed. The tab closes when the button is let go over the ×, so that a drag begun there
   closes nothing.
   The tabs are drawn, not made of a view each: every tab of a group has a strip of its own, mostly in windows that are
   not on screen, and a group of 60 tabs made of views held 60 times 60 of them. */
import AppKit

/// What a tab shows: its title, its tooltip (the file's whole path), and whether its text has unsaved changes.
struct TabItem: Equatable {
  var title: String
  var tooltip: String
  var isEdited: Bool
}

enum TabTitles {
  /// The titles for tabs showing these files: each file's name, and for names that more than one tab has, the folders
  /// that tell them apart after it and a dash, as few as do (notes.md, then Lisbon or Porto). Untitled texts are named
  /// alike and have no folder: they keep their name.
  static func titles(_ files: [(name: String, path: String?)]) -> [String] {
    var titles = files.map(\.name)
    let byName = Dictionary(grouping: files.indices.filter { files[$0].path != nil }, by: { files[$0].name })
    for (_, indices) in byName where indices.count > 1 {
      let folders = indices.map { index -> [String] in
        let parts = (files[index].path! as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        return Array(parts.reversed())
      }
      let deepest = folders.map(\.count).max() ?? 0
      // the fewest folders, from the nearest, that are not the same for any two of them
      var depth = 1
      while depth < deepest {
        let shown = folders.map { $0.prefix(depth).reversed().joined(separator: "/") }
        if Set(shown).count == shown.count { break }
        depth += 1
      }
      for (position, index) in indices.enumerated() {
        let shown = folders[position].prefix(depth).reversed().joined(separator: "/")
        if !shown.isEmpty { titles[index] = files[index].name + " — " + shown }
      }
    }
    return titles
  }
}

/// What the slot at a tab's left shows: nothing, the dot of a text with unsaved changes, or the × that closes the tab.
enum TabSlotMark: Equatable { case none, dot, close }

/// The strip of tabs: the row of tabs, and the + after it. Its empty room is not a target: a press there moves the
/// window, as the strip does without tabs.
final class TabStripView: NSView {
  static let pillHeight: CGFloat = 26, gap: CGFloat = 4, plusWidth: CGFloat = 26
  /// A tab is as wide as its title, between these; with more tabs than fit, they narrow to the least, then scroll.
  static let minimumPillWidth: CGFloat = 96, maximumPillWidth: CGFloat = 220
  /// The room at a pill's ends: before its slot, and after its name.
  static let padding: CGFloat = 10
  /// The slot at every tab's left, kept whether the pointer is on the tab or not, so that the name never moves: the
  /// dot of a text with unsaved changes, or the × while the pointer is on the tab. The × is a 16-point square centred
  /// on the name's visual middle.
  static let slotSize: CGFloat = 16, slotGap: CGFloat = 6
  /// How long the × takes to fade in.
  static let closeFade: TimeInterval = 0.12
  /// How far the cut edges fade.
  static let fadeWidth: CGFloat = 18

  private(set) var items: [TabItem] = []
  /// The tab of the window the strip is in: the one shown selected.
  private(set) var selected = 0
  var onSelect: ((Int) -> Void)?
  var onClose: ((Int) -> Void)?
  var onMove: ((_ from: Int, _ to: Int) -> Void)?
  var onNewTab: (() -> Void)?
  /// A tab dragged out of the strip and let go: which, and where on the screen.
  var onDetach: ((_ index: Int, _ screenPoint: NSPoint) -> Void)?
  /// Whether the tab being dragged is out of the strip now: let go there, it becomes a window of its own.
  fileprivate(set) var isDetaching = false
  /// Whether the pointer dragging a tab is well above or below the row: the tab keeps its place in the row then.
  fileprivate(set) var pointerIsOut = false
  /// How far above or below the row of tabs the pointer goes before the tab it drags comes out of the strip.
  static let detachDistance: CGFloat = 24
  /// Whether a tab may come out of the strip now: not while the window is full screen, where it would take the full
  /// screen's frame and Space with it (Move Tab to New Window does that the system's way).
  var canDetach: () -> Bool = { true }
  /// How far the pointer moves, sideways or up and down, before a press is a drag: a hand that shakes a little while
  /// it clicks still clicks.
  static let dragDistance = (sideways: CGFloat(4), upAndDown: CGFloat(8))

  let row = TabRowView()
  let plus = NSButton(title: "+", target: nil, action: nil)
  fileprivate var palette: Palette?

  /// Each tab's place in the row of tabs, from the row's left, as if it were not scrolled.
  private(set) var frames: [NSRect] = []
  /// The row's whole width, and how far it is scrolled.
  private(set) var contentWidth: CGFloat = 0
  private(set) var scrollOffset: CGFloat = 0
  /// The tab under the pointer, whose slot shows the ×.
  var hoveredIndex: Int? {
    didSet {
      guard hoveredIndex != oldValue else { return }
      if let index = hoveredIndex { beginCloseFade(of: index) } else { endCloseFade() }
      row.needsDisplay = true
    }
  }
  /// The × of the tab under the pointer as it fades in, from 0 to 1: nil when no tab shows it.
  fileprivate var closeFade: (index: Int, alpha: CGFloat)?
  private var closeTimer: Timer?
  /// The tab pressed, where in the row of tabs (not as scrolled), and whether on its ×; how far it has been dragged,
  /// nil before it moves a few points.
  fileprivate var press: (index: Int, startX: CGFloat, closing: Bool)?
  fileprivate var dragOffset: CGFloat?
  /// Each title's width as drawn, kept until the look changes: a strip is laid out with every tab of its group, and
  /// measuring each title again each time would be work done for nothing.
  private var measured: [String: CGFloat] = [:]
  private var revealSelectedOnLayout = true

  init() {
    super.init(frame: .zero)
    row.strip = self
    plus.isBordered = false
    plus.target = self
    plus.action = #selector(plusPressed)
    plus.toolTip = "New Tab"
    plus.setAccessibilityLabel("New Tab")
    addSubview(row)
    addSubview(plus)
  }
  required init?(coder: NSCoder) { fatalError() }

  /// Only the tabs and the + take presses.
  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    if hit === row { return row.index(at: row.convert(point, from: superview)) == nil ? nil : row }
    return hit === self ? nil : hit
  }
  override var mouseDownCanMoveWindow: Bool { false }

  func show(_ items: [TabItem], selected: Int) {
    guard items != self.items || selected != self.selected else { return }
    if items.count != self.items.count { revealSelectedOnLayout = true }
    // a tab came, went or moved while one was being dragged: the drag ends, and moves nothing
    if press != nil, items.map(\.tooltip) != self.items.map(\.tooltip) { cancelPress() }
    self.items = items
    self.selected = min(max(0, selected), max(0, items.count - 1))
    if let hovered = hoveredIndex, hovered >= items.count { hoveredIndex = nil }
    if let fade = closeFade, fade.index >= items.count { endCloseFade() }
    // the tabs' places at once, so that there are never more or fewer of them than tabs
    placeTabs()
    needsLayout = true
    row.needsDisplay = true
  }

  /// The press or drag in progress let go of, without choosing or moving anything.
  func cancelPress() {
    press = nil
    dragOffset = nil
    isDetaching = false
    pointerIsOut = false
    row.stopAutoScroll()
    row.needsDisplay = true
  }

  /// The × of tab `index` as it is now: nothing, or how far it has faded in.
  func closeAlpha(_ index: Int) -> CGFloat { closeFade.map { $0.index == index ? $0.alpha : 0 } ?? 0 }

  /// The pointer came onto `index`: its × fades in, a little more with each frame.
  private func beginCloseFade(of index: Int) {
    endCloseFade()
    closeFade = (index, 0)
    scheduleCloseFrame()
  }

  /// The next frame of the fade, in 1/60 of a second. The timer does not repeat: one that does would go on firing
  /// after the strip was let go of in the middle of a fade.
  private func scheduleCloseFrame() {
    closeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.fadeCloseFurther() }
    }
  }

  private func fadeCloseFurther() {
    closeTimer = nil
    guard let fade = closeFade else { return }
    let alpha = min(1, fade.alpha + (1.0 / 60) / Self.closeFade)
    closeFade = (fade.index, alpha)
    row.needsDisplay = true
    if alpha < 1 { scheduleCloseFrame() }
  }

  /// The pointer left the tab: the × is gone at once (the dot is back if the text is unsaved).
  private func endCloseFade() {
    closeTimer?.invalidate()
    closeTimer = nil
    closeFade = nil
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    measured = [:]
    row.closeMarks = [:]
    plus.attributedTitle = NSAttributedString(string: "+", attributes: [
      .font: NSFont.systemFont(ofSize: 15, weight: .regular), .foregroundColor: palette.headerTextMuted,
    ])
    needsLayout = true
    row.needsDisplay = true
  }

  // MARK: titles

  private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .medium)
  private static let selectedTitleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)

  /// A tab's title as drawn: its name, losing its middle when it does not fit. The dot of unsaved changes is not
  /// part of it: it is in the slot, so that saving changes no width.
  func title(_ index: Int) -> NSAttributedString {
    let item = items[index], isSelected = index == selected
    let color = (isSelected ? palette?.headerTextSecondary : palette?.headerTextMuted) ?? .labelColor
    let oneLine = NSMutableParagraphStyle()
    oneLine.lineBreakMode = .byTruncatingMiddle
    oneLine.alignment = .center
    let title = NSMutableAttributedString(string: item.title, attributes: [.font: isSelected ? Self.selectedTitleFont : Self.titleFont, .foregroundColor: color])
    title.addAttribute(.paragraphStyle, value: oneLine, range: NSRange(location: 0, length: title.length))
    return title
  }

  /// The font of tab `index`'s name.
  fileprivate func nameFont(_ index: Int) -> NSFont { index == selected ? Self.selectedTitleFont : Self.titleFont }

  /// Where a tab's name goes in its pill `shown` (in the row): after the slot, to the padding.
  fileprivate func nameRect(in shown: NSRect) -> NSRect {
    NSRect(x: shown.minX + Self.padding + Self.slotSize + Self.slotGap, y: shown.minY,
           width: max(0, shown.width - 2 * Self.padding - Self.slotSize - Self.slotGap), height: shown.height)
  }

  /// Where tab `index`'s name sits in its pill (in the row): the baseline its capital letters stand on, and the
  /// name's visual middle, the middle of their band, on which the slot is centred. The band is centred on the pill,
  /// not the font's line box, whose descender room would set the letters too high.
  fileprivate func nameLine(_ index: Int, in shown: NSRect) -> (baseline: CGFloat, middle: CGFloat) {
    let capHeight = nameFont(index).capHeight
    let baseline = (shown.midY - capHeight / 2).rounded()
    return (baseline, baseline + capHeight / 2)
  }

  /// How wide a tab would be for its whole name, with its slot and padding.
  func naturalWidth(_ index: Int) -> CGFloat {
    let key = (index == selected ? "B" : "R") + items[index].title
    let width: CGFloat
    if let known = measured[key] {
      width = known
    } else {
      width = title(index).size().width.rounded(.up)
      measured[key] = width
    }
    return width + 2 * Self.padding + Self.slotSize + Self.slotGap
  }

  /// Each tab's width, as many as fit in `room`: their own, or all narrowed alike, but never under the least width.
  static func widths(natural: [CGFloat], room: CGFloat) -> [CGFloat] {
    guard !natural.isEmpty else { return [] }
    let own = natural.map { min(maximumPillWidth, max(minimumPillWidth, $0)) }
    let gaps = gap * CGFloat(own.count - 1)
    if own.reduce(0, +) + gaps <= room { return own }
    let alike = max(minimumPillWidth, ((room - gaps) / CGFloat(own.count)).rounded(.down))
    return own.map { min($0, alike) }
  }

  // MARK: layout and scrolling

  /// Each tab's place, and the row's and the +'s, for the strip as wide as it is now.
  private func placeTabs() {
    let room = max(0, bounds.width - Self.plusWidth - Self.gap)
    let widths = Self.widths(natural: items.indices.map(naturalWidth), room: room)
    var x: CGFloat = 0
    var placed: [NSRect] = []
    for width in widths {
      placed.append(NSRect(x: x, y: 0, width: width, height: Self.pillHeight))
      x += width + Self.gap
    }
    frames = placed
    contentWidth = max(0, x - Self.gap)
    let y = ((bounds.height - Self.pillHeight) / 2).rounded()
    let shown = min(contentWidth, room)
    row.frame = NSRect(x: 0, y: y, width: shown, height: Self.pillHeight)
    plus.frame = NSRect(x: shown + Self.gap, y: y, width: Self.plusWidth, height: Self.pillHeight)
    scrollOffset = min(scrollOffset, max(0, contentWidth - shown))
  }

  override func layout() {
    super.layout()
    placeTabs()
    if revealSelectedOnLayout {
      revealSelectedOnLayout = false
      revealSelected()
    } else {
      scroll(to: scrollOffset)
    }
    row.updateFade()
    row.updateToolTips()
    row.needsDisplay = true
  }

  /// Whether the tabs are more than the strip shows at once.
  var overflows: Bool { contentWidth > row.frame.width + 0.5 }
  /// The part of the row of tabs that is shown, in the row's own places.
  var shownRect: NSRect { NSRect(x: scrollOffset, y: 0, width: row.frame.width, height: Self.pillHeight) }

  /// The selected tab scrolled into view, clear of the faded edges, if it is not.
  func revealSelected() {
    guard frames.indices.contains(selected) else { return }
    let frame = frames[selected], width = row.frame.width
    var x = scrollOffset
    if frame.minX - Self.fadeWidth < x { x = frame.minX - Self.fadeWidth }
    if frame.maxX + Self.fadeWidth > x + width { x = frame.maxX + Self.fadeWidth - width }
    scroll(to: x)
  }

  func scroll(to x: CGFloat) {
    let limit = max(0, contentWidth - row.frame.width)
    let offset = min(max(0, x), limit).rounded()
    guard offset != scrollOffset else { return }
    scrollOffset = offset
    row.updateFade()
    row.updateToolTips()
    row.needsDisplay = true
    // the tab under the pointer is another one now
    if row.pointer != nil { row.pointerMoved() }
  }

  /// Whether each edge is faded now: where tabs are cut off, and only there.
  var fadedEdges: (left: Bool, right: Bool) { (scrollOffset > 0.5, scrollOffset + row.frame.width < contentWidth - 0.5) }

  /// What the slot of tab `index` shows now: the × while the pointer is on the tab, else the dot while its text has
  /// unsaved changes, else nothing.
  func mark(_ index: Int) -> TabSlotMark {
    guard items.indices.contains(index) else { return .none }
    if index == hoveredIndex { return .close }
    return items[index].isEdited ? .dot : .none
  }

  /// A tab's place in the strip, as it is shown now.
  func shownFrame(_ index: Int) -> NSRect {
    guard frames.indices.contains(index) else { return .zero }
    var frame = frames[index].offsetBy(dx: -scrollOffset, dy: 0)
    if let dragOffset, press?.index == index, !pointerIsOut { frame.origin.x += dragOffset }
    return convert(frame, from: row)
  }
  /// A tab's slot, in the strip: the 16-point square at its left in which its dot, or its ×, is drawn, centred on
  /// the name's middle. Where the × is pressed.
  func closeFrame(_ index: Int) -> NSRect {
    guard frames.indices.contains(index), items.indices.contains(index) else { return .zero }
    let frame = frames[index]
    let middle = nameLine(index, in: frame).middle
    let rect = NSRect(x: frame.minX + Self.padding, y: middle - Self.slotSize / 2, width: Self.slotSize, height: Self.slotSize)
    return convert(rect.offsetBy(dx: -scrollOffset, dy: 0), from: row)
  }

  /// Where a tab's name is drawn, in the strip.
  func nameFrame(_ index: Int) -> NSRect {
    guard frames.indices.contains(index) else { return .zero }
    let rect = nameRect(in: frames[index])
    return convert(rect.offsetBy(dx: -scrollOffset, dy: 0), from: row)
  }

  @objc private func plusPressed() { onNewTab?() }

  // MARK: dragging

  /// Where a dragged tab goes: after each of the others whose middle is left of its own, the others counted in their
  /// order without it.
  fileprivate func targetIndex(dragging index: Int, offset: CGFloat) -> Int {
    guard frames.indices.contains(index) else { return index }
    let middle = frames[index].midX + offset
    var target = 0, left: CGFloat = 0
    for (other, frame) in frames.enumerated() where other != index {
      if middle > left + frame.width / 2 { target += 1 }
      left += frame.width + Self.gap
    }
    return target
  }

  /// Each tab's place while one is dragged: the dragged one under the pointer, the others making room for it.
  fileprivate func dragFrames() -> [NSRect] {
    // out of the strip, the others stay where they are and the tab keeps its place, faded
    guard let press, let dragOffset, !pointerIsOut, frames.indices.contains(press.index) else { return frames }
    let target = targetIndex(dragging: press.index, offset: dragOffset)
    var order = Array(frames.indices)
    order.remove(at: press.index)
    order.insert(press.index, at: target)
    var placed = frames, left: CGFloat = 0
    for index in order {
      if index != press.index { placed[index].origin.x = left }
      left += frames[index].width + Self.gap
    }
    placed[press.index].origin.x = min(max(0, frames[press.index].minX + dragOffset), max(0, contentWidth - frames[press.index].width))
    return placed
  }
}

/// The row of tabs, drawn, with its cut edges faded. A press on a tab selects it; on its ×, closes it; a drag moves it;
/// the middle button closes it. A trackpad's sideways swipe scrolls the row, and a mouse's wheel does too.
final class TabRowView: NSView {
  weak var strip: TabStripView?
  private let fade = CAGradientLayer()
  /// Where the pointer is over the row, while it is.
  private(set) var pointer: NSPoint?
  /// Whether the pointer is on the × of the tab under it: a faint round background is drawn behind the × then.
  private(set) var onTheClose = false
  /// Where the press went down, where the pointer was in the last drag, and what scrolls the row while it is held
  /// near an edge.
  private var pressPoint: NSPoint?
  private var dragPoint: NSPoint?
  private var autoScroll: Timer?

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.masksToBounds = true
    fade.startPoint = CGPoint(x: 0, y: 0.5)
    fade.endPoint = CGPoint(x: 1, y: 0.5)
    layer?.mask = fade
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
  }
  required init?(coder: NSCoder) { fatalError() }

  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// The tab at a point in the row, as shown.
  func index(at point: NSPoint) -> Int? {
    guard let strip, bounds.contains(point) else { return nil }
    let x = point.x + strip.scrollOffset
    return strip.frames.firstIndex { $0.minX <= x && x < $0.maxX }
  }

  func updateFade() {
    guard let strip else { return }
    let width = max(1, bounds.width)
    let (left, right) = strip.fadedEdges
    let edge = min(0.45, TabStripView.fadeWidth / width)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    fade.frame = bounds
    fade.colors = [left ? NSColor.clear.cgColor : NSColor.black.cgColor, NSColor.black.cgColor, NSColor.black.cgColor,
                   right ? NSColor.clear.cgColor : NSColor.black.cgColor]
    fade.locations = [0, NSNumber(value: Double(edge)), NSNumber(value: Double(1 - edge)), 1]
    CATransaction.commit()
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let strip, let palette = strip.palette else { return }
    let frames = strip.dragFrames()
    // a tab being dragged is drawn last, on a backing of its own: over the tabs it passes, not mixed with them
    let dragged = strip.dragOffset != nil && !strip.pointerIsOut ? strip.press?.index : nil
    let order = frames.indices.filter { $0 != dragged } + [dragged].compactMap { $0 }
    for index in order {
      let frame = frames[index]
      let shown = frame.offsetBy(dx: -strip.scrollOffset, dy: 0)
      guard shown.intersects(dirtyRect) else { continue }
      let isSelected = index == strip.selected, isHovered = index == strip.hoveredIndex
      let isLeaving = strip.isDetaching && strip.press?.index == index
      NSGraphicsContext.current?.saveGraphicsState()
      defer { NSGraphicsContext.current?.restoreGraphicsState() }
      if isLeaving { NSGraphicsContext.current?.cgContext.setAlpha(0.35) }
      if index == dragged {
        palette.bgGlassStrong.setFill()
        NSBezierPath(roundedRect: shown, xRadius: 7, yRadius: 7).fill()
      }
      // a faint wash of the strip's text colour: lighter on a dark strip, darker on a light one
      let wash: CGFloat = isSelected ? 0.13 : isHovered ? 0.06 : 0
      if wash > 0 {
        palette.headerTextSecondary.withAlphaComponent(wash).setFill()
        NSBezierPath(roundedRect: shown, xRadius: 7, yRadius: 7).fill()
      }
      // the name after the slot, its capital letters' band centred on the pill
      let nameRect = strip.nameRect(in: shown)
      let font = strip.nameFont(index)
      let line = strip.nameLine(index, in: shown)
      // the line's box from its descender room up to its ascender: the baseline is a descent above its bottom
      strip.title(index).draw(with: NSRect(x: nameRect.minX, y: line.baseline + font.descender, width: nameRect.width, height: font.ascender - font.descender),
                              options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      // the slot: the dot, or the × while the pointer is on the tab
      let square = NSRect(x: shown.minX + TabStripView.padding, y: line.middle - TabStripView.slotSize / 2, width: TabStripView.slotSize, height: TabStripView.slotSize)
      switch strip.mark(index) {
      case .none:
        break
      case .dot:
        palette.headerTextMuted.setFill()
        NSBezierPath(ovalIn: NSRect(x: square.midX - 2.5, y: square.midY - 2.5, width: 5, height: 5)).fill()
      case .close:
        // pressed: the × dims and its background is a little stronger; the pointer on the × itself: a faint round
        // background behind it
        let pressed = strip.press.map { $0.closing && $0.index == index } ?? false
        if onTheClose && isHovered {
          palette.headerTextSecondary.withAlphaComponent(pressed ? 0.16 : 0.1).setFill()
          NSBezierPath(ovalIn: square).fill()
        }
        let color = isSelected ? palette.headerTextSecondary : palette.headerTextMuted
        if let image = closeMark(in: color) {
          let alpha = strip.closeAlpha(index) * (pressed ? 0.55 : 1)
          image.draw(in: NSRect(x: square.midX - image.size.width / 2, y: square.midY - image.size.height / 2, width: image.size.width, height: image.size.height),
                     from: .zero, operation: .sourceOver, fraction: alpha)
        }
      }
    }
  }

  /// The × of a tab: the system's small xmark, of medium weight.
  private static let closeMark = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium, scale: .small))
  /// The × tinted, once for each colour it is drawn in (a template image draws black by itself).
  fileprivate var closeMarks: [ObjectIdentifier: NSImage] = [:]

  private func closeMark(in color: NSColor) -> NSImage? {
    guard let mark = Self.closeMark else { return nil }
    let key = ObjectIdentifier(color)
    if let known = closeMarks[key] { return known }
    let tinted = NSImage(size: mark.size, flipped: false) { rect in
      mark.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
      color.setFill()
      rect.fill(using: .sourceAtop)
      return true
    }
    closeMarks[key] = tinted
    return tinted
  }

  // MARK: tooltips: each tab's file

  func updateToolTips() {
    removeAllToolTips()
    guard let strip else { return }
    for index in strip.frames.indices {
      let shown = strip.frames[index].offsetBy(dx: -strip.scrollOffset, dy: 0).intersection(bounds)
      if !shown.isEmpty { addToolTip(shown, owner: self, userData: nil) }
    }
  }

  /// The tooltip of the tab under the pointer: its file's whole path.
  func toolTip(at point: NSPoint) -> String {
    guard let strip, let index = index(at: point), strip.items.indices.contains(index) else { return "" }
    return strip.items[index].tooltip
  }

  @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
    toolTip(at: point)
  }

  // MARK: the pointer

  private func point(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

  override func mouseMoved(with event: NSEvent) {
    pointer = point(event)
    pointerMoved()
  }
  /// The pointer is at `pointer` (or nowhere): the tab under it shows its ×, and when the pointer is on the × itself
  /// a round background comes behind it.
  func pointerMoved() {
    guard let strip else { return }
    let index = pointer.flatMap { index(at: $0) }
    strip.hoveredIndex = index
    var on = false
    if let index, let pointer { on = onClose(index, at: pointer) }
    if on != onTheClose {
      onTheClose = on
      needsDisplay = true
    }
  }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseExited(with event: NSEvent) {
    pointer = nil
    pointerMoved()
  }

  /// Whether a point of the row is on the × of tab `index`: the slot, with a little room around it, while the pointer
  /// is on that tab (the × is drawn only then).
  func onClose(_ index: Int, at point: NSPoint) -> Bool {
    guard let strip, strip.hoveredIndex == index else { return false }
    return convert(strip.closeFrame(index), from: strip).insetBy(dx: -2, dy: -2).contains(point)
  }

  override func mouseDown(with event: NSEvent) {
    guard let strip, let index = index(at: point(event)) else { return }
    strip.press = (index, point(event).x + strip.scrollOffset, onClose(index, at: point(event)))
    strip.dragOffset = nil
    strip.isDetaching = false
    pressPoint = point(event)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let strip, let press = strip.press, !press.closing else { return }
    let at = point(event)
    let moved = at.x + strip.scrollOffset - press.startX
    let upAndDown = pressPoint.map { abs(at.y - $0.y) } ?? 0
    guard strip.dragOffset != nil || abs(moved) >= TabStripView.dragDistance.sideways || upAndDown >= TabStripView.dragDistance.upAndDown else { return }
    dragPoint = at
    strip.dragOffset = moved
    needsDisplay = true
    // well above or below the row: the tab is coming out of the strip, and nothing scrolls under it
    strip.pointerIsOut = isOutOfStrip(at)
    strip.isDetaching = strip.pointerIsOut && strip.canDetach()
    if isOutOfStrip(at) { return stopAutoScroll() }
    // held near an edge with tabs past it: the row scrolls under the tab, which stays under the pointer
    let near = dragPoint!.x < TabStripView.fadeWidth || dragPoint!.x > bounds.maxX - TabStripView.fadeWidth
    if near, strip.overflows, autoScroll == nil {
      autoScroll = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.scrollWhileDragging() }
      }
    } else if !near {
      stopAutoScroll()
    }
  }

  private func scrollWhileDragging() {
    guard let strip, let press = strip.press, let dragPoint, strip.dragOffset != nil else { return stopAutoScroll() }
    let step: CGFloat = dragPoint.x < TabStripView.fadeWidth ? -8 : 8
    let before = strip.scrollOffset
    strip.scroll(to: before + step)
    guard strip.scrollOffset != before else { return stopAutoScroll() }
    strip.dragOffset = dragPoint.x + strip.scrollOffset - press.startX
    needsDisplay = true
  }

  func stopAutoScroll() {
    autoScroll?.invalidate()
    autoScroll = nil
  }

  override func mouseUp(with event: NSEvent) {
    stopAutoScroll()
    guard let strip, let press = strip.press else { return }
    let offset = strip.dragOffset
    strip.press = nil
    strip.dragOffset = nil
    needsDisplay = true
    let detaching = strip.isDetaching
    strip.isDetaching = false
    strip.pointerIsOut = false
    guard strip.items.indices.contains(press.index) else { return }
    if detaching, offset != nil {
      if let window { strip.onDetach?(press.index, window.convertPoint(toScreen: event.locationInWindow)) }
    } else if press.closing {
      if onClose(press.index, at: point(event)) { strip.onClose?(press.index) }
    } else if let offset {
      // let go out of the strip where a tab may not come out of it: nothing; in it, the tab goes where it is shown,
      // and a drag that did not take it to another place is a click
      guard !isOutOfStrip(point(event)) else { return }
      let target = strip.targetIndex(dragging: press.index, offset: offset)
      if target != press.index { strip.onMove?(press.index, target) } else { strip.onSelect?(press.index) }
    } else {
      strip.onSelect?(press.index)
    }
  }

  /// Whether a point is well above or below the row of tabs.
  private func isOutOfStrip(_ point: NSPoint) -> Bool {
    point.y < -TabStripView.detachDistance || point.y > bounds.height + TabStripView.detachDistance
  }

  /// The middle button closes the tab, as in a browser.
  override func otherMouseUp(with event: NSEvent) {
    // an event the mouse sends with no window has its place on the screen
    let place = event.window == nil ? window.map { convert($0.convertPoint(fromScreen: event.locationInWindow), from: nil) } : point(event)
    guard event.buttonNumber == 2, let place, let index = index(at: place) else { return super.otherMouseUp(with: event) }
    strip?.onClose?(index)
  }

  override func scrollWheel(with event: NSEvent) {
    let sideways = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
    let step = event.hasPreciseScrollingDeltas ? sideways : sideways * 12
    guard let strip, step != 0 else { return }
    strip.scroll(to: strip.scrollOffset - step)
  }

  // MARK: VoiceOver: each tab a button of its own

  override func isAccessibilityElement() -> Bool { false }
  override func accessibilityChildren() -> [Any]? {
    guard let strip else { return [] }
    return (0..<min(strip.items.count, strip.frames.count)).map { index in
      let element = TabAccessibilityElement()
      element.onPress = { [weak strip] in strip?.onSelect?(index) }
      element.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Close Tab") { [weak strip] in
        strip?.onClose?(index)
        return true
      }])
      element.setAccessibilityParent(self)
      element.setAccessibilityRole(.radioButton)
      element.setAccessibilityLabel(strip.items[index].title + (strip.items[index].isEdited ? ", edited" : ""))
      element.setAccessibilityValue(index == strip.selected)
      element.setAccessibilityFrameInParentSpace(convert(strip.shownFrame(index), from: strip))
      return element
    }
  }
}

/// A tab as VoiceOver finds it: pressed, it is chosen.
nonisolated final class TabAccessibilityElement: NSAccessibilityElement {
  /// Run on the main thread, where VoiceOver's press comes.
  nonisolated(unsafe) var onPress: (@MainActor () -> Void)?
  override func accessibilityPerformPress() -> Bool {
    let press = onPress
    MainActor.assumeIsolated { press?() }
    return true
  }
}
