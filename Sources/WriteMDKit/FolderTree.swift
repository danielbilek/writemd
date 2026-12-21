/* The open folder as a tree of rows, for the Files view of the sidebar (FilesView.swift): its folders, and the Markdown
   and text files Write.md opens, read a folder at a time as each is expanded, so that a folder of a thousand folders
   costs its own listing until one of them is opened. A folder is listed away from the main thread. When what is in a
   folder changes, on disk or by the app, only the rows that went or came move: those under the folder that changed,
   and the tree is never made again whole. */

import AppKit
import WriteMDEditor

/// One thing in a folder as the tree keeps it.
nonisolated struct FolderEntry: Equatable, Sendable {
  var name: String
  var isFolder: Bool
  /// A folder named `<name>.assets`, where Write.md keeps a document's pictures (DocumentPictures.swift).
  var isPictures: Bool
}

/// What a folder holds as the tree shows it, and how many entries there are past the cap of one folder.
nonisolated struct FolderListing: Sendable, Equatable {
  var entries: [FolderEntry]
  var more: Int
}

// MARK: reading

nonisolated enum FolderRead {
  /// The most entries one folder lists; past that, its last row says how many more there are.
  static let cap = 2_000
  /// For the tests: how many folders were listed.
  nonisolated(unsafe) static var listings = 0

  /// `folder` as the tree shows it: its folders first, then its Markdown and text files, each alphabetical as Finder
  /// sorts them. Dot files and files of other kinds are left out, except inside a pictures folder, which shows whatever
  /// it holds: its rows are its pictures.
  static func listing(of folder: URL, pictures: Bool) throws -> FolderListing {
    listings += 1
    let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
    var entries: [FolderEntry] = []
    for url in urls {
      let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
      if isFolder {
        entries.append(FolderEntry(name: url.lastPathComponent, isFolder: true, isPictures: url.pathExtension.lowercased() == "assets"))
      } else if pictures || PastedContent.documentExtensions.contains(url.pathExtension.lowercased()) {
        entries.append(FolderEntry(name: url.lastPathComponent, isFolder: false, isPictures: false))
      }
    }
    entries.sort(by: order)
    return FolderListing(entries: Array(entries.prefix(cap)), more: max(0, entries.count - cap))
  }

  /// Folders before files, each as Finder sorts them: alphabetical, whatever the case, with numbers in order.
  static func order(_ one: FolderEntry, _ other: FolderEntry) -> Bool {
    if one.isFolder != other.isFolder { return one.isFolder }
    return one.name.localizedStandardCompare(other.name) == .orderedAscending
  }

  static func same(_ one: FolderEntry, _ other: FolderEntry) -> Bool {
    one.name == other.name && one.isFolder == other.isFolder && one.isPictures == other.isPictures
  }
}

/// Lists folders, one at a time, away from the main thread. What Foundation lets go of only at a pool's end is let go
/// of after each listing: 21,000 URLs with their read properties stayed in the process's memory otherwise.
actor FolderReader {
  static let shared = FolderReader()

  func listing(of folder: URL, pictures: Bool) -> FolderListing? {
    autoreleasepool { try? FolderRead.listing(of: folder, pictures: pictures) }
  }
}

// MARK: the tree

/// A row of the tree: a folder, which holds rows of its own once it is opened, a file, or the "N more…" at the end of
/// a folder that holds more than it lists.
final class FolderNode {
  enum Kind: Equatable { case folder(pictures: Bool), file, more }

  let kind: Kind
  var name: String
  private(set) weak var parent: FolderNode?
  /// The root only: where it is, as it was given.
  private let ownPath: String?
  let depth: Int
  /// A folder left open: its rows are in the tree.
  var expanded = false
  /// What the folder holds, once it was read; nil before.
  var children: [FolderNode]?
  /// The "N more…" row at the end of a folder that holds more than it lists.
  var moreRow: FolderNode?
  /// The listings asked for so far: an answer from before the last one is dropped.
  var listing = 0
  /// Where it is, with links followed: what FSEvents names a folder by, and what a window's file is told by.
  lazy var realPath: String = DocumentPictures.real(self.url)

