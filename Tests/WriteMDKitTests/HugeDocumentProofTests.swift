import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of the panel long work shows over its window, for the pull request: Export as HTML of a long document, with
/// Cancel, and a Save As copying its pictures, which cannot be cancelled. A real window never put on screen and the
/// panel the app makes, drawn two pixels to a point and put where the app puts it; the moving bar is drawn standing.
/// Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct HugeDocumentProofTests {
  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let window = PreviewFixesTests()
    let controller = window.controller
    try window.store.mutate(.activeProfileCustomTheme(.dark))
    try window.store.mutate(.activeProfileTheme(.dark))
    try window.store.mutate(.correctionsEnabled(false))
    controller.window.setContentSize(NSSize(width: 1000, height: 680))
    controller.open(path: window.file("Field notes.md", HugeDocumentSpeedTests.text(pictures: [])))
    await window.settle(1)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let shot = MarketingShotsTests.picture(of: controller.window, scale: 2)
    for (name, words, cancellable) in [("1-export-panel.png", "Exporting “Field notes.html”…", true),
                                        ("2-save-as-panel.png", "Saving “Field notes.md”…", false)] {
      var cancel: (@MainActor () -> Void)?
      if cancellable { cancel = {} }
      let made = LongWorkPanel.make(words, cancel: cancel)
      // a moving bar draws nothing off screen: it is drawn here as a bar standing at 40%
      made.bar.isIndeterminate = false
      made.bar.doubleValue = 40
      let view = try #require(made.panel.contentView)
      view.layoutSubtreeIfNeeded()
      let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: rep)
      let panel = NSImage(size: view.bounds.size)
      panel.addRepresentation(rep)
      // the window's picture with the panel where the app puts it, a soft shadow under it
      let size = shot.size
      let place = LongWorkPanel.place(of: view.bounds.size, over: NSRect(origin: .zero, size: size))
      let image = NSImage(size: size, flipped: false) { _ in
        shot.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.set()
        NSBezierPath(roundedRect: NSRect(origin: place, size: view.bounds.size), xRadius: 10, yRadius: 10).fill()
        NSGraphicsContext.restoreGraphicsState()
        panel.draw(in: NSRect(origin: place, size: view.bounds.size))
        return true
      }
      try FindProofTests.writePNG(image, scale: 2, to: out.appendingPathComponent(name))
    }
    #expect(!controller.window.isVisible)
  }
}
