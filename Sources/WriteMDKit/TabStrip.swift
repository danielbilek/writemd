/* The tabs of a window, drawn by the app in the strip at the top, beside the window's three buttons, where the file's
   name is while the window has one tab. Each tab is a window of a real tab group (App.swift): the system's own tab bar
   is kept hidden, and this strip shows the group in the profile's colours. Many tabs do not break it: the tabs narrow
   down to a least width, their names losing their middle, and past that the strip scrolls sideways, keeping the
   selected tab in view, with its cut edges faded.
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
  static let padding: CGFloat = 10, closeSize: CGFloat = 16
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
  /// The tab under the pointer, which shows its ×.
  var hoveredIndex: Int? { didSet { if hoveredIndex != oldValue { row.needsDisplay = true } } }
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

  func apply(_ palette: Palette) {
    self.palette = palette
    measured = [:]
    plus.attributedTitle = NSAttributedString(string: "+", attributes: [
      .font: NSFont.systemFont(ofSize: 15, weight: .regular), .foregroundColor: palette.headerTextMuted,
    ])
    needsLayout = true
    row.needsDisplay = true
  }

  // MARK: titles

  private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .medium)
  private static let selectedTitleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)

  /// A tab's title as drawn: the dot first while unsaved, the name losing its middle when it does not fit.
  func title(_ index: Int) -> NSAttributedString {
    let item = items[index], isSelected = index == selected
    let color = (isSelected ? palette?.headerTextSecondary : palette?.headerTextMuted) ?? .labelColor
    let oneLine = NSMutableParagraphStyle()
    oneLine.lineBreakMode = .byTruncatingMiddle
    oneLine.alignment = .center
    let title = NSMutableAttributedString()
    if item.isEdited {
      title.append(NSAttributedString(string: "● ", attributes: [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: palette?.headerTextMuted ?? color, .baselineOffset: 1.5]))
    }
    title.append(NSAttributedString(string: item.title, attributes: [.font: isSelected ? Self.selectedTitleFont : Self.titleFont, .foregroundColor: color]))
    title.addAttribute(.paragraphStyle, value: oneLine, range: NSRange(location: 0, length: title.length))
    return title
  }

  /// How wide a tab would be for its whole title, with room for the × beside it.
  func naturalWidth(_ index: Int) -> CGFloat {
    let key = (items[index].isEdited ? "●" : "") + (index == selected ? "B" : "R") + items[index].title
    let width: CGFloat
    if let known = measured[key] {
      width = known
    } else {
      width = title(index).size().width.rounded(.up)
      measured[key] = width
    }
    return width + 2 * Self.padding + Self.closeSize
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
    if let pointer = row.pointer { hoveredIndex = row.index(at: pointer) }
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
  /// Where a tab's × is, in the strip; it is drawn while the pointer is over the tab.
  func closeFrame(_ index: Int) -> NSRect {
    let frame = shownFrame(index)
    return NSRect(x: frame.maxX - Self.padding / 2 - Self.closeSize, y: frame.midY - Self.closeSize / 2, width: Self.closeSize, height: Self.closeSize)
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
      let title = strip.title(index)
      let height = title.size().height.rounded(.up)
      let room: CGFloat = isHovered ? TabStripView.closeSize : 0
      title.draw(with: NSRect(x: shown.minX + TabStripView.padding, y: (shown.midY - height / 2).rounded(),
                              width: max(0, shown.width - 2 * TabStripView.padding - room), height: height),
                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      if isHovered {
        let close = convert(strip.closeFrame(index), from: strip)
        let mark = NSAttributedString(string: "×", attributes: [
          .font: NSFont.systemFont(ofSize: 13, weight: .medium),
          .foregroundColor: isSelected ? palette.headerTextSecondary : palette.headerTextMuted,
        ])
        let size = mark.size()
        mark.draw(at: NSPoint(x: close.midX - size.width / 2, y: close.midY - size.height / 2))
      }
    }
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
    strip?.hoveredIndex = index(at: point(event))
  }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseExited(with event: NSEvent) {
    pointer = nil
    strip?.hoveredIndex = nil
  }

  private func onClose(_ index: Int, at point: NSPoint) -> Bool {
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
