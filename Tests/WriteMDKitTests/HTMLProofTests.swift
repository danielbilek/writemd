import AppKit
import Foundation
import Testing
import WebKit
@testable import WriteMDKit

/// Pictures that show HTML export and rich copy, for the pull request: a realistic document exported from a dark
/// profile, the page as Safari's engine draws it beside the window it came from; the rich copy as a Mac app draws it
/// when pasted; a selection in the preview copied as HTML source. Real windows never put on screen, drawn two pixels to a
/// point; a pasteboard of the test's own. Written only when WRITEMD_PROOF_DIR is set, with the page beside the pictures.
@MainActor struct HTMLProofTests {
  static let document = PrintProofTests.document.replacingOccurrences(of: "## Watering schedule", with: """
    > [!TIP]
    > Mulch the beds after the first ==warm week==; it keeps the water in.[^mulch]

    ## Watering schedule
    """) + "\n[^mulch]: Straw or leaf mould, about 5 cm deep.\n"

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let window = PreviewFixesTests()
    let controller = window.controller
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-proof-\(UUID().uuidString)"))
    controller.html.pasteboard = { board }
    try window.store.mutate(.activeProfileCustomTheme(.dark))
    try window.store.mutate(.activeProfileTheme(.dark))
    controller.window.setContentSize(NSSize(width: 1100, height: 900))
    controller.toggleSplitView()
    let garden = window.folder.appendingPathComponent("garden")
    try PreviewProofTests.illustration(garden.appendingPathComponent("north-bed.png"), title: "north-bed.png", hue: 0.3)
    try PreviewProofTests.illustration(garden.appendingPathComponent("compost.png"), title: "compost.png", hue: 0.08)
    controller.open(path: window.file("garden/Spring garden plan.md", Self.document))
    _ = await window.wait(3) { window.pictures.count == 2 }
    await window.settle(0.5)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let shot = MarketingShotsTests.picture(of: controller.window, scale: 2)

    // the page, written and drawn by WebKit
    let page = out.appendingPathComponent("Spring garden plan.html")
    controller.html.chooseLocation = { _, _ in page }
    var exported: Bool?
    controller.exportAsHTML { exported = $0 }
    _ = await window.wait(10) { exported != nil }
    #expect(exported == true)
    let top = try await Self.web(url: page, width: 820, height: 900, window: window)
    let whole = try await Self.web(url: page, width: 820, height: nil, window: window)
    try FindProofTests.writePNG(PrintProofTests.sideBySide([("The dark window", shot), ("Exported HTML in WebKit", top)]),
                                scale: 2, to: out.appendingPathComponent("1-window-and-html.png"))
    try FindProofTests.writePNG(PrintProofTests.sideBySide([("The whole exported page", whole)]), scale: 2,
                                to: out.appendingPathComponent("2-whole-page.png"))

    // Copy as Rich Text of the whole text, pasted: the rich text as a Mac app sets it, the HTML as a web editor shows it
    var copied: Bool?
    controller.window.makeFirstResponder(controller.textView)
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    controller.copyAsRichText { copied = $0 }
    _ = await window.wait(10) { copied != nil }
    let rich = try NSAttributedString(data: try #require(board.data(forType: .rtfd)), options: [:], documentAttributes: nil)
    let pastedRich = Self.textPicture(rich, width: 640, height: 1180)
    let htmlFile = window.folder.appendingPathComponent("pasted.html")
    try #require(board.string(forType: .html)).write(to: htmlFile, atomically: true, encoding: .utf8)
    let pastedHTML = try await Self.web(url: htmlFile, width: 640, height: 1180, window: window)
    try FindProofTests.writePNG(PrintProofTests.sideBySide([("Rich text (RTFD), as TextEdit or Mail set it", pastedRich),
                                                            ("Its HTML, as a web editor shows it", pastedHTML)]),
                                scale: 2, to: out.appendingPathComponent("3-rich-copy-pasted.png"))

    // a selection in the preview copied as HTML: from the middle of a list's item into the task list
    let preview = controller.preview.textView
    let shown = preview.string as NSString
    let from = shown.range(of: "tomatoes, which").location
    let to = NSMaxRange(shown.range(of: "Turn the compost"))
    controller.window.makeFirstResponder(preview)
    preview.setSelectedRange(NSRange(location: from, length: to - from))
    preview.scrollRangeToVisible(NSRange(location: from, length: 0))
    await window.settle(0.3)
    let selection = MarketingShotsTests.picture(of: controller.window, scale: 2)
    copied = nil
    controller.copyAsHTML { copied = $0 }
    _ = await window.wait(10) { copied != nil }
    let source = try #require(board.string(forType: .string))
    let sourcePicture = Self.textPicture(NSAttributedString(string: source, attributes: [
      .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor(white: 0.12, alpha: 1),
    ]), width: 640, height: 900)
    try FindProofTests.writePNG(PrintProofTests.sideBySide([("A selection in the preview", selection), ("Edit > Copy as HTML, pasted", sourcePicture)]),
                                scale: 2, to: out.appendingPathComponent("4-preview-selection-as-html.png"))

    // the four, 1.5 s each
    let frames = [("The dark window and its exported page", PrintProofTests.sideBySide([("The dark window", shot), ("Exported HTML", top)])),
                  ("Copy as Rich Text, pasted", PrintProofTests.sideBySide([("Rich text", pastedRich), ("HTML", pastedHTML)])),
                  ("Copy as HTML of a preview selection", PrintProofTests.sideBySide([("Selection", selection), ("HTML source", sourcePicture)]))]
    try FindProofTests.writeGIF(frames.map { Self.framed($0.1, size: NSSize(width: 2000, height: 1100)) }, scale: 1, delay: 1.5,
                                to: out.appendingPathComponent("html-export.gif"))
  }

