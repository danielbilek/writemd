import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request: the sidebar's four views side by side (Outline, Files, Search, Review's Suggestions,
/// Review's History) for a document with no headings, in the paper look and a dark look. A real window never put on
/// screen, drawn two pixels to a point, each view's sidebar cut out of it. Only APIs the code before the unification has
/// too, so the same test draws the before and the after. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct SidebarProofTests {
  /// The sidebar's part of the window's picture.
  static func sidebarImage(_ window: DocumentWindowController) throws -> CGImage {
    window.window.contentView?.layoutSubtreeIfNeeded()
    let image = MarketingShotsTests.picture(of: window.window, scale: 2)
    let column = try #require(window.outline.superview)
    let inWindow = column.convert(column.bounds, to: nil)
    let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let height = window.window.frame.height
    // the window's picture is its frame; the content sits at its bottom, so the top is measured from the frame's top
    let crop = CGRect(x: inWindow.minX * 2, y: (height - inWindow.maxY) * 2, width: inWindow.width * 2, height: min(inWindow.height, 300) * 2)
    return try #require(cg.cropping(to: crop))
  }

  static func strip(_ images: [CGImage], background: NSColor) throws -> NSImage {
    let gap = 24
    let width = images.reduce(0) { $0 + $1.width } + gap * (images.count + 1)
    let height = (images.map(\.height).max() ?? 0) + gap * 2
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(background.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var x = gap
    for image in images {
      context.draw(image, in: CGRect(x: x, y: height - gap - image.height, width: image.width, height: image.height))
      x += image.width + gap
    }
    let cg = try #require(context.makeImage())
    return NSImage(cgImage: cg, size: NSSize(width: width / 2, height: height / 2))
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for (look, theme, dark) in [("paper", MarketingShotsTests.paper(), false), ("dark", MarketingShotsTests.ember(), true)] {
      let tests = try SuggestionsTests()
      try tests.store.mutate(.activeProfileCustomTheme(theme))
      try tests.store.mutate(.activeProfileTheme(dark ? .dark : .light))
      let (window, _) = await tests.open("A note with no headings yet.\n")
      window.window.setContentSize(NSSize(width: 900, height: 560))
      tests.store.setOutlineShown(true)
      var images: [CGImage] = []
      for kind in SidebarViewKind.allCases {
        tests.store.setSidebarView(kind)
        await tests.settle(0.4)
        images.append(try Self.sidebarImage(window))
      }
      window.review.modes.historyButton.performClick(nil)
      await tests.settle(0.3)
      images.append(try Self.sidebarImage(window))
      #expect(images.count == 5)
      let ground = dark ? NSColor(white: 0.04, alpha: 1) : NSColor(white: 0.86, alpha: 1)
      try FindProofTests.writePNG(Self.strip(images, background: ground), scale: 2, to: out.appendingPathComponent("sidebar-\(look).png"))
      tests.finish(window)
      await tests.settle(0.3)
    }
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
