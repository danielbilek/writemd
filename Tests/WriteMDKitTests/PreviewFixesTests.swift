import AppKit
import Foundation
import Testing
import WriteMDEditor
@testable import WriteMDKit

/// The preview as the person meets it: pictures beside the document found by their paths, task boxes that tick in the
/// text when clicked, and the six heading levels each with a look of its own, the same in the editor and the preview.
/// A window nobody sees, with settings in a folder of its own.
@MainActor struct PreviewFixesTests {
  let folder: URL
  let store: SettingsStore
  let controller: DocumentWindowController

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    controller = DocumentWindowController(store: store)
  }

  /// A file in the test's folder; its folders are made first.
  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// A real PNG of one colour, `width` by `height` pixels, which is as many points: the size tells the pictures apart.
  @discardableResult
  static func png(_ url: URL, width: Int, height: Int, color: NSColor = .systemTeal) throws -> URL {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    return url
  }

  /// Timers and the main queue's next turn, which the editor and the preview wait for.
  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
  }

  /// Waits, at most `timeout` seconds, until `done` is true; false when it never was.
  func wait(_ timeout: Double = 3, until done: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while Date() < end {
      if done() { return true }
      await settle(0.02)
    }
    return done()
  }

  /// The sizes of the pictures the preview shows, in the order of the text.
  var pictures: [NSSize] {
    var sizes: [NSSize] = []
    let page = controller.preview.rendered
    page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, _, _ in
      if let cell = (value as? NSTextAttachment)?.attachmentCell as? PreviewImageCell { sizes.append(cell.picture.size) }
    }
    return sizes
  }

  // MARK: pictures

  @Test func picturesAreFoundBesideTheDocumentByEveryKindOfPath() async throws {
    let doc = folder.appendingPathComponent("notes")
    let elsewhere = folder.appendingPathComponent("elsewhere")
    try Self.png(doc.appendingPathComponent("img.png"), width: 41, height: 31)
    try Self.png(doc.appendingPathComponent("images/a.png"), width: 42, height: 32)
    try Self.png(folder.appendingPathComponent("up.png"), width: 43, height: 33)
    try Self.png(doc.appendingPathComponent("my pic.png"), width: 44, height: 34)
    let absolute = try Self.png(elsewhere.appendingPathComponent("abs.png"), width: 45, height: 35)
    let path = file("notes/note.md", """
      # Pictures

      ![one](img.png)

      ![two](./images/a.png)

      ![three](../up.png)

      ![four](my%20pic.png)

      ![five](<my pic.png>)

      ![six](\(absolute.path))

      ![seven](my pic.png)

      """)
    controller.toggleSplitView()
    #expect(controller.open(path: path))
    let all = await wait { pictures.count == 7 }
    #expect(all, "the preview shows \(pictures.count) of the 7 pictures")
    #expect(pictures == [NSSize(width: 41, height: 31), NSSize(width: 42, height: 32), NSSize(width: 43, height: 33),
                         NSSize(width: 44, height: 34), NSSize(width: 44, height: 34), NSSize(width: 45, height: 35),
                         NSSize(width: 44, height: 34)])
  }

  /// The sizes the preview lays its pictures out at, in points, in the order of the text.
  var drawnPictures: [NSSize] {
    let text = controller.preview.textView
    guard let layout = text.layoutManager, let container = text.textContainer, let storage = text.textStorage else { return [] }
    layout.ensureLayout(for: container)
    var sizes: [NSSize] = []
    storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
      guard (value as? NSTextAttachment)?.attachmentCell is PreviewImageCell else { return }
      let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      sizes.append(layout.attachmentSize(forGlyphAt: glyphs.location))
    }
    return sizes
  }

  /// ⌘+ makes the preview's pictures bigger with its words, and ⌘0 brings them back; a picture wider than the column
  /// still fits it.
  @Test func picturesGrowAndShrinkWithTheTextsZoom() async throws {
    try Self.png(folder.appendingPathComponent("small.png"), width: 200, height: 100)
    try Self.png(folder.appendingPathComponent("wide.png"), width: 4000, height: 400)
    let path = file("zoom.md", "# Pictures\n\n![small](small.png)\n\n![wide](wide.png)\n")
    controller.window.setContentSize(NSSize(width: 1000, height: 700))
    controller.togglePreview()
    #expect(controller.open(path: path))
    #expect(await wait { drawnPictures.count == 2 }, "the preview shows \(drawnPictures.count) of the 2 pictures")
    let normal = drawnPictures
    #expect(normal.first == NSSize(width: 200, height: 100))
    let column = PreviewImageCell.maxWidth
    #expect(abs(normal[1].width - column) <= 1, "the wide picture is \(normal[1].width) wide in a column of \(column)")

    store.setTextZoom(150)
    await settle(0.3)
    let zoomed = drawnPictures
    #expect(zoomed.first == NSSize(width: 300, height: 150), "at 150% the small picture is \(String(describing: zoomed.first))")
    let wider = PreviewImageCell.maxWidth
    #expect(zoomed.count == 2 && abs(zoomed[1].width - wider) <= 1, "the wide picture is \(zoomed.last?.width ?? 0) wide in a column of \(wider)")

    store.setTextZoom(100)
    await settle(0.3)
    #expect(drawnPictures == normal)
  }

  @Test func anUntitledTextLeavesRelativePathsUnresolved() async throws {
    // the folder the tests run in has a picture of the name, which an untitled text must not find
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let stray = cwd.appendingPathComponent("writemd-untitled-\(UUID().uuidString.prefix(8)).png")
    try? Self.png(stray, width: 41, height: 31)
    defer { try? FileManager.default.removeItem(at: stray) }
    controller.toggleSplitView()
    controller.textView.insertText("![one](\(stray.lastPathComponent))\n\n![two](./\(stray.lastPathComponent))\n",
                                   replacementRange: NSRange(location: 0, length: 0))
    await settle(0.5)
    #expect(controller.path == nil)
    #expect(pictures.isEmpty)
    #expect(controller.preview.rendered.string.contains("one"))   // the words for it, faint, as before
  }

  @Test func anUntitledTextShowsAPictureByItsWholePath() async throws {
    let picture = try Self.png(folder.appendingPathComponent("whole path/abs.png"), width: 45, height: 35)
    controller.toggleSplitView()
    controller.textView.insertText("![abs](<\(picture.path)>)\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(await wait { pictures == [NSSize(width: 45, height: 35)] }, "\(pictures)")
  }

  @Test func aPathWithSpacesInCodeOrEscapedStaysText() async throws {
    try Self.png(folder.appendingPathComponent("code/my shot.png"), width: 41, height: 31)
    controller.toggleSplitView()
    controller.open(path: file("code/note.md", """
      ```
      ![fenced](my shot.png)
      ```

          ![indented](my shot.png)

      Written as text: \\![escaped](my shot.png)

      ![real](my shot.png)

      """))
    #expect(await wait { pictures.count >= 1 })
    await settle(0.3)
    #expect(pictures == [NSSize(width: 41, height: 31)])
    let page = controller.preview.rendered.string
    #expect(page.contains("![fenced](my shot.png)"))
    #expect(page.contains("![indented](my shot.png)"))
    #expect(page.contains("![escaped](my shot.png)"))
  }

  @Test func aSlowDiskNeverHoldsUpTyping() async throws {
    try Self.png(folder.appendingPathComponent("far/a.png"), width: 41, height: 31)
    try Self.png(folder.appendingPathComponent("far/b.png"), width: 42, height: 32)
    controller.toggleSplitView()
    controller.open(path: file("far/note.md", "![a](a.png)\n\n![b](b.png)\n\nwords\n"))
    #expect(await wait { pictures.count == 2 })
    // the disk now takes a second to say anything about a file, as a server far away or a mount that is gone does
    PreviewImages.signatureForTests = { url in
      Thread.sleep(forTimeInterval: 1)
      return PreviewImages.fileSignature(of: url)
    }
    defer { PreviewImages.signatureForTests = nil }
    let start = Date()
    for _ in 0..<5 {
      controller.textView.insertText("x", replacementRange: NSRange(location: 0, length: 0))
      controller.preview.renderNow()   // the preview's rendering after a key
    }
    let took = Date().timeIntervalSince(start)
    #expect(took < 0.5, "five keys took \(took) s")
    #expect(pictures.count == 2)
  }

  /// Save As to another folder: the paths are read from the new folder, and a picture the text showed is still the
  /// one it shows, its path written again from there (DocumentPictures.carryPictures), not another of the same name.
  @Test func saveAsToAnotherFolderFindsThePicturesThere() async throws {
    let first = folder.appendingPathComponent("first"), second = folder.appendingPathComponent("second")
    try Self.png(first.appendingPathComponent("img.png"), width: 41, height: 31)
    try Self.png(second.appendingPathComponent("img.png"), width: 50, height: 40)
    try Self.png(second.appendingPathComponent("only-there.png"), width: 52, height: 42)
    let path = file("first/note.md", "![pic](img.png)\n\n![other](only-there.png)\n")
    controller.toggleSplitView()
    controller.open(path: path)
    #expect(await wait { pictures == [NSSize(width: 41, height: 31)] }, "\(pictures)")
    controller.chooseSaveLocation = { second.appendingPathComponent("copy.md") }
    #expect(await controller.savedAs())
    #expect(controller.textView.string == "![pic](../first/img.png)\n\n![other](only-there.png)\n")
    #expect(await wait { pictures == [NSSize(width: 41, height: 31), NSSize(width: 52, height: 42)] }, "\(pictures)")
  }

  @Test func openingAnotherFileFindsItsOwnPictures() async throws {
    try Self.png(folder.appendingPathComponent("a/img.png"), width: 41, height: 31)
    try Self.png(folder.appendingPathComponent("b/img.png"), width: 50, height: 40)
    controller.toggleSplitView()
    controller.open(path: file("a/note.md", "![pic](img.png)\n"))
    #expect(await wait { pictures == [NSSize(width: 41, height: 31)] }, "\(pictures)")
    controller.open(path: file("b/note.md", "![pic](img.png)\n"))
    #expect(await wait { pictures == [NSSize(width: 50, height: 40)] }, "\(pictures)")
  }

  @Test func aPictureSavedAfterItWasWrittenAppearsWithTheNextChange() async throws {
    controller.toggleSplitView()
    controller.open(path: file("later/note.md", "![shot](shot.png)\n"))
    await settle(0.4)
    #expect(pictures.isEmpty)
    try Self.png(folder.appendingPathComponent("later/shot.png"), width: 41, height: 31)
    controller.textView.insertText("x", replacementRange: NSRange(location: 0, length: 0))
    #expect(await wait { pictures == [NSSize(width: 41, height: 31)] }, "\(pictures)")
  }

  @Test func onlyLocalFilesAndHttpsAreLoaded() {
    #expect(PreviewImages.allowed(URL(string: "https://example.com/a.png")!))
    #expect(PreviewImages.allowed(URL(fileURLWithPath: "/tmp/a.png")))
    #expect(PreviewImages.allowed(URL(string: "file:///tmp/a.png")!))
    #expect(PreviewImages.allowed(URL(string: "file://localhost/tmp/a.png")!))
    #expect(!PreviewImages.allowed(URL(string: "http://example.com/a.png")!))
    #expect(!PreviewImages.allowed(URL(string: "file://example.com/a.png")!))   // a file on another machine
    #expect(!PreviewImages.allowed(URL(string: "smb://server/a.png")!))
  }

  // MARK: task boxes

  /// The places, in the preview's own text, of its task boxes.
  var boxes: [Int] {
    var found: [Int] = []
    let page = controller.preview.rendered
    page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, range, _ in
      guard let attachment = value as? NSTextAttachment, !(attachment.attachmentCell is PreviewImageCell) else { return }
      found.append(range.location)
    }
    return found
  }

  /// The middle of the preview's `index`th task box, in the window.
  func boxCentre(_ index: Int) -> NSPoint? {
    let view = controller.preview.textView
    guard index < boxes.count, let layout = view.layoutManager, let container = view.textContainer else { return nil }
    let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: boxes[index], length: 1), actualCharacterRange: nil)
    let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
    let origin = view.textContainerOrigin
    let point = NSPoint(x: rect.midX + origin.x, y: rect.midY + origin.y)
    return view.convert(point, to: nil)
  }

  /// A click on the preview's `index`th task box.
  func click(box index: Int) async {
    controller.window.contentView?.layoutSubtreeIfNeeded()
    controller.preview.textView.layoutManager?.ensureLayout(for: controller.preview.textView.textContainer!)
    guard let point = boxCentre(index) else { Issue.record("no box \(index)"); return }
    func event(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    /* the mouse goes up straight after, for a text view's own click, which waits for it. It is posted from inside that
       wait: posting an event stops the run loop that is running, and outside the wait that is the one the tests run
       in, which would end them without a word */
    nonisolated(unsafe) let up = event(.leftMouseUp)
    let release = Timer(timeInterval: 0.02, repeats: false) { _ in MainActor.assumeIsolated { NSApp.postEvent(up, atStart: false) } }
    RunLoop.main.add(release, forMode: .eventTracking)
    // as a key window hands it on: the view under the mouse takes the keys, then the click (this window, never on
    // screen, is never key, and a window that is not takes a first click for itself)
    let view = controller.window.contentView?.hitTest(controller.window.contentView!.convert(point, from: nil))
    #expect(view === controller.preview.textView)
    controller.window.makeFirstResponder(view)
    view?.mouseDown(with: event(.leftMouseDown))
    release.invalidate()
    await settle(0.15)
  }

  static let tasks = """
    # Today

    - [ ] milk
    - [ ] milk
      - [ ] milk
    - [x] bread

    1. [ ] milk

    """

  func lines() -> [String] { controller.textView.string.components(separatedBy: "\n") }

  @Test func clickingATaskBoxTicksThatItemInTheText() async throws {
    controller.open(path: file("tasks.md", Self.tasks))
    controller.toggleSplitView()
    await settle(0.2)
    #expect(boxes.count == 5)
    #expect(!controller.isDirty)

    // the second of two items with the same words
    await click(box: 1)
    #expect(lines()[2] == "- [ ] milk")
    #expect(lines()[3] == "- [x] milk")
    #expect(lines()[4] == "  - [ ] milk")
    #expect(controller.isDirty)
    #expect(controller.window.title == "● tasks.md — Write.md")

    // the nested one, then the ticked one unticked, then the numbered one
    await click(box: 2)
    #expect(lines()[4] == "  - [x] milk")
    await click(box: 3)
    #expect(lines()[5] == "- [ ] bread")
    await click(box: 4)
    #expect(lines()[7] == "1. [x] milk")
    #expect(lines()[2] == "- [ ] milk")
    #expect(controller.textView.string.count == Self.tasks.count)
  }

  @Test func oneUndoPutsTheBoxBack() async throws {
    controller.open(path: file("undo.md", Self.tasks))
    controller.toggleSplitView()
    await settle(0.2)
    await click(box: 0)
    #expect(lines()[2] == "- [x] milk")
    // ⌘Z where the keys are after the click, the preview, as the Edit menu sends it
    let responder = controller.window.firstResponder ?? controller.textView
    #expect(responder.tryToPerform(Selector(("undo:")), with: nil))
    await settle(0.15)
    #expect(controller.textView.string == Self.tasks)
    #expect(!controller.isDirty)
    // and the preview shows it unticked again
    #expect(await wait { controller.preview.rendered.string.filter { $0 == "\u{FFFC}" }.count == 5 })
  }

  @Test func theBoxesTickInThePreviewAloneToo() async throws {
    controller.open(path: file("alone.md", Self.tasks))
    controller.togglePreview()
    #expect(controller.viewMode == .preview)
    await settle(0.2)
    await click(box: 3)
    #expect(lines()[5] == "- [ ] bread")
    #expect(controller.isDirty)
  }

  @Test func theBoxesTickWithVimOnToo() async throws {
    controller.setVim(true)
    controller.open(path: file("vim.md", Self.tasks))
    controller.toggleSplitView()
    await settle(0.2)
    await click(box: 1)
    #expect(lines()[3] == "- [x] milk")
    #expect(controller.isDirty)
  }

  @Test func theRestOfThePreviewStaysReadOnly() async throws {
    controller.open(path: file("read.md", Self.tasks))
    controller.toggleSplitView()
    await settle(0.2)
    #expect(!controller.preview.textView.isEditable)
    controller.preview.textView.insertText("typed", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.1)
    #expect(controller.textView.string == Self.tasks)
    #expect(!controller.isDirty)
  }

  @Test func thePointerIsAHandOverABox() async throws {
    controller.open(path: file("hand.md", Self.tasks))
    controller.toggleSplitView()
    await settle(0.2)
    let page = controller.preview.rendered
    for box in boxes {
      #expect(page.attribute(.cursor, at: box, effectiveRange: nil) as? NSCursor == NSCursor.pointingHand)
    }
    // the words of an item are text, with the text's own pointer
    #expect(page.attribute(.cursor, at: boxes[0] + 2, effectiveRange: nil) == nil)
    // and the view sets it as the mouse moves over a box
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let view = controller.preview.textView
    view.layoutManager?.ensureLayout(for: view.textContainer!)
    guard let point = boxCentre(0) else { Issue.record("no box"); return }
    func move(to point: NSPoint) -> NSCursor? {
      NSCursor.arrow.set()
      view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                               windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
      return NSCursor.current
    }
    #expect(move(to: point) == NSCursor.pointingHand)
    #expect(move(to: NSPoint(x: point.x + 60, y: point.y)) != NSCursor.pointingHand)   // over the item's words
  }

  // MARK: headings

  static let headings = "# One\n\n## Two\n\n### Three\n\n#### Four\n\n##### Five\n\n###### Six\n\nBody text\n"

  struct Look: Equatable, CustomStringConvertible {
    var size: CGFloat, weight: Int, alpha: CGFloat
    var description: String { "\(size)pt w\(weight) a\(String(format: "%.2f", alpha))" }
  }

  static func look(of text: NSAttributedString, at word: String) -> Look? {
    let at = (text.string as NSString).range(of: word).location
    guard at != NSNotFound, let font = text.attribute(.font, at: at, effectiveRange: nil) as? NSFont else { return nil }
    let color = (text.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor) ?? .textColor
    return Look(size: font.pointSize, weight: NSFontManager.shared.weight(of: font), alpha: (color.alphaComponent * 100).rounded() / 100)
  }

  @Test func headingsFourToSixHaveALookOfTheirOwnInTheEditorAndThePreview() async throws {
    controller.open(path: file("headings.md", Self.headings))
    controller.toggleSplitView()
    await settle(0.2)
    let editor = controller.textView.textStorage!, preview = controller.preview.rendered
    let words = ["One", "Two", "Three", "Four", "Five", "Six", "Body"]
    let inEditor = words.map { Self.look(of: editor, at: $0) }
    let inPreview = words.map { Self.look(of: preview, at: $0) }
    // each level unlike the body and unlike the others
    for (index, look) in inEditor.enumerated() where index < 6 {
      #expect(look != inEditor[6], "editor: \(words[index]) looks like the body, \(String(describing: look))")
      for other in inEditor[..<index] { #expect(look != other, "editor: \(words[index]) looks like a level above it") }
    }
    for (index, look) in inPreview.enumerated() where index < 6 {
      #expect(look != inPreview[6], "preview: \(words[index]) looks like the body, \(String(describing: look))")
      for other in inPreview[..<index] { #expect(look != other, "preview: \(words[index]) looks like a level above it") }
    }
    // and the same in both
    #expect(inEditor == inPreview, "editor \(inEditor) preview \(inPreview)")
    // four a little larger than the body, five and six at its size
    let body = inEditor[6]!.size
    #expect(inEditor[3]!.size > body)
    #expect(inEditor[4]!.size == body)
    #expect(inEditor[5]!.size == body)
  }
}
