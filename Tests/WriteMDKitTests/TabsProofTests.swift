import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of window tabs for the pull request: real windows that are never put on screen, drawn two pixels to a
/// point. The tabs are in the strip at the top, in the row of the three buttons: one tab as before, then 2, 5, 12, 30 and
/// 60 tabs in narrow and wide windows, in dark, light, picture and Regions profiles, with unsaved dots, a hovered tab,
/// files of the same name, and the menus. The pills: normal, under the pointer, unsaved, unsaved and under the
/// pointer, the pointer on the × itself, and many tabs. Then a loop of tabs chosen in turn. Written only when
/// WRITEMD_PROOF_DIR is set.
@MainActor struct TabsProofTests {
  static let names = ["Lisbon.md", "Reading list.md", "Standup.md", "Budget 2027.md", "Ideas.md", "Garden plan.md",
                      "Meeting notes with the design team about the new onboarding.md", "todo.md", "Letters.md", "Recipes.md"]

  /// The `index`th name: the ten in turn, then again with a number ("Standup 2.md").
  static func name(_ index: Int) -> String {
    let base = names[index % names.count]
    return index < names.count ? base : (base as NSString).deletingPathExtension + " \(index / names.count + 1).md"
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let strips = TabStripTests()
    let tests = strips.tests
    tests.store.setOutlineShown(true)
    var made = 0
    /// `count` tabs in a window `width` wide, the window of the tab at `shown` with the Lisbon text in it, as it shows.
    func window(_ count: Int, width: CGFloat, shown: Int, names: ((Int) -> String)? = nil) -> DocumentWindowController {
      made += 1
      let folder = "set \(made)"
      let name = { (index: Int) in "\(folder)/" + (names?(index) ?? Self.name(index)) }
      for index in 0..<count {
        let parent = tests.folder.appendingPathComponent(name(index)).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
      }
      let tabs = strips.tabs(count, width: width, name: name)
      let controller = tabs[shown]
      controller.textView.load("")
      controller.open(path: tests.file(name(shown), OutlineProofTests.text))
      controller.window.setContentSize(NSSize(width: width, height: 420))
      return controller
    }
    func shot(_ controller: DocumentWindowController, _ name: String) async throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      await tests.settle(0.3)
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // one tab: the strip as on main, the file's name in its middle
    _ = try await shot(window(1, width: 900, shown: 0), "01-one-tab.png")
    // two tabs, dark (glass)
    _ = try await shot(window(2, width: 900, shown: 0), "02-two-tabs-dark.png")
    // the pills: normal, the pointer on a tab (its × in the slot), a text unsaved (the dot in the slot), the pointer on
    // the unsaved tab (the × in the dot's place), and the pointer on the × itself
    func hover(_ controller: DocumentWindowController, _ index: Int) {
      strips.hover(at: strips.tab(index, in: controller), in: controller)
    }
    func leave(_ controller: DocumentWindowController) {
      controller.tabStrip.row.mouseExited(with: NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                                                      windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
    }
    let three = window(3, width: 900, shown: 0)
    _ = try await shot(three, "14-pill-normal-dark.png")
    hover(three, 1)
    _ = try await shot(three, "15-pill-hovered-dark.png")
    leave(three)
    tests.tabs(of: three)[2].textView.insertText("New words. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.2)
    _ = try await shot(three, "16-pill-unsaved-dark.png")
    hover(three, 2)
    _ = try await shot(three, "17-pill-hovered-unsaved-dark.png")
    let slot = three.tabStrip.closeFrame(2)
    strips.hover(at: three.tabStrip.convert(NSPoint(x: slot.midX, y: slot.midY), to: nil), in: three)
    _ = try await shot(three, "18-pill-on-the-close-dark.png")
    leave(three)
    // the same two in light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    _ = try await shot(three, "19-pill-unsaved-light.png")
    hover(three, 2)
    _ = try await shot(three, "20-pill-hovered-unsaved-light.png")
    leave(three)
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    try tests.store.mutate(.activeProfileTheme(.dark))
    // many tabs in a narrow window, the pointer on one of those in view: nothing moves
    let many = window(30, width: 500, shown: 15)
    hover(many, 14)
    _ = try await shot(many, "21-pill-many-tabs-hovered-dark.png")
    leave(many)
    // five, one unsaved and one under the pointer, with its ×
    let five = window(5, width: 900, shown: 1)
    let fiveTabs = tests.tabs(of: five)
    fiveTabs[3].textView.insertText("New words. ", replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.2)
    five.tabStrip.hoveredIndex = 2
    _ = try await shot(five, "03-five-tabs-unsaved-and-hover-dark.png")
    // the change saves itself after a moment, and the dot goes with it: typed again before each picture
    func unsavedAgain() async {
      fiveTabs[3].textView.insertText("And again. ", replacementRange: NSRange(location: 0, length: 0))
      await tests.settle(0.2)
    }
    // light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await unsavedAgain()
    _ = try await shot(five, "04-five-tabs-light.png")
    // twelve in a wide window, two files called notes.md told apart by their folders
    let twelve = window(12, width: 1100, shown: 4, names: { $0 == 2 ? "Lisbon/notes.md" : $0 == 7 ? "Porto/notes.md" : Self.name($0) })
    _ = try await shot(twelve, "05-twelve-tabs-same-names-light.png")
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    try tests.store.mutate(.activeProfileTheme(.dark))
    // thirty in a narrow window (500 points), the one shown in the middle: both edges faded
    _ = try await shot(window(30, width: 500, shown: 15), "06-thirty-tabs-narrow-dark.png")
    // sixty, narrow and wide, the one shown near the end
    _ = try await shot(window(60, width: 500, shown: 52), "07-sixty-tabs-narrow-dark.png")
    _ = try await shot(window(60, width: 1400, shown: 2), "08-sixty-tabs-wide-dark.png")
    // a picture behind a see-through background
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: tests.folder).path, kind: .image)
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.5)
    await unsavedAgain()
    _ = try await shot(five, "09-five-tabs-picture.png")
    // Regions, a header colour of its own
    var regions = CustomTheme.dark
    regions.backgroundMode = .regions
    regions.backdropMode = .clear
    regions.backgroundColor = "#1e1e26"
    regions.headerBackgroundColor = "#2b2240"
    regions.footerBackgroundColor = "#2b2240"
    regions.backgroundOpacity = 1
    regions.headerBackgroundOpacity = 1
    regions.footerBackgroundOpacity = 1
    try tests.store.mutate(.activeProfileCustomTheme(regions))
    await unsavedAgain()
    _ = try await shot(five, "10-five-tabs-header-colour.png")
    try tests.store.mutate(.activeProfileCustomTheme(.dark))

