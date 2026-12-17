import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The tabs in the strip at the top of the window, drawn by the app in place of the system's tab bar: one tab is the
/// file's name as before; more are tabs the person clicks, closes, drags and scrolls, however many there are. The
/// presses are sent to the window as the Mac sends them; the windows are never put on screen, and choosing a tab is
/// heard by the test instead of putting its window on screen.
@MainActor struct TabStripTests {
  let tests = WindowTabsTests()
  var app: WriteMDApp { tests.app }
  /// The tabs the person chose, in turn.
  final class Chosen { var tabs: [DocumentWindowController] = [] }
  let chosen = Chosen()

  init() {
    let chosen = self.chosen
    tests.app.showTab = { chosen.tabs.append($0) }
  }

  /// `count` tabs of one window, each a file named by `name`, the first the window the others are tabs of.
  func tabs(_ count: Int, width: CGFloat = 900, name: (Int) -> String = { "note \($0 + 1).md" }) -> [DocumentWindowController] {
    let first = tests.window(tests.file(name(0)))
    first.window.setContentSize(NSSize(width: width, height: 500))
    var made = [first]
    for index in 1..<max(1, count) {
      let tab = app.newTab(visibly: false, from: made.last)
      tab.open(path: tests.file(name(index)))
      made.append(tab)
    }
    made.forEach { $0.window.contentView?.layoutSubtreeIfNeeded() }
    return made
  }

  func titles(_ controller: DocumentWindowController) -> [String] { controller.tabStrip.items.map(\.title) }

  // MARK: presses, as the window hands them out

  func centre(of view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }

  /// The view a press went down on: the window sends it the drags and the release that follow, as AppKit does.
  final class Pressed { var view: NSView? }
  let pressed = Pressed()