  init(entry: FolderEntry, parent: FolderNode) {
    kind = entry.isFolder ? .folder(pictures: entry.isPictures) : .file
    name = entry.name
    self.parent = parent
    ownPath = nil
    depth = parent.depth + 1
  }

  init(more count: Int, parent: FolderNode) {
    kind = .more
    name = "\(count) more…"
    self.parent = parent
    ownPath = nil
    depth = parent.depth + 1
  }

  init(root path: String) {
    kind = .folder(pictures: false)
    name = (path as NSString).lastPathComponent
    parent = nil
    ownPath = path
    depth = -1   // what it holds is the top of the tree
    expanded = true
  }

  var isFolder: Bool { if case .folder = kind { return true }; return false }
  var isPictures: Bool { if case .folder(let pictures) = kind { return pictures }; return false }
  var isMore: Bool { if case .more = kind { return true }; return false }
  var path: String { parent.map { $0.path + "/" + name } ?? ownPath! }
  var url: URL { URL(fileURLWithPath: path) }
  var entry: FolderEntry { FolderEntry(name: name, isFolder: isFolder, isPictures: isPictures) }
}

/// The open folder as rows, from top to bottom, and what moves in them when a folder's contents change.
final class FolderTree {
  /// What changed in the rows: those that went, and those that came, as the rows are after the change. The table takes
  /// the ones away first, then puts the others in.
  struct Change: Equatable {
    var removed = IndexSet()
    var inserted = IndexSet()
  }

  /// The rows shown, from top to bottom.
  private(set) var rows: [FolderNode] = []
  /// The folder shown; nil when there is none.
  private(set) var root: FolderNode?

  /// After rows went or came.
  var onChange: ((Change) -> Void)?
  /// After the folder shown could not be read.
  var onUnreadable: (() -> Void)?
  /// Whether the folder at this path was left open the last time it was shown. The settings keep it (SettingsStore).
  var isExpanded: (String) -> Bool = { _ in false }
  /// Lists a folder, and hands back what it holds, or nil when it could not be read. The tests can count.
  var read: (URL, Bool, @escaping @MainActor (FolderListing?) -> Void) -> Void = { url, pictures, done in
    Task { @MainActor in done(await FolderReader.shared.listing(of: url, pictures: pictures)) }
  }

  /// The folders that were read, by where they are with links followed: what a change on disk is looked up by.
  private var opened: [String: FolderNode] = [:]
  /// Counted up when the folder shown changes: an answer asked for before is dropped.
  private var epoch = 0

  // MARK: the folder shown

  /// Shows the folder at `path`, or none with nil. It is read at once, and nothing under it until a folder is opened.
  func setRoot(_ path: String?) {
    epoch += 1
    var change = Change()
    change.removed = IndexSet(rows.indices)
    forget(root)
    root = path.map { FolderNode(root: $0) }
    rows = []
    onChange?(change)
    if let root { load(root) }
  }

  /// The same folder `other` shows, as far as it has read it, with the same folders open, at once and without reading
  /// the disk: for a new window or tab on the same folder, whose tree is then whole on its first layout. The rows come
  /// in one insertion; a reading asked for before is dropped.
  func copy(of other: FolderTree) {
    guard let source = other.root else { return }
    epoch += 1
    var change = Change()
    change.removed = IndexSet(rows.indices)
    forget(root)
    let made = FolderNode(root: source.path)
    copyChildren(of: source, into: made)
    root = made
    rows = []
    flatten(made, into: &rows)
    change.inserted = IndexSet(rows.indices)
    onChange?(change)
  }

  private func copyChildren(of source: FolderNode, into node: FolderNode) {
    if let children = source.children {
      node.children = children.map { child in
        let copied = FolderNode(entry: child.entry, parent: node)
        copied.expanded = child.expanded
        if child.isFolder { copyChildren(of: child, into: copied) }
        return copied
      }
      opened[node.realPath] = node
    }
    if let more = source.moreRow {
      let copied = FolderNode(more: 0, parent: node)
      copied.name = more.name
      node.moreRow = copied
    }
  }

