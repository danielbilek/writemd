import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

/// Printing after its review: the pictures the window shows are the ones printed, web ones too, without being read
/// again; one print or export at a time; a table's row kept whole on a page; a picture measured off the main thread.
@MainActor struct PrintReviewTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }

  static let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

  /// The pictures the print view has, in the order of the text.
  static func pictures(in view: PrintView) -> [NSImage] {
    var found: [NSImage] = []
    let storage = view.textStorage!
    storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
      if let cell = (value as? NSTextAttachment)?.attachmentCell as? PrintPictureCell { found.append(cell.picture) }
    }
    return found
  }

  /// The print view of the window's document, once its pictures are in; nil when it was not made in time.
  func printView(timeout: Double = 8) async -> PrintView? {
    var made: PrintView?
    controller.makePrintView { made = $0 }
    _ = await window.wait(timeout) { made != nil }
    return made
  }

  /// A picture from the web that the preview shows is printed: it was not before, as printing read its pictures
  /// afresh and waited only for those on this Mac.
  @Test func aWebPictureTheWindowShowsIsPrinted() async throws {
    URLProtocol.registerClass(StubPictures.self)
    defer { URLProtocol.unregisterClass(StubPictures.self) }
    controller.toggleSplitView()
    controller.open(path: window.file("web.md", "# From the web\n\n![A red one](https://pictures.test/red.png)\n\nAfter it.\n"))
    _ = await window.wait(5) { window.pictures.count == 1 }
    #expect(window.pictures.count == 1, "the preview did not show the web picture")
    let view = try #require(await printView())
    #expect(Self.pictures(in: view).count == 1)
  }

  /// A picture the preview has read is printed as it is in memory, not read and decoded again, and the print view is
  /// made at once, with nothing to wait for.
  @Test func aPictureTheWindowShowsIsNotReadAgain() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: Self.red)
    controller.toggleSplitView()
    controller.open(path: window.file("local.md", "![A red one](red.png)\n"))
    _ = await window.wait(5) { window.pictures.count == 1 }
    var shown: NSImage?
    let page = controller.preview.rendered
    page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, _, _ in
      if let cell = (value as? NSTextAttachment)?.attachmentCell as? PreviewImageCell { shown = cell.picture }
    }
    var made: PrintView?
    controller.makePrintView { made = $0 }
    #expect(made != nil, "the print view waited for a picture the window had read")
    _ = await window.wait(5) { made != nil }
    let printed = try #require(made.map(Self.pictures(in:))?.first)
    #expect(printed === shown)
  }

  /// A second export asked for while the first still waits for its pictures is refused: one at a time in a window.
  @Test func oneExportAtATime() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: Self.red)
    controller.open(path: window.file("one.md", "![A red one](red.png)\n"))
    var asked = 0, printed = 0
    controller.printing.chooseLocation = { _, _ in asked += 1; return window.folder.appendingPathComponent("out \(asked).pdf") }
    controller.printing.run = { operation, window, done in
      if operation.printInfo.jobDisposition != .save { printed += 1; done(false); return }
      PrintTests.runWithoutPanels(operation, window, done)
    }
    var first: Bool?, second: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { first = $0 }
    #expect(controller.printing.busy)
    controller.exportAsPDF(printInfo: PrintTests.paper()) { second = $0 }
    controller.printDocument(printInfo: PrintTests.paper())
    #expect(asked == 1)
    _ = await window.wait(10) { first != nil && second != nil }
    #expect(first == true)
    #expect(second == false)
    #expect(printed == 0)
    #expect(!controller.printing.busy)
    // over: the next one may start
    var third: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { third = $0 }
    _ = await window.wait(10) { third != nil }
    #expect(third == true && asked == 2)
  }

  /// The menu's Print, Export as PDF and Page Setup are off while the window in front prints.
  @Test func printingItemsAreOffWhileAWindowPrints() throws {
    let app = WriteMDApp(store: window.store)
    let file = try #require(app.makeMenu().items.first { $0.submenu?.title == "File" }?.submenu)
    let pageSetup = try #require(file.items.first { $0.title == "Page Setup..." })
    #expect(app.validateMenuItem(pageSetup))   // with no window, Page Setup is the app's
    let front = app.newWindow(visibly: false)
    front.printing.busy = true
    #expect(WriteMDApp.printingAllowed(pageSetup.action, front: front) == false)
    for title in ["Print...", "Export as PDF..."] {
      let item = try #require(file.items.first { $0.title == title })
      #expect(WriteMDApp.printingAllowed(item.action, front: front) == false)
    }
    front.printing.busy = false
    for title in ["Page Setup...", "Print...", "Export as PDF..."] {
      let item = try #require(file.items.first { $0.title == title })
      #expect(WriteMDApp.printingAllowed(item.action, front: front) == true)
    }
    front.window.close()
  }

  /// Export shows the system's progress panel, with its Cancel, and no print panel; Print shows both.
  @Test func exportShowsProgressAndPrintShowsItsPanel() async throws {
    controller.open(path: window.file("plain.md", "# Plain\n\nWords.\n"))
    var operations: [NSPrintOperation] = []
    controller.printing.chooseLocation = { _, _ in window.folder.appendingPathComponent("plain.pdf") }
    controller.printing.run = { operation, _, done in operations.append(operation); done(false) }
    controller.exportAsPDF(printInfo: PrintTests.paper())
    controller.printDocument(printInfo: PrintTests.paper())
    _ = await window.wait(5) { operations.count == 2 }
    #expect(operations.count == 2)
    guard operations.count == 2 else { return }
    #expect(operations[0].showsProgressPanel && !operations[0].showsPrintPanel)
    #expect(operations[1].showsProgressPanel && operations[1].showsPrintPanel)
  }

  /// An export that fails leaves the PDF that was there as it was and says so; one cancelled leaves it too, without a
  /// word; one that succeeds replaces it. No file of its own is left beside it.
  @Test func aFailedExportKeepsTheOldPDF() async throws {
    controller.open(path: window.file("plain.md", "# Plain\n\nWords.\n"))
    let folder = window.folder.appendingPathComponent("pdfs")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let target = folder.appendingPathComponent("plain.pdf")
    try Data("the old PDF".utf8).write(to: target)
    var errors: [String] = []
    controller.printing.chooseLocation = { _, _ in target }
    controller.printing.showError = { message, _, _ in errors.append(message) }
    func export(_ run: @escaping @MainActor (NSPrintOperation, NSWindow, @escaping @MainActor (Bool) -> Void) -> Void) async -> Bool? {
      controller.printing.run = run
      var result: Bool?
      controller.exportAsPDF(printInfo: PrintTests.paper()) { result = $0 }
      _ = await window.wait(10) { result != nil }
      return result
    }
    func contents() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
    // the printing system says it is done, but wrote nothing
    #expect(await export { _, _, done in done(true) } == false)
    #expect(try Data(contentsOf: target) == Data("the old PDF".utf8))
    #expect(errors == ["The PDF could not be written."])
    #expect(contents() == ["plain.pdf"])
    // cancelled in the progress panel, after part of it was written
    #expect(await export { operation, _, done in
      let half = operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] as! URL
      try? Data("half".utf8).write(to: half)
      done(false)
    } == false)
    #expect(try Data(contentsOf: target) == Data("the old PDF".utf8))
    #expect(errors.count == 1)
    #expect(contents() == ["plain.pdf"])
    // written whole: it takes the old one's place
    #expect(await export(PrintTests.runWithoutPanels) == true)
    #expect(PDFDocument(url: target)?.pageCount == 1)
    #expect(contents() == ["plain.pdf"])
  }

  /// The print panel's choices are that print's alone: headers and footers and the scale do not carry into the next
  /// print or an export; the paper, its orientation and the margins do, as Page Setup's.
  @Test func printPanelChoicesStayWithThatPrint() async throws {
    controller.open(path: window.file("plain.md", "# Plain\n\nWords.\n"))
    let base = PrintTests.paper()
    var operations: [NSPrintOperation] = []
    controller.printing.run = { operation, _, done in
      operations.append(operation)
      if operation.printInfo.jobDisposition != .save {
        // what the person chooses in the print panel
        operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = true
        operation.printInfo.scalingFactor = 0.5
        operation.printInfo.paperSize = PrintTests.letter
        operation.printInfo.orientation = .landscape
        operation.printInfo.leftMargin = 20
      }
      done(true)
    }
    controller.printDocument(printInfo: base)
    _ = await window.wait(5) { operations.count == 1 }
    #expect(operations.first?.printInfo !== base)
    #expect((base.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] as? NSNumber)?.boolValue != true)
    #expect(base.scalingFactor == 1)
    let chosen = try #require(operations.first?.printInfo)
    #expect(base.paperSize == chosen.paperSize && base.orientation == .landscape && base.leftMargin == 20)
    controller.printing.chooseLocation = { _, _ in window.folder.appendingPathComponent("plain.pdf") }
    controller.exportAsPDF(printInfo: base)
    _ = await window.wait(5) { operations.count == 2 }
    let export = try #require(operations.last?.printInfo)
    #expect((export.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] as? NSNumber)?.boolValue == false)
    #expect(export.scalingFactor == 1 && export.paperSize == chosen.paperSize && export.orientation == .landscape)
  }

  /// A row of a table is not cut by a page's foot, even when one of its cells is many lines long: the row goes over
  /// whole.
  @Test func aTableRowIsNotCutAcrossPages() async throws {
    let long = Array(repeating: "words that wrap", count: 12).joined(separator: " ")
    controller.open(path: window.file("table.md", "# A table\n\n| Name | Notes |\n| --- | --- |\n| short | \(long) |\n| next | row |\n"))
    let view = try #require(await printView())
    view.paginate(for: PrintTests.paper())
    let row = try #require(Self.rowBounds(of: view, row: 1))
    // a page whose foot falls in the row, which is shorter than the page: a row taller than a page is cut
    let pageHeight = row.minY + 0.6 * row.height
    #expect(row.height < pageHeight)
    view.paginate(for: PrintTests.paper(NSSize(width: PrintTests.a4.width, height: pageHeight + 108)))
    #expect(view.pages.count > 1)
    for page in view.pages.dropLast() {
      #expect(!(page.maxY > row.minY + 0.5 && page.maxY < row.maxY - 0.5), "a page ends at \(page.maxY), inside the row \(row)")
    }
  }

  /// The bounds of a table's row, all its cells, in the view.
  static func rowBounds(of view: PrintView, row: Int) -> NSRect? {
    guard let storage = view.textStorage, let layout = view.layoutManager else { return nil }
    var bounds: NSRect?
    storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
      guard let block = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock, block.startingRow == row else { return }
      let rect = layout.boundsRect(for: block, glyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil))
      bounds = bounds.map { $0.union(rect) } ?? rect
    }
    return bounds
  }
}

/// A picture on paper measured off the main thread, as the system may ask while it prints: its size, not a trap.
struct PrintPictureThreadTests {
  @Test @MainActor func aPictureIsMeasuredOffTheMainThread() async throws {
    let cell = PrintPictureCell(picture: NSImage(size: NSSize(width: 936, height: 400)), border: .gray, limits: PrintPictureCell.Limits())
    nonisolated(unsafe) let unsafeCell = cell
    let size = await Task.detached { unsafeCell.cellSize() }.value
    #expect(size == NSSize(width: 468, height: 200))
  }
}

/// Pictures from the web, served without the network: any address on pictures.test is a red picture.
nonisolated final class StubPictures: URLProtocol {
  static let png: Data = {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 300, height: 200).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
  }()

  override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "pictures.test" }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/png"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Self.png)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
