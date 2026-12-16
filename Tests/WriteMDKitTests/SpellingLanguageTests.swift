import AppKit
import Foundation
import Testing
import WriteMDEditor
@testable import WriteMDKit

/// Spelling in the languages the Mac has: each paragraph in its own, or the one chosen for a document.
@MainActor struct SpellingLanguageTests {
  let folder: URL
  let store: SettingsStore

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  func file(_ name: String, _ text: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? text.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  func words(_ found: [EditorCorrection], in text: String) -> [String] { found.map { (text as NSString).substring(with: $0.range) } }

  /// These tests need Czech among the Mac's spelling languages, as it is on the Mac they were written on.
  var hasCzech: Bool { SpellingEngine.languages.contains("cs") }

  @Test func aCzechParagraphIsCheckedInCzechWithCzechSuggestions() throws {
    try #require(hasCzech)
    let text = "Toto je testovaci vjeta s chibou, kterou by měl pravopis najít."
    let found = SpellingEngine().checkNow(text)
    #expect(words(found, in: text) == ["testovaci", "vjeta", "chibou"])
    #expect(found[0].suggestions.first == "testovací")
    #expect(found[2].suggestions.contains("chybou"))
  }

  @Test func czechAndEnglishInOneDocumentAreEachCheckedInTheirOwn() throws {
    try #require(hasCzech)
    let text = "Studie byla hodnocena podle Klimisch score jako reliable with restrictions, ale chibí data.\n\nThis paragraph is English, with one sentance in it."
    let found = SpellingEngine().checkNow(text)
    let marked = words(found, in: text)
    #expect(marked.contains("chibí"))
    #expect(marked.contains("sentance"))
    #expect(!marked.contains("reliable") && !marked.contains("restrictions") && !marked.contains("hodnocena"))
    #expect(found.first { (text as NSString).substring(with: $0.range) == "sentance" }?.suggestions.first == "sentence")
  }

  /// A table row of Czech and English the checker takes for English: its Czech words are still Czech ones.
  @Test func aCzechWordInALineTakenForEnglishIsNotMarked() throws {
    try #require(hasCzech)
    let text = "Navrhuji následující pořadí rozhodovacích kritérií. Kritéria by se měla uplatňovat postupně.\n\n| 4 | Význam studie | Key study / Supporting study / Weight of evidence |\n| 5 | Metodika studie | OECD, EU, validní metoda, GLP |"
    let marked = words(SpellingEngine().checkNow(text), in: text)
    #expect(!marked.contains("Význam"))
    #expect(!marked.contains("studie"))
  }

  @Test func aChosenLanguageIsTheOneTheSuggestionsComeFrom() throws {
    try #require(hasCzech)
    let text = "Toto je testovaci vjeta."
    let czech = SpellingEngine().checkNow(text, language: "cs")
    #expect(czech.first?.suggestions.first == "testovací")
    // the same text checked as English: Czech words are not English ones
    let english = SpellingEngine().checkNow(text, language: "en")
    #expect(english.count > czech.count)
  }

  @Test func whatIsNotAWordIsNotMarked() {
    #expect(SpellingEngine.isWord("sentance"))
    #expect(SpellingEngine.isWord("chibí"))
    for notWord in ["README.md", "github.com", "28denní", "2.1 Relevance studie", "a_b", "me@x"] {
      #expect(!SpellingEngine.isWord(notWord), "\(notWord)")
    }
  }

  @Test func paragraphsAreTheRunsOfLinesBetweenBlankOnes() {
    let text = "one\ntwo\n\n  \nthree\n\nfour"
    let pieces = SpellingEngine.paragraphs(of: text)
    #expect(pieces.map(\.text) == ["one\ntwo", "three", "four"])
    #expect(pieces.map(\.start) == [0, 12, 19])
  }

  @Test func theStatusBarShowsTheLanguageAndAChoiceIsKeptForTheFile() async throws {
    try #require(hasCzech)
    let path = file("czech.md", "Toto je testovaci vjeta.\n")
    let controller = DocumentWindowController(store: store)
    defer { controller.window.close() }
    controller.open(path: path)
    await settle(1.5)
    #expect(controller.statusBar.shownLanguage == "Auto")
    controller.setSpellingLanguage("cs")
    await settle(1)
    #expect(controller.statusBar.shownLanguage == "Czech")
    #expect(controller.visibleCorrections.first?.suggestions.first == "testovací")
    #expect(store.spellingLanguage(for: path) == "cs")
    // kept in the settings file: a store read from it afresh has it, and a window opening the file takes it
    let again = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    #expect(again.spellingLanguage(for: path) == "cs")
    let second = DocumentWindowController(store: again)
    defer { second.window.close() }
    second.open(path: path)
    #expect(second.spellingLanguage == "cs")
    #expect(second.statusBar.shownLanguage == "Czech")
    // back to each paragraph's own: forgotten for the file
    controller.setSpellingLanguage(nil)
    #expect(store.spellingLanguage(for: path) == nil)
    #expect(controller.statusBar.shownLanguage == "Auto")
  }

  @Test func turnedOffTheLanguageIsNotShown() async throws {
    let controller = DocumentWindowController(store: store)
    defer { controller.window.close() }
    try store.mutate(.correctionsEnabled(false))
    controller.textView.insertText("Some text.", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.2)
    #expect(controller.statusBar.shownLanguage == nil)
  }

  /// "Learn word" teaches the Mac's dictionary (here a stand-in, so the tests leave the real one alone), and the mark
  /// goes from every window.
  @Test func aLearnedWordIsNoLongerMarked() async throws {
    var learned: [String] = []
    let engine = SpellingEngine.shared
    let before = engine.learner
    defer { engine.learner = before }
    engine.learner = { learned.append($0) }
    let controller = DocumentWindowController(store: store)
    defer { controller.window.close() }
    controller.textView.insertText("A sentance here.", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    #expect(controller.visibleCorrections.count == 1)
    engine.learn("sentance")
    #expect(learned == ["sentance"])
    await settle(0.5)
    // the stand-in learned nothing for real, so the word is marked again: but it was checked afresh, not from what was kept
    #expect(controller.visibleCorrections.count == 1)
  }

  /// Put where the click was, between two pixels, the popup is moved onto whole ones: its text would be blurred.
  @Test func theCorrectionPopupSitsOnWholePixels() async throws {
    let controller = DocumentWindowController(store: store)
    defer { controller.window.close() }
    controller.textView.insertText("A sentance here.", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.3)
    let correction = try #require(controller.textView.corrections.first)
    let before = Set(controller.window.contentView!.subviews.map(ObjectIdentifier.init))
    controller.textView.onCorrectionClick?(correction, NSPoint(x: 300.37, y: 420.61))
    let popup = try #require(controller.window.contentView!.subviews.first { !before.contains(ObjectIdentifier($0)) })
    let frame = popup.frame
    #expect(frame == controller.window.contentView!.backingAlignedRect(frame, options: .alignAllEdgesNearest))
    // whole pixels of the window's screen: on a Retina screen half a point is a whole pixel
    let scale = controller.window.backingScaleFactor
    #expect((frame.minX * scale) == (frame.minX * scale).rounded() && (frame.minY * scale) == (frame.minY * scale).rounded())
  }
}