  /// The folder as it is on disk now: read again, and each folder under it that was opened too. For when the view is
  /// shown again after a while on a disk FSEvents does not report, such as a network volume.
  func refreshAll() {
    guard let root else { return }
    load(root)
    for node in opened.values where node !== root { load(node) }
  }

  /// A change on disk in the folders at `paths`, as FSEvents names them: each of them that was opened is read again.
  /// `everything`: something changed under the folder shown without saying where, or the folder itself was moved or
  /// went: all of it is read again.
  func refresh(_ paths: [String], everything: Bool) {
    guard let root else { return }
    if everything {
      refreshAll()
      return
    }
    for path in paths {
      let real = DocumentPictures.real(URL(fileURLWithPath: path))
      if real == root.realPath { load(root) } else if let node = opened[real] { load(node) }
    }
  }

  // MARK: finding rows

  /// The row of the file or folder at `path`, when it is on screen; a file inside a closed folder is not.
  func node(atPath path: String) -> FolderNode? {
    if let row = rows.first(where: { $0.path == path }) { return row }
    let real = DocumentPictures.real(URL(fileURLWithPath: path))
    return rows.first { $0.realPath == real }
  }

  func row(of node: FolderNode) -> Int? { rows.firstIndex { $0 === node } }

  // MARK: opening and closing a folder

  func setExpanded(_ node: FolderNode, _ expanded: Bool) {
    guard node.isFolder, node.expanded != expanded else { return }
    let was = visibleRows(under: node)
    node.expanded = expanded
    replaceRows(under: node, was: was)
    if expanded, node.children == nil { load(node) }
  }

  // MARK: changes made by the app

  /// A file or folder `entry` made by the app inside `parent`: it is put among the rows where it sorts. A folder not
  /// read yet is read, and the new row comes with its listing.
  @discardableResult
  func insert(_ entry: FolderEntry, in parent: FolderNode) -> FolderNode {
    let node = FolderNode(entry: entry, parent: parent)
    place(node, in: parent)
    return node
  }

  /// `node` went away, to the Trash: its rows go with it.
  func remove(_ node: FolderNode) {
    guard let parent = node.parent else { return }
    let was = visibleRows(under: parent)
    parent.children?.removeAll { $0 === node }
    forget(node)
    replaceRows(under: parent, was: was)
  }

  /// `node` was renamed on disk: its rows go, and come back where its new name sorts, with what it holds.
  func rename(_ node: FolderNode, to name: String) {
    guard let parent = node.parent else { return }
    let held = node.children, wasOpen = node.expanded
    remove(node)
    node.name = name
    node.realPath = DocumentPictures.real(node.url)
    place(node, in: parent, held: held, wasOpen: wasOpen)
  }

  private func place(_ node: FolderNode, in parent: FolderNode, held: [FolderNode]? = nil, wasOpen: Bool = false) {
    guard let siblings = parent.children else {
      load(parent)   // not read yet: the row comes with the listing
      return
    }
    let was = visibleRows(under: parent)
    let index = siblings.firstIndex { Self.sorts(node, $0) } ?? siblings.count
    parent.children?.insert(node, at: index)
    if node.isFolder {
      node.expanded = wasOpen || isExpanded(node.path)
      node.children = nil
      node.moreRow = nil
      if let held {
        adopt(held, under: node)
        opened[node.realPath] = node   // what it holds was read: it is read again when the disk changes
      }
      if node.expanded, node.children == nil { load(node) }
    }
    replaceRows(under: parent, was: was)
  }

  /// Rows that were under a node before it was renamed are its again, each under its new path.
  private func adopt(_ children: [FolderNode], under node: FolderNode) {
    node.children = children
    for child in children {
      child.realPath = DocumentPictures.real(child.url)
      if child.isFolder {
        if child.children != nil { opened[child.realPath] = child }
        if let held = child.children { adopt(held, under: child) }
      }
    }
  }

  /// Folders before files, each as Finder sorts them.
  private static func sorts(_ one: FolderNode, _ other: FolderNode) -> Bool {
    if one.isFolder != other.isFolder { return one.isFolder }
    return one.name.localizedStandardCompare(other.name) == .orderedAscending
  }

  // MARK: reading

