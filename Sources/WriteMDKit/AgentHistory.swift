/* A history of what agents changed in a document: each edit_document and write_document, and each suggestion accepted,
   dismissed, withdrawn or outdated, one entry each, with the time, the agent's name, what the text was and what it
   became, and the line it was on. The person's own typing is not in it, and nor is an undo: it is what agents did.
   It is kept for each file on this Mac, in the "history" folder beside the settings (a file named by a hash of the
   file's whole path, never beside the document), the last 200 entries of each. An untitled text keeps its history with
   its draft (Drafts.swift), and its first save carries it to the file; a file renamed or moved in the Files view, or
   saved under another name, takes its history along. The files are read and written on a queue of their own, away from
   the main thread, so that recording never holds up typing. The Review view lists it (HistoryView.swift). */
import AppKit
import CryptoKit

/// One change an agent made, or one of its suggestions decided.
nonisolated struct AgentHistoryEntry: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable {
    case edit
    case wholeText = "whole_text"
    case accepted = "suggestion_accepted"
    case dismissed = "suggestion_dismissed"
    case withdrawn = "suggestion_withdrawn"
    case outdated = "suggestion_outdated"

    /// What the list's tag says.
    var tag: String {
      switch self {
      case .edit: return "edit"
      case .wholeText: return "whole text"
      case .accepted: return "accepted by you"
      case .dismissed: return "dismissed"
      case .withdrawn: return "withdrawn"
      case .outdated: return "outdated"
      }
    }

    /// Whether the text was changed by it: a suggestion dismissed, withdrawn or outdated left it as it was.
    var changedText: Bool { self == .edit || self == .wholeText || self == .accepted }
  }

  var id: String
  var date: Date
  var agent: String
  var kind: Kind
  /// What the text was, and what it became, each kept up to `keptText` units; the `cut` marks say when one was longer.
  var oldText: String
  var newText: String
  var oldCut: Bool
  var newCut: Bool
  /// The line the change starts on, counted from 1, in the text as it was before it.
  var line: Int
  /// How many places an edit_document changed (replace_all); 1 for the others.
  var replacements: Int
  /// For a whole text: the lines and paragraphs added and removed.
  var linesAdded: Int
  var linesRemoved: Int
  var paragraphsAdded: Int
  var paragraphsRemoved: Int
  /// When the person reverted it from the History; nil while it is not (an undo of the revert takes it back).
  var revertedAt: Date?
  var isReverted: Bool { revertedAt != nil }
  /// The text around each place the new text was put, as it was right after: what Revert finds the place by. One for
  /// each place of an edit, one for a whole text's lines. nil for the kinds that changed nothing.
  var anchors: [HistoryAnchor]?

  /// How much of each side is kept, in UTF-16 units: a few KB.
  static let keptText = 4000

  init(kind: Kind, agent: String, oldText: String, newText: String, line: Int, replacements: Int = 1, date: Date = Date()) {
    id = UUID().uuidString.lowercased()
    self.date = date
    self.agent = agent
    self.kind = kind
    (self.oldText, oldCut) = Self.bounded(oldText)
    (self.newText, newCut) = Self.bounded(newText)
    self.line = line
    self.replacements = replacements
    linesAdded = 0; linesRemoved = 0; paragraphsAdded = 0; paragraphsRemoved = 0
  }

  /// A whole text written (write_document): the lines that changed, whole, before and after, and how many lines and
  /// paragraphs went and came.
  static func wholeText(agent: String, oldLines: String, newLines: String, line: Int, date: Date = Date()) -> AgentHistoryEntry {
    var entry = AgentHistoryEntry(kind: .wholeText, agent: agent, oldText: oldLines, newText: newLines, line: line, date: date)
    let lines = changes(lines(of: oldLines), lines(of: newLines))
    entry.linesAdded = lines.added; entry.linesRemoved = lines.removed
    let paragraphs = changes(paragraphs(of: oldLines), paragraphs(of: newLines))
    entry.paragraphsAdded = paragraphs.added; entry.paragraphsRemoved = paragraphs.removed
    return entry
  }

  /// "+3 paragraphs, −1", or in lines when no paragraph came or went.
  var summary: String {
    let (added, removed, one) = paragraphsAdded + paragraphsRemoved > 0 ? (paragraphsAdded, paragraphsRemoved, "paragraph")
      : (linesAdded, linesRemoved, "line")
    let unit = { (count: Int) in count == 1 ? one : one + "s" }
    if added > 0, removed > 0 { return "+\(added) \(unit(added)), −\(removed)" }
    if added > 0 { return "+\(added) \(unit(added))" }
    if removed > 0 { return "−\(removed) \(unit(removed))" }
    return "no lines changed"
  }

  /// `text` up to `keptText` units, never through the middle of a letter, and whether it was cut.
  static func bounded(_ text: String) -> (String, Bool) {
    let units = text as NSString
    guard units.length > keptText else { return (text, false) }
    let end = units.rangeOfComposedCharacterSequence(at: keptText).location
    return (units.substring(to: end), true)
  }

  static func lines(of text: String) -> [String] {
    guard !text.isEmpty else { return [] }
    var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}\u{85}"))
    if lines.last == "" { lines.removeLast() }
    return lines
  }

  /// The text's paragraphs: its lines between blank lines, each as one string.
  static func paragraphs(of text: String) -> [String] {
    var result: [String] = [], current: [String] = []
    for line in lines(of: text) {
      if line.trimmingCharacters(in: .whitespaces).isEmpty {
        if !current.isEmpty { result.append(current.joined(separator: "\n")); current = [] }
      } else {
        current.append(line)
      }
    }
    if !current.isEmpty { result.append(current.joined(separator: "\n")) }
    return result
  }

  /// How many of `new` are not in `old`, and of `old` not in `new`, in order. A long rewrite is counted by its sizes,
  /// not compared line by line, so that a write of a whole book does not hold the app.
  static func changes(_ old: [String], _ new: [String]) -> (added: Int, removed: Int) {
    guard old.count <= 3000, new.count <= 3000 else { return (new.count, old.count) }
    let difference = new.difference(from: old)
    return (difference.insertions.count, difference.removals.count)
  }
}

