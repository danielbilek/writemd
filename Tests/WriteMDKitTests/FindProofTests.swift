import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VimMode
@testable import WriteMDKit

/// Pictures that show Find and Replace working, for the pull request: real windows that are never put on screen, drawn
/// as MarketingShotsTests draws them, two pixels to a point. Written only when WRITEMD_PROOF_DIR is set.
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
    controller.window.setContentSize(NSSize(width: 820, height: 520))
    controller.open(path: find.file("Pets.md", Self.text))
    controller.window.makeFirstResponder(controller.textView)
    await find.settle(0.4)

    var frames: [NSImage] = []
    func shot(_ name: String, frame: Bool = false) throws {
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try Self.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      if frame { frames.append(picture) }
    }

    // Find: the word typed, every match marked, the count in the field
    await find.choose("Find and Replace...")
    await find.type("cat", into: "Find")
    searchAsTyped("cat", in: find)
    await find.settle(0.6)
    #expect(markMatches(in: find) == 5)
    try shot("1-find.png", frame: true)

    // Replace: the selected match, and on to the next
    await find.type("dog", into: "Replace")
    controller.window.makeFirstResponder(find.field("Find"))
    await find.click("Replace")
    searchAsTyped("cat", in: find)
    await find.settle(0.6)
    #expect(controller.textView.string.components(separatedBy: "dog").count == 2)
    #expect(markMatches(in: find) == 4)
    try shot("2-replace.png")

    // Replace All: every match left
    await find.click("All")
    controller.textView.mark([])
    await find.settle(0.4)
    #expect(!controller.textView.string.contains("cat"))
    try shot("3-replace-all.png", frame: true)

    // one ⌘Z, in the text: all of Replace All taken back, the one Replace before it kept
    controller.window.makeFirstResponder(controller.textView)
    await find.undo()
    #expect(controller.textView.string.components(separatedBy: "dog").count == 2)
    try shot("4-undo-replace-all.png", frame: true)
    await find.undo()
    #expect(controller.textView.string == Self.text)
    try shot("5-undo-replace.png")

    // the bar in other looks: light, and a picture behind a see-through background
    controller.window.makeFirstResponder(find.field("Find"))
    searchAsTyped("cat", in: find)
    try find.store.mutate(.activeProfileCustomTheme(.light))
    try find.store.mutate(.activeProfileTheme(.light))
    await find.settle(0.6)
    markMatches(in: find)
    try shot("6-light.png")
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try Self.dusk(in: find.folder).path, kind: .image)
    try find.store.mutate(.activeProfileTheme(.dark))
    try find.store.mutate(.activeProfileCustomTheme(pictured))
    await find.settle(0.8)
    markMatches(in: find)
    try shot("7-picture.png")

    // the menu
    try Self.writePNG(Self.menuPicture(find.app.makeMenu()), scale: 2, to: out.appendingPathComponent("8-menu.png"))

    // find, Replace All, undo: a loop of a second and a half a picture
    try Self.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("find-replace-undo.gif"))
    NSApp.appearance = nil
  }

  /// The search as it is typed: in a window that is not on screen AppKit does not start it after the typing, so it is
  /// started here as the bar starts it, which counts the matches in the field. AppKit's own call, not a public one.
  func searchAsTyped(_ string: String, in find: FindReplaceTests) {
    let selector = Selector(("_newSearchForString:showFirstMatch:"))
    guard let control = find.views(in: find.editorBar).compactMap({ $0 as? NSSegmentedControl }).first,
          let bar = control.target as? NSObject, bar.responds(to: selector),
          let method = class_getInstanceMethod(type(of: bar), selector) else { return }
    typealias NewSearch = @convention(c) (AnyObject, Selector, NSString, Bool) -> Void
    unsafeBitCast(method_getImplementation(method), to: NewSearch.self)(bar, selector, string as NSString, true)
  }

  /// The matches the bar found, marked in the editor's own colour for them (vim's search marks). The system draws its
  /// marks in a window of its own laid over the text, which is not drawn when the window under it is not on screen.
  /// Returns how many there are.
  @discardableResult
  func markMatches(in find: FindReplaceTests) -> Int {
    let textView = find.controller.textView
    let finder = textView.perform(Selector(("_textViewFinder")))?.takeUnretainedValue() as? NSTextFinder
    let ranges = finder?.incrementalMatchRanges.map(\.rangeValue) ?? []
    textView.mark(ranges)
    return ranges.count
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
