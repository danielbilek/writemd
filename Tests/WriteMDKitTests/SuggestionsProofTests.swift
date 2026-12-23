import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request: an essay with an agent's suggestions, in the paper look and a dark look. The text with
/// three suggestions and the popover open over the first; the Review view with its cards, one of them outdated; and a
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
      tests.finish(text, review)
      await tests.settle(0.3)
    }
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