  /// A picture fitted into a frame of one size, on the grey of the side-by-side pictures: a GIF's frames are one size.
  static func framed(_ image: NSImage, size: NSSize) -> NSImage {
    NSImage(size: size, flipped: false) { rect in
      NSColor(white: 0.88, alpha: 1).setFill()
      rect.fill()
      let scale = min(size.width / image.size.width, size.height / image.size.height)
      let drawn = NSSize(width: image.size.width * scale, height: image.size.height * scale)
      image.draw(in: NSRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
      return true
    }
  }

  /// Rich text set on white in a column, as an app that takes it pastes it.
  static func textPicture(_ text: NSAttributedString, width: CGFloat, height: CGFloat) -> NSImage {
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    view.textContainerInset = NSSize(width: 28, height: 28)
    view.backgroundColor = .white
    view.textStorage?.setAttributedString(text)
    view.layoutManager?.ensureLayout(for: view.textContainer!)
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(rep)
    return NSImage(size: view.bounds.size, flipped: false) { rect in
      image.draw(in: rect)
      NSColor(white: 0.75, alpha: 1).setStroke()
      NSBezierPath(rect: rect.insetBy(dx: 0.25, dy: 0.25)).stroke()
      return true
    }
  }

  /// A page as WebKit draws it, `width` wide, `height` tall or, nil, its whole height; in a window never shown.
  static func web(url: URL, width: CGFloat, height: CGFloat?, window helper: PreviewFixesTests) async throws -> NSImage {
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height ?? 900))
    let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    holder.contentView = view
    view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    _ = await helper.wait(10) { !view.isLoading && view.estimatedProgress >= 1 }
    await helper.settle(0.5)
    if height == nil, let full = try? await view.evaluateJavaScript("document.documentElement.scrollHeight") as? NSNumber {
      holder.setContentSize(NSSize(width: width, height: CGFloat(full.doubleValue)))
      view.frame = NSRect(x: 0, y: 0, width: width, height: CGFloat(full.doubleValue))
      await helper.settle(0.5)
    }
    let configuration = WKSnapshotConfiguration()
    configuration.rect = view.bounds
    let picture = try await view.takeSnapshot(configuration: configuration)
    return NSImage(size: view.bounds.size, flipped: false) { rect in
      picture.draw(in: rect)
      NSColor(white: 0.75, alpha: 1).setStroke()
      NSBezierPath(rect: rect.insetBy(dx: 0.25, dy: 0.25)).stroke()
      return true
    }
  }
}