/// Where a document's history is kept: by the file's whole path, or with an untitled text's draft.
nonisolated enum HistoryPlace: Hashable, Sendable {
  case file(String)
  case draft(String)
}

/// A change to a document's history, told to every window: the place, and its entries as they are now.
nonisolated struct AgentHistoryChange: Sendable {
  let place: HistoryPlace
  let entries: [AgentHistoryEntry]
}

/// The histories of the documents, for one settings folder. Everything is done on its queue, in order; the windows are
/// told of each change on the main thread (`didChange`).
final class AgentHistory {
  nonisolated static let kept = 200
  nonisolated static let didChange = Notification.Name("WriteMDAgentHistoryDidChange")
  let folder: URL
  let draftsFolder: URL
  private let disk: HistoryDisk
  private let queue = DispatchQueue(label: "writemd.agent-history", qos: .utility)

  init(settingsFolder: URL) {
    folder = settingsFolder.appendingPathComponent("history", isDirectory: true)
    draftsFolder = settingsFolder.appendingPathComponent("drafts", isDirectory: true)
    disk = HistoryDisk(folder: folder, draftsFolder: draftsFolder)
  }

  /// The place of a file at `path`, its links followed, or of the draft `draftID` when it has none.
  static func place(path: String?, draftID: String) -> HistoryPlace {
    guard let path else { return .draft(draftID) }
    return .file(real(path))
  }

