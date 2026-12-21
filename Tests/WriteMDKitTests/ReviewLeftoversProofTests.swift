import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request of the review leftovers: the preview's pictures at 100% and 150%, Typewriter Mode with
/// Vim's command line open, and the outline beside a text whose `---` under a list item and under a quote are rules.
/// Real windows that are never put on screen, drawn two pixels to a point. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct ReviewLeftoversProofTests {
  static let pictureText = """
    # Field notes

    The lake at first light, before the fog lifted:

    ![The lake](lake.png)

    By noon the far shore came out of the fog one tree at a time.

    """

  static let headingText = """
    # Packing list

    - The good stove
    ---

    > Stop before you are tired, not after.
    Everything takes twice as long with stiff hands.
    ---

    The second day
    --------------

    We were up before the light.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = OutlineTests()
    try tests.store.mutate(.correctionsEnabled(false))
    let controller = tests.controller
    func shot(_ name: String) throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // the preview's picture at 100% and at 150%: it grows with the words
    try PreviewFixesTests.png(tests.folder.appendingPathComponent("lake.png"), width: 320, height: 160, color: .systemTeal)
    controller.window.setContentSize(NSSize(width: 900, height: 560))
    controller.open(path: tests.file("Field notes.md", Self.pictureText))
    controller.togglePreview()
    await tests.settle(0.8)
    let normal = try shot("1-preview-picture-100.png")
    tests.store.setTextZoom(150)
    await tests.settle(0.8)
    let zoomed = try shot("2-preview-picture-150.png")
    tests.store.setTextZoom(100)
    await tests.settle(0.8)
    try UnsavedTextProofTests.gif([(normal, "100%"), (zoomed, "⌘+ to 150%: the picture grows with the text"), (try shot("tmp.png"), "⌘0 Actual Size")],
                                  to: out.appendingPathComponent("preview-picture-zoom.gif"))
    try? FileManager.default.removeItem(at: out.appendingPathComponent("tmp.png"))
    controller.togglePreview()

    // Typewriter Mode with Vim's command line open: the caret's line in the middle of the pane above it
    controller.open(path: tests.file("Notes.md", OutlineTests.long(12)))
    await tests.settle(0.3)
    await tests.choose("Typewriter Mode")
    controller.toggleVim()
    let view = controller.textView
    controller.window.makeFirstResponder(view)
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Section 5").location, length: 0))
    view.centerCaretLine(animated: false)
    await tests.settle(0.3)
    func key(_ characters: String, _ code: UInt16) -> NSEvent {
      NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                       windowNumber: controller.window.windowNumber, context: nil, characters: characters,
                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    view.keyDown(with: key(":", 41))
    await tests.settle(0.3)
    _ = try shot("3-typewriter-vim-command-line.png")
    (controller.window.firstResponder as? NSResponder)?.keyDown(with: key("\u{1B}", 53))
    await tests.settle(0.2)
    controller.toggleVim()
    await tests.choose("Typewriter Mode")

    // the outline beside the text and the preview: the rules under the list item and the quote are no headings
    controller.window.setContentSize(NSSize(width: 1240, height: 560))
    controller.open(path: tests.file("Packing.md", Self.headingText))
    controller.toggleSplitView()
    await tests.showOutline()
    await tests.settle(0.6)
    _ = try shot("4-headings-outline-editor-preview.png")
  }
}
