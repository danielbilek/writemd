import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import VimMode
@testable import WriteMDEditor
@testable import WriteMDKit

/// Pictures pasted and dropped, and Markdown files dropped, as the person does it: ⌘V from the Edit menu, drops on the
/// editor, the preview and the window. The clipboard is one of the tests' own, never the Mac's; a drop is a stand-in
/// for what AppKit hands a view; the windows are never put on screen, and the settings are in a folder of the test's.
@MainActor struct PicturesTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let controller: DocumentWindowController
  let clipboard = NSPasteboard(name: NSPasteboard.Name("WriteMDPicturesTests-\(UUID().uuidString)"))
  /// What the person was told, in sheets on the windows.
  final class Notices { var messages: [String] = [] }
  let notices = Notices()
  /// The test's own Trash, never the Mac's.
  var trash: URL { folder.appendingPathComponent("Trash") }

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    app = WriteMDApp(store: store)
    controller = app.newWindow(visibly: false)
    controller.window.makeFirstResponder(controller.textView)
    VimTextView.pasteboard = clipboard
    clipboard.clearContents()
    let trash = folder.appendingPathComponent("Trash")
    Drafts.moveToTrash = { url in
      try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
      try? FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
    }
    DocumentPictures.writeDelay = 0
    listen(controller)
  }

  /// A window's sheets told to the test.
  func listen(_ window: DocumentWindowController) {
    window.tellPerson = { [notices] _, message, _ in notices.messages.append(message) }
  }

  /// Until the pictures pasted or dropped are written and their links put in; at most `timeout` seconds.
  func picturesWritten(_ timeout: Double = 10) async {
    _ = await wait(timeout) { !controller.textView.isWritingPictures }
    await settle(0.05)
  }

  // MARK: helpers

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      pump()
      try? await Task.sleep(nanoseconds: 2_000_000)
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

  var text: String { controller.textView.string }

  /// How many pictures the preview shows.
  var pictureCount: Int {
    var count = 0
    let page = controller.preview.rendered
    page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, _, _ in
      if (value as? NSTextAttachment)?.attachmentCell is PreviewImageCell { count += 1 }
    }
    return count
  }

  /// A file in the test's folder, its folders made first.
  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// `notes.md` in a folder of its own, open in the window, with the caret at `caret` (the end when nil).
  @discardableResult
  func openNotes(_ content: String = "Before\n\nAfter\n", caret: Int? = nil, name: String = "notes.md") async -> URL {
    let path = file("doc/\(name)", content)
    controller.open(path: path)
    controller.window.makeFirstResponder(controller.textView)
    controller.textView.setSelectedRange(NSRange(location: caret ?? (content as NSString).length, length: 0))
    await settle()
    return URL(fileURLWithPath: path)
  }

  var docFolder: URL { folder.appendingPathComponent("doc") }

  /// A real picture's bytes: PNG, or TIFF, `width` by `height` pixels.
  static func pictureData(width: Int = 40, height: Int = 30, type: NSBitmapImageRep.FileType = .png, color: NSColor = .systemTeal) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: type, properties: [:])!
  }

  /// A picture file somewhere outside the document's folder.
  func pictureFile(_ name: String, type: NSBitmapImageRep.FileType = .png, in place: String = "elsewhere") throws -> URL {
    let url = folder.appendingPathComponent(place).appendingPathComponent(name)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Self.pictureData(type: type).write(to: url)
    return url
  }

  /// What the clipboard holds after a screenshot to the clipboard (⌃⇧⌘4): the picture, and no text.
  func copyScreenshot(_ data: Data = PicturesTests.pictureData(), type: NSPasteboard.PasteboardType = .png) {
    clipboard.clearContents()
    clipboard.setData(data, forType: type)
  }

  /// What Finder puts on the clipboard for ⌘C on files: each file's address, its name as text, and its icon.
  func copyInFinder(_ urls: [URL]) {
    clipboard.clearContents()
    let items = urls.map { url -> NSPasteboardItem in
      let item = NSPasteboardItem()
      item.setString(url.absoluteString, forType: .fileURL)
      item.setString(url.lastPathComponent, forType: .string)
      item.setData(Self.pictureData(width: 16, height: 16, type: .tiff, color: .gray), forType: .tiff)
      return item
    }
    clipboard.writeObjects(items)
  }

  /// Edit > Paste, sent where AppKit sends it: the first responder that takes it. `settling` false returns at once,
  /// before the preview has drawn again.
  func paste(settling: Bool = true) async {
    let item = app.makeMenu().items.first { $0.submenu?.title == "Edit" }!.submenu!.items.first { $0.title == "Paste" }!
    var responder = controller.window.firstResponder
    while let current = responder, !current.responds(to: item.action!) { responder = current.nextResponder }
    _ = responder?.tryToPerform(item.action!, with: item)
    if settling {
      await settle()
      await picturesWritten()
    }
  }

  /// Edit > Undo, as the menu sends it.
  func undo() async {
    let item = app.makeMenu().items.first { $0.submenu?.title == "Edit" }!.submenu!.items.first { $0.title == "Undo" }!
    var responder = controller.window.firstResponder
    while let current = responder, !current.responds(to: item.action!) { responder = current.nextResponder }
    _ = responder?.tryToPerform(item.action!, with: item)
    await settle()
  }

  static let codes: [Character: UInt16] = ["i": 34, "l": 37, "p": 35, "u": 32, "v": 9, "y": 16, "w": 13, "\u{1B}": 53, "0": 29, "$": 21]

  /// Each character typed as a key.
  func type(_ keys: String) async {
    for key in keys {
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: controller.window.windowNumber, context: nil, characters: String(key),
                                   charactersIgnoringModifiers: String(key), isARepeat: false, keyCode: Self.codes[key] ?? 0)!
      controller.window.sendEvent(event)
      await settle(0.01)
    }
  }

  /// The links' targets in the text, as written: `![alt](target)`.
  var links: [(alt: String, target: String)] {
    let pattern = /!\[([^\]\n]*)\]\(([^)\n]*)\)/
    return text.matches(of: pattern).map { (String($0.1), String($0.2)) }
  }

  /// A file named by a link's target: read from the document's folder, or whole, the `%20`s read as spaces.
  func fileOf(_ target: String, from base: URL?) -> URL {
    let path = target.removingPercentEncoding ?? target
    if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
    return URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
  }

  func isPNG(_ url: URL) -> Bool {
    guard let data = try? Data(contentsOf: url) else { return false }
    return data.starts(with: [0x89, 0x50, 0x4E, 0x47])
  }

  func names(in folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
  }

  // MARK: drops

  /// What AppKit hands the view under a drop: the dragged things and where the pointer is, in the window.
  final class Drop: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    init(_ pasteboard: NSPasteboard, at location: NSPoint, in window: NSWindow?) {
      draggingPasteboard = pasteboard
      draggingLocation = location
      draggingDestinationWindow = window
    }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
  }

  /// A pasteboard of the drag's own, as AppKit makes one for each drag.
  func dragged(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
    let board = NSPasteboard(name: NSPasteboard.Name("WriteMDPicturesTests-drag-\(UUID().uuidString)"))
    board.clearContents()
    fill(board)
    return board
  }

  func fileItems(_ urls: [URL]) -> [NSPasteboardItem] {
    urls.map { url in
      let item = NSPasteboardItem()
      item.setString(url.absoluteString, forType: .fileURL)
      return item
    }
  }

  /// The drop as AppKit makes it on `view`: entered, updated, prepared, performed and concluded. False when the view
  /// did not take it.
  @discardableResult
  func drop(_ board: NSPasteboard, on view: NSView, at point: NSPoint) async -> Bool {
    let info = Drop(board, at: point, in: view.window)
    guard let destination = view as? NSDraggingDestination else { return false }
    let entered = destination.draggingEntered?(info) ?? []
    let updated = destination.draggingUpdated?(info) ?? entered
    guard !updated.isEmpty, destination.prepareForDragOperation?(info) ?? true else {
      destination.draggingExited?(info)
      return false
    }
    let done = destination.performDragOperation?(info) ?? false
    destination.concludeDragOperation?(info)
    await settle()
    await picturesWritten()
    return done
  }

  /// The point in the window over the left half of the character at `index` of the editor: a drop there goes in
  /// before it.
  func point(atCharacter index: Int) -> NSPoint {
    let view = controller.textView
    let layout = view.layoutManager!, container = view.textContainer!
    controller.window.contentView?.layoutSubtreeIfNeeded()
    layout.ensureLayout(for: container)
    let glyph = layout.glyphIndexForCharacter(at: index)
    let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    let inView = NSPoint(x: rect.minX + view.textContainerOrigin.x + 1, y: rect.midY + view.textContainerOrigin.y)
    return view.convert(inView, to: nil)
  }

  /// The middle of a view, in its window.
  func middle(of view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }

  // MARK: paste

  @Test func aScreenshotIsWrittenBesideTheDocumentAndLinkedAtTheCaret() async throws {
    await openNotes("Before\n\nAfter\n", caret: 8)
    copyScreenshot()
    await paste()
    let found = links
    #expect(found.count == 1)
    let link = try #require(found.first)
    #expect(link.alt.wholeMatch(of: /image-\d{8}-\d{6}/) != nil)
    #expect(link.target == "notes.assets/\(link.alt).png")
    #expect(text == "Before\n\n![\(link.alt)](\(link.target))After\n")
    #expect(controller.textView.selectedRange() == NSRange(location: 8 + "![\(link.alt)](\(link.target))".utf16.count, length: 0))
    let written = fileOf(link.target, from: docFolder)
    #expect(isPNG(written))
    #expect(names(in: docFolder.appendingPathComponent("notes.assets")) == [written.lastPathComponent])
  }

  @Test func aPictureCopiedAsTIFFIsWrittenAsPNG() async throws {
    await openNotes()
    copyScreenshot(Self.pictureData(type: .tiff), type: .tiff)
    await paste()
    let link = try #require(links.first)
    #expect(link.target.hasSuffix(".png"))
    #expect(isPNG(fileOf(link.target, from: docFolder)))
  }

  @Test func aPictureFileCopiedInFinderIsCopiedBesideTheDocumentAsItIs() async throws {
    await openNotes()
    let photo = try pictureFile("Holiday photo.jpg", type: .jpeg)
    copyInFinder([photo])
    await paste()
    #expect(links.map(\.alt) == ["Holiday photo"])
    #expect(links.map(\.target) == ["notes.assets/Holiday%20photo.jpg"])
    let copied = docFolder.appendingPathComponent("notes.assets/Holiday photo.jpg")
    // the same bytes: a JPEG is never encoded again
    #expect(try Data(contentsOf: copied) == Data(contentsOf: photo))
    #expect(FileManager.default.fileExists(atPath: photo.path))   // copied, not moved
  }

  @Test func textOnTheClipboardIsPastedAsTextEvenWithAPictureBesideIt() async {
    await openNotes("", caret: 0)
    // as Word or a web page copies: the words, and a picture of them
    clipboard.clearContents()
    clipboard.declareTypes([.string, .png], owner: nil)
    clipboard.setString("Words from a web page", forType: .string)
    clipboard.setData(Self.pictureData(), forType: .png)
    await paste()
    #expect(text == "Words from a web page")
    #expect(!FileManager.default.fileExists(atPath: docFolder.appendingPathComponent("notes.assets").path))
  }

  @Test func aPictureInsideTheDocumentsFolderIsLinkedWhereItIs() async throws {
    await openNotes()
    let inside = try pictureFile("route map.png", in: "doc/images")
    copyInFinder([inside])
    await paste()
    #expect(links.map(\.target) == ["images/route%20map.png"])
    #expect(links.map(\.alt) == ["route map"])
    #expect(!FileManager.default.fileExists(atPath: docFolder.appendingPathComponent("notes.assets").path))
  }

  @Test func aNameAlreadyTakenGetsANumber() async throws {
    await openNotes()
    let assets = docFolder.appendingPathComponent("notes.assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    try Data("an older picture".utf8).write(to: assets.appendingPathComponent("photo.png"))
    copyInFinder([try pictureFile("photo.png")])
    await paste()
    #expect(links.map(\.target) == ["notes.assets/photo%202.png"])
    #expect(names(in: assets) == ["photo 2.png", "photo.png"])
    #expect(try Data(contentsOf: assets.appendingPathComponent("photo.png")) == Data("an older picture".utf8))
  }

  @Test func aPasteIsOneStepOfUndo() async throws {
    await openNotes("Before\n\nAfter\n", caret: 8)
    copyScreenshot()
    await paste()
    #expect(links.count == 1)
    await undo()
    #expect(text == "Before\n\nAfter\n")
  }

  @Test func thePreviewShowsAPastedPictureAtOnce() async throws {
    await openNotes()
    controller.toggleSplitView()
    copyScreenshot(Self.pictureData(width: 64, height: 48))
    await paste()
    #expect(await wait { controller.preview.rendered.containsAttachments(in: NSRange(location: 0, length: controller.preview.rendered.length)) })
    var sizes: [NSSize] = []
    let page = controller.preview.rendered
    page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, _, _ in
      if let cell = (value as? NSTextAttachment)?.attachmentCell as? PreviewImageCell { sizes.append(cell.picture.size) }
    }
    #expect(sizes == [NSSize(width: 64, height: 48)])
  }

  // MARK: untitled texts

  /// The folder an untitled window's pictures are kept in, beside its draft in the settings folder.
  func draftPictures(of window: DocumentWindowController) -> URL {
    store.fileURL.deletingLastPathComponent().appendingPathComponent("drafts/\(window.draftID).assets")
  }

  @Test func anUntitledTextKeepsItsPicturesBesideItsDraftAndLinksThemWhole() async throws {
    copyScreenshot()
    await paste()
    let link = try #require(links.first)
    #expect(link.target.hasPrefix("/"))
    let written = fileOf(link.target, from: nil)
    #expect(written.deletingLastPathComponent().standardizedFileURL.path == draftPictures(of: controller).standardizedFileURL.path)
    #expect(isPNG(written))
    // the preview finds it with no folder to read paths from
    controller.toggleSplitView()
    #expect(await wait { controller.preview.rendered.containsAttachments(in: NSRange(location: 0, length: controller.preview.rendered.length)) })
  }

  @Test func savingAnUntitledTextCopiesItsPicturesBesideTheFile() async throws {
    await settle()
    controller.textView.insertText("Notes\n", replacementRange: NSRange(location: 0, length: 0))
    copyScreenshot()
    await paste()
    copyInFinder([try pictureFile("cat.png")])
    controller.textView.insertText("\n", replacementRange: controller.textView.selectedRange())
    await paste()
    #expect(links.count == 2)
    let drafted = draftPictures(of: controller)
    #expect(names(in: drafted).count == 2)
    let chosen = folder.appendingPathComponent("saved/My notes.md")
    try FileManager.default.createDirectory(at: chosen.deletingLastPathComponent(), withIntermediateDirectories: true)
    controller.chooseSaveLocation = { chosen }
    #expect(await controller.savedAs())
    await settle()
    let assets = chosen.deletingLastPathComponent().appendingPathComponent("My notes.assets")
    #expect(names(in: assets).count == 2)
    #expect(names(in: assets).contains("cat.png"))
    // copied, not moved: the draft's own stay until the window closes, for an undo
    #expect(names(in: drafted).count == 2)
    // the links are relative to the file now, in the editor and in the file, and nothing is left unsaved
    #expect(links.allSatisfy { $0.target.hasPrefix("My%20notes.assets/") })
    #expect(links.allSatisfy { FileManager.default.fileExists(atPath: fileOf($0.target, from: chosen.deletingLastPathComponent()).path) })
    #expect(try String(contentsOf: chosen, encoding: .utf8) == text)
    #expect(!controller.isDirty)
  }

  @Test func dontSaveMovesTheUntitledTextsPicturesToTheTrash() async throws {
    copyScreenshot()
    await paste()
    await settle(1.3)
    let drafted = draftPictures(of: controller)
    #expect(names(in: drafted).count == 1)
    controller.askToSave = { _, _, answer in answer(.dontSave) }
    controller.window.performClose(nil)
    await settle(0.3)
    #expect(!app.controllers.contains { $0 === controller })
    #expect(!FileManager.default.fileExists(atPath: drafted.path))
    #expect(names(in: trash.appendingPathComponent(drafted.lastPathComponent)).count == 1)
  }

  // MARK: drops

  @Test func picturesDroppedGoInWhereTheyAreDroppedEachOnALine() async throws {
    await openNotes("First line\nSecond line\n", caret: 0)
    let one = try pictureFile("one.png"), two = try pictureFile("two.jpg", type: .jpeg)
    let board = dragged { $0.writeObjects(fileItems([one, two])) }
    // dropped in the middle of the first line, before "line"
    #expect(await drop(board, on: controller.textView, at: point(atCharacter: 6)))
    #expect(text == "First \n![one](notes.assets/one.png)\n![two](notes.assets/two.jpg)\nline\nSecond line\n")
    #expect(names(in: docFolder.appendingPathComponent("notes.assets")) == ["one.png", "two.jpg"])
    // the drop is one step of undo
    await undo()
    #expect(text == "First line\nSecond line\n")
  }

  @Test func pictureDataDroppedFromABrowserIsWrittenAsPNG() async throws {
    await openNotes("Text\n", caret: 0)
    let board = dragged { board in
      board.declareTypes([.tiff, .URL], owner: nil)
      board.setData(Self.pictureData(type: .tiff), forType: .tiff)
      board.setString("https://example.com/cat.png", forType: .URL)
    }
    #expect(await drop(board, on: controller.textView, at: point(atCharacter: 0)))
    let link = try #require(links.first)
    #expect(link.target.hasPrefix("notes.assets/image-"))
    #expect(isPNG(fileOf(link.target, from: docFolder)))
  }

  @Test func aWebAddressDroppedIsLinkedAndNothingIsDownloaded() async throws {
    await openNotes("Text\n", caret: 0)
    let board = dragged { board in
      board.declareTypes([.URL, .string], owner: nil)
      board.setString("https://example.com/cat.png", forType: .URL)
      board.setString("https://example.com/cat.png", forType: .string)
    }
    #expect(await drop(board, on: controller.textView, at: point(atCharacter: 0)))
    #expect(text == "![](https://example.com/cat.png)\nText\n")
    #expect(!FileManager.default.fileExists(atPath: docFolder.appendingPathComponent("notes.assets").path))
  }

  @Test func aPictureDroppedOnThePreviewGoesInAtTheEditorsCaret() async throws {
    await openNotes("One\n\nTwo\n", caret: 5)
    controller.toggleSplitView()
    await settle(0.2)
    let board = dragged { $0.writeObjects(fileItems([try! pictureFile("dropped.png")])) }
    #expect(await drop(board, on: controller.preview.textView, at: middle(of: controller.preview.textView)))
    #expect(text == "One\n\n![dropped](notes.assets/dropped.png)\nTwo\n")
  }

  // MARK: Markdown files dropped

  @Test func aMarkdownFileDroppedOpensInAWindowOfItsOwn() async throws {
    await openNotes("Mine\n", caret: 0)
    let other = file("other/plan.md", "# Plan\n")
    let board = dragged { $0.writeObjects(fileItems([URL(fileURLWithPath: other)])) }
    #expect(await drop(board, on: controller.textView, at: point(atCharacter: 0)))
    #expect(text == "Mine\n")   // not its path put in the text
    let opened = app.controllers.first { WriteMDApp.same($0.path, other) }
    #expect(opened != nil)
    #expect(opened !== controller)
    #expect(opened?.textView.string == "# Plan\n")
  }

  @Test func anEmptyWindowTakesTheFileDroppedOnIt() async throws {
    let other = file("other/plan.markdown", "# Plan\n")
    let board = dragged { $0.writeObjects(fileItems([URL(fileURLWithPath: other)])) }
    #expect(await drop(board, on: controller.textView, at: middle(of: controller.textView)))
    #expect(app.controllers.count == 1)
    #expect(WriteMDApp.same(controller.path, other))
    #expect(text == "# Plan\n")
  }

  @Test func severalFilesDroppedEachOpen() async throws {
    await openNotes("Mine\n", caret: 0)
    let paths = [file("other/a.md", "A\n"), file("other/b.txt", "B\n"), file("other/c.mdx", "C\n")]
    let board = dragged { $0.writeObjects(fileItems(paths.map(URL.init(fileURLWithPath:)))) }
    #expect(await drop(board, on: controller.textView, at: point(atCharacter: 0)))
    for path in paths { #expect(app.controllers.contains { WriteMDApp.same($0.path, path) }) }
    #expect(app.controllers.count == 4)
    #expect(text == "Mine\n")
  }

  @Test func aMarkdownFileDroppedOnThePreviewOpensToo() async throws {
    await openNotes("Mine\n", caret: 0)
    controller.toggleSplitView()
    await settle(0.2)
    let other = file("other/plan.md", "# Plan\n")
    let board = dragged { $0.writeObjects(fileItems([URL(fileURLWithPath: other)])) }
    #expect(await drop(board, on: controller.preview.textView, at: middle(of: controller.preview.textView)))
    #expect(app.controllers.contains { WriteMDApp.same($0.path, other) })
  }

  @Test func aMarkdownFileDroppedOnTheStripAtTheTopOpensToo() async throws {
    await openNotes("Mine\n", caret: 0)
    let other = file("other/plan.md", "# Plan\n")
    let board = dragged { $0.writeObjects(fileItems([URL(fileURLWithPath: other)])) }
    let root = try #require(controller.window.contentView)
    let strip = NSPoint(x: root.bounds.midX + 150, y: root.bounds.maxY - controller.headerHeight / 2)
    let under = try #require(root.hitTest(strip))
    // the view AppKit hands the drop to: the first one, from the one under the pointer up, that takes dragged files
    var target: NSView? = under
    while let view = target, !view.registeredDraggedTypes.contains(.fileURL) { target = view.superview }
    let destination = try #require(target)
    #expect(await drop(board, on: destination, at: root.convert(strip, to: nil)))
    #expect(app.controllers.contains { WriteMDApp.same($0.path, other) })
    #expect(text == "Mine\n")
  }

  // MARK: Vim

  @Test func inVimNormalModeAPasteGoesInAtTheCursorAndUTakesItBack() async throws {
    await openNotes("one two\n", caret: 0)
    controller.toggleVim()
    await settle()
    await type("w")
    copyScreenshot()
    await paste()
    let link = try #require(links.first)
    #expect(text == "one ![\(link.alt)](\(link.target))two\n")
    #expect(controller.textView.mode == .normal)
    await type("u")
    #expect(text == "one two\n")
  }

  @Test func inVimInsertModeAPasteGoesInAtTheCaret() async throws {
    await openNotes("one two\n", caret: 0)
    controller.toggleVim()
    await settle()
    await type("wi")
    #expect(controller.textView.mode == .insert)
    copyInFinder([try pictureFile("cat.png")])
    await paste()
    #expect(text == "one ![cat](notes.assets/cat.png)two\n")
    #expect(controller.textView.mode == .insert)
  }

  @Test func inVimVisualModeAPasteTakesThePlaceOfTheSelection() async throws {
    await openNotes("one two three\n", caret: 0)
    controller.toggleVim()
    await settle()
    await type("wvl")   // "tw"
    #expect(controller.textView.mode == .visual)
    copyInFinder([try pictureFile("cat.png")])
    await paste()
    #expect(text == "one ![cat](notes.assets/cat.png)o three\n")
    #expect(controller.textView.mode == .normal)
  }

  @Test func inVimADropGoesInWhereItIsDropped() async throws {
    await openNotes("First line\nSecond\n", caret: 0)
    controller.toggleVim()
    await settle()
    let board = dragged { $0.writeObjects(fileItems([try! pictureFile("one.png")])) }
    #expect(await drop(board, on: controller.textView, at: point(atCharacter: 11)))
    #expect(text == "First line\n![one](notes.assets/one.png)\nSecond\n")
    #expect(controller.textView.mode == .normal)
    await type("u")
    #expect(text == "First line\nSecond\n")
  }

  @Test func vimsOwnPIsUnchangedWithAPictureOnTheClipboard() async throws {
    await openNotes("one\n", caret: 0)
    controller.toggleVim()
    await settle()
    copyScreenshot()
    await type("yyp")
    #expect(text == "one\none\n")
    #expect(!FileManager.default.fileExists(atPath: docFolder.appendingPathComponent("notes.assets").path))
  }

  // MARK: memory

  /// Three screenshots of 12 megapixels pasted one after another: none of them is held once it is written.
  @Test func bigScreenshotsAreNotKeptInMemoryOnceWritten() async throws {
    await openNotes("Shots\n")
    // a screenshot's worth of pixels, not one colour, so that its PNG is as large as a real one's
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4032, pixelsHigh: 3024, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [.systemTeal, .systemPurple, .systemOrange])!.draw(in: NSRect(x: 0, y: 0, width: 4032, height: 3024), angle: 30)
    for row in 0..<60 {
      ("Line \(row) of a screenshot, with words in it to make it like a real one" as NSString)
        .draw(at: NSPoint(x: 40, y: 40 + row * 48), withAttributes: [.font: NSFont.systemFont(ofSize: 36)])
    }
    NSGraphicsContext.restoreGraphicsState()
    let shot = autoreleasepool { rep.representation(using: .tiff, properties: [:])! }
    await settle(0.3)
    let before = LinearBlurTests.footprint()
    for _ in 0..<3 {
      copyScreenshot(shot, type: .tiff)
      await paste()
      clipboard.clearContents()
      await settle(1.1)   // a new name each second
    }
    await settle(0.5)
    let after = LinearBlurTests.footprint()
    let grown = Double(after - before) / 1_048_576
    print("PicturesTests memory: before \(before / 1_048_576) MB, after three 12 MP screenshots \(after / 1_048_576) MB, grown \(String(format: "%.1f", grown)) MB")
    #expect(links.count == 3)
    #expect(names(in: docFolder.appendingPathComponent("notes.assets")).count == 3)
    // one screenshot decoded is 46 MB: what is left is far less than one of them
    #expect(grown < 20)
  }
}
