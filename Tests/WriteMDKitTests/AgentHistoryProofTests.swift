import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request: the Review view's History of an essay that agents changed (an edit, a whole text with
/// its lines shown, a suggestion accepted and one dismissed; the first edit reverted, the accepted one's Revert off as its
/// text changed since), in the paper look and a dark look, with an entry clicked
/// and its text selected; and the Settings' General tab with the line about the history. Real windows never put on
/// screen, drawn two pixels to a point. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct AgentHistoryProofTests {
  func window(_ tests: SuggestionsTests, theme: CustomTheme, dark: Bool) async throws -> DocumentWindowController {
    try tests.store.mutate(.activeProfileCustomTheme(theme))
    try tests.store.mutate(.activeProfileTheme(dark ? .dark : .light))
    let (window, _) = await tests.open(SuggestionsProofTests.essay)
    window.window.setContentSize(NSSize(width: 1240, height: 720))
    let id = window.agentID
    _ = await tests.ask("edit_document", ["document": id, "old_text": "Most of what I write", "new_text": "Nearly everything I write"], agent: "Claude")
    let longer = window.textView.string + "\n## Why it lasts\n\nA plain file opens in any editor, today and in twenty years.\n\n"
      + "Nothing has to be exported, and nothing is locked in.\n"
    _ = await tests.ask("write_document", ["document": id, "text": longer], agent: "Codex")
    let accepted = await tests.suggest("is easy to trust", "earns trust", note: "Tighter opening.", in: id)
    let dismissed = await tests.suggest("the plan comes later", "the plan follows", note: "Shorter.", in: id)
    window.acceptSuggestion(accepted[0])
    window.dismissSuggestion(dismissed[0])
    _ = await tests.ask("edit_document", ["document": id, "old_text": "Big tools", "new_text": "Suites like Word"], agent: "Claude")
    window.showHistoryView()
    for _ in 0..<300 where window.review.history.views.count < 5 { await tests.settle(0.02) }
    // the first edit reverted, and the accepted suggestion's text changed by the person since: its Revert is off
    window.review.history.views.last?.revertButton.performClick(nil)
    let view = window.textView
    let trust = (view.string as NSString).range(of: "earns trust")
    view.insertText("earns real trust", replacementRange: trust)
    await tests.settle(0.6)
    // the whole text's lines shown, and the newest entry clicked: its text selected in the editor
    window.review.history.views.first { $0.entry.kind == .wholeText }?.toggleShown()
    if let newest = window.review.history.views.first?.entry { window.showHistoryEntry(newest) }
    await tests.settle(0.3)
    return window
  }

  /// The owner's hand test: a two-line edit shown whole on its card and clicked, under it a long edit shortened with
  /// Show more.
  func cardsWindow(_ tests: SuggestionsTests, theme: CustomTheme, dark: Bool) async throws -> DocumentWindowController {
    try tests.store.mutate(.activeProfileCustomTheme(theme))
    try tests.store.mutate(.activeProfileTheme(dark ? .dark : .light))
    let old = "Every real session is reviewed without anyone flagging it, soon after the work, and the\nmemory and skills are tidied by a review of their own."
    let new = "Every real session is reviewed soon after the work, without anyone flagging it, and a\nseparate review tidies the memory and skills."
    let long = String(repeating: "Each review reads the session's turns, its tool calls and what the person said, and keeps what is worth keeping. ", count: 4)
    let text = "# Learning that does not wait to be asked\n\n## Goal\n\n" + old + "\n\n## How\n\n" + long + "\n"
    let (window, _) = await tests.open(text)
    window.window.setContentSize(NSSize(width: 1240, height: 900))
    let id = window.agentID
    _ = await tests.ask("edit_document", ["document": id, "old_text": long, "new_text": long.replacingOccurrences(of: "keeps what", with: "keeps only what")], agent: "prokop")
    _ = await tests.ask("edit_document", ["document": id, "old_text": old, "new_text": new], agent: "prokop")
    window.showHistoryView()
    for _ in 0..<300 where window.review.history.views.count < 2 { await tests.settle(0.02) }
    if let newest = window.review.history.views.first?.entry { window.showHistoryEntry(newest) }
    await tests.settle(0.6)
    return window
  }

  func picture(_ window: NSWindow) -> NSImage {
    window.contentView?.layoutSubtreeIfNeeded()
    return MarketingShotsTests.picture(of: window, scale: 2)
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for (look, theme, dark) in [("paper", MarketingShotsTests.paper(), false), ("dark", MarketingShotsTests.ember(), true)] {
      let tests = try SuggestionsTests()
      let window = try await window(tests, theme: theme, dark: dark)
      #expect(window.review.history.views.count == 5)
      try FindProofTests.writePNG(picture(window.window), scale: 2, to: out.appendingPathComponent("history-\(look).png"))
      let cards = try await cardsWindow(tests, theme: theme, dark: dark)
      #expect(cards.review.history.views.count == 2)
      try FindProofTests.writePNG(picture(cards.window), scale: 2, to: out.appendingPathComponent("cards-\(look).png"))
      tests.finish(cards)
      if !dark {
        // the switch: Suggestions, then History
        var frames: [NSImage] = []
        window.review.set(mode: .suggestions)
        await tests.settle(0.2)
        frames.append(picture(window.window))
        window.review.modes.historyButton.performClick(nil)
        await tests.settle(0.2)
        frames.append(picture(window.window))
        try FindProofTests.writeGIF(frames, scale: 2, delay: 1.5, to: out.appendingPathComponent("switch.gif"))

        // Settings, General: the line under Allow agents (MCP), with the app's own program in the command shown
        SettingsModel.agentProgramForPictures = "/Applications/Write.md.app/Contents/MacOS/Write.md"
        defer { SettingsModel.agentProgramForPictures = nil }
        let settings = SettingsWindowController(store: tests.store)
        settings.window.contentViewController?.view.layoutSubtreeIfNeeded()
        await tests.settle(0.5)
        #expect(!settings.window.isVisible)
        try FindProofTests.writePNG(picture(settings.window), scale: 2, to: out.appendingPathComponent("settings.png"))
        settings.window.close()
      }
      tests.finish(window)
      await tests.settle(0.3)
    }
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
