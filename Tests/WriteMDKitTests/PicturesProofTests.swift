import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import VimMode
@testable import WriteMDKit

/// Pictures for the pull request: a screenshot pasted into a document in split view, the link in the editor and the
/// picture in the preview; two pictures dropped; the folder beside the document they were kept in; and a short loop of
/// paste, link, picture. Real windows that are never put on screen, drawn as MarketingShotsTests draws them, two pixels
/// to a point. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct PicturesProofTests {
  static let notes = """
    # Trip notes

    The view from the pass, pasted from a screenshot:


    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let session = PicturesTests()
    let controller = session.controller
    try session.store.mutate(.activeProfileCustomTheme(.dark))
    try session.store.mutate(.activeProfileTheme(.dark))
    controller.window.setContentSize(NSSize(width: 1100, height: 760))
    let notes = await session.openNotes(Self.notes)
    controller.toggleSplitView()
    controller.window.makeFirstResponder(controller.textView)
    await session.settle(0.4)

    func shot(_ name: String? = nil) throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      if let name { try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name)) }
      return picture
    }

    // a screenshot on the clipboard, as ⌃⇧⌘4 leaves it
    let elsewhere = session.folder.appendingPathComponent("Desktop")
    let screenshot = elsewhere.appendingPathComponent("Screenshot.png")
    try PreviewProofTests.illustration(screenshot, title: "The view from the pass", hue: 0.55)
    session.copyScreenshot(try Data(contentsOf: screenshot))
    var frames = [(try shot("1-before-paste.png"), "A screenshot on the clipboard")]

    // ⌘V: the link is at the caret before the preview has drawn again
    await session.paste(settling: false)
    // the moment the picture is written and its link is in, before the preview has read it
    let deadline = Date(timeIntervalSinceNow: 5)
    while controller.textView.isWritingPictures, Date() < deadline { try? await Task.sleep(nanoseconds: 1_000_000) }
    frames.append((try shot("2-link-at-caret.png"), "⌘V: the link goes in at the caret"))
    #expect(await session.wait { session.pictureCount == 1 })
    await session.settle(0.3)
    frames.append((try shot("3-after-paste.png"), "The preview shows the picture at once"))
    try UnsavedTextProofTests.gif(frames, to: out.appendingPathComponent("paste-link-picture.gif"))

    // two pictures dragged from Finder, dropped at the end of the text
    let camp = elsewhere.appendingPathComponent("camp.png"), lake = elsewhere.appendingPathComponent("lake at dusk.png")
    try PreviewProofTests.illustration(camp, title: "camp.png", hue: 0.08)
    try PreviewProofTests.illustration(lake, title: "lake at dusk.png", hue: 0.8)
    controller.textView.insertText("\n\nDropped from Finder:\n\n\n", replacementRange: NSRange(location: (session.text as NSString).length, length: 0))
    await session.settle(0.2)
    let board = session.dragged { $0.writeObjects(session.fileItems([camp, lake])) }
    let end = (session.text as NSString).length
    #expect(await session.drop(board, on: controller.textView, at: session.point(atCharacter: end - 1)))
    #expect(await session.wait { session.pictureCount == 3 })
    await session.settle(0.3)
    if let scroll = controller.textView.enclosingScrollView {
      controller.textView.scrollToEndOfDocument(nil)
      scroll.reflectScrolledClipView(scroll.contentView)
    }
    await session.settle(0.3)
    _ = try shot("4-after-drop.png")

    // the folder beside the document, as Finder lists it
    let assets = notes.deletingLastPathComponent().appendingPathComponent("notes.assets")
    try FindProofTests.writePNG(Self.listing(of: assets), scale: 2, to: out.appendingPathComponent("5-notes-assets-folder.png"))
    NSApp.appearance = nil
  }

  /// A folder's files as Finder's list view shows them: icon, name, size and kind, under the folder's name.
  static func listing(of folder: URL) -> NSImage {
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    let row: CGFloat = 26, width: CGFloat = 620, header: CGFloat = 64
    let height = header + row * CGFloat(names.count) + 16
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
      NSColor(white: 0.98, alpha: 1).setFill()
      NSRect(x: 0, y: 0, width: width, height: height).fill()
      let workspace = NSWorkspace.shared
      workspace.icon(forFile: folder.path).draw(in: NSRect(x: 16, y: 10, width: 22, height: 22))
      let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor(white: 0.1, alpha: 1)]
      (folder.lastPathComponent as NSString).draw(at: NSPoint(x: 46, y: 12), withAttributes: title)
      let column: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(white: 0.45, alpha: 1)]
      for (text, x) in [("Name", 46.0), ("Size", 380.0), ("Kind", 470.0)] { (text as NSString).draw(at: NSPoint(x: x, y: 42), withAttributes: column) }
      NSColor(white: 0.85, alpha: 1).setFill()
      NSRect(x: 0, y: header - 1, width: width, height: 1).fill()
      let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.1, alpha: 1)]
      for (index, name) in names.enumerated() {
        let y = header + row * CGFloat(index)
        if index % 2 == 1 {
          NSColor(white: 0.94, alpha: 1).setFill()
          NSRect(x: 0, y: y, width: width, height: row).fill()
        }
        let file = folder.appendingPathComponent(name)
        workspace.icon(forFile: file.path).draw(in: NSRect(x: 18, y: y + 4, width: 18, height: 18))
        (name as NSString).draw(at: NSPoint(x: 46, y: y + 5), withAttributes: body)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        (ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) as NSString).draw(at: NSPoint(x: 380, y: y + 5), withAttributes: body)
        ((UTType(filenameExtension: file.pathExtension)?.localizedDescription ?? "") as NSString).draw(at: NSPoint(x: 470, y: y + 5), withAttributes: body)
      }
      return true
    }
  }
}
