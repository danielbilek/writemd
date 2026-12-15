import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import WriteMDKit

/// Pictures that show unsaved text is not lost, for the pull request that made it so: real windows, never put on screen,
/// drawn as MarketingShotsTests draws them. Written only when WRITEMD_PROOF_DIR is set.
/// A sheet is not attached to a window that is not on screen, so the question is the real alert, the one the app shows,
/// drawn over the window where its sheet sits.
@MainActor struct UnsavedTextProofTests {
  nonisolated static func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { Self.pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  static let untitledText = """
    # Talk outline

    - Why autosave alone is not enough
    - What a crash used to take with it
    - **Drafts** beside the settings, reopened at launch

    Open with the story of the lost paragraph.
    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString.prefix(8))")
    let store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    try store.mutate(.correctionsEnabled(false))
    try store.mutate(.activeProfileTheme(.light))
    try store.mutate(.activeProfileCustomTheme(MarketingShotsTests.paper()))
    let app = WriteMDApp(store: store)
    let size = NSSize(width: 760, height: 480)
    func picture(_ controller: DocumentWindowController) async -> NSImage {
      await settle(0.4)
      return MarketingShotsTests.picture(of: controller.window, scale: 2)
    }

    // a. an untitled window with text typed in
    let untitled = app.newWindow(visibly: false)
    untitled.window.setContentSize(size)
    var questions: [String] = []
    var answer: ((DocumentWindowController.SaveAnswer) -> Void)?
    untitled.askToSave = { controller, couldNotWrite, reply in
      questions.append(DocumentWindowController.saveAlert(for: controller, couldNotWrite: couldNotWrite).messageText)
      answer = reply
    }
    untitled.textView.insertText(Self.untitledText, replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)   // the draft is written a second after the typing stops
    let typed = await picture(untitled)

    // b. ⌘W, from the File menu: the question
    let close = try #require(app.makeMenu().items[1].submenu?.items.first { $0.keyEquivalent == "w" })
    #expect(NSApp.sendAction(try #require(close.action), to: untitled.window, from: close))
    await settle(0.2)
    #expect(questions == ["Do you want to save the changes you made to Untitled?"])
    let alert = DocumentWindowController.saveAlert(for: untitled, couldNotWrite: false)
    let asking = Self.sheet(alert, over: typed, top: untitled.headerHeight)

    // c. Cancel: the window and its text stay
    let reply = try #require(answer)
    reply(.cancel)
    await settle(0.2)
    #expect(app.controllers.contains { $0 === untitled })
    #expect(untitled.textView.string == Self.untitledText)
    let kept = await picture(untitled)

    // d. a window with a file and a change in it, closed: no question, and the change is in the file
    let file = folder.appendingPathComponent("groceries.md")
    try "# Groceries\n\n- bread\n- apples\n".write(to: file, atomically: true, encoding: .utf8)
    let saved = app.newWindow(visibly: false)
    saved.window.setContentSize(NSSize(width: 560, height: 400))
    var fileQuestions = 0
    saved.askToSave = { _, _, reply in fileQuestions += 1; reply(.cancel) }
    saved.open(path: file.path)
    let end = (saved.textView.string as NSString).length
    saved.textView.insertText("- coffee\n", replacementRange: NSRange(location: end, length: 0))
    await settle(0.1)
    let changed = MarketingShotsTests.picture(of: saved.window, scale: 2)   // before its autosave, the dot in the strip
    saved.window.performClose(nil)
    await settle(0.2)
    #expect(fileQuestions == 0)
    #expect(!app.controllers.contains { $0 === saved })
    let onDisk = try String(contentsOf: file, encoding: .utf8)
    #expect(onDisk == "# Groceries\n\n- bread\n- apples\n- coffee\n")
    let fileCard = Self.card(title: "groceries.md on disk, after the window closed", text: onDisk, height: 400)

    // e. a crash: the app starts again with the same settings and reopens the untitled text
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    let reopened = again.reopenDrafts(visibly: false)
    #expect(reopened.count == 1)
    let back = try #require(reopened.first)
    #expect(back.textView.string == Self.untitledText)
    #expect(back.path == nil && back.name == "Untitled.md")
    back.window.setContentSize(size)
    let afterCrash = await picture(back)

    // f. the File menu
    let menu = Self.menuPicture(app.makeMenu().items[1].submenu!)

    let width = size.width * 2 + 140
    try MarketingShotsTests.export([typed], width: width, to: out.appendingPathComponent("1-untitled-text.png"))
    try MarketingShotsTests.export([asking], width: width, to: out.appendingPathComponent("2-close-asks.png"))
    try MarketingShotsTests.export([kept], width: width, to: out.appendingPathComponent("3-cancel-keeps-text.png"))
    try MarketingShotsTests.export([changed, fileCard], width: (560 + 440) * 2 + 140 + 40, to: out.appendingPathComponent("4-file-written-on-close.png"))
    try MarketingShotsTests.export([afterCrash], width: width, to: out.appendingPathComponent("5-reopened-after-crash.png"))
    try MarketingShotsTests.export([menu], width: menu.size.width * 2 + 140, to: out.appendingPathComponent("6-file-menu-close.png"))
    try Self.gif([(typed, "Untitled text, typed"), (asking, "⌘W: the question"), (kept, "Cancel: the text is still there")],
                 to: out.appendingPathComponent("close-cancel.gif"))

    for controller in app.controllers + again.controllers { controller.window.close() }
    try? FileManager.default.removeItem(at: folder)
  }

  /// The alert drawn as its sheet sits: in the middle of the window, just under the strip at the top, with a shadow.
  static func sheet(_ alert: NSAlert, over window: NSImage, top: CGFloat) -> NSImage {
    alert.layout()
    let view = alert.window.contentView!
    view.layoutSubtreeIfNeeded()
    let scale: CGFloat = 2
    let sharp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    sharp.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: sharp)
    let sheetSize = view.bounds.size
    return NSImage(size: window.size, flipped: false) { rect in
      window.draw(in: rect)
      let box = NSRect(x: ((rect.width - sheetSize.width) / 2).rounded(), y: rect.height - top - 6 - sheetSize.height,
                       width: sheetSize.width, height: sheetSize.height)
      let shape = NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -8)
      shadow.set()
      NSColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1).setFill()
      shape.fill()
      NSGraphicsContext.restoreGraphicsState()
      NSGraphicsContext.saveGraphicsState()
      shape.addClip()
      sharp.draw(in: box)
      NSGraphicsContext.restoreGraphicsState()
      NSColor.black.withAlphaComponent(0.12).setStroke()
      shape.lineWidth = 0.5
      shape.stroke()
      return true
    }
  }

  /// A file's text as it is on disk, under a line that says what it is.
  static func card(title: String, text: String, height: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: 440, height: height), flipped: true) { rect in
      let shape = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
      NSColor.white.setFill(); shape.fill()
      NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
      NSRect(x: 0, y: 0, width: rect.width, height: 40).fill()
      NSColor.black.withAlphaComponent(0.15).setStroke(); shape.lineWidth = 1; shape.stroke()
      (title as NSString).draw(at: NSPoint(x: 18, y: 12), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor(white: 0.25, alpha: 1)])
      (text as NSString).draw(in: rect.insetBy(dx: 18, dy: 0).offsetBy(dx: 0, dy: 58),
                              withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular), .foregroundColor: NSColor(white: 0.12, alpha: 1)])
      return true
    }
  }

  /// The menu's items as a menu draws them, the one with ⌘W picked out.
  static func menuPicture(_ menu: NSMenu) -> NSImage {
    let row: CGFloat = 26, separator: CGFloat = 11, width: CGFloat = 300
    let height = menu.items.reduce(CGFloat(16)) { $0 + ($1.isSeparatorItem ? separator : row) } + 34
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
      let shape = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
      NSColor(srgbRed: 0.97, green: 0.97, blue: 0.97, alpha: 1).setFill(); shape.fill()
      NSColor.black.withAlphaComponent(0.15).setStroke(); shape.lineWidth = 1; shape.stroke()
      ("File" as NSString).draw(at: NSPoint(x: 18, y: 12), withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.gray])
      var y: CGFloat = 40
      for item in menu.items {
        if item.isSeparatorItem {
          NSColor.black.withAlphaComponent(0.12).setFill()
          NSRect(x: 14, y: y + separator / 2, width: width - 28, height: 1).fill()
          y += separator
          continue
        }
        let picked = item.keyEquivalent == "w"
        if picked {
          NSColor.controlAccentColor.setFill()
          NSBezierPath(roundedRect: NSRect(x: 6, y: y, width: width - 12, height: row), xRadius: 5, yRadius: 5).fill()
        }
        let colour = picked ? NSColor.white : NSColor(white: 0.1, alpha: 1)
        let font = NSFont.menuFont(ofSize: 14)
        (item.title as NSString).draw(at: NSPoint(x: 18, y: y + 4), withAttributes: [.font: font, .foregroundColor: colour])
        var key = ""
        let flags = item.keyEquivalentModifierMask
        if !item.keyEquivalent.isEmpty {
          if flags.contains(.control) { key += "⌃" }
          if flags.contains(.option) { key += "⌥" }
          if flags.contains(.shift) { key += "⇧" }
          if flags.contains(.command) { key += "⌘" }
          key += item.keyEquivalent.uppercased()
        } else if item.submenu != nil {
          key = "›"
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: picked ? colour : NSColor.gray]
        let keySize = (key as NSString).size(withAttributes: attributes)
        (key as NSString).draw(at: NSPoint(x: width - 18 - keySize.width, y: y + 4), withAttributes: attributes)
        y += row
      }
      return true
    }
  }

  /// The pictures in turn, a second and a half each, looping, on white with a caption under each.
  static func gif(_ frames: [(NSImage, String)], to url: URL) throws {
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil))
    CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let scale: CGFloat = 1.25
    for (index, (image, caption)) in frames.enumerated() {
      let margin: CGFloat = 30, captionHeight: CGFloat = 50
      let pixels = NSSize(width: (image.size.width * scale + 2 * margin).rounded(), height: (image.size.height * scale + 2 * margin + captionHeight).rounded())
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      rep.size = pixels
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      NSGraphicsContext.current?.imageInterpolation = .high
      NSColor(srgbRed: 0.9, green: 0.91, blue: 0.93, alpha: 1).setFill()
      NSRect(origin: .zero, size: pixels).fill()
      image.draw(in: NSRect(x: margin, y: margin + captionHeight, width: image.size.width * scale, height: image.size.height * scale))
      let text = "\(index + 1). \(caption)" as NSString
      let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor(white: 0.15, alpha: 1)]
      let textSize = text.size(withAttributes: attributes)
      text.draw(at: NSPoint(x: ((pixels.width - textSize.width) / 2).rounded(), y: margin), withAttributes: attributes)
      NSGraphicsContext.restoreGraphicsState()
      CGImageDestinationAddImage(destination, try #require(rep.cgImage),
                                 [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.5]] as CFDictionary)
    }
    #expect(CGImageDestinationFinalize(destination))
  }
}
