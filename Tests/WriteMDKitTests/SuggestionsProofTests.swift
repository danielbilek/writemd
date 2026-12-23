import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request: an essay with an agent's suggestions, in the paper look and a dark look. The text with
/// three suggestions and the popover open over the first; a suggestion over three lines at the editor's foot, with its
/// popover; the Review view with its cards, one of them outdated; and a
/// GIF of accepting and dismissing. Real windows never put on screen, drawn two pixels to a point. Written only when
/// WRITEMD_PROOF_DIR is set.
@MainActor struct SuggestionsProofTests {
  static let essay = """
    # The case for small tools

    A tool that does one thing well is easy to trust. You learn it once, and it stays out of your way.

    Big tools ask for a plan before you start. Small ones let you start, and the plan comes later.

    Most of what I write starts as a note in a plain text file, and that is where it stays.

    """

  /// The essay in a window with four suggestions from Claude, the last of them made outdated by the person's typing.
  func window(_ tests: SuggestionsTests, theme: CustomTheme, dark: Bool, review: Bool) async throws -> DocumentWindowController {
    try tests.store.mutate(.activeProfileCustomTheme(theme))
    try tests.store.mutate(.activeProfileTheme(dark ? .dark : .light))
    let (window, _) = await tests.open(Self.essay)
    window.window.setContentSize(NSSize(width: review ? 1240 : 980, height: 640))
    await tests.suggest("is easy to trust", "earns trust", note: "Tighter opening.", in: window.agentID)
    await tests.suggest("Big tools", "Suites like Word", note: "\"Big tools\" repeats the heading's idea; name them.", in: window.agentID)
    await tests.suggest("and that is where it stays", "and most of it never leaves", note: "End on the point.", in: window.agentID)
    if review {
      await tests.suggest("the plan comes later", "the plan follows", in: window.agentID)
      let view = window.textView
      view.insertText("often ", replacementRange: NSRange(location: (view.string as NSString).range(of: "comes later").location, length: 0))
      view.setSelectedRange(NSRange(location: 0, length: 0))
      window.showReview()
    } else {
      tests.store.setOutlineShown(false)
    }
    await tests.settle(0.3)
    let first = try #require(window.suggestions.pending.sorted { $0.range.location < $1.range.location }.first)
    window.select(first.id, popover: !review)
    await tests.settle(0.3)
    return window
  }

  static let weekly = "The weekly full pass reads every file again, checks every link, and rebuilds the index from nothing, "
    + "which takes most of an hour on a large folder and keeps the fans at full speed while it runs."

  /// A suggestion over three lines near the foot of the editor, its popover open: the popover must not cover it.
  func foot(_ tests: SuggestionsTests, theme: CustomTheme, dark: Bool) async throws -> DocumentWindowController {
    try tests.store.mutate(.activeProfileCustomTheme(theme))
    try tests.store.mutate(.activeProfileTheme(dark ? .dark : .light))
    tests.store.setOutlineShown(false)
    let text = Self.essay + String(repeating: "\nA few more notes on keeping things small, one paragraph each.\n", count: 6)
      + "\n## How the index is kept\n\n" + Self.weekly + "\n\n"
      + String(repeating: "The rest of the notes follow, one short paragraph at a time.\n\n", count: 12)
    let (window, _) = await tests.open(text)
    window.window.setContentSize(NSSize(width: 980, height: 640))
    let ids = await tests.suggest(Self.weekly, "A nightly pass reads only the files that changed.", note: "Say what replaces it.",
                                  in: window.agentID)
    await tests.settle(0.3)
    // the suggestion's last line near the foot of the editor
    if let layout = window.textView.layoutManager, let container = window.textView.textContainer,
       let item = window.suggestions.item(ids[0]), let clip = window.textView.enclosingScrollView?.contentView {
      let lines = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil), in: container)
      let bottom = lines.maxY + window.textView.textContainerOrigin.y
      clip.scroll(to: NSPoint(x: 0, y: max(0, bottom - clip.bounds.height + 40)))
      window.textView.enclosingScrollView?.reflectScrolledClipView(clip)
    }
    window.select(ids[0], popover: true)
    await tests.settle(0.3)
    return window
  }

  func picture(_ window: DocumentWindowController) -> NSImage {
    window.window.contentView?.layoutSubtreeIfNeeded()
    return MarketingShotsTests.picture(of: window.window, scale: 2)
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for (look, theme, dark) in [("paper", MarketingShotsTests.paper(), false), ("dark", MarketingShotsTests.ember(), true)] {
      let tests = try SuggestionsTests()
      let text = try await window(tests, theme: theme, dark: dark, review: false)
      try FindProofTests.writePNG(picture(text), scale: 2, to: out.appendingPathComponent("text-\(look).png"))
      let review = try await window(tests, theme: theme, dark: dark, review: true)
      try FindProofTests.writePNG(picture(review), scale: 2, to: out.appendingPathComponent("review-\(look).png"))
      let foot = try await foot(tests, theme: theme, dark: dark)
      try FindProofTests.writePNG(picture(foot), scale: 2, to: out.appendingPathComponent("foot-\(look).png"))

      if !dark {
        // accept, dismiss, accept all: one picture after each
        var frames = [picture(review)]
        let pending = { review.suggestions.pending.sorted { $0.range.location < $1.range.location } }
        review.acceptSuggestion(pending()[0].id)
        await tests.settle(0.3)
        frames.append(picture(review))
        review.dismissSuggestion(pending()[0].id)
        await tests.settle(0.3)
        frames.append(picture(review))
        review.textView.undo(nil)
        await tests.settle(0.3)
        frames.append(picture(review))
        review.acceptAllSuggestions()
        await tests.settle(0.3)
        frames.append(picture(review))
        try FindProofTests.writeGIF(frames, scale: 2, delay: 1.5, to: out.appendingPathComponent("accept-and-dismiss.gif"))
      }
      tests.finish(text, review, foot)
      await tests.settle(0.3)
    }
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
