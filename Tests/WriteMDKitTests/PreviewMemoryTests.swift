import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// How much memory the preview holds for a document with five large pictures, written to the file named by
/// WRITEMD_MEMORY_REPORT; skipped when it is not set. Run alone, each in a process of its own, on this code and on the
/// code before it, the numbers are what the pull request reports.
@MainActor struct PreviewMemoryTests {
  @Test func fiveLocalPictures() async throws {
    guard let report = ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] else { return }
    let label = ProcessInfo.processInfo.environment["WRITEMD_MEMORY_LABEL"] ?? "this code"
    let window = PreviewFixesTests()
    let controller = window.controller
    controller.window.setContentSize(NSSize(width: 1600, height: 1000))
    controller.toggleSplitView()
    // five pictures as large as a camera's, 3000 by 2000, as whole file addresses, which the code before loaded too;
    // made before the first count, since making them takes memory of its own
    var text = "# Five pictures\n\n"
    for index in 1...5 {
      let url = window.folder.appendingPathComponent("photo \(index).png")
      try autoreleasepool { try Self.photo(url, hue: CGFloat(index) / 6) }
      text += "![photo \(index)](\(url.absoluteString))\n\n"
    }
    await window.settle(1)
    let empty = LinearBlurTests.footprint()
    controller.open(path: window.file("photos.md", text))
    let shown = await window.wait(10) { window.pictures.count == 5 }
    #expect(shown)
    // every picture drawn once, as scrolling through the preview draws them
    let view = controller.preview.textView
    view.layoutManager?.ensureLayout(for: view.textContainer!)
    autoreleasepool {
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: rep)
    }
    await window.settle(1)
    let loaded = LinearBlurTests.footprint()

    // twenty keys typed, each rendered: no picture is read again
    for _ in 0..<20 {
      controller.textView.insertText("a", replacementRange: NSRange(location: (controller.textView.string as NSString).length, length: 0))
      await window.settle(0.05)
    }
    await window.settle(1)
    let typed = LinearBlurTests.footprint()

    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    let line = "\(label): empty split window \(mb(empty)); five 3000x2000 pictures shown \(mb(loaded)) (+\(mb(loaded - empty))); "
      + "after 20 keys \(mb(typed)) (+\(mb(typed - empty)))\n"
    let handle = FileHandle(forWritingAtPath: report) ?? {
      FileManager.default.createFile(atPath: report, contents: nil)
      return FileHandle(forWritingAtPath: report)!
    }()
    handle.seekToEndOfFile()
    handle.write(line.data(using: .utf8)!)
    try handle.close()
  }

  /// A picture of 3000 by 2000 pixels with colours going across it, as a photograph has, not one colour.
  static func photo(_ url: URL, hue: CGFloat = 0.1) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 2000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [NSColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1),
                        NSColor(hue: hue + 0.3, saturation: 0.7, brightness: 0.4, alpha: 1)])!.draw(in: NSRect(x: 0, y: 0, width: 3000, height: 2000), angle: 30)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
  }
}
