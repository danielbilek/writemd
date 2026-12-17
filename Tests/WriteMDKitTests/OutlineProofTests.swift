import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of the outline for the pull request: real windows that are never put on screen, drawn two pixels to a
/// point, in a dark, a light and a picture profile, beside the preview, and the View menu's item. Then a loop of
/// clicks on three headings. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct OutlineProofTests {
  static let text = """
    # Trip to Lisbon

    Notes for the week of the 12th, with the plan and what to pack.

    ## Plan

    Five days, one bag, as little time on buses as possible.

    ### Monday

    Alfama in the morning, the tram up to the castle after lunch. Dinner somewhere with fado, booked ahead.

    ### Tuesday

    Belém, then the river walk back at sunset. Pastéis on the way, **obviously**.

    ### Wednesday

    A day trip to Sintra: the early train, Pena first, the Moorish castle if there is time.

    ## Packing

    Light layers; it is warm by day and windy at night.

    ### Clothes

    - Walking shoes, broken in
    - A light jacket
    - One nicer shirt

    ### Documents

    - Passport and the boarding passes
    - The museum card

    ## Budget

    About 90 a day with the trains, more if Sintra takes a taxi.

    ### Food

    Lunch is the big meal; dinners are small.

    ### Getting around

    The Viva Viagem card for the metro, trams and the train to Sintra.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = OutlineTests()
    let controller = tests.controller
    controller.window.setContentSize(NSSize(width: 900, height: 580))
    controller.open(path: tests.file("Lisbon.md", Self.text))
    await tests.showOutline()
    let text = controller.textView.string as NSString
    func caret(at words: String) async {
      controller.textView.setSelectedRange(NSRange(location: text.range(of: words).location + 3, length: 0))
      controller.textView.scrollRangeToVisible(controller.textView.selectedRange())
      await tests.settle(0.2)
    }
    func shot(_ name: String) throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // dark, the caret in Tuesday's paragraph
    await caret(at: "Belém")
    _ = try shot("1-outline-dark.png")

    // the caret moved down: the mark follows it
    await caret(at: "Light layers")
    _ = try shot("2-current-heading-moved.png")

    // side by side with the preview, in a window with room for the outline and two panes
    controller.window.setContentSize(NSSize(width: 1100, height: 580))
    controller.toggleSplitView()
    await caret(at: "Alfama")
    await tests.settle(0.5)
    _ = try shot("3-split-view.png")
    controller.toggleSplitView()
    controller.window.setContentSize(NSSize(width: 900, height: 580))
    await tests.settle(0.3)

    // light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await tests.settle(0.5)
    await caret(at: "Belém")
    _ = try shot("4-outline-light.png")

    // a picture behind a see-through background
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: tests.folder).path, kind: .image)
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.8)
    _ = try shot("5-outline-picture.png")

    // the View menu
    try FindProofTests.writePNG(Self.viewMenuPicture(tests.app.makeMenu()), scale: 2, to: out.appendingPathComponent("6-view-menu.png"))

    // three headings clicked in turn, in the dark profile: a loop of a second and a half a picture
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    await tests.settle(0.5)
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    controller.textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    await tests.settle(0.2)
    var frames = [try shot("7-click-0-start.png")]
    for (row, name) in [(4, "7-click-1-wednesday.png"), (7, "7-click-2-documents.png"), (10, "7-click-3-getting-around.png")] {
      await tests.click(row: row)
      frames.append(try shot(name))
    }
    try FindProofTests.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("outline-clicks.gif"))
    NSApp.appearance = nil
  }

  /// The View menu as it shows: each item's title, and its shortcut on the right; the outline's item stands out.
  static func viewMenuPicture(_ menu: NSMenu, standingOut: @escaping (NSMenuItem) -> Bool = { $0.title.hasSuffix("Outline") }) -> NSImage {
    let rows = menu.items.first { $0.submenu?.title == "View" }!.submenu!.items.filter { !$0.isHidden }
    let width: CGFloat = 300, rowHeight: CGFloat = 24, pad: CGFloat = 8
    let height = rows.reduce(2 * pad) { $0 + ($1.isSeparatorItem ? 11 : rowHeight) } + rowHeight + 6
    func shortcut(_ item: NSMenuItem) -> String {
      let mask = item.keyEquivalentModifierMask
      return (mask.contains(.control) ? "⌃" : "") + (mask.contains(.option) ? "⌥" : "") + (mask.contains(.shift) ? "⇧" : "")
        + (mask.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
    }
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
      NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
      NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
      let font = NSFont.systemFont(ofSize: 13)
      var y = pad
      ("View" as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
      y += rowHeight + 6
      for item in rows {
        if item.isSeparatorItem {
          NSColor(white: 0, alpha: 0.12).setFill()
          NSRect(x: 16, y: y + 5, width: width - 32, height: 1).fill()
          y += 11
          continue
        }
        let outline = standingOut(item)
        if outline {
          NSColor(srgbRed: 0.04, green: 0.42, blue: 0.95, alpha: 1).setFill()
          NSBezierPath(roundedRect: NSRect(x: 6, y: y, width: width - 12, height: rowHeight), xRadius: 5, yRadius: 5).fill()
        }
        let color = outline ? NSColor.white : NSColor.black
        if item.state == .on { ("✓" as NSString).draw(at: NSPoint(x: 4, y: y + 3), withAttributes: [.font: font, .foregroundColor: color]) }
        (item.title as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: [.font: font, .foregroundColor: color])
        let keys = shortcut(item) as NSString
        let keyAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: outline ? NSColor.white : NSColor(white: 0.45, alpha: 1)]
        keys.draw(at: NSPoint(x: width - 16 - keys.size(withAttributes: keyAttributes).width, y: y + 3), withAttributes: keyAttributes)
        y += rowHeight
      }
      return true
    }
  }
}
