import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// A picture for the pull request: the owner's matrix, whose `=` alone on a line made the editor and the outline read a
/// heading, in a window with the outline, the editor and the preview, never put on screen. Written only when
/// WRITEMD_PROOF_DIR is set; it names nothing new of the app's, so the same test draws the "before" picture on the old
/// code (WRITEMD_PROOF_PREFIX).
@MainActor struct MathEditorProofTests {
  static let document = """
    # Matrices

    The product of a matrix and its inverse, $A A^{-1} = I$, written out:

    $$
    \\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}
    \\begin{pmatrix} d & -b \\\\ -c & a \\end{pmatrix}
    =
    (ad - bc) I
    $$

    ## A real heading after it

    Text with a *word* in it.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let prefix = ProcessInfo.processInfo.environment["WRITEMD_PROOF_PREFIX"] ?? ""
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = OutlineTests()
    let controller = tests.controller
    controller.window.setContentSize(NSSize(width: 1320, height: 640))
    controller.open(path: tests.file("Matrices.md", Self.document))
    await tests.showOutline()
    controller.toggleSplitView()
    await tests.settle(2.5)
    controller.window.contentView?.layoutSubtreeIfNeeded()
    let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
    try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent("\(prefix)4-editor-and-outline.png"))
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
