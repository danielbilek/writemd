import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

/// Print and Export as PDF as the person meets them: the File menu's items and their keys, and the PDF that is written,
/// read back with PDFKit. Windows nobody sees, settings in a folder of their own, no panel ever shown: the PDF's place
/// is chosen by the test, as Save As's is, and the paper is the test's own, never the Mac's page setup.
@MainActor struct PrintTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }

  static let sample = """
    # Garden plan

    The **beds** are dug in *spring*, and the [seed list](https://example.com/seeds) is ordered first.

    - [ ] Order the seeds
    - [x] Mend the fence

    | Bed | Crop |
    | --- | --- |
    | North | Beans |

    > Water early in the morning.

    ```swift
    let rows = 4
    ```

    """

  static let a4 = NSSize(width: 595, height: 842)
  static let letter = NSSize(width: 612, height: 792)

  /// A paper size and margins of the test's own.
  static func paper(_ size: NSSize = a4) -> NSPrintInfo {
    let info = NSPrintInfo(dictionary: [:])
    info.paperSize = size
    info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
    info.isVerticallyCentered = false
    info.isHorizontallyCentered = false
    return info
  }

  /// Exports the window's document through File > Export as PDF, the place chosen here. Nil when nothing was written.
  func export(_ info: NSPrintInfo = PrintTests.paper(), name: String = "out.pdf") async -> (pdf: PDFDocument, url: URL, suggested: String, folder: URL?)? {
    let url = window.folder.appendingPathComponent(name)
    var suggested = "", folder: URL?
    controller.printing.chooseLocation = { name, place in suggested = name; folder = place; return url }
    controller.printing.run = Self.runWithoutPanels
    var result: Bool?
    controller.exportAsPDF(printInfo: info) { result = $0 }
    _ = await window.wait(15) { result != nil }
    guard result == true, let pdf = PDFDocument(url: url) else { return nil }
    return (pdf, url, suggested, folder)
  }

  /// A print operation run at once, with neither the print panel nor the progress panel: the tests never show them.
  static func runWithoutPanels(_ operation: NSPrintOperation, _ window: NSWindow, _ done: @escaping @MainActor (Bool) -> Void) {
    operation.showsPrintPanel = false
    operation.showsProgressPanel = false
    done(operation.run())
  }

  /// A page drawn as a reader shows it, on white, `scale` pixels to a point: its pixels, four bytes each, top row first.
  static func pixels(of page: PDFPage, scale: CGFloat = 1) -> (bytes: [UInt8], width: Int, height: Int) {
    let box = page.bounds(for: .mediaBox)
    let width = Int(box.width * scale), height = Int(box.height * scale)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { raw in
      let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      context.scaleBy(x: scale, y: scale)
      page.draw(with: .mediaBox, to: context)
    }
    return (bytes, width, height)
  }

  // MARK: the menu

  /// File > Page Setup is ⇧⌘P, Print ⌘P as in every Mac app, Export as PDF has no key; Toggle Preview moved to ⌥⌘P.
  /// No two items share a key.
  @Test func theFileMenuHasPrintingAndItsKeys() throws {
    let app = WriteMDApp(store: window.store)
    let menu = app.makeMenu()
    let file = try #require(menu.items.first { $0.submenu?.title == "File" }?.submenu)
    func entry(_ title: String) -> NSMenuItem? { file.items.first { $0.title == title } }
    let pageSetup = try #require(entry("Page Setup..."))
    #expect(pageSetup.keyEquivalent == "p" && pageSetup.keyEquivalentModifierMask == [.command, .shift])
    #expect(pageSetup.action == #selector(WriteMDApp.pageSetupAction(_:)))
    let print = try #require(entry("Print..."))
    #expect(print.keyEquivalent == "p" && print.keyEquivalentModifierMask == [.command])
    let export = try #require(entry("Export as PDF..."))
    #expect(export.keyEquivalent == "")
    let titles = file.items.map { $0.isSeparatorItem ? "-" : $0.title }
    #expect(titles.suffix(6) == ["-", "Export as PDF...", "Export as HTML...", "-", "Page Setup...", "Print..."])

    let view = try #require(menu.items.first { $0.submenu?.title == "View" }?.submenu)
    let preview = try #require(view.items.first { $0.title == "Toggle Preview" })
    #expect(preview.keyEquivalent == "p" && preview.keyEquivalentModifierMask == [.command, .option])
    #expect(preview.action == #selector(WriteMDApp.togglePreviewAction(_:)))

    // every key once in the whole menu bar; Zoom In has ⌘= beside ⌘+, and View > Show Search shows the ⇧⌘F of
    // Edit > Find > Find in Folder..., which the key reaches first (FolderSearchTests)
    var keys: [String: String] = [:]
    func walk(_ menu: NSMenu) {
      for item in menu.items {
        if let sub = item.submenu { walk(sub) }
        guard !item.keyEquivalent.isEmpty, item.action != #selector(WriteMDApp.zoomInAction(_:)),
              item.action != #selector(WriteMDApp.toggleSearchAction(_:)) else { continue }
        let key = "\(item.keyEquivalentModifierMask.rawValue)-\(item.keyEquivalent)"
        #expect(keys[key] == nil, "\(item.title) has the key of \(keys[key] ?? "")")
        keys[key] = item.title
      }
    }
    walk(menu)
  }

  /// Print and Export as PDF act on the window that has the keys, and are off while none has.
  @Test func printingIsOffWithoutADocumentWindow() throws {
    let app = WriteMDApp(store: window.store)
    let file = try #require(app.makeMenu().items.first { $0.submenu?.title == "File" }?.submenu)
    for title in ["Print...", "Export as PDF..."] {
      let item = try #require(file.items.first { $0.title == title })
      #expect(app.validateMenuItem(item) == false)
    }
  }

  // MARK: the PDF

  /// The document as the preview shows it, not its Markdown: its words without their marks, a link that is still a
  /// link, and the document's name as the PDF's title; in the editor alone, where no preview is rendered.
  @Test func exportWritesTheRenderedDocument() async throws {
    controller.open(path: window.file("notes/Garden plan.md", Self.sample))
    #expect(controller.viewMode == .unified)
    let out = try #require(await export())
    #expect(out.suggested == "Garden plan.pdf")
    #expect(out.folder?.standardizedFileURL == window.folder.appendingPathComponent("notes").standardizedFileURL)
    #expect(out.pdf.pageCount > 0)
    let text = out.pdf.string ?? ""
    for words in ["Garden plan", "The beds are dug in spring", "seed list", "Order the seeds", "Mend the fence", "North", "Beans",
                  "Water early in the morning.", "let rows = 4"] {
      #expect(text.contains(words), "\(words) is not in the PDF")
    }
    for mark in ["**", "# ", "[x]", "[ ]", "](", "```", "> ", "| ---"] {
      #expect(!text.contains(mark), "the PDF has the mark \(mark)")
    }
    #expect(out.pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Garden plan.md")
    let links = (0..<out.pdf.pageCount).flatMap { out.pdf.page(at: $0)!.annotations }.compactMap(\.url)
    #expect(links.contains(URL(string: "https://example.com/seeds")!))
  }

  /// An untitled text is exported as Untitled.pdf, with no folder to suggest.
  @Test func anUntitledTextIsExported() async throws {
    controller.textView.insertText("# A draft\n\nWords not yet saved.\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(controller.path == nil)
    let out = try #require(await export())
    #expect(out.suggested == "Untitled.pdf")
    #expect(out.folder == nil)
    #expect(out.pdf.string?.contains("Words not yet saved.") == true)
  }

  /// Nothing is written when the save panel is cancelled.
  @Test func aCancelledExportWritesNothing() async throws {
    controller.open(path: window.file("Garden plan.md", Self.sample))
    controller.printing.chooseLocation = { _, _ in nil }
    var result: Bool?
    controller.exportAsPDF(printInfo: Self.paper()) { result = $0 }
    #expect(result == false)
  }

  /// The page is the size the print settings give: A4 and US Letter make pages of their sizes.
  @Test func thePageSizeIsThePrintSettings() async throws {
    controller.open(path: window.file("Garden plan.md", Self.sample))
    let a4 = try #require(await export(Self.paper(Self.a4), name: "a4.pdf"))
    let letter = try #require(await export(Self.paper(Self.letter), name: "letter.pdf"))
    let a4Box = try #require(a4.pdf.page(at: 0)).bounds(for: .mediaBox)
    let letterBox = try #require(letter.pdf.page(at: 0)).bounds(for: .mediaBox)
    #expect(abs(a4Box.width - 595) < 1.5 && abs(a4Box.height - 842) < 1.5, "A4 page \(a4Box)")
    #expect(abs(letterBox.width - 612) < 1.5 && abs(letterBox.height - 792) < 1.5, "Letter page \(letterBox)")
  }

  /// The print look: a white page and dark text, from a dark profile and from one with a picture behind the text alike;
  /// the profile's font size is kept.
  @Test func thePrintLookIsWhiteAndDarkWhateverTheProfile() async throws {
    let backdrop = try PreviewFixesTests.png(window.folder.appendingPathComponent("night.png"), width: 64, height: 64, color: .black)
    var pictured = CustomTheme.dark
    pictured.backgroundMedia = BackgroundMedia(id: "night", name: "night.png", path: backdrop.path, kind: .image)
    pictured.backgroundOpacity = 0.2
    pictured.fontSize = 18
    var dark = CustomTheme.dark
    dark.backgroundColor = "#101014"; dark.backgroundOpacity = 1; dark.textColor = "#f0f0f0"
    for (index, theme) in [dark, pictured].enumerated() {
      try window.store.mutate(.activeProfileCustomTheme(theme))
      try window.store.mutate(.activeProfileTheme(.dark))
      controller.open(path: window.file("Garden plan.md", Self.sample))
      #expect(controller.palette.darkBackground)
      let out = try #require(await export(name: "look \(index).pdf"))
      let page = Self.pixels(of: try #require(out.pdf.page(at: 0)))
      var white = 0, dark = 0, total = 0
      for at in stride(from: 0, to: page.bytes.count, by: 4) {
        let (r, g, b) = (Int(page.bytes[at]), Int(page.bytes[at + 1]), Int(page.bytes[at + 2]))
        total += 1
        if r > 250, g > 250, b > 250 { white += 1 }
        if r + g + b < 160 { dark += 1 }
      }
      #expect(Double(white) / Double(total) > 0.85, "only \(white) of \(total) pixels are white")
      #expect(dark > 200, "only \(dark) dark pixels: the text is not dark")
      // every letter in a dark colour, and the body at the profile's size
      var made: PrintView?
      controller.makePrintView { made = $0 }
      _ = await window.wait(5) { made != nil }
      let view = try #require(made)
      let storage = try #require(view.textStorage)
      storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
        guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return }
        let luminance = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
        #expect(luminance < 0.5, "light text: \(storage.attributedSubstring(from: range).string)")
      }
      let body = storage.attribute(.font, at: (storage.string as NSString).range(of: "beds").location, effectiveRange: nil) as? NSFont
      #expect(body?.pointSize == CGFloat(theme.fontSize))
    }
  }

  /// A picture beside the document is in the PDF, once it is read: the page has its red. One taller than a page is made
  /// smaller to fit on one.
  @Test func picturesAreInThePDF() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    try PreviewFixesTests.png(window.folder.appendingPathComponent("tall.png"), width: 200, height: 3000, color: NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    controller.open(path: window.file("pictures.md", "# Pictures\n\n![A red one](red.png)\n\nBetween them.\n\n![A tall one](tall.png)\n\nAfter.\n"))
    let out = try #require(await export())
    #expect(out.pdf.pageCount >= 2)
    func count(_ page: Int, _ match: (Int, Int, Int) -> Bool) -> Int {
      let pixels = Self.pixels(of: out.pdf.page(at: page)!)
      var n = 0
      for at in stride(from: 0, to: pixels.bytes.count, by: 4) where match(Int(pixels.bytes[at]), Int(pixels.bytes[at + 1]), Int(pixels.bytes[at + 2])) { n += 1 }
      return n
    }
    let red = count(0) { r, g, b in r > 200 && g < 60 && b < 60 }
    #expect(red > 300 * 200 / 2, "\(red) red pixels")
    // the tall one is on a page of its own, whole: as tall as the page lets it be, and not cut
    let blue = (0..<out.pdf.pageCount).map { page in count(page) { r, g, b in b > 200 && r < 60 && g < 60 } }
    #expect(blue.filter { $0 > 0 }.count == 1, "the tall picture is on pages \(blue)")
    var made: PrintView?
    controller.makePrintView { made = $0 }
    _ = await window.wait(5) { made != nil }
    let view = try #require(made)
    view.paginate(for: Self.paper())
    let printable = PrintView.printableSize(Self.paper())
    view.textStorage!.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage!.length)) { value, _, _ in
      guard let cell = (value as? NSTextAttachment)?.attachmentCell as? PrintPictureCell else { return }
      #expect(cell.cellSize().height < printable.height && cell.cellSize().width <= printable.width)
    }
  }

  /// A picture still being read when Export is chosen is waited for, not left out.
  @Test func aPictureBeingReadIsWaitedFor() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    controller.open(path: window.file("one.md", "![A red one](red.png)\n"))
    var made: PrintView?
    controller.makePrintView { made = $0 }
    #expect(made == nil)   // the picture is read away from the main thread first
    _ = await window.wait(5) { made != nil }
    let view = try #require(made)
    var cells = 0
    view.textStorage!.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage!.length)) { value, _, _ in
      if (value as? NSTextAttachment)?.attachmentCell is PrintPictureCell { cells += 1 }
    }
    #expect(cells == 1)
  }

  /// No marks of the window: a misspelled word marked in the editor has no red line in the PDF.
  @Test func spellingMarksAreNotPrinted() async throws {
    controller.open(path: window.file("spelling.md", "This sentance has a misspelled word.\n"))
    _ = await window.wait(5) { !controller.visibleCorrections.isEmpty }
    #expect(!controller.visibleCorrections.isEmpty)
    let out = try #require(await export())
    let pixels = Self.pixels(of: out.pdf.page(at: 0)!)
    var reddish = 0
    for at in stride(from: 0, to: pixels.bytes.count, by: 4) where Int(pixels.bytes[at]) > Int(pixels.bytes[at + 2]) + 80 { reddish += 1 }
    #expect(reddish == 0, "\(reddish) red pixels")
  }

  // MARK: pages

  /// No line is cut by a page's edge, and no page ends with a heading that the text it heads is on the next page of.
  @Test func pagesBreakBetweenLinesAndNotAfterAHeading() async throws {
    var text = ""
    for section in 1...30 {
      text += "## Section \(section)\n\n"
      for paragraph in 1...(section % 4 + 1) {
        text += "Paragraph \(paragraph) of section \(section), long enough to wrap onto a second and a third line of the page, as a paragraph in a real document does.\n\n"
      }
    }
    controller.open(path: window.file("long.md", text))
    var made: PrintView?
    controller.makePrintView { made = $0 }
    _ = await window.wait(10) { made != nil }
    let view = try #require(made)
    view.paginate(for: Self.paper())
    #expect(view.pages.count > 3)
    let layout = try #require(view.layoutManager)
    var lines: [(NSRect, NSRange)] = []
    layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: view.textContainer!)) { rect, _, _, glyphs, _ in lines.append((rect, glyphs)) }
    let string = view.textStorage!.string as NSString
    for page in view.pages.dropLast() {
      let edge = page.maxY
      #expect(!lines.contains { $0.0.minY < edge - 0.5 && $0.0.maxY > edge + 0.5 }, "a line is cut at \(edge)")
      // the page's last line is not a heading
      if let last = lines.last(where: { $0.0.maxY <= edge + 0.5 }) {
        let words = string.substring(with: layout.characterRange(forGlyphRange: last.1, actualGlyphRange: nil))
        #expect(!words.hasPrefix("Section"), "a page ends with the heading \(words)")
      }
    }
  }

  /// The headings rule alone: a heading last on a page goes to the next, unless that leaves more than half the page empty.
  @Test func aHeadingLastOnAPageGoesOver() {
    func line(_ top: CGFloat, heading: Bool = false) -> PrintView.Line {
      PrintView.Line(top: top, bottom: top + 20, endsHeading: heading, headingTop: top)
    }
    let lines = [line(0), line(20), line(40), line(60), line(80, heading: true), line(100), line(120)]
    #expect(PrintView.pages(of: lines, height: 140, pageHeight: 100).map(\.maxY) == [80, 140])
    // moved, the heading would leave more than half the page empty: it stays
    let early = [line(0), line(20, heading: true), line(40), line(60)]
    #expect(PrintView.pages(of: early, height: 80, pageHeight: 50).map(\.maxY) == [40, 80])
    let tall = [PrintView.Line(top: 0, bottom: 300, endsHeading: false, headingTop: 0)]
    #expect(PrintView.pages(of: tall, height: 300, pageHeight: 100).count == 3)   // a line taller than a page is cut
  }

  /// The print panel's "Print headers and footers" sets that print's own settings, which its pages' header and footer
  /// follow: the file's name, and the page's number. The print is written to a PDF here, as its PDF menu would.
  @Test func headersAndFootersAreThePrintSettings() async throws {
    let info = Self.paper()
    let accessory = PrintOptionsAccessory()
    _ = accessory.view
    accessory.representedObject = info
    accessory.headersAndFooters = true
    #expect((info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] as? NSNumber)?.boolValue == true)
    controller.open(path: window.file("Garden plan.md", Self.sample))
    let url = window.folder.appendingPathComponent("headed.pdf")
    var ran: Bool?
    controller.printing.run = { operation, window, done in
      operation.printInfo.jobDisposition = .save
      operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
      Self.runWithoutPanels(operation, window) { ran = $0; done($0) }
    }
    controller.printDocument(printInfo: info)
    _ = await window.wait(5) { ran != nil }
    let text = try #require(PDFDocument(url: url)).string ?? ""
    #expect(text.contains("Garden plan.md"))
    #expect(text.contains("1 of 1"))
  }
}