  private func load(_ node: FolderNode) {
    node.listing += 1
    let generation = node.listing, epoch = self.epoch
    let pictures = node.isPictures
    read(node.url, pictures) { [weak self, weak node] listing in
      guard let self, let node, node.listing == generation, epoch == self.epoch, self.isInTree(node) else { return }
      self.apply(listing, to: node)
    }
  }

  /// What was read of `node` becomes its rows, and the folders in it that were left open are read too. Nil: it could
  /// not be read; the folder shown says so, one under it keeps what it had until it is opened again.
  private func apply(_ listing: FolderListing?, to node: FolderNode) {
    guard let listing else {
      if node === root { onUnreadable?() }
      return
    }
    let was = visibleRows(under: node)
    let kept = node.children ?? []
    let known = Dictionary(kept.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    let wanted = Dictionary(listing.entries.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    for old in kept {
      guard let entry = wanted[old.name], FolderRead.same(entry, old.entry) else { forget(old); continue }
    }
    node.children = listing.entries.map { entry in
      guard let same = known[entry.name], FolderRead.same(entry, same.entry) else {
        let made = FolderNode(entry: entry, parent: node)
        if made.isFolder { made.expanded = isExpanded(made.path) }
        return made
      }
      return same
    }
    if listing.more > 0 {
      if let row = node.moreRow {
        row.name = "\(listing.more) more…"
      } else {
        node.moreRow = FolderNode(more: listing.more, parent: node)
      }
    } else {
      node.moreRow = nil
    }
    opened[node.realPath] = node
    for child in node.children! where child.isFolder && child.expanded && child.children == nil { load(child) }
    replaceRows(under: node, was: was)
  }

  /// The rows that show what `node` holds, as they are now: none when the folder is closed or not on screen.
  private func visibleRows(under node: FolderNode) -> [FolderNode] {
    guard node.expanded, node.children != nil, isOnScreen(node) else { return [] }
    var found: [FolderNode] = []
    flatten(node, into: &found)
    return found
  }

  private func flatten(_ node: FolderNode, into rows: inout [FolderNode]) {
    for child in node.children ?? [] {
      rows.append(child)
      if child.isFolder, child.expanded, child.children != nil { flatten(child, into: &rows) }
    }
    if let more = node.moreRow { rows.append(more) }
  }

  /// Whether `node` is in the tree as it is now, under the folder shown.
  private func isInTree(_ node: FolderNode) -> Bool {
    var child = node
    while let parent = child.parent {
      if parent.children?.contains(where: { $0 === child }) != true { return false }
      child = parent
    }
    return child === root
  }

  /// Whether what `node` holds can be on screen: it is in the tree, and every folder above it is open.
  private func isOnScreen(_ node: FolderNode) -> Bool {
    var child = node
    while let parent = child.parent {
      guard parent.expanded, parent.children?.contains(where: { $0 === child }) == true else { return false }
      child = parent
    }
    return child === root
  }

  /// The rows under `node` become what it holds now; `was` is what they were. Only those rows move.
  private func replaceRows(under node: FolderNode, was: [FolderNode]) {
    guard isOnScreen(node) else { return }
    var now: [FolderNode] = []
    if node.expanded { flatten(node, into: &now) }
    let start = node === root ? 0 : (row(of: node) ?? -1) + 1
    guard start >= 0, start + was.count <= rows.count else { return }
    var change = Change()
    let oldIDs = Set(was.map(ObjectIdentifier.init)), newIDs = Set(now.map(ObjectIdentifier.init))
    change.removed = IndexSet(was.indices.filter { !newIDs.contains(ObjectIdentifier(was[$0])) }.map { start + $0 })
    for (index, row) in now.enumerated() where !oldIDs.contains(ObjectIdentifier(row)) { change.inserted.insert(start + index) }
    rows.replaceSubrange(start..<(start + was.count), with: now)
    onChange?(change)
  }

  /// Forgets `node` and what was read under it: they are not in the tree any more.
  private func forget(_ node: FolderNode?) {
    guard let node else { return }
    if node.isFolder { opened[node.realPath] = nil }
    for child in node.children ?? [] { forget(child) }
  }
}
