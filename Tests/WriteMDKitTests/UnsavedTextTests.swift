import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Text is never lost: not by closing a window, not by quitting, not by a crash. The windows are made as the app makes
/// them and are never put on screen; the person's answers to the questions are given by each test.
@MainActor struct UnsavedTextTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    app = WriteMDApp(store: store)
  }

  /// The person at the Mac: the texts they were asked about, the answers they give in turn, where they save to, and
  /// whether the app was told to quit after its questions.
  final class Person {
    var questions: [String] = []
    var answers: [DocumentWindowController.SaveAnswer] = []
    var saveTo: URL?
    var quitReplies: [Bool] = []
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  /// A new window as the app makes one, with its questions answered by `person`.
  func window(for person: Person) -> DocumentWindowController {
    let window = app.newWindow(visibly: false)
    listen(window, as: person)
    return window
  }

  func listen(_ window: DocumentWindowController, as person: Person) {
    window.askToSave = { controller, couldNotWrite, answer in
      person.questions.append((controller.path == nil ? "Untitled" : controller.name) + (couldNotWrite ? " (not written)" : ""))
      answer(person.answers.isEmpty ? .cancel : person.answers.removeFirst())
    }
    window.chooseSaveLocation = { person.saveTo }
    app.replyToQuit = { person.quitReplies.append($0) }
  }

  func type(_ text: String, in window: DocumentWindowController) async {
    let end = (window.textView.string as NSString).length
    window.textView.insertText(text, replacementRange: NSRange(location: end, length: 0))
    await settle()
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  func isOpen(_ window: DocumentWindowController) -> Bool { app.controllers.contains { $0 === window } }

  /// What AppKit hears when the person quits.
  func quit() -> NSApplication.TerminateReply {
    (app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) ?? .terminateNow
  }

  /// The files in the app's settings folder that hold `text`: where it could be found again after a crash.
  func keptCopies(of text: String) -> [URL] {
    let settings = store.fileURL.deletingLastPathComponent()
    let found = FileManager.default.enumerator(at: settings, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
    return found.filter { ((try? String(contentsOf: $0, encoding: .utf8)) ?? "").contains(text) }
  }

  // MARK: closing a window

  @Test func closingAnUntitledTextAsksAndCancelKeepsIt() async {
    let person = Person()
    let window = window(for: person)
    await type("a thought", in: window)
    person.answers = [.cancel]
    window.window.performClose(nil)
    await settle()
    #expect(person.questions == ["Untitled"])
    #expect(isOpen(window))
    #expect(window.textView.string == "a thought")
  }

  @Test func dontSaveClosesTheWindowAndTheTextIsGone() async {
    let person = Person()
    let window = window(for: person)
    await type("not worth keeping", in: window)
    await settle(1.3)
    person.answers = [.dontSave]
    window.window.performClose(nil)
    await settle(1.3)
    #expect(person.questions == ["Untitled"])
    #expect(!isOpen(window))
    #expect(keptCopies(of: "not worth keeping").isEmpty)
  }

  @Test func saveWritesTheTextToTheFileChosenAndCloses() async throws {
    let person = Person()
    let window = window(for: person)
    window.setSpellingLanguage("en")
    await type("worth keeping", in: window)
    await settle(1.3)
    let chosen = folder.appendingPathComponent("kept.md")
    person.answers = [.save]
    person.saveTo = chosen
    window.window.performClose(nil)
    await settle()
    #expect(person.questions == ["Untitled"])
    #expect(!isOpen(window))
    #expect(try String(contentsOf: chosen, encoding: .utf8) == "worth keeping")
    #expect(store.recentFiles.first?.path == chosen.path)
    #expect(store.spellingLanguage(for: chosen.path) == "en")
    await settle(1.3)
    #expect(keptCopies(of: "worth keeping").isEmpty)   // the file is where it is now, not the settings folder
  }

  @Test func cancellingTheSavePanelKeepsTheWindow() async {
    let person = Person()
    let window = window(for: person)
    await type("still here", in: window)
    person.answers = [.save]
    person.saveTo = nil
    window.window.performClose(nil)
    await settle()
    #expect(person.questions == ["Untitled"])
    #expect(isOpen(window))
    #expect(window.textView.string == "still here")
  }

  @Test func anEmptyUntitledWindowClosesWithoutAsking() async {
    let person = Person()
    let window = window(for: person)
    window.window.performClose(nil)
    await settle()
    #expect(person.questions.isEmpty)
    #expect(!isOpen(window))
  }

  @Test func aFileIsWrittenAtOnceWhenItsWindowClosesWithoutAQuestion() async throws {
    let person = Person()
    let window = window(for: person)
    let path = file("note.md", "start\n")
    window.open(path: path)
    await type("the last words", in: window)
    window.window.performClose(nil)   // before its autosave, a second after the typing
    await settle()
    #expect(person.questions.isEmpty)
    #expect(!isOpen(window))
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "start\nthe last words")
  }

  @Test func aFileThatCannotBeWrittenAsksBeforeItsWindowCloses() async throws {
    let person = Person()
    let window = window(for: person)
    let path = file("locked.md", "start\n")
    window.open(path: path)
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path) }
    await type(" more", in: window)
    person.answers = [.cancel]
    window.window.performClose(nil)
    await settle()
    #expect(person.questions == ["locked.md (not written)"])
    #expect(isOpen(window))
    #expect(window.textView.string == "start\n more")
  }

  // MARK: quitting

  @Test func quittingWritesFilesAtOnceWithoutAsking() async throws {
    let person = Person()
    let window = window(for: person)
    let path = file("quit.md", "start\n")
    window.open(path: path)
    await type("typed just before quitting", in: window)
    #expect(quit() == .terminateNow)
    #expect(person.questions.isEmpty)
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "start\ntyped just before quitting")
  }

  @Test func quittingAsksAboutAnUntitledTextAndCancelStopsTheQuit() async {
    let person = Person()
    let first = window(for: person), second = window(for: person)
    _ = window(for: person)   // empty: nothing to ask about
    await type("first text", in: first)
    await type("second text", in: second)
    person.answers = [.cancel]
    #expect(quit() == .terminateLater)
    await settle()
    #expect(person.questions == ["Untitled"])   // and the second is not asked about once the quit is cancelled
    #expect(person.quitReplies == [false])
    #expect(isOpen(first) && isOpen(second))
    #expect(first.textView.string == "first text")
    #expect(second.textView.string == "second text")
  }

  @Test func quittingAsksAboutEachUntitledTextInTurn() async throws {
    let person = Person()
    let first = window(for: person), second = window(for: person)
    await type("dropped", in: first)
    await type("kept", in: second)
    let chosen = folder.appendingPathComponent("kept.md")
    person.answers = [.dontSave, .save]
    person.saveTo = chosen
    #expect(quit() == .terminateLater)
    await settle()
    #expect(person.questions == ["Untitled", "Untitled"])
    #expect(person.quitReplies == [true])
    #expect(try String(contentsOf: chosen, encoding: .utf8) == "kept")
    #expect(!isOpen(first) && !isOpen(second))   // each closed once it was answered
  }
}
