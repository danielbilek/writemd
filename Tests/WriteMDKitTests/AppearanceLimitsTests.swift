import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of the window at the ends of what the appearance settings allow, for a person to look at.
/// Written only when WRITEMD_LIMITS_DIR is set; the windows are never put on screen.
@MainActor struct AppearanceLimitsTests {
  static let sample = """
    # A heading that is long enough to need a second line when the column is narrow

    A paragraph with **bold**, *italic*, `inline code` and a link that cannot break: https://example.com/a/very/long/path/that-goes-on-and-on/without-any-space/at-all/index.html and more text after it.

    ## Lists

    - a list item that is long enough to run onto a second line of the window, so where it goes on can be seen
      - a nested item that is also long enough to run onto a second line, to see where that one goes on
        - third level, also made long enough that it will have to go on to the line after this one
    - [ ] a task that is long enough to run onto a second line of the window, to see where it goes on
    10. a numbered item with two digits that is long enough to run onto a second line of the window

    > A quote that is long enough to run onto a second line of the window, so where it goes on can be seen.
    > > A quote in a quote, also long enough to run onto a second line, to see where that one goes on.

    ### Code

    ```swift
    let answer = 42
    func aFunctionWithAVeryLongName(firstParameter: String, secondParameter: Int, thirdParameter: Bool) -> String {
      return "x"
    }
    ```

        indented code, four spaces

    | Column | Another column | A third column with a long title |
    |--------|----------------|----------------------------------|
    | cell   | `x`            | a cell with rather a lot of text |

    A sentance with a mispelled word, Hgjpqy.
    """

  nonisolated static func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  @Test func limits() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_LIMITS_DIR"] else { return }
    _ = NSApplication.shared
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    let controller = DocumentWindowController(store: store)
    let path = folder.appendingPathComponent("a-file-with-a-rather-long-name-to-see-what-the-strip-does-with-it.md")
    try Self.sample.write(to: path, atomically: true, encoding: .utf8)
    controller.open(path: path.path)

    func settle(_ seconds: Double) async {
      let end = Date(timeIntervalSinceNow: seconds)
      while Date() < end {
        Self.pump()
        try? await Task.sleep(nanoseconds: 5_000_000)
      }
    }
    func shoot(_ name: String) throws {
      let view = controller.window.contentView!
      controller.window.layoutIfNeeded()
      view.layoutSubtreeIfNeeded()
      let size = view.bounds.size
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      rep.size = size
      let context = NSGraphicsContext(bitmapImageRep: rep)!
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      NSColor(srgbRed: 0.25, green: 0.27, blue: 0.3, alpha: 1).setFill()
      NSRect(origin: .zero, size: size).fill()
      NSGraphicsContext.restoreGraphicsState()
      view.cacheDisplay(in: view.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }
    func measure(_ name: String) {
      // the three buttons against the name in the strip, and the two halves of the status bar
      let root = controller.window.contentView!
      let zoom = controller.window.standardWindowButton(.zoomButton)!
      let buttonsEnd = zoom.convert(zoom.bounds, to: nil).maxX
      let title = controller.headerTitle.convert(controller.headerTitle.bounds, to: nil)
      let stacks = controller.statusBar.subviews.map { $0.convert($0.bounds, to: nil) }.sorted { $0.minX < $1.minX }
      print("LIMIT \(name): window \(Int(root.bounds.width))x\(Int(root.bounds.height)) buttonsEnd \(Int(buttonsEnd)) title \(Int(title.minX))..\(Int(title.maxX))"
        + " status " + stacks.map { "\(Int($0.minX))..\(Int($0.maxX))" }.joined(separator: " | ")
        + " column \(Int(controller.textView.textContainer!.size.width)) at \(Int(controller.textView.textContainerOrigin.x))")
    }
    func scene(_ name: String, width: CGFloat, height: CGFloat, view: ViewMode = .unified, scrollTo: String? = nil,
               _ change: (inout CustomTheme) -> Void) async throws {
      var theme = CustomTheme.dark
      change(&theme)
      try store.mutate(.activeProfileCustomTheme(theme))
      controller.show(viewMode: view)
      controller.window.setContentSize(NSSize(width: width, height: height))
      await settle(0.5)
      if let scrollTo {
        let range = (controller.textView.string as NSString).range(of: scrollTo)
        controller.textView.scrollRangeToVisible(range)
        if let rect = controller.textView.layoutManager?.boundingRect(forGlyphRange: range, in: controller.textView.textContainer!) {
          controller.textView.enclosingScrollView?.contentView.scroll(to: NSPoint(x: 0, y: max(0, rect.minY)))
        }
      } else {
        controller.textView.scrollToBeginningOfDocument(nil)
      }
      await settle(1.2)
      try shoot(name + ".png")
      measure(name)
    }

    controller.toggleVim()
    try await scene("a-large-narrow-top", width: 900, height: 700) { $0.fontSize = 24; $0.lineHeight = 2.4; $0.contentWidth = 480 }
    try await scene("b-large-tight-lists", width: 900, height: 700, scrollTo: "## Lists") { $0.fontSize = 24; $0.lineHeight = 1.2; $0.contentWidth = 720; $0.fontFamily = "serif" }
    try await scene("c-large-tight-code", width: 900, height: 700, scrollTo: "### Code") { $0.fontSize = 24; $0.lineHeight = 1.2; $0.contentWidth = 720; $0.fontFamily = "typewriter" }
    try await scene("d-small-wide", width: 1400, height: 700) { $0.fontSize = 12; $0.lineHeight = 1.2; $0.contentWidth = 1200 }
    try await scene("e-smallest-window-split", width: 500, height: 400, view: .split) { $0.fontSize = 24; $0.lineHeight = 1.75 }
    try await scene("f-smallest-window-regions", width: 500, height: 400, scrollTo: "## Lists") {
      $0.backgroundMode = .regions; $0.backgroundOpacity = 1; $0.headerBackgroundColor = "#f2e9c9"; $0.headerBackgroundOpacity = 1
      $0.footerBackgroundColor = "#0b3d2e"; $0.footerBackgroundOpacity = 1; $0.windowBorderVisible = true; $0.windowBorderWidth = 4
      $0.windowBorderColor = "#ff3b30"; $0.fontFamily = "mono"
    }
    try await scene("g-preview-large-narrow", width: 900, height: 700, view: .preview) { $0.fontSize = 24; $0.lineHeight = 2.4; $0.contentWidth = 480 }
    try await scene("h-split-wide-code", width: 1400, height: 700, view: .split, scrollTo: "### Code") { $0.fontSize = 16; $0.contentWidth = 1200 }
    try await scene("i-low-contrast", width: 900, height: 500) {
      $0.textColor = "#ffffff"; $0.backgroundColor = "#f4f4f4"; $0.backgroundOpacity = 1; $0.accentColor = "#f0f0f0"
    }
    // the panels: their colours, edges and places, mixed
    controller.textView.scrollToBeginningOfDocument(nil)
    let picture = folder.appendingPathComponent("picture.png")
    let image = NSImage(size: NSSize(width: 600, height: 400), flipped: false) { rect in
      NSGradient(colors: [.systemPink, .systemYellow, .systemTeal])!.draw(in: rect, angle: 30)
      return true
    }
    try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: picture)
    let media = BackgroundMedia(id: "limits", name: "picture.png", path: picture.path, kind: .image)

