import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The outline at the window's left, as a person uses it: View > Show Outline and ⌃⌘O, the headings it lists, the one
/// marked as the caret moves, a click on one, its edge dragged, in windows that are never put on screen. The outline is
/// found as a person or VoiceOver finds it, by what it shows and says, so these run on a build without it too, and fail
/// there.
@MainActor struct OutlineTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// Timers and the main queue's next turn: the window reads the headings a moment after the typing stops.
  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.2) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
  }

  /// Waits, at most `timeout` seconds, until `done`.
  func wait(_ timeout: Double = 3, until done: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while Date() < end {
      if done() { return true }
      await settle(0.02)
    }
    return done()
  }

  // MARK: the menu

  func viewItem(_ title: String, in app: WriteMDApp? = nil) -> NSMenuItem? {
    (app ?? self.app).makeMenu().items.first { $0.submenu?.title == "View" }?.submenu?.items.first { $0.title == title }
  }

  /// Chooses View > `title`, as a click on it does.
  func choose(_ title: String, in app: WriteMDApp? = nil) async {
    guard let item = viewItem(title, in: app), let action = item.action else { Issue.record("View has no \(title)"); return }
    NSApp.sendAction(action, to: item.target, from: item)
    await settle()
  }

  func showOutline() async { await choose("Show Outline") }

  // MARK: the outline, as it is found on screen

  /// The list of headings when it is shown: the table VoiceOver calls "Outline".
  static func table(in controller: DocumentWindowController) -> NSTableView? {
    controller.window.contentView?.layoutSubtreeIfNeeded()
    func find(_ view: NSView) -> NSTableView? {
      if let table = view as? NSTableView, table.accessibilityLabel() == "Outline" { return table }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    // the list itself is hidden while there are no headings; the column it is in is what is shown or not
    guard let root = controller.window.contentView, let table = find(root),
          let column = table.enclosingScrollView?.superview, !column.isHiddenOrHasHiddenAncestor, column.frame.width > 0 else { return nil }
    return table
  }
  var table: NSTableView? { Self.table(in: controller) }

  /// The column the outline is drawn in: the table's scroll view's parent.
  static func column(in controller: DocumentWindowController) -> NSView? { table(in: controller)?.enclosingScrollView?.superview }

  /// Each row's cell, made if it is not on screen.
  func cells(_ table: NSTableView) -> [NSTableCellView] {
    (0..<table.numberOfRows).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView }
  }

  /// What VoiceOver says for each heading.
  var spoken: [String] { table.map { cells($0).map { $0.accessibilityLabel() ?? "" } } ?? [] }
  /// The titles as they are drawn.
  var titles: [String] { table.map { cells($0).map { $0.textField?.stringValue ?? "" } } ?? [] }

  /// The row of the heading that is marked, as VoiceOver hears it.
  var marked: Int? {
    guard let table else { return nil }
    return (0..<table.numberOfRows).first { table.rowView(atRow: $0, makeIfNecessary: true)?.isAccessibilitySelected() == true }
  }

  /// A click on the heading in `row`, scrolled to first, where the mouse would be.
  func click(row: Int) async {
    guard let table, let root = controller.window.contentView else { Issue.record("no outline"); return }
    table.scrollRowToVisible(row)
    root.layoutSubtreeIfNeeded()
    let rect = table.convert(table.rect(ofRow: row), to: nil)
    let point = NSPoint(x: rect.minX + 30, y: rect.midY)
    let hit = root.hitTest(root.convert(point, from: nil))
    #expect(hit === table, "the click lands on \(String(describing: hit))")
    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    hit?.mouseDown(with: event)
    await settle(0.2)
  }

  /// The strip over the outline's right edge that VoiceOver calls a splitter.
  static func edge(in controller: DocumentWindowController) -> NSView? {
    func find(_ view: NSView) -> NSView? {
      // the sidebar's edge, which resizes the outline: called the outline's before there were two views
      if view.accessibilityRole() == .splitter, ["Sidebar width", "Outline width"].contains(view.accessibilityLabel() ?? ""), !view.isHiddenOrHasHiddenAncestor { return view }
      for sub in view.subviews { if let found = find(sub) { return found } }
      return nil
    }
    return controller.window.contentView.flatMap(find)
  }

  /// The edge taken where it is and dragged `dx` points to the right, then let go.
  func drag(edgeBy dx: CGFloat) async {
    guard let root = controller.window.contentView, let edge = Self.edge(in: controller) else { Issue.record("no edge to drag"); return }
    root.layoutSubtreeIfNeeded()
    let rect = edge.convert(edge.bounds, to: nil)
    let start = NSPoint(x: rect.midX, y: rect.midY)
    let hit = root.hitTest(root.convert(start, from: nil))
    #expect(hit === edge)
    func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: start.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    edge.mouseDown(with: event(.leftMouseDown, start.x))
    edge.mouseDragged(with: event(.leftMouseDragged, start.x + dx / 2))
    edge.mouseDragged(with: event(.leftMouseDragged, start.x + dx))
    edge.mouseUp(with: event(.leftMouseUp, start.x + dx))
    await settle()
  }

  // MARK: texts

  static let headings = """
    # Trip to Lisbon

    Notes for the week.

    ## **Plan**

    ### Monday

    Alfama in the morning.

    ### Tuesday ###

    Packing list
    ------------

    ```swift
    # not a heading, in code
    ```

        # not a heading, indented code

    <div>
    # not a heading, in HTML
    </div>

    #### Four with `code` and [a link](https://example.com)
    ##### Five \\*starred\\* and _so_ on
    ###### Six

    > ## Quoted

    Budget
    and costs
    ======

    """

  /// A text long enough to scroll: `count` sections, each a heading and paragraphs under it.
  static func long(_ count: Int = 12) -> String {
    let paragraph = "Alfama in the morning, the tram up to the castle after lunch, and the river walk back at sunset.\n\n"
    return (1...count).map { "\($0 % 3 == 1 ? "#" : "##") Section \($0)\n\n" + String(repeating: paragraph, count: 8) }.joined()
  }

  /// Where the heading of section `n` of `long` starts, and where its title starts.
  func section(_ n: Int) -> (line: Int, title: Int) {
    let text = controller.textView.string as NSString
    let marks = n % 3 == 1 ? "# " : "## "
    let line = text.range(of: "\(marks)Section \(n)\n").location
    return (line, line + marks.count)
  }

  /// Where the line `character` is on is, from the top of what the editor shows.
  func fromTop(_ character: Int, in view: NSTextView? = nil) -> CGFloat {
    let text = view ?? controller.textView
    let layout = text.layoutManager!
    layout.ensureLayout(forCharacterRange: NSRange(location: character, length: 1))
    let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: character), effectiveRange: nil)
    return line.minY + text.textContainerOrigin.y - text.enclosingScrollView!.contentView.bounds.minY
  }

  // MARK: the toggle

  @Test func theOutlineIsOffByDefault() {
    #expect(table == nil)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    #expect(controller.textView.enclosingScrollView!.convert(controller.textView.enclosingScrollView!.bounds, to: nil).minX == 0)
  }

  @Test func viewShowOutlineShowsItInEveryWindowAndTheNextLaunchKeepsIt() async {
    let other = app.newWindow(visibly: false)
    let item = viewItem("Show Outline")
    #expect(item?.keyEquivalent == "o")
    #expect(item?.keyEquivalentModifierMask == [.command, .control])
    await showOutline()
    #expect(table != nil)
    #expect(Self.table(in: other) != nil)
    #expect(viewItem("Hide Outline") != nil)
    #expect(viewItem("Show Outline") == nil)

    // a new launch: the settings read again from their file
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    let next = again.newWindow(visibly: false)
    #expect(Self.table(in: next) != nil)
    #expect(viewItem("Hide Outline", in: again) != nil)

    await choose("Hide Outline")
    #expect(table == nil)
    #expect(Self.table(in: other) == nil)
    let third = WriteMDApp(store: SettingsStore(fileURL: store.fileURL)).newWindow(visibly: false)
    #expect(Self.table(in: third) == nil)
  }

  @Test func controlCommandOTogglesTheOutline() async {
    let menu = app.makeMenu()
    func press() -> Bool {
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .control], timestamp: 0,
                                   windowNumber: controller.window.windowNumber, context: nil, characters: "\u{0F}",
                                   charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31)!
      return menu.performKeyEquivalent(with: event)
    }
    #expect(press())
    await settle()
    #expect(table != nil)
    #expect(press())
    await settle()
    #expect(table == nil)
  }

  // MARK: what it lists

  @Test func itListsTheHeadingsWithTheirLevelsAndNotThoseInCodeOrHTML() async {
    controller.open(path: file("trip.md", Self.headings))
    await showOutline()
    #expect(titles == ["Trip to Lisbon", "Plan", "Monday", "Tuesday", "Packing list", "Four with code and a link",
                       "Five *starred* and so on", "Six", "Quoted", "Budget and costs"])
    #expect(spoken == ["Trip to Lisbon, heading level 1", "Plan, heading level 2", "Monday, heading level 3",
                       "Tuesday, heading level 3", "Packing list, heading level 2", "Four with code and a link, heading level 4",
                       "Five *starred* and so on, heading level 5", "Six, heading level 6", "Quoted, heading level 2",
                       "Budget and costs, heading level 1"])
    // indented by level
    guard let table else { return }
    let x = cells(table).map { $0.textField!.frame.minX }
    #expect(x[0] < x[1] && x[1] < x[2] && x[2] == x[3] && x[3] < x[5] && x[5] < x[6] && x[6] < x[7])
    #expect(x[0] == x[9])
  }

  @Test func aTextWithoutHeadingsSaysSoAndATypedHeadingIsListedOnceTheTypingStops() async throws {
    await showOutline()
    let column = try #require(Self.column(in: controller))
    func shows(_ words: String) -> Bool {
      func find(_ view: NSView) -> Bool {
        if let label = view as? NSTextField, label.stringValue == words, !label.isHiddenOrHasHiddenAncestor { return true }
        return view.subviews.contains(where: find)
      }
      return find(column)
    }
    #expect(shows("No headings"))
    controller.open(path: file("plain.md", "Just words.\n\n"))
    #expect(shows("No headings"))
    controller.textView.setSelectedRange(NSRange(location: 13, length: 0))
    controller.textView.insertText("## Fresh", replacementRange: controller.textView.selectedRange())
    await settle(0.05)
    #expect(titles.isEmpty)   // not after each key
    #expect(await wait { titles == ["Fresh"] })
    #expect(!shows("No headings"))
  }

  /// Only real HTML tags are taken out of a title: what is in code, escaped or an autolink stays as it reads.
  @Test func titlesKeepTheirCodeEscapesAndAutolinksAndLoseOnlyRealTags() async {
    controller.open(path: file("tags.md", """
      # The `<div>` element

      # Vec`<T>`

      # An escaped \\<b\\> tag

      # See <https://x.y>

      # Real <b>bold</b> tag

      ## A <span class="x">span</span> and `a < b > c`

      """))
    await showOutline()
    #expect(titles == ["The <div> element", "Vec<T>", "An escaped <b> tag", "See https://x.y", "Real bold tag", "A span and a < b > c"])
  }

  @Test func longTitlesAreCutShortWithTheWholeTitleAsATooltip() async throws {
    let title = "A very long heading that goes on and on well past the width of the outline column"
    controller.open(path: file("long-title.md", "# \(title)\n"))
    await showOutline()
    let table = try #require(table)
    let cell = try #require(cells(table).first)
    #expect(cell.toolTip == title)
    let label = try #require(cell.textField)
    #expect(label.lineBreakMode == .byTruncatingTail)
    #expect(label.frame.maxX <= cell.bounds.maxX)
    #expect(label.attributedStringValue.size().width > label.frame.width)
  }

  // MARK: the heading the caret is in

  @Test func theHeadingTheCaretIsInIsMarkedAndFollowsTheCaret() async {
    controller.open(path: file("trip.md", Self.headings))
    await showOutline()
    let text = controller.textView.string as NSString
    let view = controller.textView
    view.setSelectedRange(NSRange(location: text.range(of: "Alfama").location, length: 0))
    await settle(0.05)
    #expect(marked == 2)   // Monday
    view.setSelectedRange(NSRange(location: text.range(of: "Budget").location + 2, length: 0))
    await settle(0.05)
    #expect(marked == 9)
    view.setSelectedRange(NSRange(location: text.range(of: "not a heading, in code").location, length: 0))
    await settle(0.05)
    #expect(marked == 4)   // Packing list: the code is under it
    view.setSelectedRange(NSRange(location: 0, length: 0))
    await settle(0.05)
    #expect(marked == 0)
  }

  // MARK: a click

  @Test func aClickOnAHeadingTakesTheTextThereWithTheCaretAtItsTitle() async {
    controller.open(path: file("long.md", Self.long()))
    await showOutline()
    controller.window.makeFirstResponder(nil)
    await click(row: 8)
    let target = section(9)
    #expect(controller.textView.selectedRange() == NSRange(location: target.title, length: 0))
    #expect(controller.window.firstResponder === controller.textView)
    let top = fromTop(target.line)
    #expect(top >= 0 && top <= 40, "the heading is \(top) points from the top")
    #expect(marked == 8)

    await click(row: 1)
    #expect(controller.textView.selectedRange().location == section(2).title)
    #expect(fromTop(section(2).line) >= 0 && fromTop(section(2).line) <= 40)
  }

  @Test func sideBySideThePreviewFollowsAClick() async {
    controller.window.setContentSize(NSSize(width: 1100, height: 700))   // room for the outline and two panes
    controller.open(path: file("long.md", Self.long()))
    controller.toggleSplitView()
    await showOutline()
    await settle(0.3)
    #expect(controller.preview.scrollView.contentView.bounds.minY == 0)
    await click(row: 10)
    let editor = controller.textView.enclosingScrollView!.contentView.bounds.minY
    let preview = controller.preview.scrollView.contentView.bounds.minY
    #expect(editor > 0 && preview > 0)
    #expect(controller.window.firstResponder === controller.textView)
    #expect(controller.textView.selectedRange().location == section(11).title)
    controller.toggleSplitView()
  }

  /// In the preview alone: a click scrolls it to the heading, and the mark is the heading at its top as it is scrolled.
  @Test func inThePreviewAloneAClickScrollsItAndTheMarkFollowsItsTop() async throws {
    controller.open(path: file("long.md", Self.long()))
    controller.togglePreview()
    await showOutline()
    await settle(0.3)
    await click(row: 6)
    let preview = controller.preview
    #expect(controller.window.firstResponder === preview.textView)
    let heading = fromTop((preview.textView.string as NSString).range(of: "Section 7").location, in: preview.textView)
    #expect(heading >= 0 && heading <= 40, "the heading is \(heading) points from the top")
    #expect(marked == 6)
    // a turn of the wheel by a point or two keeps it
    let clip = preview.scrollView.contentView
    clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 2))
    preview.scrollView.reflectScrolledClipView(clip)
    await settle(0.1)
    #expect(marked == 6)

    // scrolled back up by hand, the mark goes with it
    let place = (preview.textView.string as NSString).range(of: "Section 3").location
    DocumentWindowController.scroll(preview.textView, in: preview.scrollView, toCharacter: place)
    await settle(0.1)
    #expect(marked == 2)
    clip.scroll(to: .zero)
    preview.scrollView.reflectScrolledClipView(clip)
    await settle(0.1)
    #expect(marked == 0)
    controller.togglePreview()
  }

  // MARK: its size and place

  /// 220 points on a fresh install, between 200 and 360 when dragged (150 to 320, 190 at first, before the sidebar
  /// had three views).
  @Test func draggingTheEdgeResizesItBetween200And360AndEveryWindowKeepsTheWidth() async throws {
    let other = app.newWindow(visibly: false)
    controller.window.setContentSize(NSSize(width: 1000, height: 600))
    other.window.setContentSize(NSSize(width: 1000, height: 600))
    await showOutline()
    let column = try #require(Self.column(in: controller))
    #expect(column.frame.width == 220)
    await drag(edgeBy: 60)
    #expect(column.frame.width == 280)
    #expect(Self.column(in: other)?.frame.width == 280)
    await drag(edgeBy: 300)
    #expect(column.frame.width == 360)
    await drag(edgeBy: -400)
    #expect(column.frame.width == 200)
    await drag(edgeBy: 70)
    #expect(column.frame.width == 270)
    let next = WriteMDApp(store: SettingsStore(fileURL: store.fileURL)).newWindow(visibly: false)
    #expect(Self.column(in: next)?.frame.width == 270)
  }

  /// A width kept before the limits were raised: one below 200 opens at 200, one above the old 320 stays.
  @Test func aKeptWidthBelowTheMinimumOpensAtTheMinimum() async throws {
    for (saved, opens) in [(150.0, 200.0), (190, 200), (340, 340), (400, 360)] {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)/config.json")
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try #"{"outlineShown": true, "outlineWidth": \#(saved)}"#.write(to: url, atomically: true, encoding: .utf8)
      let kept = SettingsStore(fileURL: url)
      #expect(kept.outlineWidth == opens, "saved \(saved)")
      let window = WriteMDApp(store: kept).newWindow(visibly: false)
      window.window.setContentSize(NSSize(width: 1000, height: 600))
      window.open(path: file("kept.md", Self.headings))
      await settle()
      #expect(Self.column(in: window)?.frame.width == CGFloat(opens), "saved \(saved)")
    }
  }

  @Test func inANarrowWindowTheEdgeStopsWhereTheTextKeepsItsRoom() async throws {
    controller.window.setContentSize(NSSize(width: 600, height: 600))
    await showOutline()
    let column = try #require(Self.column(in: controller))
    await drag(edgeBy: 200)
    #expect(table != nil)
    #expect(column.frame.width == 240)
    let pane = controller.textView.enclosingScrollView!
    #expect(pane.frame.width >= 360)
    // at the narrowest, 200 points: shown while the text keeps its 360, aside one point narrower
    await drag(edgeBy: -200)
    #expect(column.frame.width == 200)
    controller.window.setContentSize(NSSize(width: 560, height: 600))
    await settle()
    #expect(table != nil)
    #expect(Self.column(in: controller)?.frame.width == 200)
    controller.window.setContentSize(NSSize(width: 559, height: 600))
    await settle()
    #expect(table == nil)
  }

  @Test func zoomingTheTextDoesNotScaleTheOutline() async throws {
    controller.open(path: file("trip.md", Self.headings))
    await showOutline()
    let table = try #require(table)
    let before = (cells(table).first?.textField?.font?.pointSize, table.rowHeight, Self.column(in: controller)?.frame.width)
    let textBefore = controller.textView.font?.pointSize ?? 0
    store.setTextZoom(150)
    await settle()
    let after = (cells(table).first?.textField?.font?.pointSize, table.rowHeight, Self.column(in: controller)?.frame.width)
    #expect((controller.textView.font?.pointSize ?? 0) > textBefore)
    #expect(before == after)
    store.setTextZoom(100)
  }

  @Test func theTextMovesRightAndTheFindPanelStaysOverTheText() async throws {
    controller.window.setContentSize(NSSize(width: 1100, height: 700))
    controller.open(path: file("trip.md", Self.headings))
    let scroll = controller.textView.enclosingScrollView!
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let columnBefore = controller.textView.convert(NSPoint(x: controller.textView.textContainerOrigin.x, y: 0), to: nil).x
    await showOutline()
    let outline = try #require(Self.column(in: controller))
    let pane = scroll.convert(scroll.bounds, to: nil)
    #expect(pane.minX == outline.frame.maxX)
    #expect(pane.maxX == controller.window.contentView!.bounds.maxX)
    let columnAfter = controller.textView.convert(NSPoint(x: controller.textView.textContainerOrigin.x, y: 0), to: nil).x
    #expect(columnAfter > columnBefore)
    #expect(columnAfter >= outline.frame.maxX + 42)
    // the outline is between the strip at the top and the status bar (its column is the window's, where the sidebar is)
    let root = controller.window.contentView!
    let outlineFrame = outline.convert(outline.bounds, to: root)
    #expect(outlineFrame.maxY == root.bounds.maxY - controller.headerHeight)
    #expect(outlineFrame.minY == StatusBarView.height)
    #expect(controller.statusBar.frame.minX == 0 && controller.statusBar.frame.width == controller.window.contentView!.bounds.width)

    // Find: the panel at the top right of the text's pane, over it
    let find = controller.find
    controller.window.makeFirstResponder(controller.textView)
    let item = NSMenuItem(title: "Find...", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "f")
    item.tag = NSTextFinder.Action.showFindInterface.rawValue
    controller.textView.performTextFinderAction(item)
    await settle()
    #expect(find.isShown)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let panel = find.panel.convert(find.panel.bounds, to: nil)
    #expect(panel.minX > pane.minX && panel.maxX == pane.maxX - 12)
    #expect(!panel.intersects(outline.frame))
  }

  @Test func aNarrowWindowPutsTheOutlineAsideUntilItIsWideAgain() async {
    await showOutline()
    #expect(table != nil)
    controller.window.setContentSize(NSSize(width: 520, height: 600))
    await settle()
    #expect(table == nil)
    let scroll = controller.textView.enclosingScrollView!
    #expect(scroll.convert(scroll.bounds, to: nil).minX == 0)
    controller.window.setContentSize(NSSize(width: 900, height: 600))
    await settle()
    #expect(table != nil)
    #expect(viewItem("Hide Outline") != nil)
  }

  // MARK: a click before the headings were read again

  /// Pasted above the headings, then a click at once, before the outline reads them again: the caret goes to the
  /// heading clicked, where it is now.
  @Test func aClickJustAfterAPasteAboveGoesToTheHeadingWhereItIsNow() async {
    controller.open(path: file("long.md", Self.long()))
    await showOutline()
    let view = controller.textView
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.insertText("A pasted paragraph that pushes everything down.\n\n# Pasted heading\n\nMore words.\n\n", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.03)
    #expect(titles.first == "Section 1")   // not read again yet
    await click(row: 4)   // Section 5, as the list shows it
    #expect(view.selectedRange() == NSRange(location: section(5).title, length: 0))
    #expect(titles.first == "Pasted heading")
  }

  /// A text with Windows line ends, a letter typed above a setext heading and a click at once: the caret is never
  /// put between the CR and the LF.
  @Test func aClickJustAfterTypingNeverPutsTheCaretInsideALineEnd() async {
    controller.open(path: file("crlf.md", "Intro\r\n\r\nFirst\r\n=====\r\n\r\nWords\r\n\r\nSecond\r\n------\r\n\r\nEnd\r\n"))
    await showOutline()
    let view = controller.textView
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.03)
    await click(row: 1)
    let text = view.string as NSString
    let caret = view.selectedRange().location
    #expect(text.substring(from: caret).hasPrefix("Second"))
    #expect(DocumentWindowController.caretPlace(7, in: "ab\r\ncd\r\nef" as NSString) == 6)
    #expect(DocumentWindowController.caretPlace(3, in: "ab\r\ncd\r\nef" as NSString) == 2)
    #expect(DocumentWindowController.caretPlace(8, in: "ab\r\ncd\r\nef" as NSString) == 8)
    #expect(DocumentWindowController.caretPlace(2, in: "a😀b" as NSString) == 1)
    #expect(DocumentWindowController.caretPlace(3, in: "a😀b" as NSString) == 3)
    #expect(DocumentWindowController.caretPlace(99, in: "ab" as NSString) == 2)
  }

  /// In the preview alone, an agent's edit that adds a heading at the top, then a click at once: the preview goes to
  /// the heading clicked.
  @Test func inThePreviewAloneAClickJustAfterAnAgentsEditGoesToTheHeadingClicked() async {
    controller.open(path: file("long.md", Self.long()))
    controller.togglePreview()
    await showOutline()
    await settle(0.3)
    controller.textView.replaceExternally(NSRange(location: 0, length: 0), with: "# Added by an agent\n\nSome words.\n\n")
    await settle(0.03)
    #expect(titles.first == "Section 1")
    await click(row: 2)   // Section 3, as the list showed it
    let preview = controller.preview
    let place = (preview.textView.string as NSString).range(of: "Section 3").location
    let top = fromTop(place, in: preview.textView)
    #expect(top >= 0 && top <= 40, "Section 3 is \(top) points from the top")
    controller.togglePreview()
  }

  // MARK: headings the preview reads otherwise

  /// `# Foo` under a line that is only an HTML tag, `<span>`, is a heading to the editor but HTML to the preview: in
  /// the preview alone a click on it goes to the next heading the preview has.
  @Test func inThePreviewAloneAHeadingThePreviewDoesNotHaveGoesToTheNextOne() async {
    let filler = String(repeating: "Alfama in the morning, the tram up to the castle after lunch, and the river walk back at sunset.\n\n", count: 10)
    controller.open(path: file("odd.md", "# Start\n\n\(filler)<span>\n# Foo\n\n\(filler)# After\n\n\(filler)# Last\n\n\(filler)"))
    controller.togglePreview()
    await showOutline()
    await settle(0.3)
    #expect(titles == ["Start", "Foo", "After", "Last"])
    await click(row: 1)
    let preview = controller.preview
    let place = (preview.textView.string as NSString).range(of: "After").location
    let top = fromTop(place, in: preview.textView)
    #expect(top >= 0 && top <= 40, "After is \(top) points from the top")
    controller.togglePreview()
  }

  // MARK: split view

  /// Side by side, the outline needs room for two panes of text; in the narrowest such window the find panel fits in
  /// a pane with all its buttons.
  @Test func sideBySideTheOutlineLeavesRoomForTwoPanesAndTheFindPanelFits() async throws {
    controller.open(path: file("trip.md", Self.headings))
    controller.toggleSplitView()
    await showOutline()
    controller.window.setContentSize(NSSize(width: 220 + 720 - 1, height: 600))
    await settle()
    #expect(table == nil)
    controller.window.setContentSize(NSSize(width: 220 + 720, height: 600))
    await settle()
    #expect(table != nil)
    // the narrowest pane: open Find and Replace in the editor's
    controller.window.makeFirstResponder(controller.textView)
    let item = NSMenuItem(title: "Find and Replace...", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "f")
    item.tag = NSTextFinder.Action.showReplaceInterface.rawValue
    controller.textView.performTextFinderAction(item)
    await settle()
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let panel = controller.find.panel
    let bounds = panel.bounds
    let buttons = [panel.disclosureButton, panel.caseButton, panel.regexButton, panel.previousButton, panel.nextButton,
                   panel.closeButton, panel.replaceButton, panel.replaceAllButton]
    for button in buttons {
      let frame = button.convert(button.bounds, to: panel)
      #expect(bounds.contains(frame), "\(button.accessibilityLabel() ?? button.title) is cut off: \(frame) in \(bounds)")
    }
    for (index, one) in buttons.enumerated() {
      for other in buttons[(index + 1)...] {
        #expect(!one.convert(one.bounds, to: panel).intersects(other.convert(other.bounds, to: panel)))
      }
    }
    #expect(panel.searchField.frame.width >= 80)
    controller.toggleSplitView()
  }

  // MARK: a width other windows have no room for

  @Test func aWidthAnotherWindowHasNoRoomForPutsItsOutlineAsideUntilItIsWidened() async throws {
    let other = app.newWindow(visibly: false)
    other.window.setContentSize(NSSize(width: 600, height: 600))
    controller.window.setContentSize(NSSize(width: 1000, height: 600))
    await showOutline()
    #expect(Self.table(in: other) != nil)
    await drag(edgeBy: 200)
    #expect(Self.column(in: controller)?.frame.width == 360)
    #expect(Self.table(in: other) == nil)
    #expect(viewItem("Hide Outline") != nil)
    other.window.setContentSize(NSSize(width: 719, height: 600))
    await settle()
    #expect(Self.table(in: other) == nil)
    other.window.setContentSize(NSSize(width: 720, height: 600))
    await settle()
    #expect(Self.table(in: other) != nil)
    #expect(Self.column(in: other)?.frame.width == 360)
  }
}
