import AppKit
import Foundation
import Testing
import WriteMDEditor
@testable import WriteMDKit

@MainActor struct CorrectionsTests {
  let folder: URL
  let store: SettingsStore
  let controller: DocumentWindowController

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    controller = DocumentWindowController(store: store)
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  /// The words macOS's checker marks, where they are, and its first suggestion for each. In English, chosen: with each
  /// paragraph in its own language, a word right in any of the Mac's spelling languages is not marked ("Titel" is
  /// German).
  @Test func theCheckFindsTheMisspelledWords() {
    let text = "# Titel\n\nThis is realy a very good sentance that was written by me. I recieve alot of `codez` there.\n\nSo it is clear that there are many things.\n"
    let found = SpellingEngine.shared.checkNow(text, language: "en")
    let words = found.map { (text as NSString).substring(with: $0.range) }
    #expect(words == ["Titel", "realy", "sentance", "recieve", "alot", "codez"])
    #expect(found.map(\.range.location) == [2, 17, 35, 70, 78, 87])
    #expect(found.prefix(4).map(\.suggestions.first) == ["Title", "really", "sentence", "receive"])
    #expect(found.allSatisfy { $0.suggestions.count <= 5 })
    #expect(found[0].id == "spell:2")
    #expect(found[0].message == "\"Titel\" may be misspelled")
    #expect(found[0].ruleID == "spelling")
    #expect(found.allSatisfy { $0.kind == .spelling })
  }

  @Test func aCheckRunsThreeQuartersOfASecondAfterTheTypingStops() async {
    controller.textView.insertText("A sentance here.", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.3)
    #expect(controller.visibleCorrections.isEmpty)
    #expect(controller.statusBar.correctionsStatus == .clean)
    await settle(1.0)
    #expect(controller.visibleCorrections.map(\.range) == [NSRange(location: 2, length: 8)])
    #expect(controller.statusBar.correctionsStatus == .issues(1))
    #expect(controller.textView.corrections.count == 1)
  }

  @Test func aMarkFollowsTheTextTypedBeforeItAndGoesWhenItsWordDoes() async {
    controller.textView.insertText("A sentance here.", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    controller.textView.insertText("Now: ", replacementRange: NSRange(location: 0, length: 0))
    #expect(controller.textView.corrections.map(\.range) == [NSRange(location: 7, length: 8)])
    controller.textView.insertText("", replacementRange: NSRange(location: 7, length: 8))
    #expect(controller.textView.corrections.isEmpty)
  }

  @Test func aSuggestionReplacesTheWordAndCanBeUndone() async throws {
    controller.textView.insertText("A sentance here.", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    let correction = try #require(controller.textView.corrections.first)
    controller.textView.apply(correction, suggestion: "sentence")
    #expect(controller.textView.string == "A sentence here.")
    #expect(controller.textView.selectedRange() == NSRange(location: 10, length: 0))
    await settle(1.3)
    #expect(controller.statusBar.correctionsStatus == .clean)
    controller.textView.undoManager?.undo()
    #expect(controller.textView.string == "A sentance here.")
  }

  @Test func turnedOffThereAreNoMarksAndNothingInTheStatusBar() async throws {
    controller.textView.insertText("A sentance here.", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    try store.mutate(.correctionsEnabled(false))
    await settle(0.1)
    #expect(controller.textView.corrections.isEmpty)
    #expect(controller.statusBar.correctionsStatus == nil)
    try store.mutate(.correctionsEnabled(true))
    await settle(1.3)
    #expect(controller.statusBar.correctionsStatus == .issues(1))
  }

  @Test func aTextOfOnlySpacesIsClean() async {
    controller.textView.insertText("  \n ", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.2)
    #expect(controller.statusBar.correctionsStatus == .clean)
  }

  /// The View menu's switch for the spelling check says what it is: Toggle Spelling, on ⇧⌘C. No menu item anywhere
  /// calls the check "corrections".
  @Test func theViewMenuSwitchIsCalledToggleSpellingOnShiftCommandC() {
    let app = WriteMDApp(store: store)
    app.keepsWindowsOnQuit = { false }   // the Mac's setting, never the real one
    let menu = app.makeMenu()
    let view = menu.items.first { $0.submenu?.title == "View" }!.submenu!
    let item = view.items.first { $0.action == #selector(WriteMDApp.toggleCorrectionsAction(_:)) }
    #expect(item?.title == "Toggle Spelling")
    #expect(item?.keyEquivalent == "c")
    #expect(item?.keyEquivalentModifierMask == [.command, .shift])
    func all(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) } }
    #expect(all(menu).filter { $0.title.localizedCaseInsensitiveContains("correction") }.map(\.title) == [])
  }
}
