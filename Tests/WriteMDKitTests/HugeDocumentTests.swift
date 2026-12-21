import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

extension DocumentWindowController {
  /// Save As, waited for, with the run loop turned: its pictures are copied away from the main thread first. True when
  /// it was saved.
  func savedAs(timeout: Double = 10) async -> Bool {
    var saved: Bool?
    saveAs { saved = $0 }
    let end = Date(timeIntervalSinceNow: timeout)
    while saved == nil, Date() < end {
      Self.turnRunLoop()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return saved == true
  }

  nonisolated static func turnRunLoop() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
}

/// Export as HTML, Copy as Rich Text, Copy as HTML, Print, Export as PDF and Save As as the person meets them with a
/// long document: the window is free while they work, what they make is the text as it was when the command was chosen,
/// a panel with Cancel shows when the work takes a while, Cancel and a closed window leave nothing behind, and Save As
/// copies the pictures before the document counts as saved. Windows nobody sees, settings in a folder of their own, a
/// pasteboard of the test's own, and no panel ever shown: the long work's panel is recorded instead.
@MainActor struct HugeDocumentTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }
  let pasteboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
  let panels = Panels()
  let work = Work()

  /// The long work's panels, as they would have been shown.
  final class Panels {
    var shown: [String] = []
    var open = 0
    var cancel: (@MainActor () -> Void)?
  }

  /// The work handed away from the main thread: each piece noted with the thread it ran on, and, while held, kept until
  /// it is let go, as a slow machine would keep it.
  nonisolated final class Work: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [@Sendable () -> Void] = []
    private var holding = false
    private var away = 0, onMain = 0
    var held: Bool {
      get { lock.withLock { holding } }
      set { lock.withLock { holding = newValue } }
    }
    var ranAway: Int { lock.withLock { away } }
    var ranOnMain: Int { lock.withLock { onMain } }

    func hand(_ piece: @escaping @Sendable () -> Void) {
      let run: @Sendable () -> Void = { [self] in
        self.lock.withLock { if Thread.isMainThread { self.onMain += 1 } else { self.away += 1 } }
        piece()
      }
      let kept: Bool = lock.withLock {
        if holding { waiting.append(run) }
        return holding
      }
      if !kept { DispatchQueue.global(qos: .userInitiated).async(execute: run) }
    }

    func letGo() {
      let all: [@Sendable () -> Void] = lock.withLock {
        holding = false
        defer { waiting = [] }
        return waiting
      }
      all.forEach { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
    }
  }

  init() {
    let board = pasteboard, panels = panels, work = work
    controller.html.pasteboard = { board }
    controller.workAway = { work.hand($0) }
    controller.showLongWorkPanel = { words, _, cancel in
      panels.shown.append(words)
      panels.open += 1
      panels.cancel = cancel
      return { panels.open -= 1 }
    }
  }

  static let text = String(repeating: "# Plan\n\nThe **first** words of the plan.\n\n- [x] a task done\n\n", count: 40)

  func open() -> URL {
    let path = window.file("plan.md", Self.text)
    controller.open(path: path)
    return URL(fileURLWithPath: path)
  }

  /// What a person types while the work goes on.
  func typeMeanwhile() {
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    controller.textView.insertText("TYPED LATER ", replacementRange: NSRange(location: 0, length: 0))
  }

  /// The files a write left beside its place: `.plan-1a2b3c4d.html` and the like.
  var leftovers: [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: window.folder.path)) ?? []).filter { $0.hasPrefix(".") }
  }

  // MARK: the window is free, and the text is the one the command was chosen with

  @Test func exportAsHTMLLeavesTheWindowFreeAndWritesTheTextAsItWas() async throws {
    _ = open()
    let url = window.folder.appendingPathComponent("plan.html")
    controller.html.chooseLocation = { _, _ in url }
    var done: Bool?
    controller.exportAsHTML { done = $0 }
    // the command has returned and the window takes keys: nothing is written yet
    #expect(done == nil)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    typeMeanwhile()
    _ = await window.wait(10) { done != nil }
    #expect(done == true)
    let html = try String(contentsOf: url, encoding: .utf8)
    #expect(html.contains("The <strong>first</strong> words of the plan."))
    #expect(!html.contains("TYPED LATER"))
    // the page was made away from the main thread
    #expect(work.ranAway > 0)
    #expect(work.ranOnMain == 0)
  }

  @Test func copyAsRichTextAndAsHTMLLeaveTheWindowFreeAndCopyTheTextAsItWas() async throws {
    defer { pasteboard.releaseGlobally() }
    _ = open()
    var done: Bool?
    controller.copyAsRichText { done = $0 }
    #expect(done == nil)
    typeMeanwhile()
    _ = await window.wait(10) { done != nil }
    #expect(done == true)
    let rtf = try #require(pasteboard.data(forType: .rtf))
    let rich = try #require(NSAttributedString(rtf: rtf, documentAttributes: nil)).string
    #expect(rich.contains("The first words of the plan."))
    #expect(!rich.contains("TYPED LATER"))
    let html = try #require(pasteboard.string(forType: .html))
    #expect(html.contains("first</strong> words") && !html.contains("TYPED LATER"))
    #expect(pasteboard.string(forType: .string)?.contains("TYPED LATER") == false)

    var source: Bool?
    controller.copyAsHTML { source = $0 }
    #expect(source == nil)
    controller.textView.insertText("AND MORE ", replacementRange: NSRange(location: 0, length: 0))
    _ = await window.wait(10) { source != nil }
    #expect(source == true)
    let copied = try #require(pasteboard.string(forType: .string))
    #expect(copied.contains("TYPED LATER") && !copied.contains("AND MORE"))
    #expect(work.ranAway > 0)
    #expect(work.ranOnMain == 0)
  }

  @Test func printAndExportAsPDFSetThePagesAwayFromTheWindow() async throws {
    _ = open()
    let url = window.folder.appendingPathComponent("plan.pdf")
    controller.printing.chooseLocation = { _, _ in url }
    controller.printing.run = PrintTests.runWithoutPanels
    var done: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { done = $0 }
    #expect(done == nil)
    typeMeanwhile()
    _ = await window.wait(10) { done != nil }
    #expect(done == true)
    let words = try #require(PDFDocument(url: url)?.string)
    #expect(words.contains("The first words of the plan."))
    #expect(!words.contains("TYPED LATER"))

    var printed: String?
    controller.printing.run = { operation, _, finished in
      printed = (operation.view as? NSTextView)?.string
      finished(false)
    }
    controller.printDocument(printInfo: PrintTests.paper())
    #expect(printed == nil)
    controller.textView.insertText("AND MORE ", replacementRange: NSRange(location: 0, length: 0))
    _ = await window.wait(10) { printed != nil }
    #expect(printed?.contains("TYPED LATER") == true)
    #expect(printed?.contains("AND MORE") == false)
    #expect(work.ranAway > 0)
    #expect(work.ranOnMain == 0)
  }

  // MARK: the panel, and Cancel

  @Test func longWorkShowsAPanelWithCancelThatLeavesNoFile() async throws {
    _ = open()
    let url = window.folder.appendingPathComponent("plan.html")
    controller.html.chooseLocation = { _, _ in url }
    work.held = true
    var done: Bool?
    controller.exportAsHTML { done = $0 }
    // a moment's work shows nothing
    await window.settle(0.1)
    #expect(panels.shown.isEmpty)
    // work that goes on shows the panel, with Cancel
    _ = await window.wait(2) { panels.open == 1 }
    #expect(panels.shown == ["Exporting “plan.html”…"])
    let cancel = try #require(panels.cancel)
    cancel()
    #expect(done == false)
    #expect(panels.open == 0)
    // what the work hands back once it is let go is dropped: no file, no half-written one
    work.letGo()
    await window.settle(1)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(leftovers.isEmpty, "\(leftovers)")
    #expect(done == false)
    // and another export can start
    var again: Bool?
    controller.exportAsHTML { again = $0 }
    _ = await window.wait(10) { again != nil }
    #expect(again == true)
    #expect(FileManager.default.fileExists(atPath: url.path))
  }

  @Test func cancelBeforeThePDFsPagesAreSetWritesNoPDF() async throws {
    _ = open()
    let url = window.folder.appendingPathComponent("plan.pdf")
    controller.printing.chooseLocation = { _, _ in url }
    var ran = false
    controller.printing.run = { operation, window, finished in
      ran = true
      PrintTests.runWithoutPanels(operation, window, finished)
    }
    work.held = true
    var done: Bool?
    controller.exportAsPDF(printInfo: PrintTests.paper()) { done = $0 }
    _ = await window.wait(2) { panels.open == 1 }
    #expect(panels.shown == ["Exporting “plan.pdf”…"])
    let cancel = try #require(panels.cancel)
    cancel()
    #expect(done == false)
    work.letGo()
    await window.settle(1)
    #expect(!ran)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(leftovers.isEmpty, "\(leftovers)")
    #expect(controller.printing.busy == false)
  }

  @Test func aQuickExportShowsNoPanel() async throws {
    controller.open(path: window.file("short.md", "# Short\n\nWords.\n"))
    let url = window.folder.appendingPathComponent("short.html")
    controller.html.chooseLocation = { _, _ in url }
    var done: Bool?
    controller.exportAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    await window.settle(0.5)
    #expect(done == true)
    #expect(panels.shown.isEmpty)
  }

  // MARK: a late result

  @Test func aClosedWindowDropsWhatItsWorkHandsBackLate() async throws {
    defer { pasteboard.releaseGlobally() }
    _ = open()
    let url = window.folder.appendingPathComponent("plan.html")
    controller.html.chooseLocation = { _, _ in url }
    work.held = true
    let count = pasteboard.changeCount
    var copied: Bool?, exported: Bool?
    controller.copyAsRichText { copied = $0 }
    controller.exportAsHTML { exported = $0 }
    controller.window.close()
    #expect(copied == false)
    #expect(exported == false)
    work.letGo()
    await window.settle(1)
    #expect(pasteboard.changeCount == count)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(leftovers.isEmpty, "\(leftovers)")
    #expect(!controller.window.isVisible)
  }

  @Test func anotherDocumentInTheWindowDropsTheCopyOfTheOneBefore() async throws {
    defer { pasteboard.releaseGlobally() }
    _ = open()
    work.held = true
    pasteboard.clearContents()
    pasteboard.setString("before", forType: .string)
    var copied: Bool?
    controller.copyAsHTML { copied = $0 }
    controller.open(path: window.file("other.md", "# Other\n"))
    #expect(copied == false)
    work.letGo()
    await window.settle(1)
    #expect(pasteboard.string(forType: .string) == "before")
  }

  // MARK: Save As

  @Test func saveAsCopiesThePicturesBeforeTheDocumentCountsAsSaved() async throws {
    let first = window.folder.appendingPathComponent("first"), second = window.folder.appendingPathComponent("second")
    let a = try PreviewFixesTests.png(first.appendingPathComponent("trip.assets/a.png"), width: 30, height: 20, color: .red)
    let b = try PreviewFixesTests.png(first.appendingPathComponent("trip.assets/b.png"), width: 40, height: 20, color: .blue)
    try PreviewFixesTests.png(first.appendingPathComponent("shared/c.png"), width: 50, height: 20)
    let text = "![a](trip.assets/a.png)\n\n![b](<trip.assets/b.png>)\n\n![c](shared/c.png)\n\n```\n![code](trip.assets/a.png)\n```\n\n`trip.assets/a.png`\n"
    let old = window.file("first/trip.md", text)
    controller.open(path: old)
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    let moved = second.appendingPathComponent("moved.md")
    controller.chooseSaveLocation = { moved }
    work.held = true
    var saved: Bool?
    #expect(controller.saveAs { saved = $0 } == false)
    // not saved yet: the window is still the old file's, and closing it or quitting waits for the pictures
    #expect(saved == nil)
    #expect(controller.path == old)
    #expect(controller.isWritingPictures)
    #expect(!FileManager.default.fileExists(atPath: moved.path))
    // the window takes keys meanwhile, and what is typed is saved too
    controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
    controller.textView.insertText("Typed while saving.\n\n", replacementRange: NSRange(location: 0, length: 0))
    work.letGo()
    _ = await window.wait(10) { saved != nil }
    #expect(saved == true)
    #expect(controller.path == moved.path)
    #expect(!controller.isDirty)
    #expect(!controller.isWritingPictures)
    let expected = "Typed while saving.\n\n![a](moved.assets/a.png)\n\n![b](<moved.assets/b.png>)\n\n![c](../first/shared/c.png)\n\n"
      + "```\n![code](trip.assets/a.png)\n```\n\n`trip.assets/a.png`\n"
    #expect(controller.textView.string == expected)
    #expect(try String(contentsOf: moved, encoding: .utf8) == expected)
    // every picture copied whole, and the old ones left as they were
    let assets = second.appendingPathComponent("moved.assets")
    #expect(try Data(contentsOf: assets.appendingPathComponent("a.png")) == Data(contentsOf: a))
    #expect(try Data(contentsOf: assets.appendingPathComponent("b.png")) == Data(contentsOf: b))
    #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).sorted() == ["a.png", "b.png"])
    #expect(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: b.path))
    #expect(try String(contentsOfFile: old, encoding: .utf8) == text)
    #expect(work.ranAway > 0)
  }

  @Test func saveAsThatCannotCopyAPictureSaysSoAndLinksItWhereItIs() async throws {
    let first = window.folder.appendingPathComponent("first"), second = window.folder.appendingPathComponent("second")
    let a = try PreviewFixesTests.png(first.appendingPathComponent("trip.assets/a.png"), width: 30, height: 20)
    controller.open(path: window.file("first/trip.md", "![a](trip.assets/a.png)\n"))
    // where the pictures would go is a file, not a folder: nothing can be copied into it
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    try Data("in the way".utf8).write(to: second.appendingPathComponent("moved.assets"))
    controller.chooseSaveLocation = { second.appendingPathComponent("moved.md") }
    var told: [String] = []
    controller.tellPerson = { _, message, _ in told.append(message) }
    #expect(await controller.savedAs())
    #expect(told == ["1 picture could not be copied next to the document; it stays where it was."])
    #expect(controller.textView.string == "![a](../first/trip.assets/a.png)\n")
    #expect(FileManager.default.fileExists(atPath: a.path))
  }

  @Test func closingTheWindowDuringSaveAsWaitsForIt() async throws {
    let first = window.folder.appendingPathComponent("first"), second = window.folder.appendingPathComponent("second")
    try PreviewFixesTests.png(first.appendingPathComponent("trip.assets/a.png"), width: 30, height: 20)
    controller.open(path: window.file("first/trip.md", "![a](trip.assets/a.png)\n"))
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    let moved = second.appendingPathComponent("moved.md")
    controller.chooseSaveLocation = { moved }
    work.held = true
    var saved: Bool?
    controller.saveAs { saved = $0 }
    #expect(controller.windowShouldClose(controller.window) == false)
    work.letGo()
    _ = await window.wait(10) { saved != nil }
    #expect(saved == true)
    #expect(try String(contentsOf: moved, encoding: .utf8) == "![a](moved.assets/a.png)\n")
    #expect(!controller.window.isVisible)
  }

  // MARK: the same bytes as before

  /// Every command's output for a document with every feature the preview shows, and a picture, written to the folder
  /// named by WRITEMD_SAME_DIR; skipped when it is not set. Run on the code before this change and on this one, the two
  /// folders are compared byte for byte. A PDF is compared by its pages' words and pixels, as it carries the time it
  /// was made.
  @Test func everyCommandsOutputForTheComparison() async throws {
    guard let out = ProcessInfo.processInfo.environment["WRITEMD_SAME_DIR"] else { return }
    defer { pasteboard.releaseGlobally() }
    let folder = URL(fileURLWithPath: out, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try PreviewFixesTests.png(window.folder.appendingPathComponent("north.png"), width: 120, height: 80, color: .systemGreen)
    controller.toggleSplitView()
    controller.open(path: window.file("Garden plan.md", HTMLExportTests.sample))
    _ = await window.wait(5) { window.pictures.count == 1 }
    controller.window.makeFirstResponder(controller.textView)
    func save(_ name: String, _ data: Data?) throws { try (data ?? Data("none".utf8)).write(to: folder.appendingPathComponent(name)) }
    func board(_ prefix: String) throws {
      for (type, name) in [(NSPasteboard.PasteboardType.rtfd, "rtfd"), (.rtf, "rtf"), (.html, "html"), (.string, "txt")] {
        try save("\(prefix).\(name)", pasteboard.data(forType: type))
      }
    }
    func run(_ start: (@escaping @MainActor (Bool) -> Void) -> Void) async {
      var done: Bool?
      start { done = $0 }
      _ = await window.wait(15) { done != nil }
    }
    let html = window.folder.appendingPathComponent("out.html")
    controller.html.chooseLocation = { _, _ in html }
    await run { controller.exportAsHTML(done: $0) }
    try save("export.html", try? Data(contentsOf: html))
    await run { controller.copyAsRichText(done: $0) }
    try board("editor-rich")
    await run { controller.copyAsHTML(done: $0) }
    try board("editor-html")
    let text = controller.textView.string as NSString
    controller.textView.setSelectedRange(text.range(of: "## Tasks"))
    controller.textView.setSelectedRange(NSRange(location: text.range(of: "## Tasks").location, length: text.range(of: "> Water").location - text.range(of: "## Tasks").location))
    await run { controller.copyAsRichText(done: $0) }
    try board("editor-part-rich")
    controller.togglePreview()
    _ = await window.wait(3) { controller.preview.renderedMarkdown == controller.textView.string }
    controller.window.makeFirstResponder(controller.preview.textView)
    let shown = controller.preview.textView.string as NSString
    let from = shown.range(of: "dug in").location, to = shown.range(of: "Water early").location
    controller.preview.textView.setSelectedRange(NSRange(location: from, length: to - from))
    await run { controller.copyAsRichText(done: $0) }
    try board("preview-part-rich")
    await run { controller.copyAsHTML(done: $0) }
    try board("preview-part-html")
    controller.preview.textView.setSelectedRange(NSRange(location: 0, length: 0))
    await run { controller.copyAsRichText(done: $0) }
    try board("preview-all-rich")
    let pdf = window.folder.appendingPathComponent("out.pdf")
    controller.printing.chooseLocation = { _, _ in pdf }
    controller.printing.run = PrintTests.runWithoutPanels
    await run { controller.exportAsPDF(printInfo: PrintTests.paper(), done: $0) }
    let document = try #require(PDFDocument(url: pdf))
    var pages = "\(document.pageCount) pages\n"
    for index in 0..<document.pageCount {
      let page = try #require(document.page(at: index))
      let pixels = PrintTests.pixels(of: page, scale: 2)
      var hash: UInt64 = 1469598103934665603
      for byte in pixels.bytes { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
      pages += "page \(index + 1): \(pixels.width)x\(pixels.height) pixels \(String(hash, radix: 16))\n\(page.string ?? "")\n"
    }
    try save("pdf.txt", Data(pages.utf8))
  }
}
