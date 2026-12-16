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

  // MARK: a crash

  @Test func anUntitledTextIsKeptOnDiskAMomentAfterTheTypingStops() async {
    let person = Person()
    let window = window(for: person)
    await type("an idea before a crash", in: window)
    await settle(1.3)
    #expect(keptCopies(of: "an idea before a crash").count == 1)
  }

  @Test func afterACrashTheUntitledTextsOpenAgain() async throws {
    let person = Person()
    let window = window(for: person)
    window.setSpellingLanguage("en")
    await type("# Plans\n\nwritten before the crash", in: window)
    _ = self.window(for: person)   // empty: it has nothing to come back with
    await settle(1.3)

    // the app as it starts again, with the same settings
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    let reopened = again.reopenDrafts(visibly: false)
    #expect(reopened.count == 1)
    let back = try #require(reopened.first)
    #expect(back.textView.string == "# Plans\n\nwritten before the crash")
    #expect(back.path == nil)
    #expect(back.isDirty)
    #expect(back.window.title == "● Untitled.md — Write.md")
    #expect(back.statusBar.wordCount == 6)
    #expect(again.controllers.count == 1)

    // an agent sees it as an unsaved document
    let documents = try #require(try AgentTools(app: again).run("list_documents", [:]) as? [[String: Any]])
    #expect(documents.count == 1)
    #expect(documents.first?["unsaved"] as? Bool == true)
    #expect(documents.first?["path"] is NSNull)
    #expect(documents.first?["id"] as? String == back.agentID)

    // typed in again, it is still one draft, not a second
    await type("\nand after it", in: back)
    await settle(1.3)
    #expect(keptCopies(of: "and after it").count == 1)
    #expect(keptCopies(of: "written before the crash").count == 1)

    // saved to a file, it is a draft no more, and the file is remembered as any saved file is
    let chosen = folder.appendingPathComponent("plans.md")
    listen(back, as: person)
    person.saveTo = chosen
    back.setSpellingLanguage("en")
    #expect(back.saveAs())
    #expect(keptCopies(of: "written before the crash").isEmpty)
    #expect(store.fileURL == again.store.fileURL)
    #expect(again.store.recentFiles.first?.path == chosen.path)
    #expect(again.store.spellingLanguage(for: chosen.path) == "en")
    #expect(WriteMDApp(store: SettingsStore(fileURL: store.fileURL)).reopenDrafts(visibly: false).isEmpty)
  }

  @Test func anEmptiedUntitledWindowLeavesNoDraftAndClosesWithoutAsking() async {
    let person = Person()
    let window = window(for: person)
    await type("typed, then taken back", in: window)
    await settle(1.3)
    #expect(keptCopies(of: "typed, then taken back").count == 1)
    window.textView.insertText("", replacementRange: NSRange(location: 0, length: (window.textView.string as NSString).length))
    await settle()
    window.window.performClose(nil)
    await settle(1.3)
    #expect(person.questions.isEmpty)
    #expect(!isOpen(window))
    #expect(keptCopies(of: "typed, then taken back").isEmpty)
  }

  // MARK: opening a file

  @Test func aFileOpenedOverAnUntitledTextOpensInAWindowOfItsOwn() async throws {
    let person = Person()
    let window = window(for: person)
    await type("my own words", in: window)
    let path = file("other.md", "someone else's\n")
    let opened = try #require(app.open(path: path, from: window, visibly: false))
    #expect(opened !== window)
    #expect(opened.path == path)
    #expect(window.textView.string == "my own words")
    #expect(window.path == nil)
    #expect(app.controllers.count == 2)
    #expect(person.questions.isEmpty)
  }

  /// One document to a window, as in every Mac app: a file opened while another file's window is in front gets a window
  /// of its own, and the window in front keeps its file and what was typed in it.
  @Test func aFileOpenedFromAFileWindowOpensInAWindowOfItsOwn() async throws {
    let person = Person()
    let window = window(for: person)
    let first = file("first.md", "first\n")
    window.open(path: first)
    await type("typed just before", in: window)
    let second = file("second.md", "second\n")
    let opened = try #require(app.open(path: second, from: window, visibly: false))
    #expect(opened !== window)
    #expect(opened.path == second && opened.textView.string == "second\n")
    #expect(window.path == first && window.textView.string == "first\ntyped just before")
    #expect(app.controllers.count == 2)
  }

  @Test func aFileOpenedOverAnEmptyWindowOpensInIt() {
    let person = Person()
    let window = window(for: person)
    let path = file("into.md", "text\n")
    #expect(app.open(path: path, from: window, visibly: false) === window)
    #expect(app.controllers.count == 1)
    let other = app.newWindow(visibly: false)
    #expect(app.open(path: folder.appendingPathComponent("missing.md").path, from: other, visibly: false) == nil)
    #expect(other.isEmptyUntitled)
    #expect(app.controllers.count == 2)
  }

  /// A file a window shows already comes to the front, not a second copy of it.
  @Test func aFileThatIsOpenAlreadyIsNotOpenedTwice() throws {
    let person = Person()
    let window = window(for: person)
    let path = file("once.md", "once\n")
    window.open(path: path)
    let other = app.newWindow(visibly: false)
    #expect(app.open(path: path, from: other, visibly: false) === window)
    #expect(app.controllers.count == 2)
    #expect(other.isEmptyUntitled)
  }

  /// Several files from Finder at once each get a window; the empty window the app was showing takes the first.
  @Test func severalFilesFromFinderEachGetAWindow() throws {
    app.openWindowsAtLaunch(arguments: [], visibly: false)
    #expect(app.controllers.count == 1)
    let a = file("a.md", "a\n"), b = file("b.md", "b\n"), c = file("c.md", "c\n")
    app.application(NSApplication.shared, open: [a, b, c].map(URL.init(fileURLWithPath:)))
    #expect(app.controllers.count == 3)
    #expect(Set(app.controllers.compactMap(\.path)) == Set([a, b, c]))
  }

  // MARK: ⌘W

  @Test func fileCloseIsCommandWAndClosesTheWindow() async throws {
    let person = Person()
    let window = window(for: person)
    let menu = app.makeMenu()
    let close = try #require(menu.items[1].submenu?.items.first { $0.title == "Close" })
    #expect(close.keyEquivalent == "w")
    #expect(close.keyEquivalentModifierMask == [.command])
    #expect(close.target == nil)   // to the window in front, whichever it is
    #expect(NSApp.sendAction(try #require(close.action), to: window.window, from: close))
    await settle()
    #expect(!isOpen(window))
  }
}
