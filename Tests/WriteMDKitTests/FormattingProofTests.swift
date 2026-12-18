import AppKit
import Foundation
import Testing
@testable import VimMode
@testable import WriteMDKit

/// Pictures that show the Format menu and the typed pairs working, for the pull request: a real window that is never
/// put on screen, drawn two pixels to a point, each change made by the menu's items and typed keys as in
/// FormattingTests. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct FormattingProofTests {
  static let text = """
    # Notes

    Write the plan today and send it.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let format = FormattingTests()
    defer { format.letGoOfTheClipboard() }
    let controller = format.controller
    controller.window.setContentSize(NSSize(width: 640, height: 300))
    controller.open(path: format.file("Notes.md", Self.text))
    controller.window.makeFirstResponder(controller.textView)
    await format.settle(0.4)

    var frames: [NSImage] = []
    func shot(_ name: String, frame: Bool = false) async throws {
      await format.settle(0.2)
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = Self.withCaret(MarketingShotsTests.picture(of: controller.window, scale: 2), of: controller)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      if frame { frames.append(picture) }
    }
    func reset(selecting needle: String? = nil, caretAfter after: String? = nil) async {
      await format.start(Self.text)
      if let needle { controller.textView.setSelectedRange(format.range(of: needle)) }
      if let after { controller.textView.setSelectedRange(NSRange(location: NSMaxRange(format.range(of: after)), length: 0)) }
      await format.settle(0.2)
    }

    // ⌘B on a selected word, and ⌘B again: the marks go on, then come off, the word still selected
    await reset(selecting: "plan")
    try await shot("1-bold-before.png", frame: true)
    await format.bold()
    #expect(controller.textView.string.contains("the **plan** today"))
    try await shot("2-bold-after.png", frame: true)
    await format.bold()
    #expect(controller.textView.string == Self.text)
    try await shot("3-toggle-off-after.png", frame: true)
    await format.italic()
    #expect(controller.textView.string.contains("the *plan* today"))
    try await shot("4-italic-after.png", frame: true)

    // ⌘K with a web address on the clipboard
    format.clipboard.clearContents()
    format.clipboard.setString("https://writemd.app/", forType: .string)
    await reset(selecting: "plan")
    try await shot("5-link-before.png")
    await format.link()
    #expect(controller.textView.string.contains("the [plan](https://writemd.app/) today"))
    try await shot("6-link-after.png")
    format.clipboard.clearContents()

    // ( and " typed: the partner goes in after the caret
    await reset(caretAfter: "send it.")
    await format.type(" ")
    try await shot("7-pair-before.png")
    await format.type("(")
    #expect(controller.textView.string.contains("send it. ()"))
    try await shot("8-pair-paren.png")
    await format.type("by \"")
    #expect(controller.textView.string.contains("send it. (by \"\")"))
    try await shot("9-pair-quote.png")
    await format.type("Friday\")")
    #expect(controller.textView.string.contains("send it. (by \"Friday\")"))
    try await shot("10-pair-closed.png")

    // * typed over a selection wraps it and keeps it selected
    await reset(selecting: "today")
    try await shot("11-star-before.png")
    await format.type("*")
    #expect(controller.textView.string.contains("plan *today* and"))
    try await shot("12-star-after.png")

    // ( typed over a selection wraps it the same way
    await reset(selecting: "today")
    try await shot("14-paren-wrap-before.png")
    await format.type("(")
    #expect(controller.textView.string.contains("plan (today) and"))
    try await shot("15-paren-wrap-after.png")

    // two list items selected, ⌘B: each item bold, its bullet outside the marks
    await format.start("# Notes\n\n- milk\n- bread\n")
    controller.textView.setSelectedRange(format.range(of: "- milk\n- bread\n"))
    try await shot("16-list-before.png")
    await format.bold()
    #expect(controller.textView.string == "# Notes\n\n- **milk**\n- **bread**\n")
    try await shot("17-list-after.png")

    try FindProofTests.writePNG(Self.menuPicture(format.app.makeMenu()), scale: 2, to: out.appendingPathComponent("13-format-menu.png"))
    // a word selected, ⌘B, ⌘B again, ⌘I: a loop of a second and a half a picture
    try FindProofTests.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("bold-toggle-italic.gif"))
  }

  /// The caret, which AppKit draws blinking on a layer of its own that a picture of the window leaves out, drawn where
  /// the text view puts it when nothing is selected.
  static func withCaret(_ picture: NSImage, of controller: DocumentWindowController) -> NSImage {
    let view = controller.textView
    guard view.selectedRange().length == 0, let frame = controller.window.contentView?.superview else { return picture }
    let rect = frame.convert(view.caretRect(view.selectedRange().location), from: view)
    let font = view.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: 16)
    let height = min(rect.height, (font.ascender - font.descender).rounded(.up))
    let caret = NSRect(x: rect.minX - 1, y: rect.midY - height / 2, width: 2, height: height)
    return NSImage(size: picture.size, flipped: false) { bounds in
      picture.draw(in: bounds)
      NSColor(srgbRed: 0.42, green: 0.44, blue: 0.91, alpha: 1).setFill()
      caret.fill()
      return true
    }
  }

  /// The Format menu as a menu shows it: each item's title, and its shortcut on the right.
  static func menuPicture(_ menu: NSMenu) -> NSImage {
    let rows = menu.items.first { $0.submenu?.title == "Format" }!.submenu!.items
    let width: CGFloat = 280, rowHeight: CGFloat = 24, pad: CGFloat = 8
    let height = rows.reduce(2 * pad) { $0 + ($1.isSeparatorItem ? 11 : rowHeight) } + rowHeight + 6
    func shortcut(_ item: NSMenuItem) -> String {
      let mask = item.keyEquivalentModifierMask
      return (mask.contains(.shift) ? "⇧" : "") + (mask.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
    }
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
      NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
      NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
      let font = NSFont.systemFont(ofSize: 13)
      let title: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
      let key: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 0.45, alpha: 1)]
      var y = pad
      ("Format" as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
      y += rowHeight + 6
      for item in rows {
        if item.isSeparatorItem {
          NSColor(white: 0, alpha: 0.12).setFill()
          NSRect(x: 16, y: y + 5, width: width - 32, height: 1).fill()
          y += 11
          continue
        }
        (item.title as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: title)
        let keys = shortcut(item) as NSString
        keys.draw(at: NSPoint(x: width - 16 - keys.size(withAttributes: key).width, y: y + 3), withAttributes: key)
        y += rowHeight
      }
      return true
    }
  }
}
