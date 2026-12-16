import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import WriteMDKit

/// Pictures that show Find and Replace working, for the pull request: real windows that are never put on screen, drawn
/// as MarketingShotsTests draws them, two pixels to a point. The marks on the matches are the panel's own, in the text.
/// Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct FindProofTests {
  static let text = """
    # Pets

    The cat sleeps all day. A cat by the window, a cat on the bed.

    - food for the cat
    - a new bed

    > Never wake a sleeping cat.

    """

  /// The window, then each picture made of it.
  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let find = FindReplaceTests()
    let controller = find.controller
    let panel = find.panel
    controller.window.setContentSize(NSSize(width: 820, height: 520))
    controller.open(path: find.file("Pets.md", Self.text))
    controller.window.makeFirstResponder(controller.textView)
    await find.settle(0.4)

    var frames: [NSImage] = []
    func shot(_ name: String, frame: Bool = false) throws {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try Self.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      if frame { frames.append(picture) }
    }

    // Find: the word typed, every match marked, the first one solid, the count in the field
    await find.choose("Find...")
    await find.type("cat", into: "Find")
    #expect(find.count == "1 of 5")
    try shot("1-find.png", frame: true)

    // Replace: the current match, and on to the next
    await find.choose("Find and Replace...")
    await find.type("dog", into: "Replace")
    await find.click(panel.replaceButton)
    #expect(find.count == "1 of 4")
    try shot("2-replace.png", frame: true)

    // Replace All: every match left
    await find.click(panel.replaceAllButton)
    #expect(!controller.textView.string.contains("cat"))
    try shot("3-replace-all.png", frame: true)

    // one ⌘Z, in the text: all of Replace All taken back, the one Replace before it kept
    controller.window.makeFirstResponder(controller.textView)
    await find.undo()
    await find.settle(0.5)
    #expect(controller.textView.string.components(separatedBy: "dog").count == 2)
    try shot("4-undo-replace-all.png", frame: true)
    await find.undo()
    await find.settle(0.5)
    #expect(controller.textView.string == Self.text)
    try shot("5-undo-replace.png")

    // a regular expression, its group used in the replacement
    await find.click(panel.regexButton)
    await find.type("a (\\w+) (\\w+)", into: "Find")
    await find.type("the $2 $1", into: "Replace")
    // the grey box on the first "cat": the text the second undo put back, selected as after any undo; not a mark
    #expect(controller.textView.selectedRange() == NSRange(location: 12, length: 3))
    #expect(find.mark(at: 12) == .none)
    #expect(controller.textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 12, effectiveRange: nil) == nil)
    try shot("6-regex.png")
    await find.click(panel.replaceAllButton)
    try shot("7-regex-replaced.png")
    await find.click(panel.regexButton)
    await find.escape()
    await find.undo()

    // the panel in other looks: light, and a picture behind a see-through background
    await find.choose("Find and Replace...")
    await find.type("cat", into: "Find")
    await find.type("dog", into: "Replace")
    try find.store.mutate(.activeProfileCustomTheme(.light))
    try find.store.mutate(.activeProfileTheme(.light))
    await find.settle(0.5)
    try shot("8-light.png")
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try Self.dusk(in: find.folder).path, kind: .image)
    try find.store.mutate(.activeProfileTheme(.dark))
    try find.store.mutate(.activeProfileCustomTheme(pictured))
    await find.settle(0.8)
    try shot("9-picture.png")

    // the menu
    try Self.writePNG(Self.menuPicture(find.app.makeMenu()), scale: 2, to: out.appendingPathComponent("10-menu.png"))

    // find, Replace, Replace All, undo: a loop of a second and a half a picture
    try Self.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("find-replace-undo.gif"))
    NSApp.appearance = nil
  }

  // MARK: pictures

  static func bitmap(_ image: NSImage, scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((image.size.width * scale).rounded()), pixelsHigh: Int((image.size.height * scale).rounded()),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = image.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(origin: .zero, size: image.size))
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  static func writePNG(_ image: NSImage, scale: CGFloat, to url: URL) throws {
    try bitmap(image, scale: scale).representation(using: .png, properties: [:])!.write(to: url)
  }

  /// Each picture `delay` seconds, over and over.
  static func writeGIF(_ images: [NSImage], scale: CGFloat, delay: Double, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, images.count, nil) else { return }
    CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for image in images {
      guard let cgImage = bitmap(image, scale: scale).cgImage else { continue }
      CGImageDestinationAddImage(destination, cgImage, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    #expect(CGImageDestinationFinalize(destination))
  }

  /// A picture of colours going from evening blue to orange, as a background picture.
  static func dusk(in folder: URL) throws -> URL {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [NSColor(srgbRed: 0.95, green: 0.55, blue: 0.3, alpha: 1), NSColor(srgbRed: 0.55, green: 0.3, blue: 0.55, alpha: 1),
                        NSColor(srgbRed: 0.12, green: 0.18, blue: 0.4, alpha: 1)])!.draw(in: NSRect(x: 0, y: 0, width: 1600, height: 1000), angle: 90)
    NSGraphicsContext.restoreGraphicsState()
    let url = folder.appendingPathComponent("dusk.png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    return url
  }

  /// Edit > Find as a menu shows it: each item's title, and its shortcut on the right.
  static func menuPicture(_ menu: NSMenu) -> NSImage {
    let edit = menu.items.first { $0.submenu?.title == "Edit" }!.submenu!
    let find = edit.items.first { $0.title == "Find" }!.submenu!
    let rows = find.items
    let width: CGFloat = 330, rowHeight: CGFloat = 24, pad: CGFloat = 8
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
      let title: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
      let key: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 0.45, alpha: 1)]
      var y = pad
      ("Edit › Find" as NSString).draw(at: NSPoint(x: 16, y: y + 3), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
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
