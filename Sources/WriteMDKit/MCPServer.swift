/* `Write.md --mcp`: what an agent starts to talk to the app. It speaks the Model Context Protocol on its standard
   input and output (JSON-RPC 2.0, one message a line), shows no window, and hands each tool call to the app that is
   running (AgentBridge.swift). It says what tools there are by itself, so an agent can be set up while the app is shut. */
import Foundation

/// What the agent on the other end said of itself when it connected.
nonisolated final class MCPClient: @unchecked Sendable {
  /// Its clientInfo name; "Agent" until it gives one.
  var name = "Agent"
}

nonisolated enum MCPServer {
  static let knownVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

  static let notReachable = "Write.md is not running, or agents are not allowed in. Open Write.md and turn on "
    + "\"Allow agents (MCP)\" in Settings, General."

  /// The tools, as `tools/list` gives them.
  static func tools() -> [[String: Any]] {
    func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
      ["name": name, "description": description,
       "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any]]
    }
    let document: [String: Any] = [
      "type": "string", "description": "A document's id, from list_documents. Left out: the document in front.",
    ]
    let profile: [String: Any] = [
      "type": "string", "description": "A profile's id or its name, from list_profiles. Left out: the active profile.",
    ]
    let appearance: [String: Any] = [
      "type": "string", "enum": ["dark", "light", "system"],
      "description": "Whether the window's own parts (the glass, the system's controls) are dark or light. Match it to the background: dark for a dark look. Default dark for a new profile.",
    ]
    func color(_ what: String) -> [String: Any] { ["type": "string", "pattern": "^#[0-9a-fA-F]{6}$", "description": what] }
    func own(_ what: String) -> [String: Any] { ["type": ["string", "null"], "description": what + " \"#rrggbb\", or null to leave it to the app."] }
    func number(_ what: String, _ low: Double, _ high: Double) -> [String: Any] { ["type": "number", "minimum": low, "maximum": high, "description": what] }
    let settings: [String: Any] = [
      "type": "object", "additionalProperties": false,
      "description": "The look. Colours are \"#rrggbb\". Note: backgroundOpacity is 0 by default, which shows only the glass or the picture; "
        + "a background colour is not seen until backgroundOpacity is above 0 (1 is solid).",
      "properties": [
        "textColor": color("The text."),
        "backgroundColor": color("The background behind the text. Seen as far as backgroundOpacity lets it."),
        "backgroundOpacity": number("How solid the background colour is: 0 none of it, 1 solid. Over a picture, something like 0.3 to 0.7 keeps the picture and the text readable.", 0, 1),
        "accentColor": color("Links, the cursor, the selection, checkboxes, quote bars, unless one of them has a colour of its own."),
        "backgroundMode": ["type": "string", "enum": ["unified", "regions"], "description": "unified: one background for the whole window. regions: the strip at the top and the status bar at the foot have colours of their own."],
        "headerBackgroundColor": color("The strip at the top, when backgroundMode is regions."),
        "headerBackgroundOpacity": number("How solid the strip at the top is, when backgroundMode is regions.", 0, 1),
        "footerBackgroundColor": color("The status bar, when backgroundMode is regions."),
        "footerBackgroundOpacity": number("How solid the status bar is, when backgroundMode is regions.", 0, 1),
        "backdropMode": ["type": "string", "enum": ["glass", "clear"], "description": "What is behind everything: the system's frosted glass, or nothing, so that the desktop shows through."],
        "backgroundPicture": ["type": ["string", "null"], "description": "The path of a jpg, jpeg, png, gif or mp4 file on this Mac to show behind the text, or null for none."],
        "backgroundPictureBlur": number("How far the picture is blurred, in points: 0 not at all, about 8 to 15 makes text over a busy picture readable, 40 leaves only colour. Not for mp4.", 0, 40),
        "windowBorderVisible": ["type": "boolean", "description": "A line around the window."],
        "windowBorderColor": color("The line around the window."),
        "windowBorderWidth": number("The line's width in points.", 0.5, 4),
        "fontFamily": ["type": "string", "description": "A preset (system, avenir, humanist, serif, book, contemporary-serif, mono, typewriter) or the name of an installed font family. list_fonts gives them."],
        "fontSize": number("The text's size in points.", 12, 24),
        "lineHeight": number("The line's height as a multiple of the font size.", 1.2, 2.4),
        "contentWidth": number("The widest the column of text gets, in points.", 480, 1200),
        "headingColor": own("Headings."), "linkColor": own("Links and web addresses."),
        "markColor": own("The Markdown marks (# ** ` [ ] and the like), which are otherwise the text's colour faded."),
        "codeBackgroundColor": own("The background of code."), "selectionColor": own("The background of selected text."),
        "cursorColor": own("The cursor."), "titleColor": own("The file's name in the strip at the top."),
        "statusTextColor": own("The words in the status bar."),
      ] as [String: Any],
    ]
    return [
      tool("list_documents", "The documents open in Write.md, one for each window: id, file name, path (null when never saved), "
        + "whether there are unsaved changes, the number of words, and which one is in front."),
      tool("read_document", "The Markdown text of a document open in Write.md, as it is now in the editor (which may be newer "
        + "than the file), with the selection (UTF-16 offsets and the selected text) and the cursor's line and column.",
           ["document": document]),
      tool("edit_document", "Replaces a piece of the text of a document open in Write.md. old_text has to be in the document exactly "
        + "once, spaces and line breaks included, unless replace_all is set. The change shows in the editor at once, can be undone "
        + "by the person with Cmd+Z, and is saved to the file by the app's autosave when the document has one. Use it when the "
        + "person asked you to make the change; when you review their writing (an article, a draft) and propose changes for them "
        + "to decide on, use suggest_edit instead.",
           ["document": document,
            "old_text": ["type": "string", "description": "The text to replace, exactly as it is in the document."],
            "new_text": ["type": "string", "description": "What to put in its place. Empty to remove old_text."],
            "replace_all": ["type": "boolean", "description": "Replace every place old_text is in, not just one. Default false."]],
           required: ["old_text", "new_text"]),
      tool("write_document", "Replaces the whole text of a document open in Write.md. Prefer edit_document for a change to a part. "
        + "Can be undone by the person with Cmd+Z, and is saved to the file by the app's autosave when the document has one.",
           ["document": document, "text": ["type": "string", "description": "The whole new Markdown text."]],
           required: ["text"]),
      tool("suggest_edit", "Proposes a change to a document open in Write.md without making it: the person sees the old text struck "
        + "through and the new text beside it, with your note, and accepts or dismisses it. Prefer it to edit_document when you review "
        + "the person's writing (an article, a draft, a letter) and they should decide on each change. old_text has to be in the "
        + "document exactly once, as for edit_document, unless replace_all is set, which makes one suggestion for each place. A "
        + "suggestion cannot overlap one that is still waiting: withdraw that one first. Returns the suggestions' ids; "
        + "list_suggestions tells later which ones were accepted.",
           ["document": document,
            "old_text": ["type": "string", "description": "The text to replace, exactly as it is in the document."],
            "new_text": ["type": "string", "description": "What to put in its place. Empty to propose removing old_text."],
            "replace_all": ["type": "boolean", "description": "A suggestion for every place old_text is in, not just one. Default false."],
            "note": ["type": "string", "description": "A short reason the person reads beside the change, such as \"Tighter opening.\""]],
           required: ["old_text", "new_text"]),
      tool("list_suggestions", "The suggestions made to a document with suggest_edit, while it is open: each one's id, agent, old_text, "
        + "new_text, note, line, and state: pending (waiting for the person), accepted, dismissed, or outdated (the person changed "
        + "that text since, so it can no longer be accepted).",
           ["document": document]),
      tool("withdraw_suggestion", "Takes back a suggestion that is still pending or outdated, as if it had not been made.",
           ["id": ["type": "string", "description": "The suggestion's id, from suggest_edit or list_suggestions."]],
           required: ["id"]),
      tool("list_history", "What agents changed in a document before, newest first, as Write.md keeps it for each file on this Mac: "
        + "each change's time, agent, kind (edit, whole_text, suggestion_accepted, suggestion_dismissed, suggestion_withdrawn, "
        + "suggestion_outdated), old_text and new_text (each cut after a few thousand characters, as old_cut and new_cut say), and "
        + "the line it started on, and reverted: true when the person undid that change from the History. The person's own edits "
        + "are not in it.",
           ["document": document,
            "limit": ["type": "integer", "description": "How many of the newest to give, 1 to 200. Default 20."]]),
      tool("list_profiles", "Write.md's appearance profiles: id, name, whether it is light, dark or the system's, and which one is active. "
        + "A profile is a whole look: colours, font, sizes, a background picture, the window's border."),
      tool("get_profile", "One appearance profile in full: every setting by its name, as create_profile and update_profile take them.",
           ["profile": profile]),
      tool("create_profile", "Makes a new appearance profile and, unless activate is false, switches to it, so that it shows at once. "
        + "Settings left out take the defaults of the appearance. Use look_at_window afterwards to see what it looks like, and "
        + "update_profile to improve it. A profile cannot be removed by an agent, so change one made for this rather than making many.",
           ["name": ["type": "string", "description": "What the profile is called."],
            "appearance": appearance, "settings": settings,
            "activate": ["type": "boolean", "description": "Switch to it. Default true."]],
           required: ["name"]),
      tool("update_profile", "Changes an appearance profile: only the settings given are changed. The windows change at once when it is the active one.",
           ["profile": profile, "name": ["type": "string", "description": "A new name."], "appearance": appearance, "settings": settings,
            "activate": ["type": "boolean", "description": "Switch to it as well. Default false."]]),
      tool("activate_profile", "Switches Write.md to an appearance profile.", ["profile": profile], required: ["profile"]),
      tool("list_fonts", "The fonts a profile's fontFamily can be: the app's presets by id, and the font families installed on this Mac by name."),
      tool("look_at_window", "A picture of a Write.md window as it looks now, with the active profile and the text that is in it. "
        + "For judging a profile: contrast, readability, how the colours go together. Not in the picture: what is behind a "
        + "see-through window (glass or the desktop; a plain dark or light stands in for it), the window's three buttons and its rounded corners.",
           ["document": document]),
    ]
  }

  /// The answer to one message, or nil when it asks for none (a notification, or an answer to something).
  /// `call` hands a tool call to the app: nil when the app cannot be reached.
  static func respond(to message: [String: Any], version: String, call: (String, [String: Any]) -> [String: Any]?) -> [String: Any]? {
    respond(to: message, version: version, client: MCPClient(), call: call)
  }

  /// The request a tool call is to the app: the tool, its arguments, and the agent's name, which the app shows beside
  /// what the agent suggests.
  static func request(tool: String, arguments: [String: Any], agent: String) -> Data? {
    try? JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments, "agent": agent] as [String: Any])
  }

  /// As above, with what the agent said of itself when it connected kept in `client`.
  static func respond(to message: [String: Any], version: String, client: MCPClient, call: (String, [String: Any]) -> [String: Any]?) -> [String: Any]? {
    guard let method = message["method"] as? String, let id = message["id"], !(id is NSNull) else { return nil }
    func result(_ value: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": value] }
    func failure(_ code: Int, _ text: String) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text] as [String: Any]] }
    func said(_ text: String, isError: Bool) -> [String: Any] {
      result(["content": [["type": "text", "text": text]], "isError": isError])
    }
    let parameters = message["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
      let asked = parameters["protocolVersion"] as? String ?? ""
      // its name, as it gives it ("claude-code", "codex"): the person sees it beside its suggestions
      if let name = ((parameters["clientInfo"] as? [String: Any])?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
        client.name = name
      }
      return result([
        "protocolVersion": knownVersions.contains(asked) ? asked : knownVersions[0],
        "capabilities": ["tools": [String: Any]()],
        "serverInfo": ["name": "writemd", "title": "Write.md", "version": version],
        "instructions": "Write.md is a Markdown editor on this Mac. These tools work on the documents the person has open in it.",
      ])
    case "ping":
      return result([:])
    case "tools/list":
      return result(["tools": tools()])
    case "tools/call":
      guard let name = parameters["name"] as? String, tools().contains(where: { $0["name"] as? String == name }) else {
        return failure(-32602, "Unknown tool: \(parameters["name"] as? String ?? "")")
      }
      guard let answer = call(name, parameters["arguments"] as? [String: Any] ?? [:]) else { return said(notReachable, isError: true) }
      guard answer["ok"] as? Bool == true, let value = answer["result"] else {
        return said(answer["error"] as? String ?? "Write.md could not do that.", isError: true)
      }
      let text = (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
        .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
      // a picture the app sent with its answer comes first, as a picture
      if let image = answer["image"] as? [String: Any], let data = image["data"] as? String, let type = image["mimeType"] as? String {
        return result(["content": [["type": "image", "data": data, "mimeType": type], ["type": "text", "text": text]], "isError": false])
      }
      return said(text, isError: false)
    default:
      return failure(-32601, "Method not found: \(method)")
    }
  }

  /// Reads messages until the agent closes the input; does not return.
  static func run(socketPath: String, version: String) -> Never {
    signal(SIGPIPE, SIG_IGN)
    let connection = AgentConnection(path: socketPath)
    let client = MCPClient()
    connection.connect()   // so that the app shows an agent is there; no matter if it is not there yet
    func write(_ object: [String: Any]) {
      guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
      data.append(0x0A)
      FileHandle.standardOutput.write(data)
    }
    while let line = readLine(strippingNewline: true) {
      guard !line.isEmpty else { continue }
      guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
        write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"] as [String: Any]])
        continue
      }
      let answer = respond(to: message, version: version, client: client) { tool, arguments in
        guard let request = request(tool: tool, arguments: arguments, agent: client.name),
              let reply = connection.send(request) else { return nil }
        return (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any]
      }
      if let answer { write(answer) }
    }
    exit(0)
  }
}
