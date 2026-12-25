/* How an agent reaches the app. The agent starts the app's own program with `--mcp` (MCPServer.swift); that one talks
   to the app that is running through a socket that is a file in the app's own folder, which only the person's own
   account can open. No port is opened: nothing on the network, and no web page, can reach it. Each message is one
   line of JSON, and so is each answer. */
import AppKit
import Darwin
import WriteMDEditor

nonisolated enum AgentSocket {
  /// The socket's file, beside the settings.
  static func path(in folder: URL) -> String { folder.appendingPathComponent("agent.sock").path }

  /// nil for a path too long to be a socket's (104 bytes is all there is room for).
  static func address(_ path: String) -> sockaddr_un? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
      for (index, byte) in bytes.enumerated() { buffer[index] = byte }
    }
    return address
  }

  static func open() -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    // a write to an end that has gone is an error to see, not a signal that ends the program
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    return fd
  }

  /// The bytes up to the next line break, which is taken off; nil when the other end has gone.
  static func readLine(_ fd: Int32, buffer: inout Data) -> Data? {
    while true {
      if let end = buffer.firstIndex(of: 0x0A) {
        let line = Data(buffer[buffer.startIndex..<end])
        buffer = Data(buffer[(end + 1)...])
        return line
      }
      var chunk = [UInt8](repeating: 0, count: 65536)
      let count = read(fd, &chunk, chunk.count)
      if count <= 0 { return nil }
      buffer.append(contentsOf: chunk[0..<count])
    }
  }

  static func writeLine(_ fd: Int32, _ data: Data) -> Bool {
    var out = data
    out.append(0x0A)
    return out.withUnsafeBytes { raw in
      var sent = 0
      while sent < raw.count {
        let count = write(fd, raw.baseAddress! + sent, raw.count - sent)
        if count <= 0 { return false }
        sent += count
      }
      return true
    }
  }
}

/// The app's end: it waits at the socket, and answers each line it is sent with what `handle` makes of it.
nonisolated final class AgentListener: @unchecked Sendable {
  let path: String
  private var fd: Int32
  private let lock = NSLock()
  private var clients = Set<Int32>()
  private let handle: @Sendable (Data) -> Data
  private let onClients: @Sendable (Int) -> Void

  /// nil when the socket cannot be made. `onClients` is told how many are connected, each time that changes.
  init?(path: String, handle: @escaping @Sendable (Data) -> Data, onClients: @escaping @Sendable (Int) -> Void = { _ in }) {
    guard var address = AgentSocket.address(path) else { return nil }
    try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    unlink(path)   // what an app that did not close properly left behind
    let fd = AgentSocket.open()
    guard fd >= 0 else { return nil }
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    // the person's own account and nobody else
    guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 4) == 0 else { close(fd); unlink(path); return nil }
    self.path = path; self.fd = fd; self.handle = handle; self.onClients = onClients
    Thread.detachNewThread { [self] in accepting(fd) }
  }

  private func accepting(_ listening: Int32) {
    while true {
      let client = accept(listening, nil, nil)
      if client < 0 { return }   // the socket was closed
      var user: uid_t = 0, group: gid_t = 0
      guard getpeereid(client, &user, &group) == 0, user == getuid() else { close(client); continue }
      var on: Int32 = 1
      setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
      changeClients { $0.insert(client) }
      Thread.detachNewThread { [self] in
        var buffer = Data()
        while let line = AgentSocket.readLine(client, buffer: &buffer) {
          if !AgentSocket.writeLine(client, handle(line)) { break }
        }
        close(client)
        changeClients { $0.remove(client) }
      }
    }
  }

  private func changeClients(_ change: (inout Set<Int32>) -> Void) {
    lock.lock()
    change(&clients)
    let count = clients.count
    lock.unlock()
    onClients(count)
  }

  func stop() {
    lock.lock()
    let listening = fd, connected = clients
    fd = -1
    lock.unlock()
    guard listening >= 0 else { return }
    close(listening)
    connected.forEach { shutdown($0, SHUT_RDWR) }   // their threads see the end and close them
    unlink(path)
  }

  deinit { stop() }
}

