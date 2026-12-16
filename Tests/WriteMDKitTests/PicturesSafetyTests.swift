import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VimMode
@testable import WriteMDEditor
@testable import WriteMDKit

/// Pictures are never lost: not by a save that could not copy them, not by a picture used in another window, not by
/// an undo after a save. A web page's address dropped stays text, a failure is told, a large picture does not stop the
/// editor, and a picture's own format is kept. Each from the person's side, as PicturesTests.
extension PicturesTests {
  /// Untitled `window` with one screenshot pasted into it: the whole path its link names.
  func untitledWithAScreenshot(_ window: DocumentWindowController? = nil) async throws -> String {
    let window = window ?? controller
    window.window.makeFirstResponder(window.textView)
    window.textView.insertText("Notes\n", replacementRange: NSRange(location: 0, length: 0))
    copyScreenshot()
    await paste()
    let link = try #require(links.first)
    #expect(link.target.hasPrefix("/"))
    return link.target
  }

  func saveAs(_ name: String, from window: DocumentWindowController? = nil) throws -> URL {
    let window = window ?? controller
    let chosen = folder.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: chosen.deletingLastPathComponent(), withIntermediateDirectories: true)
    window.chooseSaveLocation = { chosen }
    #expect(window.saveAs())
    return chosen
  }

  // MARK: 1. a save that cannot copy the pictures keeps them

  @Test func aSaveThatCannotCopyThePicturesKeepsThemWhereTheyAreAndSaysSo() async throws {
    let target = try await untitledWithAScreenshot()
    let picture = fileOf(target, from: nil)
    // where the pictures would go is a file, not a folder: nothing can be copied into it
    let blocker = folder.appendingPathComponent("saved/notes.assets")
    try FileManager.default.createDirectory(at: blocker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("in the way".utf8).write(to: blocker)
    let saved = try saveAs("saved/notes.md")
    await settle()
    #expect(notices.messages == ["1 picture could not be copied next to the document; it stays where it was."])
    // the link still names the picture where it is, and the picture is there, before and after the window closes
    #expect(links.map(\.target) == [target])
    #expect(try String(contentsOf: saved, encoding: .utf8).contains(target))
    #expect(FileManager.default.fileExists(atPath: picture.path))
    controller.window.performClose(nil)
    await settle(0.3)
    #expect(FileManager.default.fileExists(atPath: picture.path))
  }

  @Test func everyWayTheTextNamesADraftPictureIsMadeRelative() async throws {
    let target = try await untitledWithAScreenshot()
    let end = (text as NSString).length
    controller.textView.insertText("\n![fig](\(target) \"Fig 1\")\n\n[shot]: \(target)\n\n<img src=\"\(target)\" width=\"200\">\n",
                                   replacementRange: NSRange(location: end, length: 0))
    await settle()
    let saved = try saveAs("saved/notes.md")
    await settle()
    let name = fileOf(target, from: nil).lastPathComponent
    let written = try String(contentsOf: saved, encoding: .utf8)
    #expect(!written.contains(target))
    #expect(written.components(separatedBy: "notes.assets/\(name)").count - 1 == 4)
    #expect(written.contains("![fig](notes.assets/\(name) \"Fig 1\")"))
    #expect(written.contains("[shot]: notes.assets/\(name)"))
    #expect(written.contains("<img src=\"notes.assets/\(name)\""))
    #expect(isPNG(saved.deletingLastPathComponent().appendingPathComponent("notes.assets/\(name)")))
    #expect(notices.messages.isEmpty)
  }

  // MARK: 2. a draft's picture used in another window

  @Test func aDraftPictureCopiedIntoAnotherWindowOutlivesDontSave() async throws {
    let target = try await untitledWithAScreenshot()
    let picture = fileOf(target, from: nil)
    let other = app.newWindow(visibly: false)
    listen(other)
    other.textView.insertText("Borrowed\n\n![shot](\(target))\n", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    controller.askToSave = { _, _, answer in answer(.dontSave) }
    controller.window.performClose(nil)
    await settle(0.3)
    #expect(!app.controllers.contains { $0 === controller })
    #expect(FileManager.default.fileExists(atPath: picture.path))
    // and the other window's first save copies it beside its own file
    let saved = try saveAs("other/borrowed.md", from: other)
    await settle()
    let copied = saved.deletingLastPathComponent().appendingPathComponent("borrowed.assets/\(picture.lastPathComponent)")
    #expect(isPNG(copied))
    #expect(other.textView.string.contains("borrowed.assets/\(picture.lastPathComponent)"))
  }

  @Test func aSavedTextsDraftPicturesGoToTheTrashWhenItsWindowCloses() async throws {
    let target = try await untitledWithAScreenshot()
    let drafted = fileOf(target, from: nil).deletingLastPathComponent()
    _ = try saveAs("saved/notes.md")
    await settle()
    #expect(FileManager.default.fileExists(atPath: drafted.path))
    controller.window.performClose(nil)
    await settle(0.3)
    #expect(!FileManager.default.fileExists(atPath: drafted.path))
    #expect(names(in: trash.appendingPathComponent(drafted.lastPathComponent)).count == 1)
  }

  // MARK: 3. undo after the first save

  @Test func anUndoRightAfterTheFirstSaveStillShowsThePicture() async throws {
    controller.toggleSplitView()
    let target = try await untitledWithAScreenshot()
    _ = try saveAs("saved/notes.md")
    await settle(0.3)
    #expect(links.allSatisfy { $0.target.hasPrefix("notes.assets/") })
    await undo()
    #expect(links.map(\.target) == [target])
    await settle(0.3)
    #expect(await wait { pictureCount == 1 })
  }

  // MARK: 4. a web page's address

  @Test func aWebPagesAddressDroppedStaysText() async throws {
    await openNotes("Text\n", caret: 0)
    let board = dragged { board in
      board.declareTypes([.URL, .string], owner: nil)
      board.setString("https://example.com/articles/page", forType: .URL)
      board.setString("https://example.com/articles/page", forType: .string)
    }
    _ = await drop(board, on: controller.textView, at: point(atCharacter: 0))
    #expect(text.contains("https://example.com/articles/page"))
    #expect(!text.contains("!["))
  }

  // MARK: 5. Save As of a file to another folder

  @Test func saveAsOfAFileElsewhereTakesItsPicturesAlong() async throws {
    let shared = try pictureFile("logo.png", in: "shared")
    _ = shared
    await openNotes("# Notes\n\n![logo](../shared/logo.png)\n\n", caret: nil)
    copyInFinder([try pictureFile("cat.png")])
    await paste()
    #expect(links.map(\.target) == ["../shared/logo.png", "notes.assets/cat.png"])
    let saved = try saveAs("elsewhere/deeper/trip.md")
    await settle()
    let written = try String(contentsOf: saved, encoding: .utf8)
    #expect(links.map(\.target) == ["../../shared/logo.png", "trip.assets/cat.png"])
    #expect(written == text)
    #expect(FileManager.default.fileExists(atPath: saved.deletingLastPathComponent().appendingPathComponent("trip.assets/cat.png").path))
    // the old file and its folder are as they were
    #expect(FileManager.default.fileExists(atPath: docFolder.appendingPathComponent("notes.assets/cat.png").path))
    #expect(try String(contentsOf: docFolder.appendingPathComponent("notes.md"), encoding: .utf8) == "# Notes\n\n![logo](../shared/logo.png)\n\n")
  }

  // MARK: 6. failures are told

  @Test func aPictureThatCannotBeKeptIsToldAndNothingIsPastedInstead() async throws {
    await openNotes("Before\n", caret: 0)
    try Data("in the way".utf8).write(to: docFolder.appendingPathComponent("notes.assets"))
    copyInFinder([try pictureFile("cat.png")])
    await paste()
    await settle(0.2)
    #expect(text == "Before\n")   // not the file's name, as AppKit would paste it
    #expect(notices.messages.count == 1)
    #expect(notices.messages.first?.contains("could not") == true)
  }

  @Test func aDroppedPictureThatCannotBeKeptIsTold() async throws {
    await openNotes("Before\n", caret: 0)
    try Data("in the way".utf8).write(to: docFolder.appendingPathComponent("notes.assets"))
    let board = dragged { $0.writeObjects(fileItems([try! pictureFile("cat.png")])) }
    _ = await drop(board, on: controller.textView, at: point(atCharacter: 0))
    await settle(0.2)
    #expect(text == "Before\n")   // not the file's path, as AppKit would drop it
    #expect(notices.messages.count == 1)
  }

  // MARK: 7. a large picture is written off the main thread

  @Test func aLargePictureIsWrittenWhileTheEditorGoesOn() async throws {
    await openNotes("AB\n", caret: 1)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4032, pixelsHigh: 3024, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [.systemTeal, .systemPurple])!.draw(in: NSRect(x: 0, y: 0, width: 4032, height: 3024), angle: 30)
    NSGraphicsContext.restoreGraphicsState()
    copyScreenshot(autoreleasepool { rep.representation(using: .tiff, properties: [:])! }, type: .tiff)
    await paste(settling: false)
    // the paste is back at once, with nothing in yet; what is typed meanwhile is kept, after the picture
    #expect(text == "AB\n")
    controller.textView.insertText("x", replacementRange: controller.textView.selectedRange())
    #expect(text == "AxB\n")
    await picturesWritten()
    let link = try #require(links.first)
    #expect(text == "A![\(link.alt)](\(link.target))xB\n")
    #expect(isPNG(fileOf(link.target, from: docFolder)))
    await undo()
    #expect(text == "AxB\n")
  }

  // MARK: 8. a picture's own format

  static func gif(frames: Int) -> Data {
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, frames, nil)!
    for index in 0..<frames {
      let rep = NSBitmapImageRep(data: pictureData(width: 20, height: 20, color: index == 0 ? .red : .blue))!
      CGImageDestinationAddImage(destination, rep.cgImage!, nil)
    }
    CGImageDestinationFinalize(destination)
    return out as Data
  }

  @Test func gifDataIsKeptAsAGIFWithAllItsFrames() async throws {
    await openNotes()
    let data = Self.gif(frames: 2)
    clipboard.clearContents()
    clipboard.declareTypes([NSPasteboard.PasteboardType(UTType.gif.identifier), .tiff], owner: nil)
    clipboard.setData(data, forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
    clipboard.setData(Self.pictureData(type: .tiff), forType: .tiff)
    await paste()
    let link = try #require(links.first)
    #expect(link.target.hasSuffix(".gif"))
    let file = fileOf(link.target, from: docFolder)
    #expect(try Data(contentsOf: file) == data)
    #expect(CGImageSourceGetCount(CGImageSourceCreateWithURL(file as CFURL, nil)!) == 2)
  }

  @Test func jpegDataIsKeptAsAJPEG() async throws {
    await openNotes()
    let data = Self.pictureData(type: .jpeg)
    copyScreenshot(data, type: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
    await paste()
    let link = try #require(links.first)
    #expect(link.target.hasSuffix(".jpg"))
    #expect(try Data(contentsOf: fileOf(link.target, from: docFolder)) == data)
  }

  // MARK: 9. folders no longer needed

  @Test func anEmptiedWindowTakingAFileTrashesItsDraftPictures() async throws {
    let target = try await untitledWithAScreenshot()
    let drafted = fileOf(target, from: nil).deletingLastPathComponent()
    controller.textView.selectAll(nil)
    controller.textView.delete(nil)
    await settle(1.3)
    #expect(controller.isEmptyUntitled)
    let other = file("other/plan.md", "# Plan\n")
    #expect(app.open(path: other, from: controller, visibly: false) === controller)
    #expect(!FileManager.default.fileExists(atPath: drafted.path))
    #expect(names(in: trash.appendingPathComponent(drafted.lastPathComponent)).count == 1)
  }

  @Test func atLaunchDraftPictureFoldersNothingUsesGoToTheTrash() async throws {
    let drafts = store.fileURL.deletingLastPathComponent().appendingPathComponent("drafts")
    try PreviewFixesTests.png(drafts.appendingPathComponent("gone.assets/a.png"), width: 4, height: 4)
    try PreviewFixesTests.png(drafts.appendingPathComponent("kept.assets/b.png"), width: 4, height: 4)
    try "![b](\(drafts.appendingPathComponent("kept.assets/b.png").path))".write(to: drafts.appendingPathComponent("kept.md"), atomically: true, encoding: .utf8)
    app.keepsWindowsOnQuit = { false }
    app.openWindowsAtLaunch(arguments: [], visibly: false)
    await settle()
    #expect(!FileManager.default.fileExists(atPath: drafts.appendingPathComponent("gone.assets").path))
    #expect(names(in: trash.appendingPathComponent("gone.assets")) == ["a.png"])
    #expect(names(in: drafts.appendingPathComponent("kept.assets")) == ["b.png"])
  }
}
