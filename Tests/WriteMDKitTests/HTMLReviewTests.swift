import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the review of HTML export and rich copy found, as the person would meet it: a copy that lands after a newer one,
/// a callout's title or a table of contents copied wrong, ids that clash, a "picture" that is not one, a selection that
/// lands elsewhere once a picture has come in, and a font's name that ends the style sheet. Windows nobody sees,
/// settings in a folder of their own, a pasteboard of the test's own.
@MainActor struct HTMLReviewTests {
  let window = PreviewFixesTests()
  var controller: DocumentWindowController { window.controller }
  let pasteboard = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))

  init() {
    let board = pasteboard
    controller.html.pasteboard = { board }
  }

  func export(_ name: String = "out.html") async -> String? {
    let url = window.folder.appendingPathComponent(name)
    controller.html.chooseLocation = { _, _ in url }
    var result: Bool?
    controller.exportAsHTML { result = $0 }
    _ = await window.wait(15) { result != nil }
    return result == true ? try? String(contentsOf: url, encoding: .utf8) : nil
  }

  /// Shows the text in the preview alone, rendered, and selects `words` there (the `occurrence`th time they are shown).
  func selectInPreview(_ words: String, length: Int? = nil) async throws {
    if controller.viewMode != .preview { controller.togglePreview() }
    _ = await window.wait(3) { controller.preview.renderedMarkdown == controller.textView.string }
    let shown = controller.preview.textView.string as NSString
    let at = shown.range(of: words)
    try #require(at.location != NSNotFound, "\(words) is not shown")
    controller.preview.textView.setSelectedRange(NSRange(location: at.location, length: length ?? at.length))
  }

  func copyAsHTML() async -> String? {
    var done: Bool?
    controller.copyAsHTML { done = $0 }
    _ = await window.wait(5) { done != nil }
    return pasteboard.string(forType: .string)
  }

  // MARK: 1. a late copy

  /// A rich copy that waits for its pictures does not land over a copy made after it, nor over anything another copy
  /// put on the pasteboard meanwhile.
  @Test func aLateCopyDoesNotOverwriteANewerOne() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: .red)
    controller.open(path: window.file("doc.md", "![A red one](red.png)\n\nWords only here.\n"))
    // the picture read slowly, as from a server far away
    PreviewImages.signatureForTests = { url in Thread.sleep(forTimeInterval: 0.4); return PreviewImages.fileSignature(of: url) }
    defer { PreviewImages.signatureForTests = nil }
    var first: Bool?
    controller.copyAsRichText { first = $0 }
    #expect(first == nil)   // waiting for the picture
    // a newer copy, of words with no picture, lands at once
    let text = controller.textView.string as NSString
    controller.textView.setSelectedRange(text.range(of: "Words only here."))
    var second: Bool?
    controller.copyAsHTML { second = $0 }
    // made away from the main thread too, it lands while the first still waits
    _ = await window.wait(5) { second != nil }
    #expect(second == true)
    #expect(pasteboard.string(forType: .string) == "<p>Words only here.</p>\n")
    _ = await window.wait(5) { first != nil }
    #expect(pasteboard.string(forType: .string) == "<p>Words only here.</p>\n")
    #expect(pasteboard.types?.contains(.rtf) != true)
  }

  @Test func aLateCopyDoesNotOverwriteAPlainCopy() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: .red)
    controller.open(path: window.file("doc.md", "![A red one](red.png)\n\nWords.\n"))
    PreviewImages.signatureForTests = { url in Thread.sleep(forTimeInterval: 0.4); return PreviewImages.fileSignature(of: url) }
    defer { PreviewImages.signatureForTests = nil }
    var done: Bool?
    controller.copyAsRichText { done = $0 }
    // ⌘C in the editor, or a copy in another app, meanwhile
    pasteboard.clearContents()
    pasteboard.setString("# Markdown copied since", forType: .string)
    _ = await window.wait(5) { done != nil }
    #expect(pasteboard.string(forType: .string) == "# Markdown copied since")
    #expect(pasteboard.types?.contains(.rtf) != true)
  }

  /// Pictures the preview has read are not waited for: the copy is on the pasteboard as soon as it is made, even when
  /// the disk would take two seconds to read the picture again.
  @Test func picturesThePreviewHasAreNotWaitedFor() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: .red)
    controller.open(path: window.file("doc.md", "![A red one](red.png)\n\nWords.\n"))
    controller.toggleSplitView()
    _ = await window.wait(3) { window.pictures.count == 1 }
    controller.window.makeFirstResponder(controller.textView)
    PreviewImages.signatureForTests = { url in Thread.sleep(forTimeInterval: 2); return PreviewImages.fileSignature(of: url) }
    defer { PreviewImages.signatureForTests = nil }
    var done: Bool?
    controller.copyAsRichText { done = $0 }
    _ = await window.wait(1) { done != nil }
    #expect(done == true)
    #expect(pasteboard.types?.contains(.rtfd) == true)
  }

  // MARK: 2. a callout's title

  @Test func partOfACalloutsTitleIsCopiedAsSelected() async throws {
    controller.open(path: window.file("doc.md", "> [!WARNING]\n> Frost is likely until May.\n"))
    // from the callout's symbol, before the title's space, to "Warn"
    try await selectInPreview("\u{FFFC} Warning", length: 6)
    let source = try #require(await copyAsHTML())
    #expect(source.contains("<strong>Warn</strong>"), "\(source)")
  }

  // MARK: 3. a table of contents

  /// Headings in any order make lists inside items, never a list straight inside a list, and every link is there.
  @Test func aTableOfContentsNestsForAnyOrderOfHeadings() async throws {
    controller.open(path: window.file("doc.md", "[toc]\n\n## Before\n\n# Main\n\n### Deep\n\n# Other\n\n#### Deeper\n\n## Last\n"))
    let html = try #require(await export())
    let document = try HTMLExportTests.xml(html)
    #expect(HTMLExportTests.elements(document, "//nav//ul/ul").isEmpty)
    #expect(HTMLExportTests.elements(document, "//nav//li/li").isEmpty)
    let links = HTMLExportTests.elements(document, "//nav//a").compactMap { $0.attribute(forName: "href")?.stringValue }
    #expect(links == ["#before", "#main", "#deep", "#other", "#deeper", "#last"])
  }

  // MARK: 4. ids

  /// No two elements share an id, a heading named as a footnote's id included.
  @Test func idsAreUniqueAcrossHeadingsAndFootnotes() async throws {
    controller.open(path: window.file("doc.md", "# fn-1\n\n## fnref-1\n\nText.[^a]\n\n[^a]: The note.\n"))
    let html = try #require(await export())
    let document = try HTMLExportTests.xml(html)
    let ids = HTMLExportTests.elements(document, "//*[@id]").compactMap { $0.attribute(forName: "id")?.stringValue }
    #expect(Set(ids).count == ids.count, "\(ids)")
    // each link to a place goes to one there is
    let targets = HTMLExportTests.elements(document, "//a[starts-with(@href, '#')]").compactMap { $0.attribute(forName: "href")?.stringValue }
    #expect(!targets.isEmpty)
    for target in targets { #expect(ids.contains(String(target.dropFirst())), "\(target) goes nowhere") }
  }

  /// A part copied has no links to places outside it: a footnote whose note is not copied, a heading not copied.
  @Test func aPartCopiedLinksOnlyWithinItself() async throws {
    controller.open(path: window.file("doc.md", "[toc]\n\n# Title\n\nText with a note.[^1]\n\n## Second\n\nMore.\n\n[^1]: The note.\n"))
    if controller.viewMode != .preview { controller.togglePreview() }
    _ = await window.wait(3) { controller.preview.renderedMarkdown == controller.textView.string }
    let shown = controller.preview.textView.string as NSString
    let end = NSMaxRange(shown.range(of: "a note."))
    controller.preview.textView.setSelectedRange(NSRange(location: 0, length: end + 1))
    let source = try #require(await copyAsHTML())
    #expect(source.contains("<a href=\"#title\">Title</a>"), "\(source)")
    #expect(!source.contains("#second"), "\(source)")
    #expect(!source.contains("#fn-1"), "\(source)")
    #expect(source.contains("Second"))   // the entry's words stay
  }

  // MARK: 5. files that are not pictures

  /// A file that is not a picture, though named as one, and a file too large, are not put in the page: their links stay.
  @Test func onlyPicturesAreEmbedded() async throws {
    try "Not a picture at all".write(to: window.folder.appendingPathComponent("fake.png"), atomically: true, encoding: .utf8)
    let big = window.folder.appendingPathComponent("big.png")
    FileManager.default.createFile(atPath: big.path, contents: nil)
    let handle = try FileHandle(forWritingTo: big)
    try handle.truncate(atOffset: 60 * 1_048_576)
    try handle.close()
    controller.open(path: window.file("doc.md", "![Fake](fake.png)\n\n![Big](big.png)\n"))
    let html = try #require(await export())
    let sources = HTMLExportTests.elements(try HTMLExportTests.xml(html), "//img").compactMap { $0.attribute(forName: "src")?.stringValue }
    #expect(sources == ["fake.png", "big.png"])
  }

  /// A device named as a picture is never read: the export ends at once, its link kept.
  @Test func aDeviceIsNotRead() async throws {
    controller.open(path: window.file("doc.md", "![Zeros](/dev/zero)\n\nAfter.\n"))
    let started = Date()
    let html = try #require(await export())
    #expect(Date().timeIntervalSince(started) < 5)
    #expect(html.contains("src=\"/dev/zero\""))
  }

  // MARK: 6. a picture that came in after the preview drew

  /// The selection is found in the page as it is drawn, not as it would be drawn now that a picture has come in.
  @Test func theSelectionIsWhereThePreviewDrewIt() async throws {
    try PreviewFixesTests.png(window.folder.appendingPathComponent("red.png"), width: 300, height: 200, color: .red)
    // the preview is not told when the picture comes in, so it still shows the page without it
    controller.preview.imagesForTests.onChange = {}
    controller.open(path: window.file("doc.md", "![A red one](red.png)\n\nThe selected sentence is here.\n"))
    controller.togglePreview()
    _ = await window.wait(3) { controller.preview.renderedMarkdown == controller.textView.string }
    _ = await window.wait(3) { controller.preview.imagesForTests.readingCount == 0 }
    await window.settle(0.2)
    #expect(window.pictures.isEmpty)
    let shown = controller.preview.textView.string as NSString
    controller.preview.textView.setSelectedRange(shown.range(of: "selected sentence"))
    let source = try #require(await copyAsHTML())
    #expect(source == "<p>selected sentence</p>\n")
    #expect(window.pictures.isEmpty)   // and the preview was not set again by the copy
  }

  // MARK: 8. a font's name

  /// A font's name with quotes and tags in it stays a name: the style sheet is not ended, and the page has no script.
  @Test func aFontsNameCannotEndTheStyleSheet() async throws {
    var theme = CustomTheme.light
    theme.fontFamily = "local:Evil\"; } body { color: red } </style><script>alert(1)</script>"
    try window.store.mutate(.activeProfileCustomTheme(theme))
    controller.open(path: window.file("doc.md", "# Words\n"))
    let html = try #require(await export())
    #expect(!html.lowercased().contains("<script"))
    #expect(!html.contains("</style><"))
    _ = try HTMLExportTests.xml(html)
  }
}
