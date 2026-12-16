import AppKit
import Foundation
import ImageIO
import Testing
@testable import WriteMDKit

/// The preview's pictures are read once, decoded no larger than the column shows them, and let go when the text no
/// longer has them.
@MainActor struct PreviewImageCacheTests {
  @Test func typingDoesNotReadThePicturesAgain() async throws {
    let window = PreviewFixesTests()
    let controller = window.controller
    try PreviewFixesTests.png(window.folder.appendingPathComponent("a.png"), width: 41, height: 31)
    try PreviewFixesTests.png(window.folder.appendingPathComponent("b.png"), width: 42, height: 32)
    controller.toggleSplitView()
    controller.open(path: window.file("typing.md", "![a](a.png)\n\n![b](b.png)\n\nwords\n"))
    #expect(await window.wait { window.pictures.count == 2 })
    let images = controller.preview.imagesForTests
    let reads = images.reads
    #expect(reads == 2)
    for _ in 0..<10 {
      controller.textView.insertText("x", replacementRange: NSRange(location: (controller.textView.string as NSString).length, length: 0))
      await window.settle(0.03)
    }
    await window.settle(0.2)
    #expect(images.reads == reads)
    #expect(window.pictures.count == 2)
  }

  @Test func aPictureTheTextNoLongerHasIsLetGo() async throws {
    let window = PreviewFixesTests()
    let controller = window.controller
    try PreviewFixesTests.png(window.folder.appendingPathComponent("a.png"), width: 41, height: 31)
    controller.toggleSplitView()
    controller.open(path: window.file("gone.md", "![a](a.png)\n"))
    #expect(await window.wait { window.pictures.count == 1 })
    #expect(controller.preview.imagesForTests.keptForTests == 1)
    controller.textView.insertText("plain words\n", replacementRange: NSRange(location: 0, length: (controller.textView.string as NSString).length))
    #expect(await window.wait { controller.preview.imagesForTests.keptForTests == 0 })
  }

  @Test func aPictureIsKeptAsItIsAndDecodedWhenDrawn() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-large-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    try PreviewMemoryTests.photo(url)
    let decoded = try #require(PreviewImages.decode(CGImageSourceCreateWithURL(url as CFURL, nil), fallback: { nil }, maxWidth: 1000))
    #expect(decoded.picture?.width == 3000)
    #expect(decoded.size == NSSize(width: 3000, height: 2000))
  }

  @Test func aPictureTheCameraTurnedIsShownUprightAndNoWiderThanNeeded() throws {
    // 3000 by 2000 pixels, which the camera says are to be turned a quarter: 2000 wide and 3000 high
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-turned-\(UUID().uuidString).jpg")
    defer { try? FileManager.default.removeItem(at: url) }
    let png = url.deletingPathExtension().appendingPathExtension("png")
    defer { try? FileManager.default.removeItem(at: png) }
    try PreviewMemoryTests.photo(png)
    let image = try #require(CGImageSourceCreateWithURL(png as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))

    let decoded = try #require(PreviewImages.decode(CGImageSourceCreateWithURL(url as CFURL, nil), fallback: { nil }, maxWidth: 1000))
    #expect(decoded.size == NSSize(width: 2000, height: 3000))
    #expect(decoded.picture?.width == 1000)
    #expect(decoded.picture?.height == 1500)
  }
}