  /// A press, a drag or a release at `point`, given to the view the window's own hit test finds there, as the window
  /// gives it. A window that is not on screen takes no events from the Mac, so the test hands them over itself.
  func send(_ type: NSEvent.EventType, at point: NSPoint, to controller: DocumentWindowController) {
    let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                   pressure: type == .leftMouseUp ? 0 : 1)!
    switch type {
    case .leftMouseDown:
      pressed.view = target(at: point, in: controller)
      pressed.view?.mouseDown(with: event)
    case .leftMouseDragged: pressed.view?.mouseDragged(with: event)
    default:
      pressed.view?.mouseUp(with: event)
      pressed.view = nil
    }
  }

  /// A click on a tab, or on a button: the press must land on it through the window's hit test.
  func click(_ view: NSView, in controller: DocumentWindowController) {
    #expect(target(at: centre(of: view), in: controller) === view, "a press there does not reach \(type(of: view))")
    if let button = view as? NSButton {
      button.performClick(nil)
    } else {
      send(.leftMouseDown, at: centre(of: view), to: controller)
      send(.leftMouseUp, at: centre(of: view), to: controller)
    }
  }

  /// The middle of a tab as it is shown in its strip, in the window.
  func tab(_ index: Int, in controller: DocumentWindowController) -> NSPoint {
    let frame = controller.tabStrip.shownFrame(index)
    return controller.tabStrip.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
  }

  /// A click at a point: down and up there, as the window hands them out.
  func click(at point: NSPoint, in controller: DocumentWindowController) {
    send(.leftMouseDown, at: point, to: controller)
    send(.leftMouseUp, at: point, to: controller)
  }

  /// The pointer moved to a point over the strip's row.
  func hover(at point: NSPoint, in controller: DocumentWindowController) {
    let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0, windowNumber: controller.window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    controller.tabStrip.row.mouseMoved(with: event)
  }

  /// What the window's frame view finds under a point in the window: what a press there goes to.
  func target(at point: NSPoint, in controller: DocumentWindowController) -> NSView? {
    let frame = controller.window.contentView!.superview!
    return frame.hitTest(frame.convert(point, from: nil))
  }

  // MARK: one tab and more

  @Test func oneTabIsTheFilesNameAsBeforeAndMoreAreTabsInTheStrip() async throws {
    let one = tabs(1)[0]
    #expect(one.tabStrip.isHidden)
    #expect(!one.headerTitle.isHidden)
    #expect(one.headerTitle.shownName == "note 1.md")
    let two = app.newTab(visibly: false, from: one)
    two.open(path: tests.file("other.md"))
    for (index, controller) in [one, two].enumerated() {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      #expect(!controller.tabStrip.isHidden)
      #expect(controller.headerTitle.isHidden)
      #expect(titles(controller) == ["note 1.md", "other.md"])
      // each window's own tab is the one shown selected: it is the window on screen when its strip is
      #expect(controller.tabStrip.selected == index)
      #expect(controller.tabStrip.frames.count == 2)
      // in the row of the three buttons, clear of them, as tall as the strip: no second row
      let zoom = try #require(controller.window.standardWindowButton(.zoomButton))
      let buttons = zoom.convert(zoom.bounds, to: nil)
      let strip = controller.tabStrip.convert(controller.tabStrip.bounds, to: nil)
      #expect(strip.minX > buttons.maxX)
      #expect(strip.minY < buttons.midY && strip.maxY > buttons.midY)
      #expect(strip.height == controller.headerHeight)
    }
    // the second closed: the first shows its name again
    two.window.close()
    #expect(one.tabStrip.isHidden && !one.headerTitle.isHidden)
    tests.closeAll([app])
  }

  @Test func aTabShowsItsDotWhileUnsavedAndItsPathAsItsTooltip() async throws {
    let made = tabs(2)
    made[1].textView.insertText("More. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle()
    #expect(made[0].tabStrip.items.map(\.isEdited) == [false, true])
    #expect(made[0].tabStrip.title(1).string.hasPrefix("● "))
    #expect(!made[0].tabStrip.title(0).string.contains("●"))
    let row = made[0].tabStrip.row
    #expect(row.toolTip(at: row.convert(tab(1, in: made[0]), from: nil)) == made[1].path)
    // saved: the dot goes, in every strip of the group
    made[1].save()
    #expect(made[0].tabStrip.items.map(\.isEdited) == [false, false])
    tests.closeAll([app])
  }

  @Test func filesOfTheSameNameShowTheFolderThatTellsThemApart() {
    #expect(TabTitles.titles([("notes.md", "/a/Lisbon/notes.md"), ("notes.md", "/a/Porto/notes.md"), ("plan.md", "/a/plan.md")])
            == ["notes.md — Lisbon", "notes.md — Porto", "plan.md"])
    // the nearest folders alike: as many as tell them apart
    #expect(TabTitles.titles([("notes.md", "/x/2025/trip/notes.md"), ("notes.md", "/x/2026/trip/notes.md")])
            == ["notes.md — 2025/trip", "notes.md — 2026/trip"])
    // untitled texts keep their name
    #expect(TabTitles.titles([("Untitled.md", nil), ("Untitled.md", nil)]) == ["Untitled.md", "Untitled.md"])
    // in the strip
    for folder in ["Lisbon", "Porto"] {
      try? FileManager.default.createDirectory(at: tests.folder.appendingPathComponent(folder), withIntermediateDirectories: true)
    }
    let first = tests.window(tests.file("Lisbon/notes.md"))
    let second = app.newTab(visibly: false, from: first)
    second.open(path: tests.file("Porto/notes.md"))
    #expect(titles(first) == ["notes.md — Lisbon", "notes.md — Porto"])
    tests.closeAll([app])
  }

  // MARK: clicking, closing, dragging, +

  @Test func clickingATabChoosesIt() throws {
    let made = tabs(3)
    // the press lands on the tab, through the title area over it
    #expect(target(at: tab(2, in: made[0]), in: made[0]) === made[0].tabStrip.row)
    click(at: tab(2, in: made[0]), in: made[0])
    #expect(chosen.tabs.map(\.name) == ["note 3.md"])
    click(at: tab(0, in: made[2]), in: made[2])
    #expect(chosen.tabs.map(\.name) == ["note 3.md", "note 1.md"])
    tests.closeAll([app])
  }

  @Test func theStripsEmptyRoomStillMovesTheWindow() {
    let made = tabs(2)
    let strip = made[0].tabStrip
    let empty = strip.convert(NSPoint(x: strip.bounds.maxX - 4, y: strip.bounds.midY), to: nil)
    // not one of the app's views: the title area's own, which moves the window
    let hit = target(at: empty, in: made[0])
    #expect(hit !== strip && hit !== strip.row && hit !== strip.plus)
    // and the gap between two tabs moves it too
    let gap = strip.convert(NSPoint(x: strip.shownFrame(0).maxX + TabStripView.gap / 2, y: strip.bounds.midY), to: nil)
    #expect(target(at: gap, in: made[0]) !== strip.row)
    #expect(!strip.row.mouseDownCanMoveWindow)
    tests.closeAll([app])
  }

  @Test func hoveringATabShowsItsCloseButtonWhichClosesItAskingAboutItsText() async throws {
    // a saved file's tab closes at once, its changes written; an untitled text's is asked about
    let made = tabs(1) + [app.newTab(visibly: false)]
    made.forEach { $0.window.contentView?.layoutSubtreeIfNeeded() }
    let person = WindowTabsTests.Person()
    made.forEach { tests.listen($0, as: person) }
    let strip = made[0].tabStrip
    #expect(strip.hoveredIndex == nil)
    hover(at: tab(1, in: made[0]), in: made[0])
    #expect(strip.hoveredIndex == 1)
    // its text unsaved: the question first, and Cancel keeps it
    made[1].textView.insertText("Words. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle()
    person.answers = [.cancel]
    let close = strip.closeFrame(1)
    let onClose = strip.convert(NSPoint(x: close.midX, y: close.midY), to: nil)
    #expect(target(at: onClose, in: made[0]) === strip.row)
    click(at: onClose, in: made[0])
    await tests.settle()
    #expect(person.asked.count == 1)
    #expect(app.controllers.count == 2)
    #expect(chosen.tabs.isEmpty)   // a press on the × does not choose the tab
    // the pointer gone: no ×, and a press there chooses the tab instead
    strip.row.mouseExited(with: NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                                        windowNumber: made[0].window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
    #expect(strip.hoveredIndex == nil)
    click(at: onClose, in: made[0])
    #expect(chosen.tabs.count == 1 && person.asked.count == 1)
    // the middle button closes too; Don't Save lets it go
    person.answers = [.dontSave]
    // as the mouse sends it: its place on the screen, the tab's
    let onScreen = made[0].window.convertPoint(toScreen: tab(1, in: made[0]))
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let made2 = try #require(CGEvent(mouseEventSource: nil, mouseType: .otherMouseUp, mouseCursorPosition: CGPoint(x: onScreen.x, y: top - onScreen.y), mouseButton: .center))
    let middle = try #require(NSEvent(cgEvent: made2))
    #expect(middle.buttonNumber == 2)
    strip.row.otherMouseUp(with: middle)
    await tests.settle()
    #expect(person.asked.count == 2)
    #expect(app.controllers.map(\.name) == ["note 1.md"])
    #expect(made[0].tabStrip.isHidden)
    tests.closeAll([app])
  }

  @Test func draggingATabPutsItWhereItIsLetGoAndKeepsTheSelectedTab() async throws {
    let made = tabs(4)
    let strip = made[0].tabStrip
    let group = try #require(made[0].window.tabGroup)
    let selected = group.selectedWindow
    // the first tab dragged past the third
    let start = tab(0, in: made[0])
    let end = tab(2, in: made[0])
    send(.leftMouseDown, at: start, to: made[0])
    for step in 1...10 {
      send(.leftMouseDragged, at: NSPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 10, y: start.y), to: made[0])
    }
    send(.leftMouseUp, at: end, to: made[0])
    #expect(tests.names(tests.tabs(of: made[0])) == ["note 2.md", "note 3.md", "note 1.md", "note 4.md"])
    #expect(titles(made[0]) == ["note 2.md", "note 3.md", "note 1.md", "note 4.md"])
    #expect(titles(made[3]) == ["note 2.md", "note 3.md", "note 1.md", "note 4.md"])
    #expect(made[0].tabStrip.selected == 2)
    // a drag is not a click
    #expect(chosen.tabs.isEmpty)
    #expect(group.selectedWindow === selected)
    // the new order is kept for the next launch at once
    let kept = SettingsStore(fileURL: tests.store.fileURL).openWindows
    let order = kept.sorted { ($0.tab?.index ?? 0) < ($1.tab?.index ?? 0) }.map { ($0.path! as NSString).lastPathComponent }
    #expect(order == ["note 2.md", "note 3.md", "note 1.md", "note 4.md"])
    // the last dragged to the front, by the app's own door
    app.moveTab(from: 3, to: 0, besides: made[0])
    #expect(tests.names(tests.tabs(of: made[0])) == ["note 4.md", "note 2.md", "note 3.md", "note 1.md"])
    #expect(group.selectedWindow === selected)
    tests.closeAll([app])
  }

  @Test func thePlusMakesANewTabAfterTheLast() throws {
    let made = tabs(3)
    click(made[1].tabStrip.plus, in: made[1])
    #expect(app.controllers.count == 4)
    let added = try #require(app.controllers.last)
    #expect(chosen.tabs.last === added)   // shown, which selects it
    #expect(added.isEmptyUntitled)
    // after the tab whose strip it is in, as ⌘T puts it after the tab in front
    #expect(tests.tabs(of: made[0]).map(\.name) == ["note 1.md", "note 2.md", "Untitled.md", "note 3.md"])
    #expect(made[0].tabStrip.items.count == 4)
    tests.closeAll([app])
  }

  // MARK: many tabs

  /// The strip in a window with `count` tabs, `width` wide, as the window of the tab at `index` shows it.
  @Test(arguments: [(1, 900), (2, 500), (5, 500), (12, 900), (12, 500), (30, 500), (30, 1400), (60, 500), (60, 1400)])
  func manyTabsNeverBreakTheStrip(count: Int, width: Int) throws {
    let made = tabs(count, width: CGFloat(width), name: { $0 % 3 == 0 ? "a much longer name for a note about the trip \($0).md" : "n\($0).md" })
    for index in Set([0, count / 2, count - 1]) {
      let controller = made[index]
      let strip = controller.tabStrip
      controller.window.contentView?.layoutSubtreeIfNeeded()
      if count == 1 { #expect(strip.isHidden); continue }
      #expect(strip.frames.count == count)
      // one row, in the strip, clear of the three buttons
      #expect(Set(strip.frames.indices.map { strip.shownFrame($0).minY }).count == 1)
      #expect(strip.row.frame.minY >= 0 && strip.row.frame.maxY <= strip.bounds.maxY)
      let zoom = try #require(controller.window.standardWindowButton(.zoomButton))
      #expect(strip.convert(strip.bounds, to: nil).minX > zoom.convert(zoom.bounds, to: nil).maxX)
      #expect(strip.row.frame.maxX <= strip.plus.frame.minX)
      #expect(strip.plus.frame.maxX <= strip.bounds.maxX)
      // never narrower than the least width, and never wider than the most
      #expect(strip.frames.allSatisfy { $0.width >= TabStripView.minimumPillWidth && $0.width <= TabStripView.maximumPillWidth })
      // its own tab in view, clear of the faded edges
      let shown = strip.shownRect
      let own = strip.frames[index]
      #expect(own.minX >= shown.minX && own.maxX <= shown.maxX, "tab \(index) of \(count) at \(width) is out of view")
      // the faded edges are where tabs are cut off, and only there
      #expect(strip.fadedEdges.left == (shown.minX > 0.5))
      #expect(strip.fadedEdges.right == (shown.maxX < strip.frames.last!.maxX - 0.5))
      if strip.overflows {
        #expect(strip.frames.indices.allSatisfy { strip.frames[$0].width == TabStripView.minimumPillWidth || strip.naturalWidth($0) <= TabStripView.minimumPillWidth })
      }
    }
    tests.closeAll([app])
  }

  @Test func aLongNameLosesItsMiddleAndTheWheelScrollsTheTabs() async throws {
    let made = tabs(30, width: 500, name: { "a long name for the notes about the trip to Lisbon, part \($0 + 1).md" })
    let strip = made[0].tabStrip
    #expect(strip.overflows)
    #expect(strip.scrollOffset == 0)
    #expect(strip.fadedEdges == (false, true))
    let style = strip.title(0).attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    #expect(style?.lineBreakMode == .byTruncatingMiddle)
    #expect(strip.naturalWidth(0) > strip.frames[0].width)   // the long name does not fit, and loses its middle
    // a mouse's wheel, turned down, scrolls them sideways
    let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0))
    strip.row.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
    #expect(strip.scrollOffset > 0)
    #expect(strip.fadedEdges.left)
    // never past the ends
    strip.scroll(to: 1_000_000)
    #expect(strip.scrollOffset + strip.row.frame.width == strip.frames.last!.maxX)
    #expect(strip.fadedEdges == (true, false))
    strip.scroll(to: -50)
    #expect(strip.scrollOffset == 0)
    tests.closeAll([app])
  }

  @Test func theSelectedTabIsScrolledIntoViewAsTabsAreAdded() {
    let made = tabs(20, width: 500)
    // each new tab's window shows itself in view at the end
    let last = made[19].tabStrip
    #expect(last.scrollOffset > 0)
    let added = app.newTab(visibly: false, from: made[19])
    added.window.contentView?.layoutSubtreeIfNeeded()
    let shown = added.tabStrip.shownRect
    #expect(added.tabStrip.frames[20].maxX <= shown.maxX)
    tests.closeAll([app])
  }

  // MARK: the system's tab bar

  @Test func theSystemsTabBarIsNeverShownHoweverTheGroupChanges() async throws {
    let made = tabs(3)
    func hidden() -> Bool { app.controllers.allSatisfy { $0.window.titlebarAccessoryViewControllers.allSatisfy(\.isHidden) } }
    #expect(hidden())
    made[1].window.close()
    _ = app.newTab(visibly: false, from: made[0])
    await tests.settle(0.2)
    #expect(hidden())
    // a tab put back with ⇧⌘T
    _ = app.reopenClosedFile(visibly: false)
    await tests.settle(0.2)
    #expect(hidden())
    for controller in app.controllers {
      #expect(controller.window.contentView!.bounds.height - controller.window.contentLayoutRect.maxY == controller.headerHeight)
    }
    tests.closeAll([app])
  }
}
