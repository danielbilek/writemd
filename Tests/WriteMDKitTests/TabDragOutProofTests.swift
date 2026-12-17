import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request on dragging a tab out: a tab dragged down out of the strip, which fades as it comes
/// out, and the same drag in full screen, where it stays a tab in its place; then where a tab dropped near the top of a
/// second display goes, before and now. Real windows that are never put on screen, drawn two pixels to a point. Written only when
/// WRITEMD_PROOF_DIR is set.
@MainActor struct TabDragOutProofTests {
  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let strips = TabStripTests()
    let tests = strips.tests
    /// The window's content, the strip at its top, without the three buttons: full screen has none, and the strip
    /// starts at its left there.
    func shot(_ controller: DocumentWindowController, _ name: String) async throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      await tests.settle(0.3)
      let content = controller.window.contentView!
      let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
      content.cacheDisplay(in: content.bounds, to: rep)
      let picture = NSImage(size: content.bounds.size)
      picture.addRepresentation(rep)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }
    func dragOut(in controller: DocumentWindowController) {
      let from = strips.tab(2, in: controller)
      strips.send(.leftMouseDown, at: from, to: controller)
      strips.send(.leftMouseDragged, at: NSPoint(x: from.x + 20, y: from.y - 140), to: controller)
    }
    let names = ["Lisbon.md", "Reading list.md", "Standup.md", "Budget 2027.md"]
    let made = strips.tabs(4, width: 900, name: { names[$0] })
    let window = made[0]
    window.open(path: tests.file("Lisbon.md", OutlineProofTests.text))
    window.window.setContentSize(NSSize(width: 900, height: 360))

    // out of the strip: the tab fades, and let go it will be a window of its own
    dragOut(in: window)
    let normal = try await shot(window, "1-drag-out.png")
    window.tabStrip.cancelPress()
    // in full screen it stays a tab: no fading, and letting go there does nothing
    (window as NSWindowDelegate).windowWillEnterFullScreen?(Notification(name: NSWindow.willEnterFullScreenNotification, object: window.window))
    dragOut(in: window)
    let full = try await shot(window, "2-drag-out-in-full-screen.png")
    window.tabStrip.cancelPress()
    try FindProofTests.writeGIF([normal, full], scale: 1, delay: 1.5, to: out.appendingPathComponent("drag-out-normal-and-full-screen.gif"))
    (window as NSWindowDelegate).windowDidExitFullScreen?(Notification(name: NSWindow.didExitFullScreenNotification, object: window.window))

    // a tab dropped near the top of the second display: before, back on the first; now, on the second, wholly inside
    let displays = TabStripTests.displays
    let size = NSSize(width: 900, height: 500), header: CGFloat = 40
    let drop = NSPoint(x: 2000, y: 1070)
    var before = NSRect(origin: .zero, size: size)
    before.origin = NSPoint(x: drop.x - DocumentWindowController.tabStripLeading - 40, y: drop.y + header / 2 - size.height)
    before = DocumentWindowController.reachable(before, titleBar: header, screens: displays.map(\.visible), main: displays[0].visible)
    let now = WriteMDApp.frame(droppedAt: drop, size: size, titleBar: header, on: displays)
    try FindProofTests.writePNG(Self.displaysPicture(displays, drop: drop, before: before, now: now), scale: 2,
                                to: out.appendingPathComponent("3-drop-on-second-display.png"))
    tests.closeAll([tests.app])
  }

  /// The displays as boxes, the drop as a dot, and where the window went before (red) and goes now (green).
  static func displaysPicture(_ displays: [(frame: NSRect, visible: NSRect)], drop: NSPoint, before: NSRect, now: NSRect) -> NSImage {
    let all = displays.reduce(NSRect.null) { $0.union($1.frame) }
    let scale: CGFloat = 0.32, pad: CGFloat = 24, legend: CGFloat = 46
    let size = NSSize(width: all.width * scale + 2 * pad, height: all.height * scale + 2 * pad + legend)
    func map(_ rect: NSRect) -> NSRect {
      NSRect(x: pad + (rect.minX - all.minX) * scale, y: pad + legend + (rect.minY - all.minY) * scale, width: rect.width * scale, height: rect.height * scale)
    }
    return NSImage(size: size, flipped: false) { bounds in
      NSColor(white: 0.97, alpha: 1).setFill()
      bounds.fill()
      for (index, display) in displays.enumerated() {
        NSColor(white: 0.86, alpha: 1).setFill()
        NSBezierPath(rect: map(display.frame)).fill()
        NSColor(white: 0.93, alpha: 1).setFill()
        NSBezierPath(rect: map(display.visible)).fill()
        NSColor(white: 0.6, alpha: 1).setStroke()
        NSBezierPath(rect: map(display.frame)).stroke()
        ("Display \(index + 1)" as NSString).draw(at: NSPoint(x: map(display.frame).minX + 8, y: map(display.frame).minY + 6),
                                                   withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(white: 0.4, alpha: 1)])
      }
      for (rect, color) in [(before, NSColor.systemRed), (now, NSColor.systemGreen)] {
        color.withAlphaComponent(0.18).setFill()
        NSBezierPath(rect: map(rect)).fill()
        color.setStroke()
        let path = NSBezierPath(rect: map(rect))
        path.lineWidth = 2
        path.stroke()
      }
      let dot = map(NSRect(origin: drop, size: .zero))
      NSColor.black.setFill()
      NSBezierPath(ovalIn: NSRect(x: dot.minX - 4, y: dot.minY - 4, width: 8, height: 8)).fill()
      let text: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black]
      ("● where the tab was let go      red: where the window went before      green: where it goes now" as NSString)
        .draw(at: NSPoint(x: pad, y: pad - 4), withAttributes: text)
      return true
    }
  }
}
