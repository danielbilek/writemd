import AppKit
import Foundation
import Testing
@testable import WriteMDKit
import WriteMDEditor

/// An agent's suggestions: proposed with suggest_edit, shown in the text and in the sidebar's Review view, and accepted or
/// dismissed by the person. From the agent's side (the socket, as AgentTests talks to it) and from the person's (the
/// cards, the popover, the keys, undo). Windows are never put on screen.
@MainActor struct SuggestionsTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let socket: String
  let connection: AgentConnection

  static let essay = "# The case for small tools\n\nA tool that does one thing well is easy to trust. You learn it once, and it stays out of your way.\n\n"
    + "Big tools ask for a plan before you start. Small ones let you start, and the plan comes later.\n"

  init() throws {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID().uuidString.prefix(8))")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    try store.mutate(.correctionsEnabled(false))
    app = WriteMDApp(store: store)
    socket = AgentSocket.path(in: folder)
    try store.mutate(.agentAccess(true))
    app.applyAgentAccess(socketPath: socket)
    connection = AgentConnection(path: socket)
  }

  func finish(_ windows: DocumentWindowController...) {
    for window in windows {
      #expect(!window.window.isVisible, "a window was put on screen")
      window.window.close()
    }
    try? store.mutate(.agentAccess(false))
    app.applyAgentAccess(socketPath: socket)
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  /// A request sent from another thread, as an agent's is, under the agent's name.
  func ask(_ tool: String, _ arguments: [String: Any] = [:], agent: String = "Claude") async -> [String: Any]? {
    let request = try! #require(MCPServer.request(tool: tool, arguments: arguments, agent: agent))
    let box = AgentTests.Box()
    let connection = connection
    Thread.detachNewThread { box.set(connection.send(request)) }
    for _ in 0..<400 where !box.done { await settle(0.01) }
    return box.value.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
  }

  /// suggest_edit, and the ids it made.
  @discardableResult
  func suggest(_ old: String, _ new: String, note: String = "", all: Bool = false, agent: String = "Claude", in document: String? = nil) async -> [String] {
    var arguments: [String: Any] = ["old_text": old, "new_text": new, "note": note, "replace_all": all]
    if let document { arguments["document"] = document }
    let answer = await ask("suggest_edit", arguments, agent: agent)
    #expect(answer?["ok"] as? Bool == true, "suggest_edit was refused: \(answer?["error"] as? String ?? "no answer")")
    return (answer?["result"] as? [String: Any])?["ids"] as? [String] ?? []
  }

  func states(_ window: DocumentWindowController) async -> [String: String] {
    let listed = await ask("list_suggestions", ["document": window.agentID])
    let items = listed?["result"] as? [[String: Any]] ?? []
    return Dictionary(uniqueKeysWithValues: items.compactMap { item in (item["id"] as? String).map { ($0, item["state"] as? String ?? "") } })
  }

  /// A window with `text` in a saved file.
  func open(_ text: String = Self.essay) async -> (DocumentWindowController, URL) {
    let window = app.newWindow(visibly: false)
    window.window.setContentSize(NSSize(width: 1100, height: 700))
    let file = folder.appendingPathComponent("essay-\(UUID().uuidString.prefix(4)).md")
    try? text.write(to: file, atomically: true, encoding: .utf8)
    window.open(path: file.path)
    await settle(0.2)
    return (window, file)
  }

  /// How many pixels of the text on screen are red, and green: leaning that way, as the muted colours of the marks do.
  func inkColours(_ window: DocumentWindowController) -> (red: Int, green: Int) {
    let view = window.textView
    window.window.contentView?.layoutSubtreeIfNeeded()
    if let layout = view.layoutManager, let container = view.textContainer { layout.ensureLayout(for: container) }
    let rect = view.visibleRect
    guard rect.width > 0, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return (0, 0) }
    view.cacheDisplay(in: rect, to: rep)
    var red = 0, green = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 1) {
      for x in stride(from: 0, to: rep.pixelsWide, by: 1) {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
        if c.redComponent > c.greenComponent + 0.25, c.redComponent > c.blueComponent + 0.25 { red += 1 }
        if c.greenComponent > c.redComponent + 0.1, c.greenComponent > c.blueComponent + 0.05 { green += 1 }
      }
    }
    return (red, green)
  }

  func key(_ window: DocumentWindowController, _ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                     windowNumber: window.window.windowNumber, context: nil, characters: characters,
                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
  }
  func commandReturn(_ window: DocumentWindowController) -> NSEvent { key(window, "\r", 36, [.command]) }
  func backspace(_ window: DocumentWindowController) -> NSEvent { key(window, "\u{7F}", 51) }

  // MARK: the agent's side

  @Test func aSuggestionChangesNeitherTheTextNorTheFileAndShowsInTheText() async throws {
    let (window, file) = await open()
    defer { finish(window) }
    let words = window.statusBar.wordCount
    let before = inkColours(window)

    let ids = await suggest("is easy to trust", "earns trust", note: "Tighter opening.")
    #expect(ids.count == 1)
    // nothing of the text changed: not the editor's, not the file's, not the count, and nothing to save
    #expect(window.textView.string == Self.essay)
    #expect(!window.isDirty)
    await settle(1.4)
    #expect(try String(contentsOf: file, encoding: .utf8) == Self.essay)
    #expect(window.statusBar.wordCount == words)
    // shown: marks in the text at the old text, with the new text beside it, and a count in the status bar
    let marks = window.textView.suggestionMarks
    #expect(marks.count == 1)
    #expect(marks.first?.range == (Self.essay as NSString).range(of: "is easy to trust"))
    #expect(marks.first?.insert == "earns trust")
    #expect(window.statusBar.shownSuggestions == "● 1 suggestion")
    let after = inkColours(window)
    #expect(after.red > before.red + 30, "no red old text: \(before) then \(after)")
    #expect(after.green > before.green + 30, "no green new text: \(before) then \(after)")
    // the green text has room: what follows the old text moved right, by more than the new text's own width
    let layout = try #require(window.textView.layoutManager)
    let dot = (Self.essay as NSString).range(of: "trust. You").location + 5
    let dotX = layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: dot)).x
    let fontAtDot = try #require(window.textView.textStorage?.attribute(.font, at: dot, effectiveRange: nil) as? NSFont)
    let plainX = layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: dot - 1)).x
      + ("t" as NSString).size(withAttributes: [.font: fontAtDot]).width
    #expect(dotX - plainX > ("earns trust" as NSString).size(withAttributes: [.font: fontAtDot]).width)

    // refused as edit_document refuses
    let missing = await ask("suggest_edit", ["old_text": "zebra", "new_text": "x"])
    #expect((missing?["error"] as? String)?.contains("not in the document") == true)
    let twice = await ask("suggest_edit", ["old_text": "tools", "new_text": "kit"])
    #expect((twice?["error"] as? String)?.contains("2 times") == true)
    let same = await ask("suggest_edit", ["old_text": "plan", "new_text": "plan"])
    #expect(same?["ok"] as? Bool == false)
    #expect(window.suggestions.items.count == 1)
  }

  @Test func listSuggestionsTellsTheAgentWhatBecameOfEach() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let a = await suggest("is easy to trust", "earns trust", note: "Tighter.")
    let b = await suggest("Big tools", "Suites like Word")
    let c = await suggest("the plan comes later", "the plan follows")
    #expect(await states(window) == [a[0]: "pending", b[0]: "pending", c[0]: "pending"])
    let listed = try #require((await ask("list_suggestions"))?["result"] as? [[String: Any]])
    #expect(listed.first?["old_text"] as? String == "is easy to trust")
    #expect(listed.first?["new_text"] as? String == "earns trust")
    #expect(listed.first?["note"] as? String == "Tighter.")
    #expect(listed.first?["agent"] as? String == "Claude")
    #expect(listed.map { $0["line"] as? Int } == [3, 5, 5])

    window.acceptSuggestion(a[0])
    window.dismissSuggestion(b[0])
    // the person types inside the third one's text
    let view = window.textView
    view.insertText("really ", replacementRange: NSRange(location: (view.string as NSString).range(of: "comes later").location, length: 0))
    await settle(0.1)
    #expect(await states(window) == [a[0]: "accepted", b[0]: "dismissed", c[0]: "outdated"])

    // the agent takes back what is still open; what the person decided stays
    let withdrawn = await ask("withdraw_suggestion", ["id": c[0]])
    #expect(withdrawn?["ok"] as? Bool == true)
    #expect(await states(window) == [a[0]: "accepted", b[0]: "dismissed"])
    #expect((await ask("withdraw_suggestion", ["id": a[0]]))?["ok"] as? Bool == false)
    #expect(((await ask("withdraw_suggestion", ["id": "s0"]))?["error"] as? String)?.contains("list_suggestions") == true)
  }

  @Test func theAgentsNameComesFromWhatItSaidWhenItConnected() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let client = MCPClient()
    #expect(client.name == "Agent")
    _ = MCPServer.respond(to: ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                               "params": ["protocolVersion": "2025-06-18", "clientInfo": ["name": "claude-code", "version": "2.1"]]],
                          version: "1", client: client) { _, _ in nil }
    #expect(client.name == "claude-code")
    // the tools list has the three new ones, each saying when to use it
    let listed = MCPServer.respond(to: ["jsonrpc": "2.0", "id": 2, "method": "tools/list"], version: "1", client: client) { _, _ in nil }
    let tools = (listed?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
    let suggestTool = try #require(tools.first { $0["name"] as? String == "suggest_edit" })
    #expect((suggestTool["description"] as? String)?.contains("review") == true)
    #expect(((tools.first { $0["name"] as? String == "edit_document" })?["description"] as? String)?.contains("suggest_edit") == true)
    #expect(tools.contains { $0["name"] as? String == "list_suggestions" } && tools.contains { $0["name"] as? String == "withdraw_suggestion" })

    await suggest("Big tools", "Suites like Word", agent: client.name)
    #expect(window.suggestions.items.first?.agent == "claude-code")
    window.showReview()
    #expect(window.review.cards.first?.who.stringValue.hasPrefix("claude-code · ") == true)
    #expect(window.review.header.stringValue == "1 suggestion from claude-code")
    // one that gave no name
    let silent = MCPClient()
    _ = MCPServer.respond(to: ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:] as [String: Any]], version: "1", client: silent) { _, _ in nil }
    await suggest("the plan comes later", "the plan follows", agent: silent.name)
    #expect(window.suggestions.items.last?.agent == "Agent")
    #expect(window.review.header.stringValue == "2 suggestions from 2 agents")
  }

  @Test func aSecondSuggestionOverTheSameTextIsRefused() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let first = await suggest("is easy to trust", "earns trust")
    let over = await ask("suggest_edit", ["old_text": "easy", "new_text": "simple"])
    #expect(over?["ok"] as? Bool == false)
    let said = over?["error"] as? String ?? ""
    #expect(said.contains(first[0]) && said.contains("withdraw_suggestion"))
    // next to it is not over it
    await suggest("A tool", "Any tool")
    #expect(window.suggestions.pending.count == 2)
    // once the first is withdrawn, the place is free
    _ = await ask("withdraw_suggestion", ["id": first[0]])
    await suggest("easy", "simple")
    #expect(window.suggestions.pending.count == 2)
  }

  // MARK: the person's side

  @Test func acceptMakesTheChangeOnceAsOneUndoStepAndUndoBringsTheSuggestionBack() async throws {
    let (window, file) = await open()
    defer { finish(window) }
    let view = window.textView
    let ids = await suggest("is easy to trust", "earns trust")
    window.acceptSuggestion(ids[0])
    let accepted = Self.essay.replacingOccurrences(of: "is easy to trust", with: "earns trust")
    #expect(view.string == accepted)
    #expect(view.string.components(separatedBy: "earns trust").count == 2)   // once
    #expect(view.suggestionMarks.isEmpty)
    #expect(window.statusBar.shownSuggestions == nil)
    // saved as typing is: a second after
    await settle(1.4)
    #expect(try String(contentsOf: file, encoding: .utf8) == accepted)

    // one undo: the text as it was, and the suggestion waiting again, marks and all
    view.undo(nil)
    #expect(view.string == Self.essay)
    #expect(window.suggestions.item(ids[0])?.state == .pending)
    #expect(view.suggestionMarks.map(\.range) == [(Self.essay as NSString).range(of: "is easy to trust")])
    #expect(window.statusBar.shownSuggestions == "● 1 suggestion")
    // redo makes it again, accepted; undo once more takes it back again
    view.redo(nil)
    #expect(view.string == accepted)
    #expect(window.suggestions.item(ids[0])?.state == .accepted)
    view.undo(nil)
    #expect(view.string == Self.essay)
    #expect(window.suggestions.item(ids[0])?.state == .pending)
    // and accepted after the undo, it is applied once, where it is
    window.acceptSuggestion(ids[0])
    #expect(view.string == accepted)
  }

  @Test func acceptAllIsOneUndoStepAndLeavesTheOutdatedOnes() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let view = window.textView
    await suggest("is easy to trust", "earns trust")
    await suggest("Big tools", "Suites like Word")
    await suggest("once", "one time")
    let stale = await suggest("the plan comes later", "the plan follows")
    view.insertText("so ", replacementRange: NSRange(location: (view.string as NSString).range(of: "plan comes").location, length: 0))
    let typed = view.string
    #expect(window.suggestions.item(stale[0])?.state == .outdated)

    window.acceptAllSuggestions()
    #expect(view.string == typed.replacingOccurrences(of: "is easy to trust", with: "earns trust")
      .replacingOccurrences(of: "Big tools", with: "Suites like Word").replacingOccurrences(of: "learn it once", with: "learn it one time"))
    #expect(window.suggestions.pending.isEmpty)
    #expect(window.suggestions.item(stale[0])?.state == .outdated)
    // one undo takes all three back, and they wait again
    view.undo(nil)
    #expect(view.string == typed)
    #expect(window.suggestions.pending.count == 3)
    #expect(view.suggestionMarks.count == 3)
  }

  @Test func dismissTakesTheMarksAwayAndLeavesTheText() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let ids = await suggest("is easy to trust", "earns trust")
    await suggest("Big tools", "Suites like Word")
    await suggest("once", "one time")
    window.dismissSuggestion(ids[0])
    #expect(window.textView.string == Self.essay)
    #expect(window.textView.suggestionMarks.count == 2)
    #expect(window.statusBar.shownSuggestions == "● 2 suggestions")
    window.dismissAllSuggestions()
    #expect(window.textView.string == Self.essay)
    #expect(window.textView.suggestionMarks.isEmpty)
    #expect(window.statusBar.shownSuggestions == nil)
    #expect(!window.isDirty)
    // nothing left to undo: dismissing was not a change of the text
    #expect(window.textView.undoManager?.canUndo == false)
  }

  @Test func typingBeforeASuggestionMovesItAndTypingInsideItMakesItOutdated() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let view = window.textView
    let trust = await suggest("is easy to trust", "earns trust")
    let big = await suggest("Big tools", "Suites like Word")
    // typed at the very start: both move with their text
    view.setSelectedRange(NSRange(location: 2, length: 0))
    view.insertText("Short: ", replacementRange: view.selectedRange())
    await settle(0.1)
    let text = view.string as NSString
    #expect(window.suggestions.item(trust[0])?.range == text.range(of: "is easy to trust"))
    #expect(view.suggestionMarks.first { $0.id == big[0] }?.range == text.range(of: "Big tools"))
    #expect(window.suggestions.pending.count == 2)
    // typed inside the second: outdated, its marks gone, its card greyed with Accept off
    view.insertText("very ", replacementRange: NSRange(location: text.range(of: "tools ask").location, length: 0))
    await settle(0.1)
    #expect(window.suggestions.item(big[0])?.state == .outdated)
    #expect(view.suggestionMarks.map(\.id) == [trust[0]])
    window.showReview()
    let card = try #require(window.review.cards.first { $0.item.id == big[0] })
    #expect(card.isOutdated && !card.accept.isEnabled && card.alphaValue < 1)
    #expect(card.place.stringValue == "outdated")
    // accepting it does nothing; the first is accepted where it is now
    let before = view.string
    window.acceptSuggestion(big[0])
    #expect(view.string == before)
    window.acceptSuggestion(trust[0])
    #expect(view.string == before.replacingOccurrences(of: "is easy to trust", with: "earns trust"))
    // dismissed, the outdated card goes
    window.dismissSuggestion(big[0])
    #expect(window.review.cards.isEmpty)
  }

  @Test func theSavedFileAndTheWordCountNeverHoldSuggestionText() async throws {
    let (window, file) = await open()
    defer { finish(window) }
    await suggest("is easy to trust", "earns trust forever and always", note: "Longer.")
    await suggest("Big tools", "Suites like Word")
    let view = window.textView
    view.insertText("New words here. ", replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
    window.save()
    await settle(0.3)
    let saved = try String(contentsOf: file, encoding: .utf8)
    #expect(saved == Self.essay + "New words here. ")
    #expect(!saved.contains("forever") && !saved.contains("Suites"))
    #expect(window.statusBar.wordCount == StatusBarView.wordCount(of: Self.essay + "New words here. "))
    let listed = (await ask("list_documents"))?["result"] as? [[String: Any]]
    #expect(listed?.first?["words"] as? Int == window.statusBar.wordCount)
    // the text the agent reads is the person's, without the suggestions
    let read = (await ask("read_document"))?["result"] as? [String: Any]
    #expect(read?["text"] as? String == saved)
  }

  @Test func suggestionsWorkWithVimOn() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    window.toggleVim()
    defer { window.toggleVim() }
    let view = window.textView
    #expect(view.hasVim)
    let ids = await suggest("is easy to trust", "earns trust")
    #expect(view.suggestionMarks.count == 1)
    #expect(inkColours(window).green > 30)
    // Vim's own keys move over the text, which has no suggestion text in it
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.keyDown(with: key(window, "j", 38))
    view.keyDown(with: key(window, "j", 38))
    view.keyDown(with: key(window, "$", 21, [.shift]))
    #expect(view.selectedRange().location == (Self.essay as NSString).range(of: "way.").location + 3)
    // accepted from the popover, then taken back with Vim's u
    window.select(ids[0], popover: true)
    let popover = try #require(window.suggestions.popover)
    popover.accept.performClick(nil)
    #expect(view.string == Self.essay.replacingOccurrences(of: "is easy to trust", with: "earns trust"))
    window.window.makeFirstResponder(view)
    view.keyDown(with: key(window, "u", 32))
    #expect(view.string == Self.essay)
    #expect(window.suggestions.item(ids[0])?.state == .pending)
  }

  @Test func theReviewViewHasACardForEachAndTheKeysDecide() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let view = window.textView
    let first = await suggest("is easy to trust", "earns trust", note: "Tighter opening.")
    let second = await suggest("Big tools", "Suites like Word", note: "Name them.")
    let third = await suggest("the plan comes later", "the plan follows")
    view.insertText("so ", replacementRange: NSRange(location: (view.string as NSString).range(of: "plan comes").location, length: 0))
    await settle(0.1)

    // the status bar's count, clicked: the sidebar on Review, the first card chosen
    window.window.contentView?.layoutSubtreeIfNeeded()
    let bar = window.statusBar
    #expect(bar.shownSuggestions == "● 3 suggestions")
    let label = try #require(bar.subviews.flatMap { $0.subviews }.first { ($0 as? NSTextField)?.stringValue == "● 3 suggestions" })
    let point = label.convert(NSPoint(x: label.bounds.midX, y: label.bounds.midY), to: nil)
    #expect(bar.hitTest(bar.superview!.convert(point, from: nil)) === bar)
    let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    bar.mouseDown(with: click)
    #expect(store.outlineShown && store.sidebarView == .review)
    #expect(window.isReviewVisible)
    let review = window.review
    #expect(review.header.stringValue == "3 suggestions from Claude")
    #expect(review.cards.map(\.item.id) == [first[0], second[0], third[0]])
    #expect(review.cards[0].note.stringValue == "Tighter opening.")
    #expect(review.cards[0].place.stringValue == "1 of 2")
    #expect(review.cards[2].place.stringValue == "outdated")
    // the change with a few words of its line around it
    #expect(review.cards[0].change.stringValue.contains("well is easy to trustearns trust. You"))
    #expect(review.selected == first[0] && review.cards[0].selected)
    #expect(review.hasKeys)
    // the card chosen shows its popover over the text, and the list keeps the keys
    #expect(window.suggestions.popover?.id == first[0])

    // ↓: the next card, the text at its place
    review.keyDown(with: key(window, String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!), 125, [.numericPad, .function]))
    #expect(review.selected == second[0])
    #expect(view.suggestionMarks.first { $0.id == second[0] }?.selected == true)
    #expect(window.suggestions.popover?.id == second[0])
    // ⌘↩ accepts it, and the next card is chosen: the outdated one, which ⌘↩ cannot accept
    #expect(review.performKeyEquivalent(with: commandReturn(window)))
    #expect(view.string.contains("Suites like Word ask"))
    #expect(review.selected == third[0])
    let text = view.string
    #expect(review.performKeyEquivalent(with: commandReturn(window)))
    #expect(view.string == text)
    // ⌫ dismisses it, and the card before it is chosen; a click on a card chooses it too
    review.keyDown(with: backspace(window))
    #expect(window.suggestions.item(third[0])?.state == .dismissed)
    #expect(review.selected == first[0])
    review.cards.first?.onClick?()
    #expect(review.selected == first[0] && review.hasKeys)
    review.keyDown(with: backspace(window))
    #expect(review.cards.isEmpty)
    #expect(!review.empty.isHidden)
    #expect(view.string == text)

    // Accept all and Dismiss all, from the header
    await suggest("once", "one time")
    await suggest("your way", "the way")
    review.acceptAll.performClick(nil)
    #expect(view.string.contains("one time") && view.string.contains("out of the way"))
    await suggest("Small ones", "Little ones")
    review.dismissAll.performClick(nil)
    #expect(!view.string.contains("Little ones"))
    #expect(review.cards.isEmpty)
  }

  @Test func thePopoverAcceptsDismissesAndGoesOnToTheNext() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let view = window.textView
    let first = await suggest("is easy to trust", "earns trust", note: "Tighter opening.")
    let second = await suggest("Big tools", "Suites like Word")
    let third = await suggest("once", "one time")
    // a click on the marks in the text: the editor names the suggestion there, the popover opens with the keys
    let place = (view.string as NSString).range(of: "easy").location
    #expect(view.suggestionID(at: place) == first[0])
    #expect(view.suggestionID(at: (view.string as NSString).range(of: "learn").location) == nil)
    view.onSuggestionClick?(first[0], .zero)
    let popover = try #require(window.suggestions.popover)
    #expect(popover.id == first[0] && popover.hasKeys)
    #expect(popover.title.stringValue == "Claude · Tighter opening.")
    #expect(popover.superview === window.window.contentView)
    #expect(!window.window.isVisible)
    // Next: the next in the text, which is "once", before "Big tools"
    popover.next.performClick(nil)
    #expect(window.suggestions.popover?.id == third[0])
    // ⌫: dismissed, and the popover goes on to the next
    window.suggestions.popover?.keyDown(with: backspace(window))
    #expect(window.suggestions.item(third[0])?.state == .dismissed)
    let onSecond = try #require(window.suggestions.popover)
    #expect(onSecond.id == second[0])
    // ⌘↩: accepted
    #expect(onSecond.performKeyEquivalent(with: commandReturn(window)))
    #expect(view.string.contains("Suites like Word"))
    // ⌥⌘] and ⌥⌘[ from the menu: back round to the first; Escape closes it and the keys go back to the text
    window.showNextSuggestion(forward: false)
    #expect(window.suggestions.popover?.id == first[0])
    window.suggestions.popover?.keyDown(with: key(window, "\u{1B}", 53))
    #expect(window.suggestions.popover == nil)
    #expect(window.window.firstResponder === view)
  }

  /// Edit > Undo goes to whatever has the keys, and down the chain from it: from the Review list and from the popover
  /// it must reach the text's own undo, not the window's.
  func undoFromKeys(_ window: DocumentWindowController, _ name: String) -> Bool {
    let item = NSMenuItem(title: name == "undo:" ? "Undo" : "Redo", action: Selector((name)), keyEquivalent: "")
    guard let responder = window.window.firstResponder,
          let target = Self.responder(for: name, from: responder),
          (target as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item) ?? true else { return false }
    return responder.tryToPerform(Selector((name)), with: item)
  }
  static func responder(for name: String, from start: NSResponder) -> NSResponder? {
    var at: NSResponder? = start
    while let current = at, !current.responds(to: Selector((name))) { at = current.nextResponder }
    return at
  }

  @Test func undoFromTheReviewListOrThePopoverTakesTheAcceptBack() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let view = window.textView
    let first = await suggest("is easy to trust", "earns trust")
    let second = await suggest("Big tools", "Suites like Word")
    await suggest("the plan comes later", "the plan follows")
    // Review with the keys: ⌘↩ accepts the card chosen, ⌘Z takes it back
    window.showReview()
    let review = window.review
    #expect(review.hasKeys && review.selected == first[0])
    #expect(review.performKeyEquivalent(with: commandReturn(window)))
    #expect(window.suggestions.item(first[0])?.state == .accepted)
    #expect(window.window.firstResponder === review)
    #expect(undoFromKeys(window, "undo:"))
    #expect(view.string == Self.essay)
    #expect(window.suggestions.item(first[0])?.state == .pending)
    #expect(undoFromKeys(window, "redo:"))
    #expect(window.suggestions.item(first[0])?.state == .accepted)
    #expect(undoFromKeys(window, "undo:"))
    #expect(window.suggestions.item(first[0])?.state == .pending)

    // the popover with the keys: ⌘↩ accepts, it goes on to the next and keeps the keys, ⌘Z takes it back
    window.select(second[0], popover: true)
    let popover = try #require(window.suggestions.popover)
    #expect(popover.hasKeys)
    #expect(popover.performKeyEquivalent(with: commandReturn(window)))
    #expect(window.suggestions.item(second[0])?.state == .accepted)
    #expect(window.suggestions.popover?.hasKeys == true)
    #expect(undoFromKeys(window, "undo:"))
    #expect(view.string == Self.essay)
    #expect(window.suggestions.item(second[0])?.state == .pending)
  }

  @Test func afterTheLastSuggestionIsDecidedInThePopoverTheKeysGoBackToTheText() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let view = window.textView
    let only = await suggest("is easy to trust", "earns trust")
    view.onSuggestionClick?(only[0], .zero)
    let popover = try #require(window.suggestions.popover)
    #expect(popover.hasKeys)
    #expect(popover.performKeyEquivalent(with: commandReturn(window)))
    #expect(window.suggestions.popover == nil)
    #expect(window.window.firstResponder === view)

    // the same with Dismiss, ⌫
    let again = await suggest("Big tools", "Suites like Word")
    view.onSuggestionClick?(again[0], .zero)
    window.suggestions.popover?.keyDown(with: backspace(window))
    #expect(window.suggestions.item(again[0])?.state == .dismissed)
    #expect(window.suggestions.popover == nil)
    #expect(window.window.firstResponder === view)
  }

  @Test func onlyAPlainBackspaceDismisses() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    let ids = await suggest("is easy to trust", "earns trust")
    window.showReview()
    window.review.keyDown(with: key(window, "\u{7F}", 51, [.command]))
    window.review.keyDown(with: key(window, "\u{7F}", 51, [.option]))
    #expect(window.suggestions.item(ids[0])?.state == .pending)
    window.select(ids[0], popover: true)
    window.suggestions.popover?.keyDown(with: key(window, "\u{7F}", 51, [.command]))
    #expect(window.suggestions.item(ids[0])?.state == .pending)
  }

  @Test func thePopoverStaysWithItsTextAsTheEditorScrolls() async throws {
    let long = Self.essay + String(repeating: "Another line of the essay, to scroll by.\n\n", count: 60)
    let (window, _) = await open(long)
    defer { finish(window) }
    let ids = await suggest("Big tools", "Suites like Word")
    window.select(ids[0], popover: true)
    let popover = try #require(window.suggestions.popover)
    let before = popover.frame
    let clip = try #require(window.textView.enclosingScrollView?.contentView)
    clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 120))
    window.textView.enclosingScrollView?.reflectScrolledClipView(clip)
    await settle(0.1)
    // the text went up 120 points, and the popover with it (the window counts up from its foot)
    #expect(abs(popover.frame.minY - before.minY - 120) < 1.5, "\(before) then \(popover.frame)")
    #expect(popover.frame.minX == before.minX)
    // closed with the window
    window.window.close()
    #expect(window.suggestions.popover == nil)
  }

  /// The rects of the lines a suggestion covers in the window's content view, the room for its new text counted.
  func coveredRects(_ window: DocumentWindowController, _ id: String) throws -> [NSRect] {
    let view = window.textView
    let layout = try #require(view.layoutManager), container = try #require(view.textContainer)
    let root = try #require(window.window.contentView)
    let item = try #require(window.suggestions.item(id))
    let glyphs = layout.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil)
    var rects: [NSRect] = []
    layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
      rects.append(root.convert(rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y), from: view))
    }
    return rects
  }

  @Test func thePopoverNeverCoversItsSuggestionWhereverItIsOnScreen() async throws {
    // a suggestion over three lines, with lines before and after it to scroll by
    let filler = String(repeating: "Another line of the essay, to scroll by.\n\n", count: 40)
    let old = "The weekly full pass reads every file again, checks every link, and rebuilds the index from nothing, "
      + "which takes most of an hour on a large folder and holds the laptop's fans at full speed while it runs."
    let (window, _) = await open("# Notes\n\n" + filler + old + "\n\n" + filler)
    defer { finish(window) }
    let ids = await suggest(old, "A nightly pass checks only what changed.")
    let clip = try #require(window.textView.enclosingScrollView?.contentView)
    let scroll = try #require(window.textView.enclosingScrollView)
    let root = try #require(window.window.contentView)
    let visible = root.convert(scroll.bounds, from: scroll)
    let layout = try #require(window.textView.layoutManager)
    let item = try #require(window.suggestions.item(ids[0]))
    let lines = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil),
                                    in: try #require(window.textView.textContainer))
    #expect(lines.height > 40, "the suggestion is not over several lines: \(lines)")
    // its lines at the top of the editor, in the middle, and at its foot: the popover under them, or over them when
    // there is no room under them, and never on them
    let top = lines.minY + window.textView.textContainerOrigin.y
    for offset in [top - 20, top - clip.bounds.height / 2, top + lines.height - clip.bounds.height + 30] {
      clip.scroll(to: NSPoint(x: 0, y: max(0, offset)))
      scroll.reflectScrolledClipView(clip)
      window.select(ids[0], popover: true)
      await settle(0.05)
      let popover = try #require(window.suggestions.popover)
      let covered = try coveredRects(window, ids[0])
      #expect(!covered.isEmpty)
      for rect in covered { #expect(!popover.frame.intersects(rect), "the popover \(popover.frame) covers \(rect) at \(offset)") }
      let all = covered.reduce(NSRect.null) { $0.union($1) }
      #expect(popover.frame.maxY <= all.minY || popover.frame.minY >= all.maxY)
      #expect(visible.contains(popover.frame) || popover.frame.minY >= all.maxY, "\(popover.frame) outside \(visible)")
    }
    // at the foot of the editor there is no room under it: over it
    let foot = try #require(window.suggestions.popover).frame
    let all = try coveredRects(window, ids[0]).reduce(NSRect.null) { $0.union($1) }
    #expect(foot.minY >= all.maxY, "not above at the foot: \(foot) and \(all)")
  }

  @Test func thePopoverGoesUnderTheLastLineOrOverTheFirst() {
    let visible = NSRect(x: 0, y: 0, width: 800, height: 600), size = NSSize(width: 260, height: 70)
    // room under: under the lines by the gap
    let lines = NSRect(x: 100, y: 300, width: 500, height: 60)
    let under = DocumentWindowController.suggestionPopoverFrame(size: size, around: lines, startX: 120, in: visible)
    #expect(under.maxY == lines.minY - 6 && under.minX == 120)
    // no room under: over them
    let low = NSRect(x: 100, y: 40, width: 500, height: 60)
    let over = DocumentWindowController.suggestionPopoverFrame(size: size, around: low, startX: 700, in: visible)
    #expect(over.minY == low.maxY + 6)
    #expect(over.maxX <= visible.maxX - 8)
    // no room either side: on the side with more, still off the lines
    let tall = NSRect(x: 0, y: 50, width: 800, height: 520)
    let squeezed = DocumentWindowController.suggestionPopoverFrame(size: size, around: tall, startX: 0, in: visible)
    #expect(!squeezed.intersects(tall))
  }

  /// The profile's paper look and a dark look, as the proof pictures have them.
  static var looks: [(String, Palette)] {
    [("paper", Palette(theme: MarketingShotsTests.paper(), resolvedTheme: .light)),
     ("dark", Palette(theme: MarketingShotsTests.ember(), resolvedTheme: .dark))]
  }
  /// How coloured a colour is: its strongest channel less its weakest, 0 for a grey.
  static func chroma(_ color: NSColor) -> CGFloat {
    guard let c = color.usingColorSpace(.sRGB) else { return 0 }
    return max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent)
  }

  @Test func theMarksAndButtonsAreQuietInEveryLook() throws {
    for (look, palette) in Self.looks {
      let colors = DocumentWindowController.suggestionColors(palette)
      // a faint tint behind the old and the new text
      #expect(colors.tint >= 0.07 && colors.tint <= 0.10, "\(look): tint \(colors.tint)")
      // a muted red and a muted green: still red and green, but mixed with the text colour, no more coloured than the
      // profile's links (the accent) and code
      for (name, color) in [("deleted", colors.deleted), ("inserted", colors.inserted)] {
        let c = try #require(color.usingColorSpace(.sRGB))
        if name == "deleted" { #expect(c.redComponent > c.greenComponent && c.redComponent > c.blueComponent, "\(look): \(name) not red") }
        else { #expect(c.greenComponent > c.redComponent && c.greenComponent > c.blueComponent, "\(look): \(name) not green") }
        let loudest = max(Self.chroma(palette.link), Self.chroma(palette.syntaxString), Self.chroma(palette.heading))
        #expect(Self.chroma(color) <= loudest, "\(look): \(name) \(Self.chroma(color)) louder than the links and code \(loudest)")
        #expect(Self.chroma(color) <= 0.5, "\(look): \(name) shouts, \(Self.chroma(color))")
      }
      // Accept is the accent, a soft fill and a quiet outline; Dismiss is neutral; neither is green
      let accept = ReviewButton("Accept", kind: .accept, target: nil, action: nil)
      let dismiss = ReviewButton("Dismiss", kind: .plain, target: nil, action: nil)
      accept.apply(palette); dismiss.apply(palette)
      let fill = try #require(accept.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) })
      #expect(fill.alphaComponent <= 0.16, "\(look): Accept's fill is not soft, alpha \(fill.alphaComponent)")
      let accent = try #require(palette.accent.usingColorSpace(.sRGB))
      #expect(abs(fill.redComponent - accent.redComponent) < 0.02 && abs(fill.greenComponent - accent.greenComponent) < 0.02,
              "\(look): Accept is not the accent")
      let ink = try #require(accept.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
      #expect(ink.usingColorSpace(.sRGB) == accent, "\(look): Accept's words are not the accent")
      let plain = try #require(dismiss.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) })
      #expect(plain.alphaComponent < 0.05, "\(look): Dismiss has a fill")
      let dismissInk = try #require(dismiss.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
      #expect(dismissInk == palette.textSecondary)
    }
  }

  @Test func theMenusHaveTheReviewAndItsKeys() throws {
    let menu = app.makeMenu()
    func item(_ menuTitle: String, _ title: String) -> NSMenuItem? {
      func all(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + all($0.submenu?.items ?? []) } }
      return all(menu.items.first { $0.submenu?.title == menuTitle }?.submenu?.items ?? []).first { $0.title == title }
    }
    let show = try #require(item("View", "Show Review"))
    #expect(show.keyEquivalent == "r" && show.keyEquivalentModifierMask == [.command, .control])
    let next = try #require(item("Edit", "Next Suggestion"))
    #expect(next.keyEquivalent == "]" && next.keyEquivalentModifierMask == [.command, .option])
    let previous = try #require(item("Edit", "Previous Suggestion"))
    #expect(previous.keyEquivalent == "[" && previous.keyEquivalentModifierMask == [.command, .option])
    // off while no window has suggestions
    #expect(!app.validateMenuItem(next))
    // the sidebar's switch has the fourth view, after Search
    #expect(SidebarViewKind.allCases.map(\.title) == ["Outline", "Files", "Search", "Review"])
  }

  @Test func closingAWindowWithSuggestionsDoesNotAsk() async throws {
    let (window, _) = await open()
    var asked = false
    window.askToSave = { _, _, answer in asked = true; answer(.cancel) }
    await suggest("is easy to trust", "earns trust")
    #expect(window.windowShouldClose(window.window))
    #expect(!asked)
    finish(window)
  }

  @Test func openingAnotherFileInTheWindowDropsTheSuggestions() async throws {
    let (window, _) = await open()
    defer { finish(window) }
    await suggest("is easy to trust", "earns trust")
    let other = folder.appendingPathComponent("other.md")
    try "# Other\n".write(to: other, atomically: true, encoding: .utf8)
    window.open(path: other.path)
    #expect(window.suggestions.items.isEmpty)
    #expect(window.textView.suggestionMarks.isEmpty)
    #expect(window.statusBar.shownSuggestions == nil)
  }
}