    try await scene("j-light-colour-barely-there", width: 900, height: 420) {
      // a light background at 15% over what is dark behind it, with light text to read on it
      $0.backgroundColor = "#f5f0e6"; $0.backgroundOpacity = 0.15; $0.textColor = "#f2f2f7"
    }
    try await scene("k-regions-half-seen", width: 900, height: 420, view: .split) {
      $0.backgroundMode = .regions; $0.backgroundColor = "#101418"; $0.backgroundOpacity = 0.5
      $0.headerBackgroundColor = "#ffffff"; $0.headerBackgroundOpacity = 0.1
      $0.footerBackgroundColor = "#ffffff"; $0.footerBackgroundOpacity = 0.1
    }
    try await scene("l-picture-thin-border", width: 900, height: 420) {
      $0.backgroundMedia = media; $0.windowBorderVisible = true; $0.windowBorderWidth = 0.5; $0.windowBorderColor = "#ffffff"
    }
    try await scene("m-picture-thick-border-regions", width: 900, height: 420) {
      $0.backgroundMedia = media; $0.windowBorderVisible = true; $0.windowBorderWidth = 4; $0.windowBorderColor = "#000000"
      $0.backgroundMode = .regions; $0.backgroundOpacity = 0.6; $0.headerBackgroundOpacity = 0.9; $0.footerBackgroundOpacity = 0.9
    }
    // a picture with hard edges all over, sharp and then blurred
    let busy = folder.appendingPathComponent("busy.png")
    let busyImage = NSImage(size: NSSize(width: 1200, height: 800), flipped: false) { rect in
      NSGradient(colors: [.systemTeal, .white, .systemBlue])!.draw(in: rect, angle: 60)
      NSColor.black.setFill()
      for i in 0..<30 { NSRect(x: CGFloat(i) * 41, y: CGFloat(i * 37 % 800), width: 22, height: 300).fill() }
      NSColor.systemRed.setFill()
      for i in 0..<12 { NSBezierPath(ovalIn: NSRect(x: CGFloat(i) * 97, y: CGFloat(i * 131 % 700), width: 90, height: 90)).fill() }
      return true
    }
    try NSBitmapImageRep(data: busyImage.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: busy)
    let busyMedia = BackgroundMedia(id: "busy", name: "busy.png", path: busy.path, kind: .image)
    for (name, blur) in [("o-picture-sharp", 0.0), ("p-picture-blur-8", 8), ("q-picture-blur-40", 40)] {
      try await scene(name, width: 900, height: 420) {
        $0.backgroundMedia = busyMedia; $0.backgroundMediaBlur = blur; $0.textColor = "#111111"
        $0.backgroundColor = "#ffffff"; $0.backgroundOpacity = 0.35
      }
    }

    // every colour of its own chosen, each one loud, to see what each one reaches
    try await scene("r-own-colours", width: 900, height: 520, view: .split) {
      $0.headingColor = "#ff5f57"; $0.linkColor = "#28c840"; $0.markColor = "#febc2e"; $0.codeBackgroundColor = "#402060"
      $0.selectionColor = "#205080"; $0.cursorColor = "#ff00ff"; $0.titleColor = "#00ffff"; $0.statusTextColor = "#ffff00"
    }

    // a click on a marked word near the foot and the right of the window: where its popup goes
    try await scene("n-popup-near-the-edge", width: 900, height: 420, scrollTo: "| cell") { _ in }
    if let correction = controller.textView.corrections.last {
      controller.textView.onCorrectionClick?(correction, NSPoint(x: 820, y: 60))
      await settle(0.3)
      try shoot("n-popup-near-the-edge.png")
    }
    controller.window.close()
  }
}
