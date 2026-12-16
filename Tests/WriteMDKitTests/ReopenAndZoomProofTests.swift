import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures that show the closed files and the windows coming back, and the text zoom, for the pull request: real
/// windows that are never put on screen, drawn as MarketingShotsTests draws them, two pixels to a point. Written only
/// when WRITEMD_PROOF_DIR is set.
@MainActor struct ReopenAndZoomProofTests {
  nonisolated static func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { Self.pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  static let notes = """
    # Meeting notes

    - Ship the **native** app first
    - Then the website copy
    - Ask about `⇧⌘T` in the menu

    > Close a window by mistake, and it is one key away.
    """

  static let draft = """
    # Draft

    Ideas for the talk, not saved yet: windows that
    come back where they were, with the caret where
    it was left.
    """

  static let zoomText = """
    # Zoom

    The text and the preview grow **together**, with `inline code`, and a mispelled word keeps its mark under it.

    - the column grows with the text
    - so a line holds as many words

    > Command-plus, Command-minus, Command-zero.
    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try await reopenProof(folder: folder, out: out)
    try await zoomProof(out: out)
    NSApp.appearance = nil
    try? FileManager.default.removeItem(at: folder)
  }

  // MARK: reopen and restore

  func reopenProof(folder: URL, out: URL) async throws {
    let store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    try store.mutate(.correctionsEnabled(false))
    try store.mutate(.activeProfileTheme(.light))
    try store.mutate(.activeProfileCustomTheme(MarketingShotsTests.paper()))
    let app = WriteMDApp(store: store)
    let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let backFrame = NSRect(x: screen.minX + 80, y: screen.minY + 220, width: 640, height: 400)
    let frontFrame = NSRect(x: screen.minX + 460, y: screen.minY + 80, width: 600, height: 380)

    // two windows: a file behind, an untitled text in front of it
    let notesPath = folder.appendingPathComponent("Meeting notes.md")
    try Self.notes.write(to: notesPath, atomically: true, encoding: .utf8)
    let back = app.newWindow(visibly: false)
    back.open(path: notesPath.path)
    back.window.setFrame(backFrame, display: false)
    let front = app.newWindow(visibly: false)
    front.window.setFrame(frontFrame, display: false)
    front.textView.insertText(Self.draft, replacementRange: NSRange(location: 0, length: 0))
    for window in [back, front] {
      (window as NSWindowDelegate).windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window.window))
    }
    await settle(1.4)   // the untitled text is kept as a draft
    let before = desktop([back, front].map { (MarketingShotsTests.picture(of: $0.window, scale: 2), $0.window.frame) },
                         caption: "Before quitting: a file behind, an untitled draft in front")

    // ⇧⌘T: the file window closed, then opened again where it was
    back.window.close()
    let reopened = try #require(app.reopenClosedFile(visibly: false))
    #expect(reopened.window.frame == backFrame)
    (reopened as NSWindowDelegate).windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: reopened.window))
    (front as NSWindowDelegate).windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: front.window))
    let fileMenu = Self.menuPicture(try #require(app.makeMenu().items.first { $0.submenu?.title == "File" }?.submenu), picked: "Reopen Closed File")

    // the app crashes or is forced to quit, and starts again with the Mac set to keep windows
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { true }
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    #expect(again.controllers.map(\.name) == ["Meeting notes.md", "Untitled.md"])
    #expect(again.controllers.map(\.window.frame) == [backFrame, frontFrame])
    await settle(0.3)
    let after = desktop(again.controllers.map { (MarketingShotsTests.picture(of: $0.window, scale: 2), $0.window.frame) },
                        caption: "After relaunch: the same windows, files and draft, where they were")

    try FindProofTests.writePNG(fileMenu, scale: 2, to: out.appendingPathComponent("1-file-menu-reopen.png"))
    try FindProofTests.writePNG(before, scale: 2, to: out.appendingPathComponent("2-before-quit.png"))
    try FindProofTests.writePNG(after, scale: 2, to: out.appendingPathComponent("3-after-relaunch.png"))
    for controller in app.controllers + again.controllers { controller.window.close() }
  }

  // MARK: zoom

  func zoomProof(out: URL) async throws {
    let find = FindReplaceTests()
    let controller = find.controller
    try find.store.mutate(.activeProfileTheme(.light))
    try find.store.mutate(.activeProfileCustomTheme(MarketingShotsTests.paper()))
    controller.window.setContentSize(NSSize(width: 1100, height: 440))
    controller.open(path: find.file("Zoom.md", Self.zoomText))
    controller.window.makeFirstResponder(controller.textView)
    await settle(1.5)   // the spelling mark

    func shot() async -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      return MarketingShotsTests.picture(of: controller.window, scale: 2)
    }
    func choose(_ title: String) async throws {
      let menu = try #require(find.app.makeMenu().items.first { $0.submenu?.title == "View" }?.submenu)
      let item = try #require(menu.items.first { $0.title == title && !$0.isHidden })
      menu.performActionForItem(at: menu.index(of: item))
      await settle(0.3)
    }

    // 80%, 100% and 150%, side by side
    var sizes: [NSImage] = []
    for percent in [80, 100, 150] {
      find.store.setTextZoom(percent)
      await settle(0.3)
      sizes.append(await shot())
    }
    try MarketingShotsTests.export(sizes, width: 3 * 1100 * 2 + 220, to: out.appendingPathComponent("4-zoom-80-100-150.png"))

    // the View menu
    let viewMenu = Self.menuPicture(try #require(find.app.makeMenu().items.first { $0.submenu?.title == "View" }?.submenu), picked: "Zoom In")
    try FindProofTests.writePNG(viewMenu, scale: 2, to: out.appendingPathComponent("5-view-menu-zoom.png"))

    // zoom in, in again, actual size: a loop of a second and a half a picture
    find.store.setTextZoom(100)
    await settle(2)   // the level shown for the last change has gone
    var frames: [(NSImage, String)] = [(await shot(), "100%")]
    try await choose("Zoom In")
    frames.append((await shot(), "⌘+  Zoom In: 110%"))
    try await choose("Zoom In")
    frames.append((await shot(), "⌘+  Zoom In: 120%"))
    try await choose("Actual Size")
    frames.append((await shot(), "⌘0  Actual Size: 100%"))
    try UnsavedTextProofTests.gif(frames, to: out.appendingPathComponent("zoom-in-in-actual-size.gif"))

    // at 150%, in the editor beside the preview: the spelling mark, the code's tint and the find panel's marks on the
    // words, and the vim cursor, each on its letters
    find.store.setTextZoom(150)
    controller.toggleSplitView()
    controller.window.setContentSize(NSSize(width: 1400, height: 560))
    controller.setVim(true)
    controller.window.makeFirstResponder(controller.textView)
    await settle(0.3)
    await find.choose("Find...")
    await find.type("words", into: "Find")
    controller.window.makeFirstResponder(controller.textView)
    controller.textView.setSelectedRange(NSRange(location: 2, length: 0))
    await settle(1.5)
    try FindProofTests.writePNG(await shot(), scale: 2, to: out.appendingPathComponent("6-zoom-150-marks.png"))
    controller.window.close()
  }

  // MARK: pictures

  /// The windows as they stand on the screen, each at its frame, the last in front, with a line under them.
  func desktop(_ windows: [(NSImage, NSRect)], caption: String) -> NSImage {
    let union = windows.map(\.1).reduce(windows[0].1) { $0.union($1) }
    let margin: CGFloat = 60, captionHeight: CGFloat = 50
    let size = NSSize(width: union.width + 2 * margin, height: union.height + 2 * margin + captionHeight)
    return NSImage(size: size, flipped: false) { rect in
      NSGradient(colors: [NSColor(srgbRed: 0.80, green: 0.85, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.90, green: 0.86, blue: 0.84, alpha: 1)])!
        .draw(in: rect, angle: 90)
      for (picture, frame) in windows {
        let place = NSRect(x: frame.minX - union.minX + margin, y: frame.minY - union.minY + margin + captionHeight,
                           width: frame.width, height: frame.height)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()
        picture.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
      }
      let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor(white: 0.2, alpha: 1)]
      let text = caption as NSString
      let width = text.size(withAttributes: attributes).width
      text.draw(at: NSPoint(x: (rect.width - width) / 2, y: 26), withAttributes: attributes)
      return true
    }
  }

  /// The menu's items as a menu draws them, without the hidden ones, the one called `picked` picked out.
  static func menuPicture(_ menu: NSMenu, picked: String) -> NSImage {
    let items = menu.items.filter { !$0.isHidden }
    let row: CGFloat = 26, separator: CGFloat = 11, width: CGFloat = 300
    let height = items.reduce(CGFloat(16)) { $0 + ($1.isSeparatorItem ? separator : row) } + 34
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
      let shape = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
      NSColor(srgbRed: 0.97, green: 0.97, blue: 0.97, alpha: 1).setFill(); shape.fill()
      NSColor.black.withAlphaComponent(0.15).setStroke(); shape.lineWidth = 1; shape.stroke()
      (menu.title as NSString).draw(at: NSPoint(x: 18, y: 12), withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.gray])
      var y: CGFloat = 40
      for item in items {
        if item.isSeparatorItem {
          NSColor.black.withAlphaComponent(0.12).setFill()
          NSRect(x: 14, y: y + separator / 2, width: width - 28, height: 1).fill()
          y += separator
          continue
        }
        let isPicked = item.title == picked
        if isPicked {
          NSColor.controlAccentColor.setFill()
          NSBezierPath(roundedRect: NSRect(x: 6, y: y, width: width - 12, height: row), xRadius: 5, yRadius: 5).fill()
        }
        let colour = isPicked ? NSColor.white : NSColor(white: 0.1, alpha: 1)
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
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: isPicked ? colour : NSColor.gray]
        let keySize = (key as NSString).size(withAttributes: attributes)
        (key as NSString).draw(at: NSPoint(x: width - 18 - keySize.width, y: y + 4), withAttributes: attributes)
        y += row
      }
      return true
    }
  }
}