  /// The whole path with links followed, as far as it is there: a file that was just renamed is not there any more, and
  /// its folder's links are followed all the same (/var and /private/var).
  static func real(_ path: String) -> String {
    var url = URL(fileURLWithPath: path).standardizedFileURL
    var rest: [String] = []
    while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
      rest.insert(url.lastPathComponent, at: 0)
      url = url.deletingLastPathComponent()
    }
    var resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
    for part in rest { resolved = (resolved as NSString).appendingPathComponent(part) }
    return resolved
  }

  /// The file a place's history is kept in.
  nonisolated static func file(of place: HistoryPlace, folder: URL, draftsFolder: URL) -> URL {
    switch place {
    case .file(let path):
      let hash = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
      return folder.appendingPathComponent(String(hash.prefix(32)) + ".json")
    case .draft(let id):
      return draftsFolder.appendingPathComponent(id + ".history.json")
    }
  }

  func file(of place: HistoryPlace) -> URL { Self.file(of: place, folder: folder, draftsFolder: draftsFolder) }

  func record(_ entry: AgentHistoryEntry, at place: HistoryPlace) {
    let disk = disk
    queue.async { [weak self] in
      let entries = disk.append(entry, at: place)
      self?.tell(place, entries)
    }
  }

  /// The entries of `place`, oldest first, handed to `then` on the main thread.
  func entries(at place: HistoryPlace, then: @escaping @MainActor ([AgentHistoryEntry]) -> Void) {
    let disk = disk
    queue.async {
      let entries = disk.entries(at: place)
      DispatchQueue.main.async { MainActor.assumeIsolated { then(entries) } }
    }
  }

  /// The entries of `place`, oldest first, read now: for an agent's list_history, and the tests.
  func entriesNow(at place: HistoryPlace) -> [AgentHistoryEntry] {
    let disk = disk
    return queue.sync { disk.entries(at: place) }
  }

  /// Clear History: the entries and the file.
  func clear(at place: HistoryPlace) {
    let disk = disk
    queue.async { [weak self] in
      disk.remove(at: place)
      self?.tell(place, [])
    }
  }

  /// A draft that went without being saved: its history goes with it.
  func forget(_ place: HistoryPlace) { clear(at: place) }

  /// The history of `from` becomes that of `to`, in place of what `to` had: a draft's at its first save, a file's when
  /// it is moved, renamed, or saved under another name (with `keepingOld`, the old file keeps its own too).
  func move(from: HistoryPlace, to: HistoryPlace, keepingOld: Bool = false) {
    guard from != to else { return }
    let disk = disk
    queue.async { [weak self] in
      guard let entries = disk.move(from: from, to: to, keepingOld: keepingOld) else { return }
      if !keepingOld { self?.tell(from, []) }
      self?.tell(to, entries)
    }
  }

  /// A file or a folder renamed or moved on disk from `old` to `new` (the Files view): its history, or the history of
  /// each file in it, goes along. Both are whole paths, `old` as it was.
  func renamed(from old: String, to new: String, folder isFolder: Bool) {
    let old = Self.real(old), new = Self.real(new)
    guard old != new else { return }
    if !isFolder { move(from: .file(old), to: .file(new)); return }
    let disk = disk
    queue.async { [weak self] in
      for (from, to, entries) in disk.moveFolder(from: old, to: new) {
        self?.tell(.file(from), [])
        self?.tell(.file(to), entries)
      }
    }
  }

  /// An entry reverted from the History, or its revert undone: kept with it.
  func setReverted(_ id: String, _ reverted: Bool, at place: HistoryPlace) {
    let disk = disk, date = reverted ? Date() : nil
    queue.async { [weak self] in
      guard let entries = disk.setReverted(id, date, at: place) else { return }
      self?.tell(place, entries)
    }
  }

  /// Waits until everything asked of the queue so far is done.
  func flush() { queue.sync {} }

  nonisolated private func tell(_ place: HistoryPlace, _ entries: [AgentHistoryEntry]) {
    DispatchQueue.main.async {
      NotificationCenter.default.post(name: Self.didChange, object: AgentHistoryChangeBox(AgentHistoryChange(place: place, entries: entries)))
    }
  }
}

/// A change carried by a notification, which takes an object.
nonisolated final class AgentHistoryChangeBox: NSObject, Sendable {
  let change: AgentHistoryChange
  init(_ change: AgentHistoryChange) { self.change = change }
}

