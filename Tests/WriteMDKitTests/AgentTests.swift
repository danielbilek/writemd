import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// An agent's way in: the socket, the protocol spoken over it, and what the app answers. Windows are never put on screen.
@MainActor struct AgentTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp
  let socket: String

  init() {
    _ = NSApplication.shared
    // a short path: a socket's has room for 104 bytes
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString.prefix(8))")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    app = WriteMDApp(store: store)
    socket = AgentSocket.path(in: folder)
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  /// A request sent from another thread, as an agent's is, while this one keeps the app's main thread turning.
  func ask(_ tool: String, _ arguments: [String: Any] = [:], over connection: AgentConnection) async -> [String: Any]? {
    let request = try! JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments] as [String: Any])
    let box = Box()
    Thread.detachNewThread { box.set(connection.send(request)) }
    for _ in 0..<400 where !box.done { await settle(0.01) }
    return box.value.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
  }

  nonisolated final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private var finished = false
    func set(_ data: Data?) { lock.lock(); stored = data; finished = true; lock.unlock() }
    var done: Bool { lock.lock(); defer { lock.unlock() }; return finished }
    var value: Data? { lock.lock(); defer { lock.unlock() }; return stored }
  }

  @Test func agentsAreLetInOnlyWhileTheSettingIsOn() async throws {
    #expect(!store.settings.agentAccess)                       // off unless it is turned on
    app.applyAgentAccess(socketPath: socket)
    #expect(!FileManager.default.fileExists(atPath: socket))
    #expect(!AgentConnection(path: socket).connect())

    try store.mutate(.agentAccess(true))
    #expect(SettingsStore(fileURL: store.fileURL).settings.agentAccess)   // and it is kept
    app.applyAgentAccess(socketPath: socket)
    #expect(FileManager.default.fileExists(atPath: socket))
    // the person's own account and nobody else
    let mode = try FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int
    #expect(mode == 0o600)

    let window = app.newWindow(visibly: false)
    defer { window.window.close() }
    let connection = AgentConnection(path: socket)
    #expect(connection.connect())
    await settle(0.3)
    #expect(app.agentClients == 1)
    #expect(window.statusBar.agentConnected)                    // the status bar says an agent is there

    try store.mutate(.agentAccess(false))
    app.applyAgentAccess(socketPath: socket)
    await settle(0.3)
    #expect(!FileManager.default.fileExists(atPath: socket))
    #expect(app.agentClients == 0)
    #expect(!window.statusBar.agentConnected)
    #expect(await ask("list_documents", over: connection) == nil)   // the one that was in is out
  }

  @Test func anAgentListsAndReadsWhatIsOpen() async throws {
    try store.mutate(.agentAccess(true))
    app.applyAgentAccess(socketPath: socket)
    defer { try? store.mutate(.agentAccess(false)); app.applyAgentAccess(socketPath: socket) }
    let first = app.newWindow(visibly: false), second = app.newWindow(visibly: false)
    defer { first.window.close(); second.window.close() }
    let file = folder.appendingPathComponent("note.md")
    try "# Title\n\nSecond line here.\n".write(to: file, atomically: true, encoding: .utf8)
    first.open(path: file.path)
    second.textView.insertText("unsaved words", replacementRange: NSRange(location: 0, length: 0))
    first.textView.setSelectedRange(NSRange(location: 16, length: 4))   // "line"
    await settle(0.2)

    let connection = AgentConnection(path: socket)
    let listed = try #require(await ask("list_documents", over: connection))
    #expect(listed["ok"] as? Bool == true)
    let documents = try #require(listed["result"] as? [[String: Any]])
    #expect(documents.count == 2)
    #expect(documents[0]["id"] as? String == first.agentID)
    #expect(documents[0]["name"] as? String == "note.md")
    #expect(documents[0]["path"] as? String == file.path)
    #expect(documents[0]["unsaved"] as? Bool == false)
    #expect(documents[0]["words"] as? Int == 5)
    #expect(documents[1]["path"] is NSNull)
    #expect(documents[1]["unsaved"] as? Bool == true)

    let read = try #require(await ask("read_document", ["document": first.agentID], over: connection))
    let document = try #require(read["result"] as? [String: Any])
    #expect(document["text"] as? String == "# Title\n\nSecond line here.\n")
    let selection = try #require(document["selection"] as? [String: Any])
    #expect(selection["start"] as? Int == 16 && selection["end"] as? Int == 20)
    #expect(selection["text"] as? String == "line")
    #expect(document["cursor"] as? [String: Int] == ["line": 3, "column": 8])

    // the editor's text, not the file's: what is typed and not yet saved is read
    let unsaved = try #require(await ask("read_document", ["document": second.agentID], over: connection))
    #expect((unsaved["result"] as? [String: Any])?["text"] as? String == "unsaved words")
    // with no id, the document in front
    let front = try #require(await ask("read_document", over: connection))
    #expect(front["ok"] as? Bool == true)

    let missing = try #require(await ask("read_document", ["document": "nope"], over: connection))
    #expect(missing["ok"] as? Bool == false)
    #expect((missing["error"] as? String)?.contains("list_documents") == true)
    let unknown = try #require(await ask("delete_everything", over: connection))
    #expect(unknown["ok"] as? Bool == false)
  }

  @Test func anAgentChangesTheTextAndThePersonCanTakeItBack() async throws {
    try store.mutate(.agentAccess(true))
    app.applyAgentAccess(socketPath: socket)
    defer { try? store.mutate(.agentAccess(false)); app.applyAgentAccess(socketPath: socket) }
    let window = app.newWindow(visibly: false)
    defer { window.window.close() }
    let file = folder.appendingPathComponent("draft.md")
    try "# Draft\n\nThe cat sat. The cat slept.\n\nEnd 😀 here.\n".write(to: file, atomically: true, encoding: .utf8)
    window.open(path: file.path)
    let view = window.textView
    view.setSelectedRange((view.string as NSString).range(of: "End"))   // the person has "End" selected
    await settle(0.1)
    let connection = AgentConnection(path: socket)

    // a piece that is there once
    let one = try #require(await ask("edit_document", ["old_text": "# Draft", "new_text": "# A finished draft"], over: connection))
    #expect(one["ok"] as? Bool == true)
    #expect((one["result"] as? [String: Any])?["replacements"] as? Int == 1)
    #expect(view.string.hasPrefix("# A finished draft\n"))
    // the selection is still on the word it was on, which has moved
    #expect((view.string as NSString).substring(with: view.selectedRange()) == "End")
    #expect(window.isDirty)
    await settle(0.2)
    #expect(window.headerTitle.isEdited || !window.isDirty)   // the window knows, as after typing

    // a piece that is there twice: refused, then done with replace_all, and one undo takes all of it back
    let twice = try #require(await ask("edit_document", ["old_text": "The cat", "new_text": "A dog"], over: connection))
    #expect(twice["ok"] as? Bool == false)
    #expect((twice["error"] as? String)?.contains("2 times") == true)
    let before = view.string
    let all = try #require(await ask("edit_document", ["old_text": "The cat", "new_text": "A dog", "replace_all": true], over: connection))
    #expect((all["result"] as? [String: Any])?["replacements"] as? Int == 2)
    #expect(view.string.contains("A dog sat. A dog slept."))
    view.undo(nil)
    #expect(view.string == before)

    // a piece that is not there, and nothing to change
    let none = try #require(await ask("edit_document", ["old_text": "zebra", "new_text": "x"], over: connection))
    #expect((none["error"] as? String)?.contains("not in the document") == true)
    let same = try #require(await ask("edit_document", ["old_text": "sat", "new_text": "sat"], over: connection))
    #expect(same["ok"] as? Bool == false)
    #expect(view.string == before)

    // the whole text: only what differs is replaced, and a letter of two units is not cut through
    let whole = before.replacingOccurrences(of: "😀", with: "😎")
    let written = try #require(await ask("write_document", ["text": whole], over: connection))
    #expect((written["result"] as? [String: Any])?["changed"] as? Bool == true)
    #expect(view.string == whole)
    view.undo(nil)
    #expect(view.string == before)
    // and the first change of all is a step of its own, still there to take back
    view.undo(nil)
    #expect(view.string.hasPrefix("# Draft\n"))
    view.redo(nil)
    #expect(view.string == before)
    let unchanged = try #require(await ask("write_document", ["text": before], over: connection))
    #expect((unchanged["result"] as? [String: Any])?["changed"] as? Bool == false)
    let emptied = try #require(await ask("write_document", ["text": ""], over: connection))
    #expect(emptied["ok"] as? Bool == true)
    #expect(view.string.isEmpty)

    // with Vim on, in normal mode: the change goes in, and Vim's own undo takes it back
    _ = await ask("write_document", ["text": "alpha beta gamma\n"], over: connection)
    window.toggleVim()
    view.setSelectedRange(NSRange(location: 11, length: 0))   // on "gamma"
    let vim = try #require(await ask("edit_document", ["old_text": "alpha", "new_text": "a"], over: connection))
    #expect(vim["ok"] as? Bool == true)
    #expect(view.string == "a beta gamma\n")
    #expect(view.selectedRange().location == 7)               // still on "gamma"
    view.undo(nil)
    #expect(view.string == "alpha beta gamma\n")
    window.toggleVim()

    // the whole text rewritten with changes above and below the caret: the caret stays on its line and column
    _ = await ask("write_document", ["text": "one cat\ntwo cats\nthree cat\n"], over: connection)
    view.setSelectedRange(NSRange(location: 12, length: 0))   // line 2, column 5: before "cats"
    _ = await ask("write_document", ["text": "one dog\ntwo cats\nthree dog\n"], over: connection)
    #expect(view.string == "one dog\ntwo cats\nthree dog\n")
    #expect(view.selectedRange() == NSRange(location: 12, length: 0))
    #expect(AgentTools.location(line: 1, column: 1, in: "ab\ncd") == 0)
    #expect(AgentTools.location(line: 2, column: 2, in: "ab\ncd") == 4)
    #expect(AgentTools.location(line: 1, column: 9, in: "ab\ncd") == 2)    // a shorter line: its end
    #expect(AgentTools.location(line: 7, column: 1, in: "ab\ncd") == 5)    // fewer lines: the text's end

    // the file is the app's to save, a second after the change, as after typing
    _ = await ask("write_document", ["text": "saved by itself\n"], over: connection)
    await settle(1.4)
    #expect(try String(contentsOf: file, encoding: .utf8) == "saved by itself\n")
  }

  @Test func anAgentMakesAProfileLooksAtItAndImprovesIt() async throws {
    try store.mutate(.agentAccess(true))
    app.applyAgentAccess(socketPath: socket)
    defer { try? store.mutate(.agentAccess(false)); app.applyAgentAccess(socketPath: socket) }
    let window = app.newWindow(visibly: false)
    defer { window.window.close() }
    window.textView.insertText("# A heading\n\nSome text with a [link](https://a.example).\n", replacementRange: NSRange(location: 0, length: 0))
    await settle(0.2)
    let connection = AgentConnection(path: socket)
    func result(_ answer: [String: Any]?) -> [String: Any]? { answer?["result"] as? [String: Any] }

    // what there is to begin with
    let listed = try #require(await ask("list_profiles", over: connection))
    #expect((listed["result"] as? [[String: Any]])?.map { $0["name"] as? String } == ["Default"])
    let fonts = try #require(result(await ask("list_fonts", over: connection)))
    #expect((fonts["presets"] as? [String])?.contains("serif") == true)
    #expect(((fonts["installed"] as? [String])?.count ?? 0) > 10)

    // a picture to put behind the text
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let picture = folder.appendingPathComponent("sky.png")
    try rep.representation(using: .png, properties: [:])!.write(to: picture)

    // what is wrong with what is given is said, all of it, and nothing is made
    let wrong = try #require(await ask("create_profile", ["name": "Bad", "settings": [
      "textColor": "red", "fontSize": 99, "fontFamily": "No Such Font 123", "sparkle": true, "backgroundPicture": "/nowhere/x.png",
    ]], over: connection))
    #expect(wrong["ok"] as? Bool == false)
    let said = wrong["error"] as? String ?? ""
    for part in ["textColor", "fontSize", "No Such Font 123", "\"sparkle\" is not a setting", "no file at /nowhere/x.png"] { #expect(said.contains(part)) }
    #expect(store.settings.appearanceProfiles.count == 1)

    // a profile made: it is the active one at once, and the window has its look
    let made = try #require(result(await ask("create_profile", ["name": "Dusk", "appearance": "dark", "settings": [
      "textColor": "#F0E6D2", "backgroundColor": "#1a1423", "backgroundOpacity": 0.6, "accentColor": "#ff9e64", "fontFamily": "serif",
      "fontSize": 18, "backgroundPicture": picture.path, "backgroundPictureBlur": 12, "linkColor": "#7dcfff", "windowBorderVisible": true,
    ]], over: connection)))
    #expect(made["name"] as? String == "Dusk" && made["active"] as? Bool == true && made["appearance"] as? String == "dark")
    let settings = try #require(made["settings"] as? [String: Any])
    #expect(settings["textColor"] as? String == "#f0e6d2")
    #expect(settings["backgroundPicture"] as? String == picture.path)
    #expect(settings["backgroundPictureBlur"] as? Double == 12)
    #expect(settings["linkColor"] as? String == "#7dcfff")
    #expect(settings["headingColor"] is NSNull)                                   // left to the app
    #expect(settings["headerBackgroundColor"] as? String == "#1a1423")            // the strips take the background's
    #expect(settings["headerBackgroundOpacity"] as? Double == 0.6)
    let active = store.settings.activeProfile
    #expect(active.name == "Dusk" && active.theme == .dark)
    #expect(active.customTheme.fontFamily == "serif" && active.customTheme.fontSize == 18)
    #expect(active.customTheme.backgroundMedia?.kind == .image)
    await settle(0.2)
    #expect(window.palette.theme.accentColor == "#ff9e64")

    // looked at: a picture comes back beside what the window is showing
    let looked = try #require(await ask("look_at_window", over: connection))
    let image = try #require(looked["image"] as? [String: Any])
    #expect(image["mimeType"] as? String == "image/jpeg")
    let data = try #require(Data(base64Encoded: image["data"] as? String ?? ""))
    let seen = try #require(NSBitmapImageRep(data: data))
    #expect(seen.pixelsWide > 400 && seen.pixelsWide <= 1800 && seen.pixelsHigh > 300)
    #expect(data.count < 1_500_000)
    #expect(result(looked)?["profile"] as? String == "Dusk")
    #expect(result(looked)?["image"] == nil)

    // improved: only what is given changes; an installed font by its plain name; a colour given back to the app
    let family = try #require((fonts["installed"] as? [String])?.first { $0 == "Helvetica" } ?? (fonts["installed"] as? [String])?.first)
    let changed = try #require(result(await ask("update_profile", ["profile": "dusk", "name": "Dusk II", "settings": [
      "fontFamily": family, "linkColor": NSNull(), "lineHeight": 2,
    ]], over: connection)))
    #expect(changed["name"] as? String == "Dusk II")
    let after = store.settings.activeProfile.customTheme
    #expect(after.fontFamily == "local:" + family && after.lineHeight == 2 && after.linkColor == nil)
    #expect(after.textColor == "#f0e6d2" && after.backgroundMediaBlur == 12)       // the rest as it was
    #expect(after.backgroundMedia?.id == active.customTheme.backgroundMedia?.id)   // the same picture, not a new one

    // made without switching to it, then switched to by name; the old one is still there
    let quiet = try #require(result(await ask("create_profile", ["name": "Paper", "appearance": "light", "activate": false,
                                                                 "settings": ["backgroundColor": "#fbf7ee", "backgroundOpacity": 1]], over: connection)))
    #expect(quiet["active"] as? Bool == false)
    #expect(store.settings.activeProfile.name == "Dusk II")
    #expect((quiet["settings"] as? [String: Any])?["textColor"] as? String == "#1c1c1e")   // the light defaults under it
    let switched = try #require(result(await ask("activate_profile", ["profile": "Paper"], over: connection)))
    #expect(switched["active"] as? Bool == true)
    #expect(store.settings.activeProfile.theme == .light)
    #expect(store.settings.appearanceProfiles.map(\.name) == ["Default", "Dusk II", "Paper"])

    // one profile read in full, and one that is not there
    let read = try #require(result(await ask("get_profile", ["profile": "Default"], over: connection)))
    #expect((read["settings"] as? [String: Any])?.count == AgentProfiles.allKeys.count)
    let none = try #require(await ask("get_profile", ["profile": "Nope"], over: connection))
    #expect((none["error"] as? String)?.contains("list_profiles") == true)
    // an agent cannot take a profile away
    #expect((try #require(await ask("delete_profile", ["profile": "Paper"], over: connection)))["ok"] as? Bool == false)
    NSApp.appearance = nil
  }

  @Test func theProtocolIsSpokenAsAgentsExpectIt() {
    func respond(_ message: [String: Any], call: (String, [String: Any]) -> [String: Any]? = { _, _ in nil }) -> [String: Any]? {
      MCPServer.respond(to: message, version: "9.9.9", call: call)
    }
    // the first message: the version the agent asked for when it is one that is known, the newest otherwise
    let hello = respond(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-11-05"]])
    let result = hello?["result"] as? [String: Any]
    #expect(hello?["id"] as? Int == 1)
    #expect(result?["protocolVersion"] as? String == "2024-11-05")
    #expect((result?["serverInfo"] as? [String: Any])?["name"] as? String == "writemd")
    #expect((result?["serverInfo"] as? [String: Any])?["version"] as? String == "9.9.9")
    #expect((result?["capabilities"] as? [String: Any])?["tools"] != nil)
    let future = respond(["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "2099-01-01"]])
    #expect((future?["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18")

    // what asks for no answer gets none
    #expect(respond(["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil)
    #expect(respond(["jsonrpc": "2.0", "id": 5, "result": [:] as [String: Any]]) == nil)
    #expect((respond(["jsonrpc": "2.0", "id": "a", "method": "ping"])?["result"] as? [String: Any])?.isEmpty == true)

    // the tools are told without the app, each with a schema
    let list = respond(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])
    let tools = (list?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
    #expect(tools.compactMap { $0["name"] as? String } == ["list_documents", "read_document", "edit_document", "write_document",
                                                             "suggest_edit", "list_suggestions", "withdraw_suggestion", "list_history", "list_profiles", "get_profile",
                                                             "create_profile", "update_profile", "activate_profile", "list_fonts", "look_at_window"])
    // every setting an agent can give is one the app takes, and the other way round
    let create = tools.first { $0["name"] as? String == "create_profile" }
    let named = (((create?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["settings"] as? [String: Any])?["properties"] as? [String: Any]
    #expect(Set(named?.keys.map { $0 } ?? []) == Set(AgentProfiles.allKeys))
    // a picture the app sends comes to the agent as a picture
    let shown = respond(["jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": ["name": "look_at_window"]]) { _, _ in
      ["ok": true, "result": ["name": "a.md"], "image": ["data": "QUJD", "mimeType": "image/jpeg"]]
    }
    let parts = (shown?["result"] as? [String: Any])?["content"] as? [[String: Any]]
    #expect(parts?.first?["type"] as? String == "image" && parts?.first?["data"] as? String == "QUJD")
    #expect(parts?.last?["type"] as? String == "text")
    #expect(tools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object" && ($0["description"] as? String)?.isEmpty == false })

    // a call with the app not there: an answer that says what to do, not a failure of the protocol
    let away = respond(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "list_documents"]])
    let said = away?["result"] as? [String: Any]
    #expect(said?["isError"] as? Bool == true)
    #expect(((said?["content"] as? [[String: Any]])?.first?["text"] as? String)?.contains("Allow agents") == true)
    // a call the app answers, and one it refuses
    let done = respond(["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "read_document", "arguments": ["document": "x"]]]) { tool, arguments in
      #expect(tool == "read_document" && arguments["document"] as? String == "x")
      return ["ok": true, "result": ["text": "hello"]]
    }
    let content = ((done?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first
    #expect(content?["type"] as? String == "text")
    #expect((content?["text"] as? String)?.contains("\"text\" : \"hello\"") == true)
    #expect((done?["result"] as? [String: Any])?["isError"] as? Bool == false)
    let refused = respond(["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "read_document"]]) { _, _ in ["ok": false, "error": "No document is open."] }
    #expect((refused?["result"] as? [String: Any])?["isError"] as? Bool == true)
    // a tool there is not, and a method there is not
    #expect((respond(["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "rm"]])?["error"] as? [String: Any])?["code"] as? Int == -32602)
    #expect((respond(["jsonrpc": "2.0", "id": 9, "method": "resources/list"])?["error"] as? [String: Any])?["code"] as? Int == -32601)
  }

  @Test func everyAgentIsToldWhereTheAppIsInItsOwnWay() throws {
    // a program with a space in its path, as the app's own name can have
    let program = "/Applications/Write.md Native.app/Contents/MacOS/Write.md"
    #expect(AgentSetup.allCases.map(\.title) == ["Command", "JSON settings", "Claude Code", "Codex"])
    #expect(AgentSetup.command.text(program: program) == "\"/Applications/Write.md Native.app/Contents/MacOS/Write.md\" --mcp")
    #expect(AgentSetup.claudeCode.text(program: program) == "claude mcp add writemd -- \"/Applications/Write.md Native.app/Contents/MacOS/Write.md\" --mcp")
    // the JSON is JSON, and says what most agents read
    let json = try #require(try JSONSerialization.jsonObject(with: Data(AgentSetup.json.text(program: program).utf8)) as? [String: Any])
    let server = try #require((json["mcpServers"] as? [String: Any])?["writemd"] as? [String: Any])
    #expect(server["command"] as? String == program)
    #expect(server["args"] as? [String] == ["--mcp"])
    #expect(AgentSetup.codex.text(program: program) == "[mcp_servers.writemd]\ncommand = \"/Applications/Write.md Native.app/Contents/MacOS/Write.md\"\nargs = [\"--mcp\"]")
    // a path with what a shell or a file would read as its own: written so that it is read as the path
    let odd = "/Users/a \"b\"/$HOME/W`x`.app/Write.md"
    #expect(AgentSetup.command.text(program: odd) == "\"/Users/a \\\"b\\\"/\\$HOME/W\\`x\\`.app/Write.md\" --mcp")
    let oddJSON = try #require(try JSONSerialization.jsonObject(with: Data(AgentSetup.json.text(program: odd).utf8)) as? [String: Any])
    #expect(((oddJSON["mcpServers"] as? [String: Any])?["writemd"] as? [String: Any])?["command"] as? String == odd)
    // each says where it goes
    #expect(AgentSetup.allCases.allSatisfy { !$0.hint.isEmpty })
    // the command as a shell reads it: the program and its one argument
    let shell = Process()
    shell.executableURL = URL(fileURLWithPath: "/bin/sh")
    shell.arguments = ["-c", "printf '%s\\n' " + AgentSetup.command.text(program: odd)]
    let pipe = Pipe()
    shell.standardOutput = pipe
    try shell.run()
    shell.waitUntilExit()
    #expect(String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) == odd + "\n--mcp\n")
  }

  @Test func linesAndColumnsAreCountedFromOne() {
    let text = "ab\ncd\n\nef" as NSString
    #expect(AgentTools.lineAndColumn(of: 0, in: text) == ["line": 1, "column": 1])
    #expect(AgentTools.lineAndColumn(of: 2, in: text) == ["line": 1, "column": 3])
    #expect(AgentTools.lineAndColumn(of: 3, in: text) == ["line": 2, "column": 1])
    #expect(AgentTools.lineAndColumn(of: 6, in: text) == ["line": 3, "column": 1])
    #expect(AgentTools.lineAndColumn(of: 9, in: text) == ["line": 4, "column": 3])
    #expect(AgentTools.lineAndColumn(of: 0, in: "") == ["line": 1, "column": 1])
  }
}
