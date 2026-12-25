import AppKit
import Foundation
import Testing
@testable import WriteMDKit
import WriteMDEditor

/// The history of what agents changed in a document: each edit_document and write_document, and each suggestion
/// accepted, dismissed, withdrawn or outdated, one entry each, kept for the file in the settings folder, listed in the
/// Review view's History. From the agent's side (the socket, as SuggestionsTests talks to it) and from the person's
/// (typing, undo, the list, Clear History, renames and moves in the Files view, Save As). Windows are never put on screen.
@MainActor struct AgentHistoryTests {
  let tests: SuggestionsTests

  init() throws { tests = try SuggestionsTests() }

  var history: AgentHistory { tests.store.agentHistory }

  /// The entries of `window`'s document as the app keeps them on disk, oldest first, once all asked is done.
  func entries(_ window: DocumentWindowController) async -> [AgentHistoryEntry] {
    await tests.settle(0.05)
    history.flush()
    await tests.settle(0.05)
    return history.entriesNow(at: AgentHistory.place(path: window.path, draftID: window.draftID))
  }

  /// Waits for the window's own list of entries to have `count`.
  func waitForWindow(_ window: DocumentWindowController, count: Int) async -> Bool {
    for _ in 0..<300 {
      history.flush()
      if window.history.entries.count == count { return true }
      await tests.settle(0.02)
    }
    return window.history.entries.count == count
  }

  func ok(_ answer: [String: Any]?) {
    #expect(answer?["ok"] as? Bool == true, "refused: \(answer?["error"] as? String ?? "no answer")")
  }

  /// An agent's tool run in the app as a request from the socket is, without the socket: for the tests whose app has none.
  static func agent(_ app: WriteMDApp, _ tool: String, _ arguments: [String: Any]) throws {
    _ = try AgentTools(app: app).run(tool, arguments)
  }

  // MARK: what is recorded

