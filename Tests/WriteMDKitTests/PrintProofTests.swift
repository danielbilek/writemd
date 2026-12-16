import AppKit
import Foundation
import PDFKit
import Testing
@testable import WriteMDKit

/// Pictures that show printing, for the pull request: a realistic document exported to PDF from a dark profile, its
/// pages beside the dark window it came from, and the same document on A4 and on US Letter. A real window that is never
/// put on screen, drawn two pixels to a point, and PDF pages drawn by PDFKit at the same scale. Written only when
/// WRITEMD_PROOF_DIR is set, with the exported PDF beside the pictures.
@MainActor struct PrintProofTests {
  static let document = """
    # Spring garden plan

    The beds are dug in **March**, once the ground is dry enough to crumble. The seed order goes in first; see the
    [seed supplier's list](https://example.com/seeds) for what is still in stock.

    ## Beds

    ![The north bed](north-bed.png)

    - North bed: beans and peas, against the fence
    - South bed: tomatoes, which want the sun
    - Herb corner: thyme, sage and *a little* mint, in a pot

    ## Before the first sowing

    - [x] Mend the fence
    - [x] Turn the compost
    - [ ] Order the seeds
    - [ ] Fix the water butt

    | Bed | Crop | Sown | Harvest |
    | --- | --- | ---: | --- |
    | North | Beans | 12 Apr | July |
    | South | Tomatoes | 2 May | August |
    | Herbs | Thyme, sage | 20 Apr | All summer |

    > Water early in the morning, before the sun is on the leaves, and never the foliage of the tomatoes.

    ## Watering schedule

    ```swift
    struct Bed {
      let name: String
      var litresPerDay: Double

      /// Hot days need half as much again.
      func water(on day: Day) -> Double {
        day.isHot ? litresPerDay * 1.5 : litresPerDay
      }
    }
    ```

    ![The compost heap](compost.png)

    That is all for this season. The plan is checked again in **June**, after the first harvest.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let window = PreviewFixesTests()
    let controller = window.controller
    try window.store.mutate(.activeProfileCustomTheme(.dark))
    try window.store.mutate(.activeProfileTheme(.dark))
    controller.window.setContentSize(NSSize(width: 1100, height: 900))
    controller.toggleSplitView()
    let garden = window.folder.appendingPathComponent("garden")
    try PreviewProofTests.illustration(garden.appendingPathComponent("north-bed.png"), title: "north-bed.png", hue: 0.3)
    try PreviewProofTests.illustration(garden.appendingPathComponent("compost.png"), title: "compost.png", hue: 0.08)
    controller.open(path: window.file("garden/Spring garden plan.md", Self.document))
    _ = await window.wait(3) { window.pictures.count == 2 }
    await window.settle(0.5)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let shot = MarketingShotsTests.picture(of: controller.window, scale: 2)

    func export(_ size: NSSize, _ name: String) async throws -> PDFDocument {
      let url = out.appendingPathComponent(name)
      controller.printing.chooseLocation = { _, _ in url }
      controller.printing.run = PrintTests.runWithoutPanels
      var result: Bool?
      controller.exportAsPDF(printInfo: Self.paper(size)) { result = $0 }
      _ = await window.wait(10) { result != nil }
      #expect(result == true)
      return try #require(PDFDocument(url: url))
    }
    let a4 = try await export(PrintTests.a4, "Spring garden plan.pdf")
    let letter = try await export(PrintTests.letter, "letter.pdf")

    // each page of the A4 PDF, at two pixels to a point
    var pages: [NSImage] = []
    for index in 0..<a4.pageCount {
      let page = Self.image(of: a4.page(at: index)!)
      pages.append(page)
      try FindProofTests.writePNG(page, scale: 2, to: out.appendingPathComponent("pdf-page-\(index + 1).png"))
    }
    try FindProofTests.writePNG(Self.sideBySide([("The dark window", shot), ("Exported PDF, page 1 (A4)", pages[0])]),
                                scale: 2, to: out.appendingPathComponent("1-dark-window-and-pdf.png"))
    if pages.count > 1 {
      try FindProofTests.writePNG(Self.sideBySide(pages.enumerated().map { ("Page \($0.offset + 1) of \(pages.count)", $0.element) }),
                                  scale: 2, to: out.appendingPathComponent("2-all-pages.png"))
    }
    try FindProofTests.writePNG(Self.sideBySide([("A4, 595 x 842 pt", pages[0]), ("US Letter, 612 x 792 pt", Self.image(of: letter.page(at: 0)!))]),
                                scale: 2, to: out.appendingPathComponent("3-a4-and-letter.png"))
    try? FileManager.default.removeItem(at: out.appendingPathComponent("letter.pdf"))
  }

  static func paper(_ size: NSSize) -> NSPrintInfo {
    let info = NSPrintInfo(dictionary: [:])
    info.paperSize = size
    info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
    info.isVerticallyCentered = false
    info.isHorizontallyCentered = false
    return info
  }

  /// A PDF page as a reader draws it, with a hairline round the paper's edge.
  static func image(of page: PDFPage) -> NSImage {
    let box = page.bounds(for: .mediaBox)
    return NSImage(size: box.size, flipped: false) { rect in
      NSColor.white.setFill()
      rect.fill()
      page.draw(with: .mediaBox, to: NSGraphicsContext.current!.cgContext)
      NSColor(white: 0.75, alpha: 1).setStroke()
      NSBezierPath(rect: rect.insetBy(dx: 0.25, dy: 0.25)).stroke()
      return true
    }
  }

  /// Pictures side by side on a grey ground, each with its caption above it, all at the height of the tallest.
  static func sideBySide(_ items: [(String, NSImage)]) -> NSImage {
    let gap: CGFloat = 32, caption: CGFloat = 36
    let height = items.map(\.1.size.height).max() ?? 0
    let width = items.map(\.1.size.width).reduce(0, +) + gap * CGFloat(items.count + 1)
    return NSImage(size: NSSize(width: width, height: height + caption + gap * 2), flipped: false) { rect in
      NSColor(white: 0.88, alpha: 1).setFill()
      rect.fill()
      var x = gap
      for (title, image) in items {
        let top = rect.height - gap - caption
        image.draw(in: NSRect(x: x, y: top - image.size.height, width: image.size.width, height: image.size.height))
        NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: NSColor(white: 0.2, alpha: 1)])
          .draw(at: NSPoint(x: x, y: top + 8))
        x += image.size.width + gap
      }
      return true
    }
  }
}
