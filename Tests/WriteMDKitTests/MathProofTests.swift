import AppKit
import Foundation
import Testing
import WebKit
@testable import WriteMDKit

/// Pictures of math for the pull request, drawn off screen: the window with formulas in its preview, a formula KaTeX
/// cannot make, and the exported page as WebKit draws it. Written only when
/// WRITEMD_PROOF_DIR is set. It names nothing new of the app's, so the same test draws the "before" pictures on the old
/// code.
@MainActor struct MathProofTests {
  static let document = """
    # Orbits

    A circle of radius $r$ has the area $A = \\pi r^2$, and a planet at distance $a$ goes round in $T$, where $T^2 \\propto a^3$.

    $$
    \\int_0^{2\\pi} \\frac{d\\theta}{1 + e\\cos\\theta} = \\frac{2\\pi}{\\sqrt{1 - e^2}}
    $$

    The tickets cost $5 and $10, which stays text, and so does `$x$` in code.

    $$\\sum_{n=1}^{\\infty} \\frac{1}{n^2} = \\frac{\\pi^2}{6}$$
    """

  static let broken = """
    # Orbits

    A formula with a mistake: $\\frac{1}{2$, shown as it is written, and the text goes on after it with **bold** words.

    The next one is fine again: $e^{i\\pi} + 1 = 0$.
    """

  /// Waits until the preview shows `count` formulas, or ten seconds have passed: on the old code it never does.
  static func waitForFormulas(_ count: Int, in window: PreviewFixesTests) async {
    let key = NSAttributedString.Key("WriteMDPreviewMath")
    _ = await window.wait(10) {
      let page = window.controller.preview.rendered
      var found = 0
      page.enumerateAttribute(key, in: NSRange(location: 0, length: page.length)) { value, _, _ in if value != nil { found += 1 } }
      return found >= count
    }
    await window.settle(0.4)
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let prefix = ProcessInfo.processInfo.environment["WRITEMD_PROOF_PREFIX"] ?? ""
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let window = PreviewFixesTests()
    let controller = window.controller
    controller.window.setContentSize(NSSize(width: 1240, height: 760))
    controller.toggleSplitView()
    func shot() -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      return MarketingShotsTests.picture(of: controller.window, scale: 2)
    }

    let file = window.file("Orbits.md", Self.document)
    controller.open(path: file)
    await Self.waitForFormulas(6, in: window)
    let light = shot()
    try FindProofTests.writePNG(light, scale: 2, to: out.appendingPathComponent("\(prefix)1-preview-math.png"))

    controller.open(path: window.file("Broken.md", Self.broken))
    await Self.waitForFormulas(1, in: window)
    let broken = shot()
    try FindProofTests.writePNG(broken, scale: 2, to: out.appendingPathComponent("\(prefix)2-error.png"))

    try FindProofTests.writeGIF([light, broken], scale: 1, delay: 1.5, to: out.appendingPathComponent("\(prefix)math.gif"))

    // the page, written and drawn by WebKit
    let page = out.appendingPathComponent("\(prefix)Orbits.html")
    controller.html.chooseLocation = { _, _ in page }
    var exported: Bool?
    controller.exportAsHTML { exported = $0 }
    _ = await window.wait(20) { exported != nil }
    #expect(exported == true)
    let web = try await HTMLProofTests.web(url: page, width: 820, height: nil, window: window)
    try FindProofTests.writePNG(PrintProofTests.sideBySide([("Exported HTML in WebKit", web)]), scale: 2,
                                to: out.appendingPathComponent("\(prefix)3-exported-html.png"))
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
