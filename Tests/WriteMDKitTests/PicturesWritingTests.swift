import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VimMode
@testable import WriteMDEditor
@testable import WriteMDKit

/// A picture still being written never lands in another document, and a save, a close or a quit waits for it; a
/// folder a saved file names is never put in the Trash; only real links are rewritten, never code or longer paths; a
/// GIF is kept only when it moves. The writing is slowed down here, as a large picture on a slow disk would be.
extension PicturesTests {
  /// The file's text on the disk.
  func onDisk(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

  // MARK: a folder a saved file names is kept

  @Test func aDraftFolderASavedFileNamesIsNeverTrashed() async throws {
    let target = try await untitledWithAScreenshot()
    let picture = fileOf(target, from: nil)
    // another file borrows the line, and is saved and closed
    let other = app.newWindow(visibly: false)
    listen(other)
    let borrowed = file("other/borrowed.md", "Borrowed\n")
    other.open(path: borrowed)
    other.textView.insertText("![shot](\(target))\n", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    other.save()
    await settle(0.2)
    #expect(onDisk(URL(fileURLWithPath: borrowed)).contains(target))
    other.window.performClose(nil)
    await settle(0.2)
    // then the untitled text is let go: the file still names the picture, so it stays
    controller.askToSave = { _, _, answer in answer(.dontSave) }
    controller.window.performClose(nil)
    await settle(0.3)
    #expect(!app.controllers.contains { $0 === controller })
    #expect(FileManager.default.fileExists(atPath: picture.path))
  }

  // MARK: a picture still being written

  @Test func aPictureAndAFileDroppedOnAnEmptyWindowStayApart() async throws {
    DocumentPictures.writeDelay = 0.6
    let plan = file("other/plan.md", "# Plan\n")
    let board = dragged { $0.writeObjects(fileItems([try! pictureFile("cat.png"), URL(fileURLWithPath: plan)])) }
    let info = Drop(board, at: middle(of: controller.textView), in: controller.window)
    _ = controller.textView.draggingEntered(info)
    #expect(controller.textView.performDragOperation(info))
    await settle(0.1)
    await picturesWritten()
    let opened = try #require(app.controllers.first { WriteMDApp.same($0.path, plan) })
    #expect(opened !== controller)
    #expect(opened.textView.string == "# Plan\n")
    #expect(controller.path == nil)
    #expect(links.count == 1)
    #expect(FileManager.default.fileExists(atPath: fileOf(try #require(links.first).target, from: nil).path))
  }

  @Test func openingAFileWhileAPictureIsWrittenUsesANewWindow() async throws {
    DocumentPictures.writeDelay = 0.6
    copyScreenshot()
    await paste(settling: false)
    let plan = file("other/plan.md", "# Plan\n")
    let opened = try #require(app.open(path: plan, from: controller, visibly: false))
    #expect(opened !== controller)
    await picturesWritten()
    #expect(opened.textView.string == "# Plan\n")
    #expect(links.count == 1)
  }

  @Test func aPictureWrittenAfterItsWindowShowsAnotherFileIsNotPutInIt() async throws {
    await openNotes("Mine\n", caret: 0)
    DocumentPictures.writeDelay = 0.6
    copyScreenshot()
    await paste(settling: false)
    controller.open(path: file("other/plan.md", "# Plan\n"))
    await settle(1)
    await picturesWritten()
    #expect(text == "# Plan\n")
  }

  @Test func saveWaitsForAPictureBeingWritten() async throws {
    let notes = await openNotes("Mine\n", caret: 0)
    DocumentPictures.writeDelay = 0.6
    copyScreenshot()
    await paste(settling: false)
    controller.save()
    await picturesWritten()
    await settle(0.2)
    #expect(onDisk(notes).contains("](notes.assets/image-"))
  }

  @Test func saveAsWaitsAndTheLateLinkIsMadeRelative() async throws {
    DocumentPictures.writeDelay = 0.6
    copyScreenshot()
    await paste(settling: false)
    let chosen = folder.appendingPathComponent("saved/notes.md")
    try FileManager.default.createDirectory(at: chosen.deletingLastPathComponent(), withIntermediateDirectories: true)
    controller.chooseSaveLocation = { chosen }
    _ = controller.saveAs()
    await picturesWritten()
    await settle(0.3)
    let written = onDisk(chosen)
    let link = try #require(written.firstMatch(of: /\]\((notes\.assets\/[^)]+)\)/))
    #expect(isPNG(chosen.deletingLastPathComponent().appendingPathComponent(String(link.1))))
    #expect(written == text)
  }

  @Test func closingWaitsForAPictureBeingWritten() async throws {
    let notes = await openNotes("Mine\n", caret: 0)
    DocumentPictures.writeDelay = 0.6
    copyScreenshot()
    await paste(settling: false)
    controller.window.performClose(nil)
    await picturesWritten()
    await settle(0.3)
    #expect(!app.controllers.contains { $0 === controller })
    #expect(onDisk(notes).contains("](notes.assets/image-"))
  }

  @Test func quittingWaitsForAPictureBeingWritten() async throws {
    let notes = await openNotes("Mine\n", caret: 0)
    DocumentPictures.writeDelay = 0.6
    copyScreenshot()
    await paste(settling: false)
    var replies: [Bool] = []
    app.replyToQuit = { replies.append($0) }
    let reply = (app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) ?? .terminateNow
    await picturesWritten()
    await settle(0.3)
    #expect(reply == .terminateNow || replies == [true])
    #expect(onDisk(notes).contains("](notes.assets/image-"))
  }

  // MARK: only real links are rewritten

  @Test func codeAndLongerPathsAreNotRewritten() async throws {
    let target = try await untitledWithAScreenshot()
    let end = (text as NSString).length
    let code = "\n```\n![in code](\(target))\n```\n\nInline: `![in code](\(target))`\n\n![longer](\(target).bak)\n"
    controller.textView.insertText(code, replacementRange: NSRange(location: end, length: 0))
    await settle()
    let saved = try await saveAs("saved/notes.md")
    await settle()
    let written = onDisk(saved)
    #expect(written.hasSuffix(code))
    #expect(written.hasPrefix("Notes\n![image-"))
    #expect(written.components(separatedBy: "](notes.assets/").count == 2)
  }

  @Test func aPictureWithBracketsInItsNameGoesAlongOnSaveAs() async throws {
    _ = try pictureFile("a(1).png", in: "doc/notes.assets")
    await openNotes("![p](notes.assets/a(1).png)\n", caret: 0)
    let saved = try await saveAs("elsewhere/trip.md")
    await settle()
    let link = try #require(links.first)
    #expect(link.target.hasPrefix("trip.assets/a"))
    #expect(isPNG(fileOf(link.target, from: saved.deletingLastPathComponent())))
  }

  // MARK: GIF only when it moves

  @Test func aStillGIFBesidePNGIsPastedAsPNG() async throws {
    await openNotes()
    clipboard.clearContents()
    clipboard.declareTypes([NSPasteboard.PasteboardType(UTType.gif.identifier), .png, .tiff], owner: nil)
    clipboard.setData(Self.gif(frames: 1), forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
    clipboard.setData(Self.pictureData(), forType: .png)
    clipboard.setData(Self.pictureData(type: .tiff), forType: .tiff)
    await paste()
    let link = try #require(links.first)
    #expect(link.target.hasSuffix(".png"))
  }
}