/// The agent's end: one connection to the app, made when it is first needed and again when it was lost.
nonisolated final class AgentConnection: @unchecked Sendable {
  let path: String
  private var fd: Int32 = -1
  private var buffer = Data()

  init(path: String) { self.path = path }

  /// True when the app is there and lets agents in.
  @discardableResult
  func connect() -> Bool {
    if fd >= 0 { return true }
    guard var address = AgentSocket.address(path) else { return false }
    let made = AgentSocket.open()
    guard made >= 0 else { return false }
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(made, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { close(made); return false }
    fd = made
    buffer = Data()
    return true
  }

  private func drop() {
    if fd >= 0 { close(fd) }
    fd = -1
  }

  /// One line there and one back; nil when the app cannot be reached. A connection the app closed is made again once.
  func send(_ line: Data) -> Data? {
    for _ in 0..<2 {
      guard connect() else { return nil }
      if AgentSocket.writeLine(fd, line), let answer = AgentSocket.readLine(fd, buffer: &buffer) { return answer }
      drop()
    }
    return nil
  }

  deinit { drop() }
}

/// What an agent can ask of the app, done in the app. Each answer is `{"ok": true, "result": ...}` or
/// `{"ok": false, "error": "..."}`.
final class AgentTools {
  private weak var app: WriteMDApp?
  /// The name the agent of the request being answered gave when it connected (MCPServer), "Agent" when it gave none.
  private var agent = "Agent"
  init(app: WriteMDApp) { self.app = app }

  /// From the socket's thread: the request is done on the main thread, where the windows are.
  nonisolated func answer(_ request: Data) -> Data {
    let message = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any] ?? [:]
    let tool = message["tool"] as? String ?? ""
    let arguments = message["arguments"] as? [String: Any] ?? [:]
    let agent = (message["agent"] as? String).map(Settings.trim).flatMap { $0.isEmpty ? nil : $0 } ?? "Agent"
    nonisolated(unsafe) let input = arguments
    nonisolated(unsafe) var output: [String: Any] = [:]
    DispatchQueue.main.sync {
      MainActor.assumeIsolated {
        do {
          self.agent = agent
          var result = try self.run(tool, input)
          // a picture goes beside the answer, not in it
          if var fields = result as? [String: Any], let image = fields.removeValue(forKey: "image") {
            result = fields
            output = ["ok": true, "result": result, "image": image]
          } else {
            output = ["ok": true, "result": result]
          }
        } catch let error as AgentError { output = ["ok": false, "error": error.message] } catch let error as AgentProfiles.Problem {
          output = ["ok": false, "error": error.message]
        } catch {
          output = ["ok": false, "error": "\(error)"]
        }
      }
    }
    return (try? JSONSerialization.data(withJSONObject: output)) ?? Data(#"{"ok":false,"error":"the answer could not be written"}"#.utf8)
  }

  struct AgentError: Error { var message: String }

  func run(_ tool: String, _ arguments: [String: Any]) throws -> Any {
    guard let app else { throw AgentError(message: "Write.md is closing.") }
    switch tool {
    case "list_documents":
      return app.controllers.map { describe($0, in: app) }
    case "read_document":
      let controller = try document(arguments["document"], in: app)
      var result = describe(controller, in: app)
      let text = controller.textView.string as NSString
      let selection = controller.textView.selectedRange()
      result["text"] = text as String
      result["selection"] = [
        "start": selection.location, "end": NSMaxRange(selection),
        "text": selection.length > 0 ? text.substring(with: selection) : "",
      ]
      result["cursor"] = Self.lineAndColumn(of: selection.location, in: text)
      return result
    case "edit_document":
      let controller = try document(arguments["document"], in: app)
      guard let old = arguments["old_text"] as? String, !old.isEmpty else { throw AgentError(message: "old_text is needed: the text to replace, exactly as it is in the document.") }
      guard let new = arguments["new_text"] as? String else { throw AgentError(message: "new_text is needed: what to put in its place (it can be empty).") }
      guard old != new else { throw AgentError(message: "old_text and new_text are the same: nothing to change.") }
      let text = controller.textView.string as NSString
      let places = try Self.places(of: old, in: text, all: arguments["replace_all"] as? Bool ?? false)
      let line = DocumentWindowController.lines(of: [places[0].location], in: text)[0]
      var entry = AgentHistoryEntry(kind: .edit, agent: agent, oldText: old, newText: new, line: line, replacements: places.count)
      if places.count <= HistoryRevert.anchoredPlaces { entry.anchors = HistoryRevert.anchors(for: places.map { ($0, new) }, in: text) }
      Self.replace(places.map { ($0, new) }, in: controller.textView)
      controller.recordAgentChange(entry)
      var result = describe(controller, in: app)
      result["replacements"] = places.count
      return result
    case "write_document":
      let controller = try document(arguments["document"], in: app)
      guard let new = arguments["text"] as? String else { throw AgentError(message: "text is needed: the whole new text of the document.") }
      let old = controller.textView.string as NSString, wanted = new as NSString
      // only what differs is replaced: the start and the end that stay the same are left as they are
      var start = 0
      let shorter = min(old.length, wanted.length)
      while start < shorter, old.character(at: start) == wanted.character(at: start) { start += 1 }
      var end = 0
      while end < shorter - start, old.character(at: old.length - 1 - end) == wanted.character(at: wanted.length - 1 - end) { end += 1 }
      // not through the middle of a letter made of two units
      func secondHalf(_ string: NSString, _ index: Int) -> Bool {
        index >= 0 && index < string.length && (0xDC00...0xDFFF).contains(string.character(at: index))
      }
      if start > 0, secondHalf(old, start) || secondHalf(wanted, start) { start -= 1 }
      if end > 0, secondHalf(old, old.length - end) || secondHalf(wanted, wanted.length - end) { end -= 1 }
      let changed = NSRange(location: start, length: old.length - start - end)
      let replacement = wanted.substring(with: NSRange(location: start, length: wanted.length - start - end))
      if changed.length > 0 || !replacement.isEmpty {
        // a caret inside what is rewritten stays on its line and column, as near as the new text has them, and does
        // not jump to the end of the change
        let caret = controller.textView.selectedRange()
        let inside = caret.location > changed.location && caret.location < NSMaxRange(changed)
        let place = Self.lineAndColumn(of: caret.location, in: old)
        let entry = Self.wholeTextEntry(old: old, new: wanted, changed: changed, inserted: (replacement as NSString).length, agent: agent)
        Self.replace([(changed, replacement)], in: controller.textView)
        controller.recordAgentChange(entry)
        if inside, let line = place["line"], let column = place["column"] {
          controller.textView.setSelectedRange(NSRange(location: Self.location(line: line, column: column, in: wanted), length: 0))
        }
      }
      var result = describe(controller, in: app)
      result["changed"] = changed.length > 0 || !replacement.isEmpty
      return result
    case "suggest_edit":
      let controller = try document(arguments["document"], in: app)
      guard let old = arguments["old_text"] as? String, !old.isEmpty else { throw AgentError(message: "old_text is needed: the text to replace, exactly as it is in the document.") }
      guard let new = arguments["new_text"] as? String else { throw AgentError(message: "new_text is needed: what to put in its place (it can be empty).") }
      guard old != new else { throw AgentError(message: "old_text and new_text are the same: nothing to change.") }
      let note = (arguments["note"] as? String).map(Settings.trim) ?? ""
      let made = try controller.suggest(old: old, new: new, all: arguments["replace_all"] as? Bool ?? false, note: note, agent: agent)
      var result = describe(controller, in: app)
      result["ids"] = made.map(\.id)
      return result
    case "list_suggestions":
      let controller = try document(arguments["document"], in: app)
      return controller.describeSuggestions()
    case "withdraw_suggestion":
      guard let id = arguments["id"] as? String, !id.isEmpty else { throw AgentError(message: "id is needed: the suggestion's id, from suggest_edit or list_suggestions.") }
      guard let controller = app.controllers.first(where: { $0.suggestions.item(id) != nil }) else {
        throw AgentError(message: "No suggestion has the id \"\(id)\". list_suggestions gives them.")
      }
      try controller.withdrawSuggestion(id)
      return ["id": id, "withdrawn": true] as [String: Any]
    case "list_history":
      let controller = try document(arguments["document"], in: app)
      let limit = min(200, max(1, (arguments["limit"] as? NSNumber)?.intValue ?? 20))
      let place = controller.history.place ?? AgentHistory.place(path: controller.path, draftID: controller.draftID)
      let entries = app.store.agentHistory.entriesNow(at: place).suffix(limit).reversed()
      let time = ISO8601DateFormatter()
      return entries.map { entry -> [String: Any] in
        var item: [String: Any] = [
          "time": time.string(from: entry.date), "agent": entry.agent, "kind": entry.kind.rawValue, "old_text": entry.oldText,
          "new_text": entry.newText, "old_cut": entry.oldCut, "new_cut": entry.newCut, "line": entry.line,
          "reverted": entry.isReverted,
        ]
        if entry.kind == .edit { item["replacements"] = entry.replacements }
        if entry.kind == .wholeText { item["summary"] = entry.summary }
        return item
      }
    case "list_profiles":
      let settings = app.store.settings
      return settings.appearanceProfiles.map {
        ["id": $0.id, "name": $0.name, "appearance": $0.theme.rawValue, "active": $0.id == settings.activeAppearanceProfileId] as [String: Any]
      }
    case "get_profile":
      let profile = try self.profile(arguments["profile"], in: app)
      return AgentProfiles.describe(profile, active: profile.id == app.store.settings.activeAppearanceProfileId)
    case "create_profile":
      guard let name = (arguments["name"] as? String).map(Settings.trim), !name.isEmpty else { throw AgentError(message: "name is needed: what the profile is called.") }
      let mode = try appearance(arguments["appearance"]) ?? .dark
      let given = arguments["settings"] as? [String: Any] ?? [:]
      var theme = CustomTheme.defaults(mode == .light ? .light : mode == .dark ? .dark : (DocumentWindowController.systemIsDark ? .dark : .light))
      try AgentProfiles.apply(given, to: &theme)
      // a strip that is given no colour of its own has the background's, as a profile made by hand has
      if given["headerBackgroundColor"] == nil { theme.headerBackgroundColor = theme.backgroundColor }
      if given["footerBackgroundColor"] == nil { theme.footerBackgroundColor = theme.backgroundColor }
      if given["headerBackgroundOpacity"] == nil { theme.headerBackgroundOpacity = theme.backgroundOpacity }
      if given["footerBackgroundOpacity"] == nil { theme.footerBackgroundOpacity = theme.backgroundOpacity }
      let before = app.store.settings.activeAppearanceProfileId
      let id = UUID().uuidString.lowercased()
      do {
        try app.store.mutate(.createProfile(id: id, name: name, resolvedTheme: .dark))
        try app.store.mutate(.updateProfile(id: id, name: nil, theme: mode, customTheme: theme))
        if arguments["activate"] as? Bool == false { try app.store.mutate(.switchProfile(before)) }
      } catch { throw AgentError(message: "The profile could not be made.") }
      return try describeProfile(id, in: app)
    case "update_profile":
      let profile = try self.profile(arguments["profile"], in: app)
      var theme = profile.customTheme
      try AgentProfiles.apply(arguments["settings"] as? [String: Any] ?? [:], to: &theme)
      let name = (arguments["name"] as? String).map(Settings.trim)
      if let name, name.isEmpty { throw AgentError(message: "name cannot be empty.") }
      do {
        try app.store.mutate(.updateProfile(id: profile.id, name: name, theme: try appearance(arguments["appearance"]), customTheme: theme))
        if arguments["activate"] as? Bool == true { try app.store.mutate(.switchProfile(profile.id)) }
      } catch let error as AgentError { throw error } catch { throw AgentError(message: "The profile could not be changed.") }
      return try describeProfile(profile.id, in: app)
    case "activate_profile":
      guard arguments["profile"] is String else { throw AgentError(message: "profile is needed: the id or the name of the profile to switch to.") }
      let profile = try self.profile(arguments["profile"], in: app)
      _ = try? app.store.mutate(.switchProfile(profile.id))
      return try describeProfile(profile.id, in: app)
    case "list_fonts":
      return ["presets": CustomTheme.fontPresets, "installed": AgentProfiles.installedFamilies()] as [String: Any]
    case "look_at_window":
      let controller = try document(arguments["document"], in: app)
      guard let picture = AgentProfiles.picture(of: controller) else { throw AgentError(message: "The window could not be drawn.") }
      var result = describe(controller, in: app)
      result["profile"] = app.store.settings.activeProfile.name
      result["view"] = controller.viewMode.rawValue
      result["image"] = ["data": picture.base64EncodedString(), "mimeType": "image/jpeg"]
      return result
    default:
      throw AgentError(message: "Write.md has no tool called \"\(tool)\".")
    }
  }

  /// A whole text written: the lines the change is on, whole, before and after it, and the line it starts on. `changed`
  /// is what of `old` was replaced by `inserted` units of `new`; what is before and after it is the same in both.
  static func wholeTextEntry(old: NSString, new: NSString, changed: NSRange, inserted: Int, agent: String) -> AgentHistoryEntry {
    let start = old.lineRange(for: NSRange(location: changed.location, length: 0)).location
    let end = NSMaxRange(changed)
    // to the end of the line the change ends in, unless it ends where a line starts
    var tail = 0
    if end > 0, end < old.length, !MarkdownLineBreak.isOne(old.character(at: end - 1)) {
      tail = NSMaxRange(old.lineRange(for: NSRange(location: end, length: 0))) - end
    }
    let head = changed.location - start
    let before = old.substring(with: NSRange(location: start, length: head + changed.length + tail))
    let after = new.substring(with: NSRange(location: start, length: head + inserted + tail))
    let line = DocumentWindowController.lines(of: [start], in: old)[0]
    var entry = AgentHistoryEntry.wholeText(agent: agent, oldLines: before, newLines: after, line: line)
    entry.anchors = HistoryRevert.anchors(for: [(NSRange(location: start, length: (before as NSString).length), after)], in: old)
    return entry
  }

  /// Where `old` is in `text`: the one place, or every place with `all`. Refused when it is not there, or there more
  /// than once without `all`.
  static func places(of old: String, in text: NSString, all: Bool) throws -> [NSRange] {
    var places: [NSRange] = []
    var from = 0
    while from <= text.length {
      let found = text.range(of: old, options: [.literal], range: NSRange(location: from, length: text.length - from))
      if found.location == NSNotFound { break }
      places.append(found)
      from = NSMaxRange(found)
    }
    guard !places.isEmpty else {
      throw AgentError(message: "old_text is not in the document. It has to match exactly, spaces and line breaks included; read_document gives the text as it is now.")
    }
    guard places.count == 1 || all else {
      throw AgentError(message: "old_text is in the document \(places.count) times. Give more of the text around it so that it is there once, or set replace_all.")
    }
    return places
  }

  /// The profile of that id, or of that name when no id is it; with none given, the active one.
  private func profile(_ which: Any?, in app: WriteMDApp) throws -> AppearanceProfile {
    let settings = app.store.settings
    guard let which = which as? String, !which.isEmpty else { return settings.activeProfile }
    if let found = settings.appearanceProfiles.first(where: { $0.id == which }) { return found }
    let named = settings.appearanceProfiles.filter { $0.name.caseInsensitiveCompare(which) == .orderedSame }
    if named.count == 1 { return named[0] }
    throw AgentError(message: named.isEmpty ? "No profile has the id or the name \"\(which)\". list_profiles gives them."
                     : "\(named.count) profiles are called \"\(which)\": give the id of the one meant. list_profiles gives them.")
  }

  private func describeProfile(_ id: String, in app: WriteMDApp) throws -> [String: Any] {
    let settings = app.store.settings
    guard let profile = settings.appearanceProfiles.first(where: { $0.id == id }) else { throw AgentError(message: "The profile is gone.") }
    return AgentProfiles.describe(profile, active: id == settings.activeAppearanceProfileId)
  }

  private func appearance(_ value: Any?) throws -> ThemeMode? {
    guard let value, !(value is NSNull) else { return nil }
    guard let mode = (value as? String).flatMap(ThemeMode.init(rawValue:)) else {
      throw AgentError(message: "appearance has to be \"dark\", \"light\" or \"system\".")
    }
    return mode
  }

  private func describe(_ controller: DocumentWindowController, in app: WriteMDApp) -> [String: Any] {
    [
      "id": controller.agentID, "name": controller.name, "path": controller.path ?? NSNull(), "unsaved": controller.isDirty,
      "words": StatusBarView.wordCount(of: controller.textView.string), "front": controller === front(in: app),
    ]
  }

  /// The window in front: the one with the keys, or the one that last had them, or the first.
  private func front(in app: WriteMDApp) -> DocumentWindowController? {
    app.controllers.first { $0.window.isKeyWindow } ?? app.controllers.first { $0.window.isMainWindow } ?? app.controllers.first
  }

  /// The document of that id; with none given, the one in front.
  func document(_ id: Any?, in app: WriteMDApp) throws -> DocumentWindowController {
    if let id = id as? String, !id.isEmpty {
      guard let found = app.controllers.first(where: { $0.agentID == id }) else {
        throw AgentError(message: "No open document has the id \"\(id)\". list_documents gives the ids.")
      }
      return found
    }
    guard let found = front(in: app) else { throw AgentError(message: "No document is open in Write.md.") }
    return found
  }

  /// Puts each text in its place, as one step of undo, through the editor as typing goes: the styling, the counts, the
  /// corrections and the autosave follow as they do after typing. The person's selection stays on the text it was on.
  /// Several places are one change, from the first of them to the last, with what is between them put back as it was.
  /// `alongside` registers what else the same step of undo does (SuggestionList.swift).
  static func replace(_ changes: [(range: NSRange, text: String)], in textView: MarkdownTextView, alongside: ((UndoManager) -> Void)? = nil) {
    let sorted = changes.sorted { $0.range.location < $1.range.location }
    guard let first = sorted.first, let last = sorted.last else { return }
    let old = textView.string as NSString
    let whole = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
    var replacement = "", at = whole.location
    for change in sorted {
      replacement += old.substring(with: NSRange(location: at, length: change.range.location - at)) + change.text
      at = NSMaxRange(change.range)
    }
    /// Where a place in the old text is in the new: moved by every change before it, and to the end of one it was inside.
    func moved(_ position: Int) -> Int {
      var shift = 0
      for change in sorted {
        let inserted = (change.text as NSString).length
        if position >= NSMaxRange(change.range) { shift += inserted - change.range.length; continue }
        if position > change.range.location { return change.range.location + shift + inserted }
        break
      }
      return position + shift
    }
    let selection = textView.selectedRange()
    var start = moved(selection.location), end = moved(NSMaxRange(selection))
    textView.replaceAsOneUndoStep(whole, with: replacement, alongside: alongside)
    let length = (textView.string as NSString).length
    start = min(max(0, start), length); end = min(max(start, end), length)
    textView.setSelectedRange(NSRange(location: start, length: end - start))
  }

  /// The place of a line and column, both counted from 1: the line's end when it is shorter, the text's end when
  /// there are fewer lines.
  static func location(line: Int, column: Int, in text: NSString) -> Int {
    var current = 1, start = 0
    while current < line, start < text.length {
      let range = text.lineRange(for: NSRange(location: start, length: 0))
      guard NSMaxRange(range) > start, range.length > 0, MarkdownLineBreak.isOne(text.character(at: NSMaxRange(range) - 1)) else { return text.length }
      start = NSMaxRange(range)
      current += 1
    }
    var end = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
    while end > start, MarkdownLineBreak.isOne(text.character(at: end - 1)) { end -= 1 }
    return min(start + max(0, column - 1), end)
  }

  /// Counted from 1, the column in UTF-16 units, as editors count.
  static func lineAndColumn(of location: Int, in text: NSString) -> [String: Int] {
    let end = min(max(0, location), text.length)
    var line = 1, lineStart = 0
    text.enumerateSubstrings(in: NSRange(location: 0, length: end), options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
      if NSMaxRange(enclosing) <= end, enclosing.length > 0,
         MarkdownLineBreak.isOne(text.character(at: NSMaxRange(enclosing) - 1)) {
        line += 1
        lineStart = NSMaxRange(enclosing)
      }
    }
    return ["line": line, "column": end - lineStart + 1]
  }
}

nonisolated enum MarkdownLineBreak {
  static func isOne(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029 || c == 0x85 }
}