  @Test func eachKindOfAgentChangeMakesOneEntryWithItsAgentAndText() async throws {
    let (window, _) = await tests.open(SuggestionsTests.essay + "\nKeep it simple. Keep it simple.\n\nA last line.\n")
    defer { tests.finish(window) }
    let id = window.agentID

    // edit_document over two places: one entry, two replacements, on the line of the first
    ok(await tests.ask("edit_document", ["document": id, "old_text": "Keep it simple", "new_text": "Keep it small", "replace_all": true], agent: "Claude"))
    // write_document: one entry, the lines it changed, with how many paragraphs came and went
    let rewritten = window.textView.string.replacingOccurrences(of: "A last line.\n", with: "A new ending.\n\nAnd a second paragraph.\n\nAnd a third.\n")
    ok(await tests.ask("write_document", ["document": id, "text": rewritten], agent: "Codex"))
    // suggestions: accepted, dismissed, withdrawn, and one made outdated by the person's typing
    let accepted = await tests.suggest("is easy to trust", "earns trust", agent: "Claude", in: id)
    let dismissed = await tests.suggest("Big tools", "Suites like Word", agent: "Claude", in: id)
    let withdrawn = await tests.suggest("ask for a plan", "want a plan", agent: "Gemini", in: id)
    let outdated = await tests.suggest("the plan comes later", "the plan follows", agent: "Claude", in: id)
    window.acceptSuggestion(accepted[0])
    window.dismissSuggestion(dismissed[0])
    ok(await tests.ask("withdraw_suggestion", ["id": withdrawn[0]], agent: "Gemini"))
    let view = window.textView
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "comes later").location, length: 0))
    view.insertText("often ", replacementRange: view.selectedRange())
    await tests.settle(0.2)
    #expect(window.suggestions.item(outdated[0])?.state == .outdated)

    let found = await entries(window)
    #expect(found.map(\.kind) == [.edit, .wholeText, .accepted, .dismissed, .withdrawn, .outdated])
    #expect(found.map(\.agent) == ["Claude", "Codex", "Claude", "Claude", "Gemini", "Claude"])
    try #require(found.count == 6)
    let edit = found[0]
    #expect(edit.oldText == "Keep it simple" && edit.newText == "Keep it small" && edit.replacements == 2 && edit.line == 7)
    let whole = found[1]
    #expect(whole.oldText == "A last line.\n")
    #expect(whole.newText == "A new ending.\n\nAnd a second paragraph.\n\nAnd a third.\n")
    #expect(whole.summary == "+3 paragraphs, −1")
    #expect(whole.line == 9)
    #expect(found[2].oldText == "is easy to trust" && found[2].newText == "earns trust" && found[2].line == 3)
    #expect(found[3].oldText == "Big tools" && found[3].newText == "Suites like Word" && found[3].line == 5)
    #expect(found[4].oldText == "ask for a plan" && found[4].newText == "want a plan")
    #expect(found[5].oldText == "the plan comes later" && found[5].newText == "the plan follows")
    #expect(found.allSatisfy { !$0.oldCut && !$0.newCut })
    // the window's own list has them too, and the agent can read them back, newest first
    #expect(await waitForWindow(window, count: 6))
    let listed = await tests.ask("list_history", ["document": id, "limit": 3])
    let items = listed?["result"] as? [[String: Any]] ?? []
    #expect(items.compactMap { $0["kind"] as? String } == ["suggestion_outdated", "suggestion_withdrawn", "suggestion_dismissed"])
  }

  @Test func aLongChangeIsKeptCutAndSaysSo() async throws {
    let (window, _) = await tests.open("Short.\n")
    defer { tests.finish(window) }
    let long = String(repeating: "A sentence of a long text. ", count: 1000)
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "Short.", "new_text": long]))
    let entry = try #require(await entries(window).first)
    #expect(entry.newCut && !entry.oldCut)
    #expect((entry.newText as NSString).length == AgentHistoryEntry.keptText)
    #expect(long.hasPrefix(entry.newText))
  }

  @Test func thePersonsTypingAndUndoMakeNoEntry() async throws {
    let (window, _) = await tests.open()
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "is easy to trust", "new_text": "earns trust"]))
    #expect(await entries(window).count == 1)
    // the person types, deletes, and undoes the agent's edit
    let view = window.textView
    view.setSelectedRange(NSRange(location: 2, length: 0))
    for letter in "My " { view.keyDown(with: tests.key(window, String(letter), letter == " " ? 49 : 0)) }
    view.deleteBackward(nil)
    await tests.settle(0.2)
    while view.undoManager?.canUndo == true, view.string.contains("earns trust") { view.undoManager?.undo() }
    #expect(view.string.contains("is easy to trust"))
    // and redoes it: still the one entry the agent made
    view.undoManager?.redo()
    await tests.settle(0.2)
    #expect(await entries(window).count == 1)
  }

  // MARK: where it is kept

  @Test func theHistorySurvivesClosingAndReopeningAndARestartOfTheStore() async throws {
    // the document in a folder of its own, away from the settings
    let documents = tests.folder.appendingPathComponent("Documents", isDirectory: true)
    try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    let file = documents.appendingPathComponent("essay.md")
    try SuggestionsTests.essay.write(to: file, atomically: true, encoding: .utf8)
    let window = tests.app.newWindow(visibly: false)
    window.open(path: file.path)
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "Big tools", "new_text": "Suites like Word"]))
    let before = await entries(window)
    #expect(before.count == 1)
    tests.finish(window)
    await tests.settle(0.1)
    // kept in the settings folder, never beside the document
    let beside = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
    #expect(beside == ["essay.md"])
    let kept = history.file(of: AgentHistory.place(path: file.path, draftID: ""))
    #expect(kept.deletingLastPathComponent().lastPathComponent == "history")
    #expect(kept.deletingLastPathComponent().deletingLastPathComponent().path == tests.store.fileURL.deletingLastPathComponent().path)
    #expect(FileManager.default.fileExists(atPath: kept.path))

    // the same file opened again in a new window shows it
    let again = tests.app.newWindow(visibly: false)
    again.open(path: file.path)
    #expect(await waitForWindow(again, count: 1))
    #expect(again.history.entries == before)
    again.window.close()

    // and a new store over the same folder, as at the next launch, reads it from disk
    let next = SettingsStore(fileURL: tests.store.fileURL)
    #expect(next.agentHistory.entriesNow(at: AgentHistory.place(path: file.path, draftID: "")) == before)
  }

  @Test func twoHundredAndOneEntriesKeepTheNewestTwoHundred() async throws {
    let (window, _) = await tests.open("count 0\n")
    defer { tests.finish(window) }
    for n in 0..<201 {
      try Self.agent(tests.app, "edit_document", ["document": window.agentID, "old_text": "count \(n)\n", "new_text": "count \(n + 1)\n"])
    }
    let found = await entries(window)
    #expect(found.count == 200)
    #expect(found.first?.oldText == "count 1\n")
    #expect(found.last?.newText == "count 201\n")
    // and on disk too
    let next = SettingsStore(fileURL: tests.store.fileURL)
    #expect(next.agentHistory.entriesNow(at: AgentHistory.place(path: window.path, draftID: "")).count == 200)
  }

  @Test func clearHistoryAsksFirstThenEmptiesTheListAndRemovesTheFile() async throws {
    let (window, file) = await tests.open()
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "Big tools", "new_text": "Suites like Word"]))
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "is easy to trust", "new_text": "earns trust"]))
    window.showHistoryView()
    #expect(await waitForWindow(window, count: 2))
    await tests.settle(0.1)
    let list = window.review.history
    #expect(list.views.count == 2 && !list.clear.isHidden)
    var asked = 0
    var answer = false
    window.history.askToClear = { _, reply in asked += 1; reply(answer) }
    // Cancel: nothing goes
    list.clear.performClick(nil)
    await tests.settle(0.1)
    #expect(asked == 1)
    #expect(await entries(window).count == 2)
    // Clear History: the list is empty and the file is gone
    answer = true
    list.clear.performClick(nil)
    #expect(await waitForWindow(window, count: 0))
    await tests.settle(0.1)
    #expect(asked == 2)
    #expect(list.views.isEmpty && !list.empty.isHidden && list.clear.isHidden)
    #expect(!FileManager.default.fileExists(atPath: history.file(of: AgentHistory.place(path: file.path, draftID: "")).path))
    #expect(await entries(window).isEmpty)
  }

  // MARK: it follows the file

  @Test func renameAndMoveInTheFilesViewAndSaveAsCarryTheHistory() async throws {
    let moves = FilesMoveTests()
    let t = moves.t
    let app = t.app, controller = t.controller, store = t.store
    defer { #expect(!controller.window.isVisible); controller.window.close() }
    t.make("Trip.md", "# Trip\n\nPack light.\n")
    t.make("Archive/keep.md")
    controller.open(path: t.url("Trip.md").path)
    try Self.agent(app, "edit_document", ["document": controller.agentID, "old_text": "Pack light.", "new_text": "Pack very light."])
    store.agentHistory.flush()
    let made = store.agentHistory.entriesNow(at: AgentHistory.place(path: controller.path, draftID: ""))
    #expect(made.count == 1)
    func kept(_ path: String) -> [AgentHistoryEntry] {
      store.agentHistory.flush()
      return store.agentHistory.entriesNow(at: AgentHistory.place(path: t.url(path).path, draftID: ""))
    }
    app.chooseFolder = { t.documents }
    await t.chooseFile("Open Folder...")
    let table = try #require(await t.rows(2))
    #expect(t.names(table) == ["Archive", "Trip.md"])

    // the file renamed in the Files view
    await t.choose("Rename", from: t.menu(row: t.row("Trip.md", in: table), in: table))
    await t.rename(to: "Holiday.md")
    #expect(controller.path == t.url("Holiday.md").path)
    #expect(kept("Holiday.md") == made)
    #expect(kept("Trip.md").isEmpty)

    // dragged into a folder
    #expect(await moves.drag("Holiday.md", onto: "Archive", in: table) == .move)
    #expect(controller.path == t.url("Archive/Holiday.md").path)
    #expect(kept("Archive/Holiday.md") == made)
    #expect(kept("Holiday.md").isEmpty)

    // the folder it is in renamed
    #expect(await t.wait { t.names(table) == ["Archive"] })
    await t.choose("Rename", from: t.menu(row: t.row("Archive", in: table), in: table))
    await t.rename(to: "Old")
    #expect(controller.path == t.url("Old/Holiday.md").path)
    #expect(kept("Old/Holiday.md") == made)
    #expect(kept("Archive/Holiday.md").isEmpty)
    await t.settle(0.2)
    #expect(controller.history.entries == made)

    // Save As: the new file has it, and the old keeps its own
    let copy = t.url("Copy.md")
    controller.chooseSaveLocation = { copy }
    controller.saveAs()
    await t.settle(0.2)
    #expect(controller.path == copy.path)
    #expect(kept("Copy.md") == made)
    #expect(kept("Old/Holiday.md") == made)
    await t.settle(0.2)
    #expect(controller.history.entries == made)
  }

  @Test func anUntitledTextKeepsItsHistoryWithItsDraftAndTakesItToTheFileOnItsFirstSave() async throws {
    let window = tests.app.newWindow(visibly: false)
    defer { tests.finish(window) }
    window.textView.insertText("A first draft of the plan.\n", replacementRange: NSRange(location: 0, length: 0))
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "first draft", "new_text": "rough draft"]))
    let made = await entries(window)
    #expect(made.count == 1)
    let draft = history.file(of: .draft(window.draftID))
    #expect(draft.deletingLastPathComponent().lastPathComponent == "drafts")
    #expect(FileManager.default.fileExists(atPath: draft.path))
    // its first save takes it to the file, and the draft's goes
    let file = tests.folder.appendingPathComponent("plan.md")
    window.chooseSaveLocation = { file }
    window.saveAs()
    await tests.settle(0.2)
    #expect(window.path == file.path)
    history.flush()
    #expect(history.entriesNow(at: AgentHistory.place(path: file.path, draftID: "")) == made)
    #expect(!FileManager.default.fileExists(atPath: draft.path))
    // what the agent does next goes to the file's
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "the plan", "new_text": "the route"]))
    #expect(await entries(window).count == 2)
  }

  @Test func anUntitledTextLetGoTakesItsHistoryWithIt() async throws {
    let window = tests.app.newWindow(visibly: false)
    window.textView.insertText("Notes.\n", replacementRange: NSRange(location: 0, length: 0))
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "Notes.", "new_text": "Some notes."]))
    #expect(await entries(window).count == 1)
    let draft = history.file(of: .draft(window.draftID))
    window.askToSave = { _, _, answer in answer(.dontSave) }
    var closed = false
    window.askBeforeLosingText { closed = $0 }
    await tests.settle(0.1)
    history.flush()
    #expect(closed)
    #expect(!FileManager.default.fileExists(atPath: draft.path))
    tests.finish(window)
  }

  // MARK: the list

  @Test func theListShowsTheNewestFirstWithTagsAndShowForAWholeText() async throws {
    let (window, _) = await tests.open()
    defer { tests.finish(window) }
    window.showReview()
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "Big tools", "new_text": "Suites like Word"], agent: "Claude"))
    let text = window.textView.string + "\nA new paragraph.\n\nAnd another.\n"
    ok(await tests.ask("write_document", ["document": window.agentID, "text": text], agent: "Codex"))
    let ids = await tests.suggest("is easy to trust", "earns trust", in: window.agentID)
    window.dismissSuggestion(ids[0])
    // the switch: the suggestions until History is chosen
    let review = window.review
    #expect(review.mode == .suggestions && review.history.isHidden)
    review.modes.historyButton.performClick(nil)
    #expect(review.mode == .history && !review.history.isHidden && review.scrollView.isHidden)
    #expect(await waitForWindow(window, count: 3))
    await tests.settle(0.1)
    let list = review.history
    #expect(list.views.map(\.entry.kind) == [.dismissed, .wholeText, .edit])
    try #require(list.views.count == 3)
    #expect(list.views.map(\.kindTag.stringValue) == ["dismissed", "whole text", "edit"])
    #expect(list.views.map { $0.when.stringValue.hasSuffix(" · Claude") || $0.when.stringValue.hasSuffix(" · Codex") } == [true, true, true])
    #expect(list.header.stringValue == "3 changes by agents")
    // the edit shows its old text struck through and its new text
    let edit = list.views[2].change.attributedStringValue
    #expect(edit.string == "Big tools Suites like Word")
    #expect(edit.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) != nil)
    #expect(edit.attribute(.strikethroughStyle, at: edit.length - 1, effectiveRange: nil) == nil)
    // a whole text: its summary, and Show for its lines
    let whole = list.views[1]
    #expect(whole.change.stringValue == "+2 paragraphs")
    #expect(!whole.showButton.isHidden && whole.diff.isHidden)
    whole.showButton.performClick(nil)
    #expect(!whole.diff.isHidden && whole.diff.stringValue.contains("A new paragraph."))
    #expect(whole.showButton.title == "Hide")
    #expect(list.views[0].showButton.isHidden)
    // a new entry comes in at the top while the list is shown
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "plan comes later", "new_text": "plan follows"]))
    #expect(await waitForWindow(window, count: 4))
    await tests.settle(0.1)
    #expect(list.views.first?.entry.newText == "plan follows")
    // back to the suggestions
    review.modes.suggestionsButton.performClick(nil)
    #expect(review.mode == .suggestions && review.history.isHidden)
    // and the status bar's count of suggestions shows them, not the history
    review.modes.historyButton.performClick(nil)
    _ = await tests.suggest("Small ones", "Little ones", in: window.agentID)
    window.statusBar.onSuggestionsClick?()
    #expect(review.mode == .suggestions && !review.scrollView.isHidden && review.history.isHidden)
  }

  @Test func aClickSelectsTheTextNearItsLineOrSaysItIsGone() async throws {
    // "earns trust" twice: the click finds the one near the line the agent changed
    let text = "earns trust\n\n" + SuggestionsTests.essay + "\nMore.\n"
    let (window, _) = await tests.open(text)
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "is easy to trust", "new_text": "earns trust"]))
    window.showHistoryView()
    #expect(await waitForWindow(window, count: 1))
    await tests.settle(0.1)
    let entryView = try #require(window.review.history.views.first)
    entryView.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    let view = window.textView
    let second = (view.string as NSString).range(of: "earns trust", options: .backwards)
    #expect(view.selectedRange() == second)
    #expect(second.location > 20)
    #expect(entryView.gone.isHidden)
    #expect(window.window.firstResponder === view)
    // the person rewrites it: the click says it is gone, and the selection stays
    view.setSelectedRange(second)
    view.insertText("is trusted", replacementRange: second)
    let first = (view.string as NSString).range(of: "earns trust")
    view.setSelectedRange(NSRange(location: 3, length: 0))
    #expect(first.location == 0)
    // the other "earns trust" is far from the line: still found, as the text is there
    #expect(window.showHistoryEntry(entryView.entry))
    #expect(view.selectedRange() == first)
    view.insertText("Earned", replacementRange: first)
    view.setSelectedRange(NSRange(location: 3, length: 0))
    #expect(!window.showHistoryEntry(entryView.entry))
    await tests.settle(0.05)
    #expect(!entryView.gone.isHidden)
    #expect(entryView.gone.stringValue == "No longer in the document.")
    #expect(view.selectedRange() == NSRange(location: 3, length: 0))
  }

  @Test func theSettingsSayAHistoryIsKeptAndHowToClearIt() {
    #expect(SettingsModel.agentHistoryNote.contains("history of what agents change"))
    #expect(SettingsModel.agentHistoryNote.contains("on this Mac"))
    #expect(SettingsModel.agentHistoryNote.contains("Clear History"))
  }

  // MARK: Revert

  /// The History on screen with `count` entries, and the view of the newest of `kind`.
  func historyShown(_ window: DocumentWindowController, count: Int) async -> HistoryListView {
    window.showHistoryView()
    #expect(await waitForWindow(window, count: count))
    await tests.settle(0.1)
    return window.review.history
  }

  func entryView(_ window: DocumentWindowController, _ kind: AgentHistoryEntry.Kind) throws -> HistoryEntryView {
    try #require(window.review.history.views.first { $0.entry.kind == kind })
  }

  @Test func revertOfAnEditPutsTheOldTextBackAsOneUndoStepAndMarksItReverted() async throws {
    let (window, file) = await tests.open()
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "is easy to trust", "new_text": "earns trust"]))
    _ = await historyShown(window, count: 1)
    var view = try entryView(window, .edit)
    #expect(view.offersRevert && view.revertButton.isEnabled && view.changedNote.isHidden && view.revertedTag.isHidden)
    view.revertButton.performClick(nil)
    #expect(window.textView.string == SuggestionsTests.essay)
    // the entry is marked, no new entry is made, and Revert is gone from it
    await tests.settle(0.1)
    var found = await entries(window)
    #expect(found.count == 1 && found[0].isReverted)
    await tests.settle(0.1)
    view = try entryView(window, .edit)
    #expect(!view.revertedTag.isHidden && !view.offersRevert)
    let listed = await tests.ask("list_history", ["document": window.agentID])
    #expect((listed?["result"] as? [[String: Any]])?.first?["reverted"] as? Bool == true)
    // ⌘Z from the text: the agent's text is back, and the entry can be reverted again
    #expect(window.window.firstResponder === window.textView)
    #expect(tests.undoFromKeys(window, "undo:"))
    #expect(window.textView.string.contains("earns trust") && !window.textView.string.contains("is easy to trust"))
    found = await entries(window)
    #expect(found.count == 1 && !found[0].isReverted)
    await tests.settle(0.1)
    view = try entryView(window, .edit)
    #expect(view.offersRevert && view.revertButton.isEnabled && view.revertedTag.isHidden)
    // and the reverted mark survives a restart
    view.revertButton.performClick(nil)
    _ = await entries(window)
    let next = SettingsStore(fileURL: tests.store.fileURL)
    #expect(next.agentHistory.entriesNow(at: AgentHistory.place(path: file.path, draftID: "")).first?.isReverted == true)
  }

  @Test func revertOfAWholeTextTakesBackOnlyThePartsStillThere() async throws {
    let start = "# Notes\n\nFirst line.\n\nKeep one.\n\nMiddle line.\n\nKeep two.\n\nLast line.\n"
    let (window, _) = await tests.open(start)
    defer { tests.finish(window) }
    // the agent changes the first line, removes the middle one and adds a paragraph at the end
    let written = "# Notes\n\nFirst line, rewritten.\n\nKeep one.\n\nKeep two.\n\nLast line.\n\nA new paragraph.\n"
    ok(await tests.ask("write_document", ["document": window.agentID, "text": written], agent: "Codex"))
    _ = await historyShown(window, count: 1)
    // the person rewrites the first line again: that part is theirs now
    let view = window.textView
    let first = (view.string as NSString).range(of: "First line, rewritten.")
    view.setSelectedRange(first)
    view.insertText("My own first line.", replacementRange: first)
    await tests.settle(0.5)
    let entry = try entryView(window, .wholeText)
    #expect(entry.revertButton.isEnabled)
    entry.revertButton.performClick(nil)
    // the middle line is back and the new paragraph is gone; the person's line stays
    #expect(view.string == "# Notes\n\nMy own first line.\n\nKeep one.\n\nMiddle line.\n\nKeep two.\n\nLast line.\n")
    // one step of undo: the agent's parts come back as they were
    #expect(tests.undoFromKeys(window, "undo:"))
    #expect(view.string == "# Notes\n\nMy own first line.\n\nKeep one.\n\nKeep two.\n\nLast line.\n\nA new paragraph.\n")

    // a whole text none of whose parts is left: Revert is off
    ok(await tests.ask("write_document", ["document": window.agentID, "text": "# Notes\n\nAll new.\n"], agent: "Codex"))
    #expect(await waitForWindow(window, count: 2))
    view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
    view.insertText("Something else entirely.\n", replacementRange: view.selectedRange())
    await tests.settle(0.5)
    let newest = try #require(window.review.history.views.first)
    #expect(newest.entry.kind == .wholeText && !newest.revertButton.isEnabled && !newest.changedNote.isHidden)
  }

  @Test func revertOfAnAcceptedSuggestionAndNoneForTheOnesNotTaken() async throws {
    let (window, _) = await tests.open()
    defer { tests.finish(window) }
    let accepted = await tests.suggest("is easy to trust", "earns trust", in: window.agentID)
    let dismissed = await tests.suggest("Big tools", "Suites like Word", in: window.agentID)
    let withdrawn = await tests.suggest("ask for a plan", "want a plan", in: window.agentID)
    window.acceptSuggestion(accepted[0])
    window.dismissSuggestion(dismissed[0])
    ok(await tests.ask("withdraw_suggestion", ["id": withdrawn[0]]))
    _ = await historyShown(window, count: 3)
    #expect(!(try entryView(window, .dismissed)).offersRevert)
    #expect(!(try entryView(window, .withdrawn)).offersRevert)
    let view = try entryView(window, .accepted)
    #expect(view.offersRevert && view.revertButton.isEnabled)
    view.revertButton.performClick(nil)
    #expect(window.textView.string == SuggestionsTests.essay)
    #expect(await entries(window).first { $0.kind == .accepted }?.isReverted == true)
    #expect(await entries(window).count == 3)
  }

  @Test func revertIsOffWithTextChangedSinceOnceThePersonChangedTheText() async throws {
    let (window, _) = await tests.open()
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "is easy to trust", "new_text": "earns trust"]))
    _ = await historyShown(window, count: 1)
    let view = window.textView
    let place = (view.string as NSString).range(of: "earns trust")
    view.setSelectedRange(NSRange(location: place.location + 5, length: 0))
    view.insertText("full ", replacementRange: view.selectedRange())
    await tests.settle(0.5)
    let entry = try entryView(window, .edit)
    #expect(!entry.revertButton.isEnabled && !entry.changedNote.isHidden)
    #expect(entry.changedNote.stringValue == "Text changed since")
    let text = view.string
    #expect(!window.revertHistoryEntry(entry.entry))
    #expect(view.string == text)
    #expect(await entries(window).first?.isReverted == false)
    // the person's own change undone: Revert is on again
    view.undoManager?.undo()
    await tests.settle(0.5)
    #expect(entry.revertButton.isEnabled && entry.changedNote.isHidden)
  }

  @Test func revertChangesTheAgentsPlaceNotTheSameWordsBeforeItOnItsLine() async throws {
    // "the" is in "other" too, before the agent's word, on the same line
    let (window, _) = await tests.open("# Notes\n\nIn other words, teh cat sat.\n")
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "teh", "new_text": "the"]))
    _ = await historyShown(window, count: 1)
    let view = window.textView
    #expect(view.string == "# Notes\n\nIn other words, the cat sat.\n")
    let entry = try entryView(window, .edit)
    #expect(entry.revertButton.isEnabled)
    entry.revertButton.performClick(nil)
    #expect(view.string == "# Notes\n\nIn other words, teh cat sat.\n")
    // what was changed is selected, so the person sees where
    #expect(view.selectedRange() == (view.string as NSString).range(of: "teh"))
  }

  @Test func revertIsOffWhenTheAgentsTextIsGoneThoughTheSameWordsAreNear() async throws {
    let (window, _) = await tests.open("# Notes\n\nA line with teh typo.\n\nThe other paragraph says the thing.\n")
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "teh", "new_text": "the"]))
    _ = await historyShown(window, count: 1)
    // the person deletes the agent's sentence; "the" is still in the next paragraph
    let view = window.textView
    let sentence = (view.string as NSString).range(of: "A line with the typo.\n\n")
    view.setSelectedRange(sentence)
    view.insertText("", replacementRange: sentence)
    await tests.settle(0.5)
    let entry = try entryView(window, .edit)
    #expect(!entry.revertButton.isEnabled && !entry.changedNote.isHidden)
    let text = view.string
    #expect(!window.revertHistoryEntry(entry.entry))
    #expect(view.string == text)
  }

  @Test func aWholeTextsBlankLinesAreNotPutBackAtOtherBlankLines() async throws {
    // two blank lines between B and C were there already; the agent adds two more after A
    let (window, _) = await tests.open("A\n\nB\n\n\nC\n")
    defer { tests.finish(window) }
    ok(await tests.ask("write_document", ["document": window.agentID, "text": "A\n\n\n\nB\n\n\nC\n"], agent: "Codex"))
    _ = await historyShown(window, count: 1)
    // the person takes the added blank lines out again by hand
    let view = window.textView
    view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
    view.insertText("A\n\nB\n\n\nC\n", replacementRange: view.selectedRange())
    await tests.settle(0.5)
    let entry = try entryView(window, .wholeText)
    #expect(!entry.revertButton.isEnabled)
    #expect(!window.revertHistoryEntry(entry.entry))
    #expect(view.string == "A\n\nB\n\n\nC\n")
  }

  @Test func undoOfARevertAfterARenameMarksTheRenamedFilesHistory() async throws {
    let t = FilesMoveTests().t
    let app = t.app, controller = t.controller, store = t.store
    defer { #expect(!controller.window.isVisible); controller.window.close() }
    t.make("Trip.md", "# Trip\n\nPack light.\n")
    controller.open(path: t.url("Trip.md").path)
    try Self.agent(app, "edit_document", ["document": controller.agentID, "old_text": "Pack light.", "new_text": "Pack very light."])
    func kept(_ path: String) -> [AgentHistoryEntry] {
      store.agentHistory.flush()
      return store.agentHistory.entriesNow(at: AgentHistory.place(path: t.url(path).path, draftID: ""))
    }
    #expect(kept("Trip.md").count == 1)
    for _ in 0..<100 where controller.history.entries.isEmpty { store.agentHistory.flush(); await t.settle(0.02) }
    let entry = try #require(controller.history.entries.first)
    #expect(controller.revertHistoryEntry(entry))
    #expect(kept("Trip.md").first?.isReverted == true)
    app.chooseFolder = { t.documents }
    await t.chooseFile("Open Folder...")
    let table = try #require(await t.rows(1))
    await t.choose("Rename", from: t.menu(row: t.row("Trip.md", in: table), in: table))
    await t.rename(to: "Holiday.md")
    #expect(controller.path == t.url("Holiday.md").path)
    #expect(kept("Holiday.md").first?.isReverted == true)
    // ⌘Z: the agent's text is back, and the renamed file's entry is no longer reverted
    controller.window.makeFirstResponder(controller.textView)
    controller.textView.undoManager?.undo()
    #expect(controller.textView.string.contains("Pack very light."))
    #expect(kept("Holiday.md").first?.isReverted == false)
    controller.textView.undoManager?.redo()
    #expect(kept("Holiday.md").first?.isReverted == true)
  }

  @Test func aTextFarFromItsLineIsNotFoundForTheClickOrRevert() async throws {
    // the agent's words, then 600 lines pushed in above them by the person: the same words far below are not its text
    let (window, _) = await tests.open("Intro.\n\nThe old words.\n")
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "The old words.", "new_text": "The new words."]))
    _ = await historyShown(window, count: 1)
    let view = window.textView
    view.insertText(String(repeating: "Another line.\n", count: 600), replacementRange: NSRange(location: 0, length: 0))
    await tests.settle(0.5)
    let entry = try entryView(window, .edit)
    #expect(!entry.revertButton.isEnabled && !entry.changedNote.isHidden)
    #expect(!window.showHistoryEntry(entry.entry) && !entry.gone.isHidden)
    // moved back near its line: found again
    view.undoManager?.undo()
    await tests.settle(0.5)
    #expect(entry.revertButton.isEnabled)
    #expect(window.showHistoryEntry(entry.entry))
  }

  @Test func aReplaceAllOverManyPlacesKeepsASmallEntryWithoutRevert() async throws {
    // 1,000 places in about 1 MB: the entry stays a few KB, kept without anchors, and so without Revert
    let line = "The colour of the sea is grey, " + String(repeating: "and the sky is wide. ", count: 48) + "\n"
    let (window, _) = await tests.open(String(repeating: line, count: 1000))
    defer { tests.finish(window) }
    #expect((window.textView.string as NSString).length > 1_000_000)
    let start = ProcessInfo.processInfo.systemUptime
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "colour", "new_text": "color", "replace_all": true]))
    let took = ProcessInfo.processInfo.systemUptime - start
    let found = await entries(window)
    let entry = try #require(found.first)
    #expect(found.count == 1 && entry.replacements == 1000)
    #expect(entry.anchors == nil)
    #expect(try JSONEncoder().encode(entry).count < 4096)
    #expect(HistoryRevert.plan(entry, in: window.textView.string as NSString, lines: LineIndex(window.textView.string as NSString)) == nil)
    #expect(took < 5, "edit_document over 1,000 places took \(took) s")
    _ = await historyShown(window, count: 1)
    #expect(try !entryView(window, .edit).revertButton.isEnabled)
  }

  @Test func anchorsAreWorkedOutWithoutCopyingTheTextAndAsBefore() {
    // places close together, at the very start and end, next to letters made of two units
    let old = "ab teh teh, tehX 😀teh😀 and teh" as NSString
    var places: [NSRange] = []
    var from = 0
    while case let hit = old.range(of: "teh", options: .literal, range: NSRange(location: from, length: old.length - from)), hit.location != NSNotFound {
      places.append(hit); from = NSMaxRange(hit)
    }
    let changes = places.map { (range: $0, text: "the") }
    // what the text is after all of them, and the anchors read off it
    let after = NSMutableString(string: old as String)
    for change in changes.reversed() { after.replaceCharacters(in: change.range, with: change.text) }
    var shift = 0, expected: [HistoryAnchor] = []
    for change in changes {
      let at = change.range.location + shift
      expected.append(HistoryAnchor(before: HistoryRevert.suffix(of: after, before: at), after: HistoryRevert.prefix(of: after, from: at + 3)))
      shift += 3 - change.range.length
    }
    #expect(HistoryRevert.anchors(for: changes, in: old) == expected)
    // and fast over many: 100,000 places in about 5 MB, as a replace_all of a common word leaves
    let long = String(repeating: "colour " + String(repeating: "x", count: 45) + "\n", count: 100_000) as NSString
    var many: [(range: NSRange, text: String)] = []
    from = 0
    while case let hit = long.range(of: "colour", options: .literal, range: NSRange(location: from, length: long.length - from)), hit.location != NSNotFound {
      many.append((hit, "color")); from = NSMaxRange(hit)
    }
    let start = ProcessInfo.processInfo.systemUptime
    let anchors = HistoryRevert.anchors(for: many, in: long)
    let took = ProcessInfo.processInfo.systemUptime - start
    #expect(anchors.count == 100_000 && anchors[5] == HistoryAnchor(before: String(repeating: "x", count: 23) + "\n", after: " " + String(repeating: "x", count: 23)))
    #expect(took < 1, "100,000 anchors took \(took) s")
  }

  @Test func theLineOfAPlaceIsCountedAsTheAgentToolsCountIt() {
    // LF, CR LF, a CR alone, a line separator, and a CR LF split over the index's 65,536-unit chunks
    let head = String(repeating: "a", count: 65_535) + "\r\n"
    let text = (head + "one\ntwo\r\nthree\rfour\u{2028}five\n\nsix") as NSString
    let index = LineIndex(text)
    let places = Array(stride(from: 0, through: text.length, by: 1)).filter { $0 < 10 || $0 > 65_500 }
    let expected = DocumentWindowController.lines(of: places, in: text)
    #expect(places.map { index.line(of: $0) } == expected)
    #expect(index.start(ofLine: 2) == 65_537 && index.start(ofLine: 1) == 0)
  }

  // MARK: the owner's hand test: a card's whole text, and edits found wherever they are

  /// The card of the newest entry, laid out in the sidebar as on screen: the height its words need, and the height
  /// they have.
  func laidOut(_ window: DocumentWindowController) throws -> (view: HistoryEntryView, needed: CGFloat, has: CGFloat) {
    let view = try #require(window.review.history.views.first)
    window.window.contentView?.layoutSubtreeIfNeeded()
    let width = view.change.frame.width
    #expect(width > 100)
    let needed = view.change.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 100_000)).height
    return (view, needed, view.change.frame.height)
  }

  /// An agent's edit, then each of: the card shows all of its old and new text, a click selects it, Revert is on and
  /// puts the old text back, and ⌘Z brings the edit back.
  func editShownFoundAndReverted(_ start: String, old: String, new: String) async throws {
    let (window, _) = await tests.open(start)
    defer { tests.finish(window) }
    window.showHistoryView()
    await tests.settle(0.2)
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": old, "new_text": new]))
    #expect(await waitForWindow(window, count: 1))
    await tests.settle(0.2)
    let (card, needed, has) = try laidOut(window)
    let shown = card.change.attributedStringValue.string
    #expect(shown == CodeBackgroundLayoutManagerShown.oneLine(old) + " " + CodeBackgroundLayoutManagerShown.oneLine(new), "the card shows: \(shown)")
    #expect(has + 0.5 >= needed, "the card's words need \(needed) pt and have \(has) pt")
    // no number of lines it is cut at, however narrow the sidebar is
    #expect(card.change.maximumNumberOfLines == 0)
    let view = window.textView
    let edited = start.replacingOccurrences(of: old, with: new)
    #expect(view.string == edited)
    // a click selects the agent's text
    #expect(window.showHistoryEntry(card.entry))
    #expect(card.gone.isHidden)
    #expect(view.selectedRange() == (edited as NSString).range(of: new))
    // Revert is on and puts the old text back, as one undo step
    #expect(card.revertButton.isEnabled && card.changedNote.isHidden)
    card.revertButton.performClick(nil)
    #expect(view.string == start)
    #expect(window.window.firstResponder === view)
    #expect(tests.undoFromKeys(window, "undo:"))
    #expect(view.string == edited)
  }

  static let goalLines = (1...19).map { "Line \($0) of the plan, as it was written before." }.joined(separator: "\n")
    + "\n\n## Goal\n\n"

  @Test func aTwoLineEditShowsAllItsTextAndIsFoundAndReverted() async throws {
    let old = "Every real session is reviewed without anyone flagging it, soon after the work, and the\nmemory and skills are tidied by a review of their own."
    let new = "Every real session is reviewed soon after the work, without anyone flagging it, and a\nseparate review tidies the memory and skills."
    let start = Self.goalLines + old + "\n\n## Done when\n\n1. A session of 10 user turns is reviewed after its tenth turn ends.\n"
    #expect(DocumentWindowController.lines(of: [(start as NSString).range(of: old).location], in: start as NSString) == [23])
    try await editShownFoundAndReverted(start, old: old, new: new)
  }

  @Test func aOneLineEditIsFoundAndReverted() async throws {
    try await editShownFoundAndReverted(Self.goalLines + "Keep the plan short.\n\n## Done when\n", old: "Keep the plan short.", new: "Keep the plan short and plain.")
  }

  @Test func anEditAtTheVeryStartOfTheDocumentIsFoundAndReverted() async throws {
    try await editShownFoundAndReverted("Draft title\n\nThe text under it.\n", old: "Draft title", new: "# The title")
  }

  @Test func anEditAtTheVeryEndOfTheDocumentIsFoundAndReverted() async throws {
    try await editShownFoundAndReverted("# Notes\n\nThe last words", old: "last words", new: "very last words, with no line break after them")
  }

  @Test func noLongerInTheDocumentGoesOnceTheTextIsBack() async throws {
    // ⌘Z takes the agent's text away, a click says it is gone, redo brings it back: the entry says so again
    let (window, _) = await tests.open()
    defer { tests.finish(window) }
    window.showHistoryView()
    await tests.settle(0.2)
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "is easy to trust", "new_text": "earns trust"]))
    #expect(await waitForWindow(window, count: 1))
    await tests.settle(0.2)
    let card = try #require(window.review.history.views.first)
    window.window.makeFirstResponder(window.textView)
    #expect(tests.undoFromKeys(window, "undo:"))
    await tests.settle(0.5)
    #expect(!window.showHistoryEntry(card.entry) && !card.gone.isHidden && !card.revertButton.isEnabled)
    window.window.makeFirstResponder(window.textView)
    #expect(tests.undoFromKeys(window, "redo:"))
    await tests.settle(0.5)
    let now = try #require(window.review.history.views.first)
    #expect(now.gone.isHidden && now.revertButton.isEnabled)
    #expect(!window.history.gone.contains(card.entry.id))
  }

  @Test func anEditInTheNextParagraphLeavesTheOneBeforeItsRevert() async throws {
    // the text around an edit is kept to its own paragraph: a later edit of the paragraph next to it is not a change of it
    let (window, _) = await tests.open("# Notes\n\nThe first paragraph ends here.\n\nThe second one starts here and goes on.\n")
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "The second one starts", "new_text": "The second paragraph starts"]))
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": "ends here.", "new_text": "ends right here."]))
    let views = await historyShown(window, count: 2).views
    try #require(views.count == 2)
    let older = views[1]
    #expect(older.entry.newText == "The second paragraph starts")
    #expect(older.revertButton.isEnabled && older.changedNote.isHidden)
    older.revertButton.performClick(nil)
    #expect(window.textView.string == "# Notes\n\nThe first paragraph ends right here.\n\nThe second one starts here and goes on.\n")
  }

  @Test func aLongChangeShowsShowMoreForTheRestOfIt() async throws {
    let old = String(repeating: "An old sentence of the long paragraph. ", count: 20)
    let new = String(repeating: "A new sentence of the long paragraph. ", count: 20)
    let (window, _) = await tests.open("# Notes\n\n" + old + "\n")
    defer { tests.finish(window) }
    ok(await tests.ask("edit_document", ["document": window.agentID, "old_text": old, "new_text": new]))
    _ = await historyShown(window, count: 1)
    var (card, needed, has) = try laidOut(window)
    // shortened, and says so with Show more
    #expect(!card.showButton.isHidden && card.showButton.title == "Show more")
    #expect(card.change.attributedStringValue.string.contains("…"))
    #expect(has + 0.5 >= needed)
    card.showButton.performClick(nil)
    (card, needed, has) = try laidOut(window)
    #expect(card.showButton.title == "Show less")
    #expect(card.change.attributedStringValue.string == old + " " + new)
    #expect(has + 0.5 >= needed, "the card's words need \(needed) pt and have \(has) pt")
    card.showButton.performClick(nil)
    #expect(card.showButton.title == "Show more")
  }
}