    // a tab dragged down out of the strip: faded in its place until it is let go as a window of its own
    let dragging = window(4, width: 900, shown: 0)
    let from = strips.tab(2, in: dragging)
    strips.send(.leftMouseDown, at: from, to: dragging)
    strips.send(.leftMouseDragged, at: NSPoint(x: from.x + 20, y: from.y - 140), to: dragging)
    _ = try await shot(dragging, "13-tab-dragged-out.png")
    dragging.tabStrip.cancelPress()

    // the menus' tab items
    try FindProofTests.writePNG(Self.menusPicture(tests.app.makeMenu()), scale: 2, to: out.appendingPathComponent("11-menus.png"))

    // tabs chosen in turn: each picture the window of the tab chosen then, its tab marked in its strip
    let loop = tests.tabs(of: window(4, width: 900, shown: 0))
    for (index, controller) in loop.enumerated() where index > 0 {
      controller.open(path: tests.file("loop \(index).md", OutlineProofTests.text))
      controller.window.setContentSize(NSSize(width: 900, height: 420))
    }
    var frames: [NSImage] = []
    for (index, controller) in loop.enumerated() {
      frames.append(try await shot(controller, "12-choose-\(index + 1).png"))
    }
    try FindProofTests.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("tabs-chosen-in-turn.gif"))
    NSApp.appearance = nil
    tests.closeAll([tests.app])
  }

  /// File, View and Window as the menus show them, the items about tabs standing out.
  static func menusPicture(_ menu: NSMenu) -> NSImage {
    let tabItems: Set<String> = ["New Tab", "Show All Tabs", "Show Previous Tab", "Show Next Tab", "Move Tab to New Window", "Merge All Windows"]
    let columns: [(heading: String, rows: [NSMenuItem])] = ["File", "View", "Window"].map { (name: String) in
      (heading: name, rows: menu.items.first { $0.submenu?.title == name }!.submenu!.items.filter { !$0.isHidden })
    }
    let width: CGFloat = 290, rowHeight: CGFloat = 24, pad: CGFloat = 8, gap: CGFloat = 16
    let heights = columns.map { $0.rows.reduce(2 * pad) { $0 + ($1.isSeparatorItem ? 11 : rowHeight) } + rowHeight + 6 }
    let height = heights.max()!
    func key(_ item: NSMenuItem) -> String {
      switch item.keyEquivalent {
      case "\t": return "⇥"
      case "": return ""
      default: return item.keyEquivalent.uppercased()
      }
    }
    func shortcut(_ item: NSMenuItem) -> String {
      guard !item.keyEquivalent.isEmpty else { return "" }
      let mask = item.keyEquivalentModifierMask
      return (mask.contains(.control) ? "⌃" : "") + (mask.contains(.option) ? "⌥" : "") + (mask.contains(.shift) ? "⇧" : "")
        + (mask.contains(.command) ? "⌘" : "") + key(item)
    }
    let total = CGFloat(columns.count) * width + CGFloat(columns.count - 1) * gap
    return NSImage(size: NSSize(width: total, height: height), flipped: true) { _ in
      let font = NSFont.systemFont(ofSize: 13)
      for (index, column) in columns.enumerated() {
        let x0 = CGFloat(index) * (width + gap)
        NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: x0, y: 0, width: width, height: heights[index]), xRadius: 10, yRadius: 10).fill()
        var y = pad
        let rows = column.rows
        (column.heading as NSString).draw(at: NSPoint(x: x0 + 16, y: y + 3), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
        y += rowHeight + 6
        for item in rows {
          if item.isSeparatorItem {
            NSColor(white: 0, alpha: 0.12).setFill()
            NSRect(x: x0 + 16, y: y + 5, width: width - 32, height: 1).fill()
            y += 11
            continue
          }
          let marked = tabItems.contains(item.title)
          if marked {
            NSColor(srgbRed: 0.04, green: 0.42, blue: 0.95, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: x0 + 6, y: y, width: width - 12, height: rowHeight), xRadius: 5, yRadius: 5).fill()
          }
          let color = marked ? NSColor.white : NSColor.black
          (item.title as NSString).draw(at: NSPoint(x: x0 + 16, y: y + 3), withAttributes: [.font: font, .foregroundColor: color])
          let keys = shortcut(item) as NSString
          let keyAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: marked ? NSColor.white : NSColor(white: 0.45, alpha: 1)]
          keys.draw(at: NSPoint(x: x0 + width - 16 - keys.size(withAttributes: keyAttributes).width, y: y + 3), withAttributes: keyAttributes)
          y += rowHeight
        }
      }
      return true
    }
  }
}
