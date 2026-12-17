import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of Focus Mode and Typewriter Mode for the pull request: real windows that are never put on screen, drawn two
/// pixels to a point, in a dark, a light and a picture profile; Typewriter Mode with the text's last line in the middle,
/// and side by side with the preview; the View menu. Then a loop of the caret moved block by block with both modes on.
/// Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct FocusTypewriterProofTests {
  static let text = """
    # Field notes

    The first morning was colder than the forecast said. We left the car at the end of the gravel road and walked the last two kilometres, which took longer than it should have with the packs.

    By noon the fog had lifted off the lake, and the far shore came out of it one tree at a time. Nobody said much.

    What we brought, and what we should have:

    - A second pair of dry socks each, which turned out to be the most useful thing in the car
    - The good stove, not the light one
    - Matches in a jar, because the lighter did not like the cold

    > The trick with a cold camp is to stop before you are tired, not after.
    > Everything takes twice as long with stiff hands.

    | Day | Distance | Weather |
    | --- | -------- | ------- |
    | 1   | 9 km     | Fog     |
    | 2   | 14 km    | Clear   |

    ```sh
    rsync -av ~/photos/lake/ /Volumes/Archive/2026/
    ```

    ## The second day

    We were up before the light. The lake had a skin of ice near the reeds, thin enough to break with a stick, and the stove took three tries.

    The walk round the north shore was the best of the trip: no wind, a low sun, and the whole valley to ourselves.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let tests = OutlineTests()
    try tests.store.mutate(.correctionsEnabled(false))
    let controller = tests.controller
    controller.window.setContentSize(NSSize(width: 900, height: 620))
    controller.open(path: tests.file("Field notes.md", Self.text))
    await tests.settle(0.3)
    let view = controller.textView
    let text = view.string as NSString
    func caret(at words: String, offset: Int = 4) async {
      view.setSelectedRange(NSRange(location: text.range(of: words).location + offset, length: 0))
      view.centerSelectionInVisibleArea(nil)
      await tests.settle(0.2)
    }
    func shot(_ name: String) throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // before: the text as it always was
    await caret(at: "By noon")
    _ = try shot("1-focus-off-dark.png")

    // Focus Mode, dark: the paragraph with the caret, the rest dimmed
    await tests.choose("Focus Mode")
    await caret(at: "By noon")
    _ = try shot("2-focus-paragraph-dark.png")
    // a list item, the quote, the code block
    await caret(at: "The good stove")
    _ = try shot("3-focus-list-item-dark.png")
    await caret(at: "Everything takes")
    _ = try shot("4-focus-quote-dark.png")
    // a selection over two blocks: both at full strength
    let from = text.range(of: "Nobody said").location, to = text.range(of: "What we brought").location + 8
    view.setSelectedRange(NSRange(location: from, length: to - from))
    await tests.settle(0.2)
    _ = try shot("5-focus-selection-dark.png")

    // light
    try tests.store.mutate(.activeProfileCustomTheme(.light))
    try tests.store.mutate(.activeProfileTheme(.light))
    await tests.settle(0.5)
    await caret(at: "| 2")
    _ = try shot("6-focus-table-light.png")

    // a picture behind a see-through background
    var pictured = CustomTheme.dark
    pictured.backdropMode = .clear
    pictured.backgroundOpacity = 0.45
    pictured.accentColor = "#ffb26b"
    pictured.backgroundMedia = BackgroundMedia(id: "dusk", name: "dusk.png", path: try FindProofTests.dusk(in: tests.folder).path, kind: .image)
    try tests.store.mutate(.activeProfileTheme(.dark))
    try tests.store.mutate(.activeProfileCustomTheme(pictured))
    await tests.settle(0.8)
    await caret(at: "rsync")
    _ = try shot("7-focus-code-picture.png")

    // Typewriter Mode, dark, Focus Mode still on: the caret on the text's last line, which comes up to the middle
    try tests.store.mutate(.activeProfileCustomTheme(.dark))
    await tests.choose("Typewriter Mode")
    await tests.settle(0.3)
    view.setSelectedRange(NSRange(location: text.length - 1, length: 0))
    view.centerCaretLine(animated: false)
    await tests.settle(0.2)
    _ = try shot("8-typewriter-last-line-dark.png")

    // side by side with the preview, which follows, and is never dimmed
    controller.window.setContentSize(NSSize(width: 1240, height: 620))
    controller.toggleSplitView()
    await tests.settle(0.5)
    await caret(at: "The trick")
    view.centerCaretLine(animated: false)
    await tests.settle(0.3)
    _ = try shot("9-typewriter-split-view.png")
    controller.toggleSplitView()
    controller.window.setContentSize(NSSize(width: 900, height: 620))
    await tests.settle(0.3)

    // the View menu, both ticked
    try FindProofTests.writePNG(OutlineProofTests.viewMenuPicture(tests.app.makeMenu()) { $0.title.hasSuffix("Mode") && !$0.title.contains("Vim") },
                                scale: 2, to: out.appendingPathComponent("10-view-menu.png"))

    // the caret moved block by block with ⌥↓, both modes on: the line stays in the middle, the light moves with it
    view.setSelectedRange(NSRange(location: text.range(of: "The first morning").location, length: 0))
    view.centerCaretLine(animated: false)
    await tests.settle(0.2)
    var frames = [try shot("11-walk-0.png")]
    let down = String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!)
    for step in 1...6 {
      // ⌥↓ goes to the end of a paragraph, the next to the end of the next: two for each block
      for _ in 0..<(step == 1 ? 1 : 2) {
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .numericPad, .function],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window.windowNumber,
                                            context: nil, characters: down, charactersIgnoringModifiers: down, isARepeat: false, keyCode: 125)!)
      }
      await tests.settle(0.2)
      frames.append(try shot("11-walk-\(step).png"))
    }
    try FindProofTests.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("focus-typewriter-walk.gif"))
    tests.store.setFocusMode(false)
    tests.store.setTypewriterMode(false)
    NSApp.appearance = nil
  }
}