/// How much memory a long document takes to export, written to the file named by WRITEMD_MEMORY_REPORT; skipped when it
/// is not set: 5 MB of text and 50 pictures, the footprint before, at its highest while the pages are written, and after.
@MainActor struct PrintMemoryTests {
  @Test func aLongDocumentKeepsNoPagesAfterItIsWritten() async throws {
    guard let report = ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] else { return }
    let window = PreviewFixesTests()
    let controller = window.controller
    var pictures: [String] = []
    for index in 1...50 {
      let url = window.folder.appendingPathComponent("pictures/photo \(index).png")
      try autoreleasepool { _ = try PreviewFixesTests.png(url, width: 1200, height: 800, color: NSColor(calibratedHue: CGFloat(index) / 50, saturation: 0.6, brightness: 0.8, alpha: 1)) }
      pictures.append("pictures/photo%20\(index).png")
    }
    var text = "# A long document\n\n"
    var section = 0
    let paragraph = "This paragraph is here to make the document long, with **bold**, *italic* and `code` in it, and a [link](https://example.com) as well. "
    while text.utf8.count < 5_000_000 {
      section += 1
      text += "## Section \(section)\n\n" + String(repeating: paragraph, count: 4) + "\n\n- one item\n- [x] a task\n\n"
      if section % 40 == 0, section / 40 <= 50 { text += "![Photo \(section / 40)](\(pictures[section / 40 - 1]))\n\n" }
    }
    // the window's own spelling check of 5 MB would be counted too
    try window.store.mutate(.correctionsEnabled(false))
    let file = window.file("long.md", text)
    controller.open(path: file)
    await window.settle(1)
    let before = LinearBlurTests.footprint(), inUseBefore = Self.inUse()
    // the footprint read every 50 ms while the PDF is made, on a thread of its own
    let peak = Peak()
    peak.start()
    let started = Date()
    var result: Bool?
    weak var kept: PrintView?
    let url = window.folder.appendingPathComponent("long.pdf")
    controller.printing.chooseLocation = { _, _ in url }
    controller.printing.run = { operation, window, done in
      kept = operation.view as? PrintView
      autoreleasepool { PrintTests.runWithoutPanels(operation, window, done) }
    }
    controller.exportAsPDF(printInfo: PrintTests.paper()) { result = $0 }
    _ = await window.wait(600) { result != nil }
    let seconds = Date().timeIntervalSince(started)
    peak.stopped = true
    #expect(result == true)
    await window.settle(2)
    #expect(kept == nil, "the pages are still held")
    let after = LinearBlurTests.footprint(), inUseSoon = Self.inUse()
    await window.settle(8)
    let inUseAfter = Self.inUse()
    // what is still in use: the pages and their text are not
    #expect(inUseAfter - inUseBefore < 30 * 1_048_576, "\((inUseAfter - inUseBefore) / 1_048_576) MB more in use")
    // a second time: what the first kept is not kept again
    var again: Bool?
    controller.printing.chooseLocation = { _, _ in window.folder.appendingPathComponent("again.pdf") }
    controller.exportAsPDF(printInfo: PrintTests.paper()) { again = $0 }
    _ = await window.wait(600) { again != nil }
    await window.settle(2)
    let second = LinearBlurTests.footprint()
    let pdf = try #require(PDFDocument(url: url))
    let pages = pdf.pageCount
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    func mb(_ bytes: Int) -> String { String(format: "%.0f MB", Double(bytes) / 1_048_576) }
    let line = "5 MB of text (\(section) sections), 50 pictures of 1200x800: \(pages) pages, PDF \(mb(size)), \(String(format: "%.0f", seconds)) s; "
      + "footprint before \(mb(before)), highest while writing \(mb(peak.value)) (+\(mb(peak.value - before))), after \(mb(after)) (+\(mb(after - before))), after a second export \(mb(second)) (+\(mb(second - before))); "
      + "memory in use (malloc) before \(mb(inUseBefore)), 2 s after \(mb(inUseSoon)), 10 s after \(mb(inUseAfter)) (+\(mb(inUseAfter - inUseBefore)))\n"
    let handle = FileHandle(forWritingAtPath: report) ?? {
      FileManager.default.createFile(atPath: report, contents: nil)
      return FileHandle(forWritingAtPath: report)!
    }()
    handle.seekToEndOfFile()
    handle.write(line.data(using: .utf8)!)
    try handle.close()
  }

  /// What the program's memory holds now, as the allocator counts it: what was freed and not yet given back is not in it.
  static func inUse() -> Int {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return Int(stats.size_in_use)
  }

  nonisolated final class Peak: @unchecked Sendable {
    private let lock = NSLock()
    private var highest = 0
    private var done = false
    var stopped: Bool {
      get { lock.withLock { done } }
      set { lock.withLock { done = newValue } }
    }
    var value: Int { lock.withLock { highest } }
    func note(_ value: Int) { lock.withLock { highest = max(highest, value) } }

    /// Reads the footprint every 50 ms on a thread of its own until stopped.
    nonisolated func start() {
      Thread.detachNewThread { [self] in
        while !self.stopped {
          var info = task_vm_info_data_t()
          var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
          _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
          self.note(Int(info.phys_footprint))
          Thread.sleep(forTimeInterval: 0.05)
        }
      }
    }
  }
}