/// What is on disk, and the entries read from it, touched only on the history's queue.
nonisolated final class HistoryDisk: @unchecked Sendable {
  let folder: URL
  let draftsFolder: URL
  /// The entries of each place read or written so far, oldest first.
  private var cache: [HistoryPlace: [AgentHistoryEntry]] = [:]

  private struct Saved: Codable {
    var path: String?
    var entries: [AgentHistoryEntry]
  }

  init(folder: URL, draftsFolder: URL) {
    self.folder = folder
    self.draftsFolder = draftsFolder
  }

  private func file(_ place: HistoryPlace) -> URL { AgentHistory.file(of: place, folder: folder, draftsFolder: draftsFolder) }

  func entries(at place: HistoryPlace) -> [AgentHistoryEntry] {
    if let cached = cache[place] { return cached }
    let read = (try? Data(contentsOf: file(place))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }?.entries ?? []
    cache[place] = read
    return read
  }

  func append(_ entry: AgentHistoryEntry, at place: HistoryPlace) -> [AgentHistoryEntry] {
    var entries = entries(at: place)
    entries.append(entry)
    if entries.count > AgentHistory.kept { entries.removeFirst(entries.count - AgentHistory.kept) }
    write(entries, at: place)
    return entries
  }

  func setReverted(_ id: String, _ date: Date?, at place: HistoryPlace) -> [AgentHistoryEntry]? {
    var entries = entries(at: place)
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
    entries[index].revertedAt = date
    write(entries, at: place)
    return entries
  }

  func remove(at place: HistoryPlace) {
    cache[place] = []
    try? FileManager.default.removeItem(at: file(place))
  }

  /// nil when `from` has no history: `to` keeps what it has.
  func move(from: HistoryPlace, to: HistoryPlace, keepingOld: Bool) -> [AgentHistoryEntry]? {
    let entries = entries(at: from)
    guard !entries.isEmpty else { return nil }
    write(entries, at: to)
    if !keepingOld { remove(at: from) }
    return entries
  }

  /// Every file under the folder `old`: its history moved under `new`.
  func moveFolder(from old: String, to new: String) -> [(String, String, [AgentHistoryEntry])] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    var moved: [(String, String, [AgentHistoryEntry])] = []
    for name in names where name.hasSuffix(".json") {
      let url = folder.appendingPathComponent(name)
      guard let saved = (try? Data(contentsOf: url)).flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }),
            let path = saved.path, path.hasPrefix(old + "/") else { continue }
      let to = new + path.dropFirst(old.count)
      cache[.file(path)] = saved.entries
      if let entries = move(from: .file(path), to: .file(to), keepingOld: false) { moved.append((path, to, entries)) }
    }
    return moved
  }

  private func write(_ entries: [AgentHistoryEntry], at place: HistoryPlace) {
    cache[place] = entries
    let url = file(place)
    var path: String?
    if case .file(let filePath) = place { path = filePath }
    guard let data = try? JSONEncoder().encode(Saved(path: path, entries: entries)) else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }
}

/// What a window keeps of its document's history while it is open.
final class DocumentHistory {
  /// Where its history is kept now: changes with the file the window shows.
  var place: HistoryPlace?
  /// The entries, oldest first, as last read or told.
  var entries: [AgentHistoryEntry] = []
  /// The entries a click found gone from the text.
  var gone: Set<String> = []
  var observer: NSObjectProtocol?
  /// Works out the Revert buttons again once the typing stops (HistoryRevert.swift).
  var revertTimer: Timer?
  /// Asks before Clear History, in a sheet on the window. The tests answer it themselves.
  var askToClear: @MainActor (DocumentWindowController, @escaping (Bool) -> Void) -> Void = DocumentWindowController.askClearHistoryWithSheet
}

extension DocumentWindowController {
  var historyStore: AgentHistory { store.agentHistory }

  func wireHistory() {
    history.place = AgentHistory.place(path: path, draftID: draftID)
    history.observer = NotificationCenter.default.addObserver(forName: AgentHistory.didChange, object: nil, queue: .main) { [weak self] note in
      guard let change = (note.object as? AgentHistoryChangeBox)?.change else { return }
      MainActor.assumeIsolated {
        guard let self, change.place == self.history.place else { return }
        self.history.entries = change.entries
        self.showHistory()
      }
    }
    review.onMode = { [weak self] mode in if mode == .history { self?.showHistory() } }
    review.history.onClick = { [weak self] entry in self?.showHistoryEntry(entry) }
    review.history.onRevert = { [weak self] entry in self?.revertHistoryEntry(entry) }
    review.history.onClear = { [weak self] in self?.clearHistory() }
    loadHistory()
  }