/// The numbers, written to the file named by WRITEMD_MEMORY_REPORT; skipped when it is not set: Export as HTML of 5 MB
/// of text with 50 pictures (time, the footprint at its highest, the file's size), and the size of a typical page with
/// three pictures beside the pictures' own.
@MainActor struct HTMLNumbersTests {
  @Test func numbers() async throws {
    guard let report = ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] else { return }
    let window = PreviewFixesTests()
    let controller = window.controller
    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    func size(_ url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
    var lines: [String] = []

    // a typical page: the garden plan with a screenshot, a photo and a diagram
    let garden = window.folder.appendingPathComponent("garden")
    try PreviewProofTests.illustration(garden.appendingPathComponent("north-bed.png"), title: "north-bed.png", hue: 0.3)
    try Self.photo(garden.appendingPathComponent("compost.jpg"), width: 2016, height: 1512)
    try PreviewFixesTests.png(garden.appendingPathComponent("plan.png"), width: 1200, height: 800, color: .systemTeal)
    let typical = HTMLProofTests.document.replacingOccurrences(of: "compost.png", with: "compost.jpg") + "\n![The plan](plan.png)\n"
    controller.open(path: window.file("garden/Spring garden plan.md", typical))
    let small = window.folder.appendingPathComponent("typical.html")
    controller.html.chooseLocation = { _, _ in small }
    var done: Bool?
    controller.exportAsHTML { done = $0 }
    _ = await window.wait(20) { done != nil }
    let pictures = ["north-bed.png", "compost.jpg", "plan.png"].map { size(garden.appendingPathComponent($0)) }.reduce(0, +)
    lines.append("typical page, \(typical.utf8.count / 1024) KB of text and 3 pictures (a 960x300 PNG screenshot, a 2016x1512 JPEG photo, a 1200x800 PNG; \(mb(pictures)) on disk): HTML \(mb(size(small))) (\(size(small) / 1024) KB)")

    // 5 MB of text and 50 pictures, as the PDF's numbers were measured
    var names: [String] = []
    for index in 1...50 {
      let url = window.folder.appendingPathComponent("pictures/photo \(index).png")
      try autoreleasepool { _ = try PreviewFixesTests.png(url, width: 1200, height: 800, color: NSColor(calibratedHue: CGFloat(index) / 50, saturation: 0.6, brightness: 0.8, alpha: 1)) }
      names.append("pictures/photo%20\(index).png")
    }
    var text = "# A long document\n\n"
    var section = 0
    let paragraph = "This paragraph is here to make the document long, with **bold**, *italic* and `code` in it, and a [link](https://example.com) as well. "
    while text.utf8.count < 5_000_000 {
      section += 1
      text += "## Section \(section)\n\n" + String(repeating: paragraph, count: 4) + "\n\n- one item\n- [x] a task\n\n"
      if section % 40 == 0, section / 40 <= 50 { text += "![Photo \(section / 40)](\(names[section / 40 - 1]))\n\n" }
    }
    try window.store.mutate(.correctionsEnabled(false))
    controller.open(path: window.file("long.md", text))
    await window.settle(1)
    let before = LinearBlurTests.footprint()
    let peak = PrintMemoryTests.Peak()
    peak.start()
    let url = window.folder.appendingPathComponent("long.html")
    controller.html.chooseLocation = { _, _ in url }
    let started = Date()
    done = nil
    controller.exportAsHTML { done = $0 }
    _ = await window.wait(600) { done != nil }
    let seconds = Date().timeIntervalSince(started)
    peak.stopped = true
    #expect(done == true)
    await window.settle(2)
    let after = LinearBlurTests.footprint()
    lines.append("5 MB of text (\(section) sections), 50 pictures of 1200x800 PNG: HTML \(mb(size(url))), \(String(format: "%.1f", seconds)) s; "
      + "footprint before \(mb(before)), highest while writing \(mb(peak.value)) (+\(mb(peak.value - before))), 2 s after \(mb(after)) (+\(mb(after - before)))")

    // copied as rich text: all of it, then one paragraph; the command's own time, then the time an app reading the
    // rich text waits for it to be made
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-numbers-\(UUID().uuidString)"))
    controller.html.pasteboard = { board }
    func copy(_ what: String) async {
      let peak = PrintMemoryTests.Peak()
      peak.start()
      let before = LinearBlurTests.footprint()
      var started = Date()
      done = nil
      controller.copyAsRichText { done = $0 }
      _ = await window.wait(600) { done != nil }
      let command = Date().timeIntervalSince(started)
      started = Date()
      let rtf = board.data(forType: .rtf)?.count ?? 0
      let rtfTime = Date().timeIntervalSince(started)
      started = Date()
      let rtfd = board.data(forType: .rtfd)?.count ?? 0
      let rtfdTime = Date().timeIntervalSince(started)
      started = Date()
      let html = board.string(forType: .html)?.utf8.count ?? 0
      let htmlTime = Date().timeIntervalSince(started)
      peak.stopped = true
      func ms(_ seconds: Double) -> String { String(format: "%.0f ms", seconds * 1000) }
      func kb(_ bytes: Int) -> String { String(format: "%.1f KB", Double(bytes) / 1024) }
      lines.append("Copy as Rich Text of \(what): the command \(ms(command)); then, when an app asks, RTF \(ms(rtfTime)) (\(kb(rtf))), "
        + "RTFD \(ms(rtfdTime)) (\(kb(rtfd))), HTML \(ms(htmlTime)) (\(kb(html))); words \(kb(board.string(forType: .string)?.utf8.count ?? 0)); "
        + "highest footprint +\(mb(peak.value - before))")
    }
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await copy("all of the 5 MB document")
    let words = controller.textView.string as NSString
    let start = words.range(of: "## Section 2\n\n").location + 15
    controller.textView.setSelectedRange(NSRange(location: start, length: (String(repeating: paragraph, count: 4) as NSString).length))
    await copy("one paragraph of it")
    board.releaseGlobally()

    let handle = FileHandle(forWritingAtPath: report) ?? {
      FileManager.default.createFile(atPath: report, contents: nil)
      return FileHandle(forWritingAtPath: report)!
    }()
    handle.seekToEndOfFile()
    handle.write((lines.joined(separator: "\n") + "\n").data(using: .utf8)!)
    try handle.close()
  }

  /// A photo's worth of detail, as a camera's JPEG: a gradient with grain, which JPEG cannot make small.
  static func photo(_ url: URL, width: Int, height: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3,
                               hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 3, bitsPerPixel: 24)!
    let pixels = rep.bitmapData!
    var seed: UInt32 = 12345
    for y in 0..<height {
      for x in 0..<width {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let grain = Int(seed >> 26) - 32
        let at = (y * width + x) * 3
        pixels[at] = UInt8(clamping: 90 + x * 100 / width + grain)
        pixels[at + 1] = UInt8(clamping: 120 + y * 80 / height + grain)
        pixels[at + 2] = UInt8(clamping: 60 + (x + y) * 60 / (width + height) + grain)
      }
    }
    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])!.write(to: url)
  }
}
