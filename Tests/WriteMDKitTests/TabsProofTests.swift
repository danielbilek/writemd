import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of window tabs for the pull request: real windows that are never put on screen, drawn two pixels to a
/// point. One window before it has tabs, then three tabs with the outline and the find panel in a dark, a light, a
/// picture and a two-colour profile, and the menus' tab items. Then a loop of ⌃Tab going through the tabs. Written only
/// when WRITEMD_PROOF_DIR is set.
@MainActor struct TabsProofTests {
  static let texts: [(String, String)] = [
    ("Lisbon.md", OutlineProofTests.text),
    ("Reading list.md", """
      # Reading list

      Books for the winter, the short ones first.

      ## Novels

      - *The Remains of the Day*
      - *Stoner*
      - *A Month in the Country*

      ## Essays

      Something on walking, and something on cities.

      """),
    ("Standup.md", """
      # Standup notes

      ## Done

      The export to PDF, and the print look with it.

      ## Next

      Window tabs: ⌘T, the tab bar under the strip, and tabs that come back at launch.

      ## Blocked

      Nothing today.

      """),
  ]

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = WindowTabsTests()
    let app = tests.app
    tests.store.setOutlineShown(true)
    /// The three files in tabs of one window, the one at `selected` the tab selected (a group is built around its
    /// selected tab: choosing another tab would put that window on screen).
    func tabs(selected: Int) -> [DocumentWindowController] {
      let made = Self.texts.map { name, text in tests.window(tests.file(name, text)) }
      made[selected].window.setContentSize(NSSize(width: 960, height: 600))
      tests.group(made, selected: selected)
      return made
    }
    func shot(_ controller: DocumentWindowController, _ name: String) async throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      await tests.settle(0.4)
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // one window, no tab bar: the strip at the top as it was
    let alone = tests.window(tests.file("Alone.md", Self.texts[0].1))
    alone.window.setContentSize(NSSize(width: 960, height: 600))
    _ = try await shot(alone, "1-one-window-no-tab-bar.png")

    // three tabs, the first selected, its find panel open
    let all = tabs(selected: 0)
    let first = all[0]
    first.find.show(for: first.textView, replace: false)
    first.find.panel.searchField.stringValue = "train"
    _ = try await shot(first, "2-tabs-dark-glass.png")

    // light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    _ = try await shot(first, "3-tabs-light-glass.png")

    // a picture behind a see-through background
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: tests.folder).path, kind: .image)
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.5)
    _ = try await shot(first, "4-tabs-picture.png")

    // a header colour of its own (Regions): the tab bar sits on it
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
    first.find.close()
    _ = try await shot(first, "5-tabs-header-colour.png")

    // the tabs again, the second selected, with an unsaved change: its dot, in the strip and on its tab
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    let others = tabs(selected: 1)
    let second = others[1]
    second.textView.insertText("\nAnd one more on rivers.\n", replacementRange: NSRange(location: (second.textView.string as NSString).length, length: 0))
    await tests.settle(0.3)
    _ = try await shot(second, "6-unsaved-tab.png")
    second.save()

    // the menus' tab items
    try FindProofTests.writePNG(Self.menusPicture(app.makeMenu()), scale: 2, to: out.appendingPathComponent("7-menus.png"))

    // ⌃Tab through the three tabs: each picture the window of the tab selected then, a loop of a second and a half a
    // picture
    var frames: [NSImage] = []
    for step in 0..<3 {
      let shown = step == 0 ? all[0] : tabs(selected: step)[step]
      frames.append(try await shot(shown, "8-tab-\(step + 1).png"))
    }
    try FindProofTests.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("tabs-control-tab.gif"))
    NSApp.appearance = nil
    tests.closeAll([app])
  }

  /// File, View and Window as the menus show them, the items about tabs standing out.
  static func menusPicture(_ menu: NSMenu) -> NSImage {
    let tabItems: Set<String> = ["New Tab", "Show Tab Bar", "Show All Tabs", "Show Previous Tab", "Show Next Tab", "Move Tab to New Window", "Merge All Windows"]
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