  func unwireHistory() {
    if let observer = history.observer { NotificationCenter.default.removeObserver(observer) }
    history.observer = nil
    history.revertTimer?.invalidate()
    history.revertTimer = nil
  }

  /// An agent's change to this document, kept in its history.
  func recordAgentChange(_ entry: AgentHistoryEntry) {
    historyStore.record(entry, at: history.place ?? AgentHistory.place(path: path, draftID: draftID))
  }

  /// The file the window shows, or its draft, changed: the history shown is that one's.
  func historyPlaceChanged() {
    let place = AgentHistory.place(path: path, draftID: draftID)
    guard place != history.place else { return }
    history.place = place
    history.entries = []
    history.gone = []
    showHistory()
    loadHistory()
  }

  private func loadHistory() {
    guard let place = history.place else { return }
    historyStore.entries(at: place) { [weak self] entries in
      guard let self, self.history.place == place else { return }
      self.history.entries = entries
      self.showHistory()
    }
  }

  /// The list made again, when it is the one on screen; otherwise when the switch comes to it.
  func showHistory() {
    guard review.mode == .history else { return }
    if review.history.entries != history.entries || review.history.views.count != history.entries.count {
      recheckGone()
      review.history.show(history.entries, gone: history.gone, revertable: revertableEntries())
    } else {
      refreshRevertable()
    }
  }

  /// The Review view on its History.
  func showHistoryView() {
    store.setSidebarView(.review)
    applySidebar()
    review.set(mode: .history)
    showHistory()
  }

  /// A click on an entry: its text selected in the editor, when it is still there near the line it was on; otherwise
  /// the entry says it is gone. True when it was found.
  @discardableResult
  func showHistoryEntry(_ entry: AgentHistoryEntry) -> Bool {
    let text = textView.string as NSString
    let range = Self.place(of: entry, in: text)
    let isGone = range == nil
    if isGone { history.gone.insert(entry.id) } else { history.gone.remove(entry.id) }
    review.history.view(for: entry.id)?.showGone(isGone)
    guard let range else { return false }
    if viewMode == .preview { show(viewMode: .unified) }
    window.contentView?.layoutSubtreeIfNeeded()
    textView.setSelectedRange(range)
    textView.scrollRangeToVisible(range)
    window.makeFirstResponder(textView)
    return true
  }

  /// Where an entry's text is now: what it put there (what it left there, for a suggestion not taken), the place
  /// nearest the line it was on. A removal, with nothing put in its place, is a caret at the start of its line.
  static func place(of entry: AgentHistoryEntry, in text: NSString) -> NSRange? {
    var wanted = entry.kind.changedText ? entry.newText : entry.oldText
    if entry.kind == .wholeText {
      // the first line of what it wrote that has words in it: enough to find the place by
      wanted = AgentHistoryEntry.lines(of: wanted).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }
    guard !wanted.isEmpty else {
      guard entry.line >= 1 else { return nil }
      let start = AgentTools.location(line: entry.line, column: 1, in: text)
      return NSRange(location: start, length: 0)
    }
    // near the line it was on, as Revert looks for it (HistoryRevert.nearest)
    return HistoryRevert.nearest(wanted, to: entry.line, in: text, lines: LineIndex(text))?.first
  }

  /// Clear History: asked first, then the entries and their file go.
  func clearHistory() {
    guard let place = history.place, !history.entries.isEmpty else { return }
    history.askToClear(self) { [weak self] clear in
      guard clear, let self else { return }
      self.history.gone = []
      self.historyStore.clear(at: place)
    }
  }

  static func askClearHistoryWithSheet(_ controller: DocumentWindowController, _ answer: @escaping (Bool) -> Void) {
    let alert = NSAlert()
    alert.messageText = "Clear the history of agent changes to “\(controller.name)”?"
    alert.informativeText = "What agents changed in this document will no longer be listed, and the record is removed from this Mac. The text stays as it is."
    alert.addButton(withTitle: "Clear History")
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: controller.window) { response in answer(response == .alertFirstButtonReturn) }
  }
}
