/* The Files view of the sidebar (SidebarColumn.swift): the open folder as a tree, its folders opened one at a time
   (FolderTree.swift), with the file the window shows marked and a dot on files with unsaved changes in any window. A
   click opens a file as ⌘O does; the context menu makes, renames and moves to the Trash (FileActions.swift); a file
   dragged into the text becomes a link, and a file or folder dragged onto a folder of the tree is moved there. It follows the disk through FSEvents (FolderWatch.swift). Its rows are made as
   they are scrolled to and used again, and its sizes are its own, as the outline's are: the text's zoom does not
   reach it. */
import AppKit
import WriteMDEditor

/// The rows' list: a press on a row is a click when the mouse is let go on the row without having moved (a file is
/// opened, a folder opens or closes); a press that moves is a drag of the file or folder, which puts its address on
/// the pasteboard. A right click gives its row's menu, and the keys stay with the text.
final class FilesTableView: NSTableView {
  var onPress: ((_ row: Int) -> Void)?
  var onClick: ((_ row: Int, _ modifiers: NSEvent.ModifierFlags) -> Void)?
  var menuForRow: ((Int?) -> NSMenu?)?
  /// The field a name is renamed in, laid over a row: it takes its own clicks.
  weak var overlay: NSView?
  /// The row pressed and where, until it becomes a click or a drag.
  private var press: (row: Int, point: NSPoint)?
  /// For the tests: how many times the whole list was made again.
  private(set) var reloads = 0

  override func reloadData() {
    reloads += 1
    super.reloadData()
  }

  override var acceptsFirstResponder: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// A click anywhere in a row is the list's, except on the triangle that opens a folder, which is the triangle's.
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard frame.contains(point), !isHidden, let superview else { return nil }
    let local = convert(point, from: superview)
    if let overlay, !overlay.isHidden, overlay.frame.contains(local) { return overlay }
    let row = row(at: local)
    if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView, !cell.disclosure.isHidden,
       (cell.triangleX..<(cell.triangleX + FilesCellView.triangleWidth)).contains(local.x) {
      return cell.disclosure
    }
    return self
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let row = row(at: point)
    press = row >= 0 ? (row, point) : nil
    if row >= 0 { onPress?(row) }
  }

  /// The mouse moved since the press: a drag of the file or folder pressed.
  override func mouseDragged(with event: NSEvent) {
    guard let press else { return }
    let point = convert(event.locationInWindow, from: nil)
    guard hypot(point.x - press.point.x, point.y - press.point.y) > 4, let item = draggingItem(forRow: press.row) else { return }
    self.press = nil
    beginDraggingSession(with: [item], event: event, source: self)
  }

  /// What a drag of the row carries and shows, as NSTableView's own drags do: its address, and a picture of the row's
  /// line where the row is. AppKit's drag session needs both, and raises without them. Nil for a row that cannot be
  /// dragged.
  func draggingItem(forRow row: Int) -> NSDraggingItem? {
    guard let writer = (dataSource as? NSTableViewDataSource)?.tableView?(self, pasteboardWriterForRow: row) else { return nil }
    let item = NSDraggingItem(pasteboardWriter: writer)
    var frame = rect(ofRow: row)
    var image: NSImage?
    if let cell = view(atColumn: 0, row: row, makeIfNecessary: true), cell.bounds.width > 0, cell.bounds.height > 0,
       let picture = cell.bitmapImageRepForCachingDisplay(in: cell.bounds) {
      cell.cacheDisplay(in: cell.bounds, to: picture)
      let drawn = NSImage(size: cell.bounds.size)
      drawn.addRepresentation(picture)
      image = drawn
      frame = convert(cell.bounds, from: cell)
    }
    // a line not laid out yet: its place, at least a point, and a picture as big
    if frame.width < 1 || frame.height < 1 { frame.size = NSSize(width: max(frame.width, 1), height: max(frame.height, 1)) }
    item.setDraggingFrame(frame, contents: image ?? NSImage(size: frame.size))
    return item
  }

  /// Let go on the row the press was on, having moved nowhere: a click.
  override func mouseUp(with event: NSEvent) {
    guard let press else { return }
    self.press = nil
    if row(at: convert(event.locationInWindow, from: nil)) == press.row { onClick?(press.row, event.modifierFlags) }
  }

  /// What a drag of a file offers: a copy outside the app (to another program, to Finder), and in it a copy (a link in
  /// the text) or a move (onto a folder of the tree).
  override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
    context == .withinApplication ? [.copy, .move] : .copy
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    menuForRow?(row(at: convert(event.locationInWindow, from: nil)))
  }

  override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }
}

/// A row: the triangle that opens a folder (a file has an empty place where it would be), a folder's icon, the name,
/// and the dot of a file with unsaved changes. The cell is what VoiceOver reads, with its kind and state.
final class FilesCellView: NSTableCellView {
  static let triangleWidth: CGFloat = 14, iconWidth: CGFloat = 16, iconGap: CGFloat = 4

  let disclosure = NSButton()
  let icon = NSImageView()
  let label = NSTextField(labelWithString: "")
  let dot = NSTextField(labelWithString: "●")
  /// How deep in the tree the row is.
  private(set) var depth = 0
  /// Where the triangle starts, in the cell: told without waiting for the cell's layout.
  var triangleX: CGFloat { FilesView.rowInset + CGFloat(depth) * FilesView.levelIndent }
  /// The triangle pressed: the folder of the row opens or closes.
  var onToggle: (() -> Void)?
  private var indent: NSLayoutConstraint!
  /// A file's name comes right after the triangle's place, a folder's after its icon.
  private var afterTriangle: NSLayoutConstraint!
  private var afterIcon: NSLayoutConstraint!

  init() {
    super.init(frame: .zero)
    disclosure.isBordered = false
    disclosure.title = ""
    disclosure.target = self
    disclosure.action = #selector(toggled)
    disclosure.refusesFirstResponder = true
    disclosure.setAccessibilityElement(false)
    disclosure.imageScaling = .scaleNone
    icon.imageScaling = .scaleNone
    icon.setAccessibilityElement(false)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.font = FilesView.font
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    dot.font = NSFont.systemFont(ofSize: 8)
    dot.setAccessibilityElement(false)
    for view in [disclosure, icon, label, dot] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    textField = label
    indent = disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FilesView.rowInset)
    afterTriangle = label.leadingAnchor.constraint(equalTo: disclosure.trailingAnchor)
    afterIcon = label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Self.iconGap)
    NSLayoutConstraint.activate([
      indent,
      disclosure.widthAnchor.constraint(equalToConstant: Self.triangleWidth),
      disclosure.heightAnchor.constraint(equalTo: heightAnchor),
      icon.leadingAnchor.constraint(equalTo: disclosure.trailingAnchor),
      icon.widthAnchor.constraint(equalToConstant: Self.iconWidth),
      icon.heightAnchor.constraint(equalToConstant: Self.iconWidth),
      icon.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      dot.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
      dot.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 1),
      dot.widthAnchor.constraint(equalToConstant: 8),
      dot.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -FilesView.rowInset),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }

  @objc private func toggled(_ sender: Any?) { onToggle?() }

  func show(_ node: FolderNode, color: NSColor, marks: NSColor, unsaved: Bool) {
    label.stringValue = node.name
    label.textColor = color
    // the whole name, when the column cuts it short
    toolTip = node.isMore ? nil : node.name
    depth = node.depth
    indent.constant = FilesView.rowInset + CGFloat(node.depth) * FilesView.levelIndent
    let folder = node.isFolder
    disclosure.isHidden = !folder
    icon.isHidden = !folder
    afterTriangle.isActive = !folder
    afterIcon.isActive = folder
    if folder {
      icon.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
      icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
      icon.contentTintColor = marks
      disclosure.image = NSImage(systemSymbolName: node.expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
      disclosure.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
      disclosure.contentTintColor = marks
    }
    dot.isHidden = !unsaved
    dot.textColor = marks
    var spoken = node.name
    if !node.isMore {
      spoken += ", " + (folder ? (node.isPictures ? "folder of pictures" : "folder") : "file")
      if folder {
        spoken += node.expanded ? ", expanded" : ", collapsed"
      } else if unsaved {
        spoken += ", unsaved"
      }
    }
    setAccessibilityLabel(spoken)
    label.setAccessibilityLabel(spoken)
    if folder { setAccessibilityExpanded(node.expanded) }
  }
}

final class FilesView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
  static let font = NSFont.systemFont(ofSize: 13)
  static let rowHeight: CGFloat = 24, rowInset: CGFloat = 10, levelIndent: CGFloat = 14, sideInset: CGFloat = 8

  let store: SettingsStore
  let tree = FolderTree()
  let caption = NSTextField(labelWithString: "")
  /// A line under the caption when there is nothing to list and a reason a person should know.
  let detail = NSTextField(labelWithString: "")
  let plus = NSButton(title: "+", target: nil, action: nil)
  let empty = NSTextField(labelWithString: "")
  let scrollView = NSScrollView()
  let table = FilesTableView()
  let renameField = NSTextField()
  private var captionTop: NSLayoutConstraint!

  /// Opens a file as a click on its row does: in a new tab of the window it was chosen in, after its current tab,
  /// whatever the Mac's tab setting; or in a window of its own with ⌘-click or the menu. A file a window shows already
  /// is brought forward, and an empty untitled tab in front takes it. The window that shows it is handed back.
  var openFile: ((_ path: String, _ inNewWindow: Bool) -> DocumentWindowController?)?
  /// A file was renamed on disk from `old` to `new`: each window showing it follows. `pictures`: its pictures folder
  /// was renamed with it, and the links to it are renamed too.
  var fileRenamed: ((_ old: String, _ new: String, _ pictures: Bool) -> Void)?
  /// A file, or a folder with what is in it, went to the Trash: a window showing one of them keeps its text as an
  /// untitled text.
  var fileTrashed: ((_ path: String, _ folder: Bool) -> Void)?
  /// A file, or a folder with what is in it, went to the Trash to make room for one moved in its place (Replace): a
  /// window showing one of them closes when it has no unsaved changes, and keeps its text as an untitled text when it
  /// has.
  var fileReplaced: ((_ path: String, _ folder: Bool) -> Void)?
  /// The paths of the files shown in any window that have unsaved changes.
  var editedPaths: () -> Set<String> = { [] }
  /// Asks before a file goes to the Trash; `answer` says whether it may. The real one is a sheet on the window.
  var askToTrash: (@MainActor (_ name: String, _ folder: Bool, _ answer: @escaping (Bool) -> Void) -> Void)?
  /// Asks what to do when an item dragged into a folder has a name that is there already: its name, the folder's, and
  /// whether it is a folder. The real one is a sheet on the window.
  var askOnClash: (@MainActor (_ name: String, _ folder: String, _ isFolder: Bool, _ answer: @escaping (FileActions.Clash) -> Void) -> Void)?
  /// Whether a window shows the file at `path`: a document moved under a new name whose window is not open has its
  /// links to its pictures renamed on disk.
  var isOpen: (String) -> Bool = { _ in false }
  /// Tells the person of a file that could not be made, renamed or moved.
  var tell: (_ message: String, _ detail: String) -> Void = { _, _ in }
  /// The keys go back to the text after a name was renamed.
  var keysToText: () -> Void = {}
  /// For the tests: how many rows went or came in all. A change on disk moves the rows that changed and no others.
  private(set) var movedRows = 0

  /// The folder shown: the one opened with File > Open Folder…, or the document's.
  private(set) var folder: URL?
  private var current: String?
  /// Where the current file is with links followed, as its row is found among rows named another way (/var, /private/var).
  private var currentReal: String?
  /// The paths with unsaved changes, with links followed, as rows are compared.
  private var edited: Set<String> = []
  private var unreadable = false
  private var isShown = false
  private var watch: FolderWatch?
  /// The row whose name is being renamed now, and a row whose name is to be as soon as it is on screen.
  private var renaming: FolderNode?
  private var pendingRename: String?
  /// The view renaming now, in any window: when another starts, this one's rename ends.
  private static weak var renamingView: FilesView?

  init(store: SettingsStore) {
    self.store = store
    super.init(frame: .zero)
    tree.isExpanded = { [store] path in store.isFolderExpanded(path) }
    tree.onChange = { [weak self] change in self?.rowsChanged(change) }
    tree.onUnreadable = { [weak self] in
      self?.unreadable = true
      self?.showState()
    }
    plus.isBordered = false
    plus.refusesFirstResponder = true
    plus.target = self
    plus.action = #selector(plusPressed)
    plus.toolTip = "New File"
    plus.setAccessibilityLabel("New File")
    empty.font = Self.font
    detail.font = Self.font
    detail.maximumNumberOfLines = 2
    renameField.identifier = NSUserInterfaceItemIdentifier("writemd.rename")
    renameField.font = Self.font
    // drawn as the row's own name is, without a bezel's inset, so that the name stays where it was
    renameField.isBezeled = false
    renameField.isBordered = false
    renameField.drawsBackground = true
    renameField.usesSingleLineMode = true
    renameField.lineBreakMode = .byTruncatingTail
    renameField.delegate = self
    renameField.translatesAutoresizingMaskIntoConstraints = false
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.headerView = nil
    table.style = .plain
    table.rowHeight = Self.rowHeight
    table.intercellSpacing = .zero
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .none
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.focusRingType = .none
    table.dataSource = self
    table.delegate = self
    table.overlay = renameField
    table.registerForDraggedTypes([Self.movingType])
    table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
    table.onClick = { [weak self] row, modifiers in self?.clicked(row, modifiers: modifiers) }
    table.menuForRow = { [weak self] row in self?.menu(row) }
    table.setAccessibilityLabel("Files")
    table.setAccessibilityRoleDescription("outline of files")
    scrollView.documentView = table
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.scrollerStyle = .overlay
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentView.drawsBackground = false
    table.addSubview(renameField)
    renameField.isHidden = true

    for view in [caption, plus, detail, scrollView, empty] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    captionTop = caption.topAnchor.constraint(equalTo: topAnchor, constant: 10)
    NSLayoutConstraint.activate([
      caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset + Self.rowInset),
      captionTop,
      plus.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset - 2),
      plus.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
      plus.widthAnchor.constraint(equalToConstant: 22),
      plus.heightAnchor.constraint(equalToConstant: 18),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
      scrollView.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 6),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      empty.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      empty.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 10),
      detail.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.sideInset - Self.rowInset),
      detail.topAnchor.constraint(equalTo: empty.bottomAnchor, constant: 2),
    ])
    setAccessibilityElement(false)
    showState()
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The caption as far from the top as the switch above it leaves room.
  func insetCaption(by top: CGFloat) { captionTop.constant = top }

  // MARK: what it shows

  /// Shows `folder`: the one opened with File > Open Folder…, or the document's, or none. The same folder again is left
  /// as it is, for FSEvents keeps it current while it is shown, unless `reread`.
  func show(folder: URL?, reread: Bool = false) {
    if !reread, folder == self.folder, unreadable == false { return }
    endRename(commit: true)
    pendingRename = nil
    self.folder = folder
    unreadable = false
    tree.setRoot(folder?.path)
    restartWatch()
    showState()
  }

  /// The tree of `other`, a Files view on the same folder, taken over at once: a new tab opened from it shows the
  /// folder whole on its first layout, with no empty frame while its own reading of the disk is under way.
  func adoptTree(from other: FilesView) {
    guard let folder, other.folder?.standardizedFileURL == folder.standardizedFileURL, other.tree.root != nil, other.unreadable == false else { return }
    unreadable = false
    tree.copy(of: other.tree)
  }

  /// The file the window shows, marked in the tree.
  func setCurrentPath(_ path: String?) {
    guard path != current else { return }
    current = path
    currentReal = path.map { DocumentPictures.real(URL(fileURLWithPath: $0)) }
    restyleVisible()
  }

  /// Which files have unsaved changes changed: the dots again.
  func refreshMarks() {
    edited = Set(editedPaths().map { DocumentPictures.real(URL(fileURLWithPath: $0)) })
    restyleVisible()
  }

  /// Shown in its window: the folder is read again, as FSEvents may have missed a change while it was not, and watched.
  func becameVisible() {
    isShown = true
    refreshMarks()
    restartWatch()
    if let folder {
      if unreadable || tree.root == nil { tree.setRoot(folder.path) } else { tree.refresh([folder.path], everything: false) }
    }
    // a name waiting for its row, which is there already: named now, not after the reading
    if pendingRename != nil { revealRename() }
  }

  /// Hidden: nothing is watched while nothing can be seen.
  func becameHidden() {
    isShown = false
    endRename(commit: true)
    watch?.stop()
    watch = nil
  }

  func apply(_ palette: Palette) {
    self.palette = palette
    plus.attributedTitle = NSAttributedString(string: "+", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: palette.textMuted])
    empty.textColor = palette.textSecondary
    detail.textColor = palette.textMuted
    renameField.textColor = palette.text
    renameField.backgroundColor = palette.bgElevated
    showState()
    restyleVisible()
  }

  private func restartWatch() {
    watch?.stop()
    watch = nil
    guard isShown, let folder else { return }
    watch = FolderWatch(path: DocumentPictures.real(folder)) { [weak self] paths, everything in
      self?.tree.refresh(paths, everything: everything)
    }
    watch?.start()
  }

  /// The caption, and what is said when there is nothing to list.
  private func showState() {
    let muted = palette?.textMuted ?? .tertiaryLabelColor
    caption.attributedStringValue = OutlineView.captionText(folder?.lastPathComponent.uppercased() ?? "FILES", color: muted)
    caption.toolTip = folder?.path
    caption.setAccessibilityLabel(folder.map { "\($0.lastPathComponent), open folder" } ?? "Files")
    plus.isEnabled = folder != nil
    let nothing = tree.rows.isEmpty
    scrollView.isHidden = nothing
    empty.isHidden = !nothing
    var why = "", more = ""
    if folder == nil {
      why = "No folder open"
      more = "Choose File > Open Folder…"
    } else if unreadable {
      why = "The folder could not be read."
    } else {
      why = "No Markdown or text files"
    }
    empty.stringValue = why
    detail.stringValue = more
    detail.isHidden = more.isEmpty
  }

  private var palette: Palette?

  // MARK: the list

  func numberOfRows(in tableView: NSTableView) -> Int { tree.rows.count }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let id = NSUserInterfaceItemIdentifier("FilesRow")
    let view = tableView.makeView(withIdentifier: id, owner: nil) as? OutlineRowView ?? {
      let made = OutlineRowView()
      made.identifier = id
      return made
    }()
    view.fill = (palette?.accent ?? .controlAccentColor).withAlphaComponent(0.22)
    view.current = tree.rows.indices.contains(row) && isCurrent(tree.rows[row])
    return view
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("FilesCell")
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? FilesCellView ?? {
      let made = FilesCellView()
      made.identifier = id
      return made
    }()
    cell.onToggle = tree.rows.indices.contains(row) ? { [weak self] in self?.toggleRow(row) } : nil
    if tree.rows.indices.contains(row), palette != nil { show(cell, node: tree.rows[row]) }
    return cell
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

  /// What a row dragged inside the tree carries: the path of the file or folder, to be moved where it is dropped.
  static let movingType = NSPasteboard.PasteboardType("app.writemd.files-move")

  /// A row dragged: its path for a move in the tree; a file's also its address, with the app's mark that says it is
  /// to be linked where it is dropped. A folder carries nothing the text or another program takes.
  func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
    guard tree.rows.indices.contains(row) else { return nil }
    let node = tree.rows[row]
    guard !node.isMore else { return nil }
    let item = NSPasteboardItem()
    item.setString(node.path, forType: Self.movingType)
    if !node.isFolder {
      // its address as the system writes one for a drag (the URL's text), and the app's mark beside it
      item.setString(node.url.absoluteString, forType: .fileURL)
      item.setData(Data([1]), forType: PastedContent.linkFileType)
    }
    return item
  }

  // MARK: moving by dragging

  /// The folder a drop at `row` goes into: a folder's row is that folder; a file's row, or the line between two rows,
  /// is the folder the row is in; below the rows, the folder shown. `info`: where the pointer is, as the table offers
  /// the last row for a drop below the rows when the folder shown does not take it.
  private func dropFolder(row: Int, operation: NSTableView.DropOperation, info: NSDraggingInfo) -> FolderNode? {
    guard tree.rows.indices.contains(row), table.row(at: table.convert(info.draggingLocation, from: nil)) >= 0 else { return tree.root }
    let node = tree.rows[row]
    if operation == .on, node.isFolder { return node }
    return node.parent ?? tree.root
  }

  /// The path dragged from a tree of the app, when that is what the drag carries.
  private func movingPath(_ info: NSDraggingInfo) -> String? {
    info.draggingPasteboard.string(forType: Self.movingType)
  }

  func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
    guard let path = movingPath(info), let folder = dropFolder(row: row, operation: operation, info: info),
          info.draggingSourceOperationMask.contains(.move),
          FileActions.checkMove(URL(fileURLWithPath: path), into: folder.url) != .nothing else { return [] }
    // the folder it goes into is what is marked: its row, or the whole list for the folder shown
    tableView.setDropRow(folder === tree.root ? -1 : (tree.row(of: folder) ?? -1), dropOperation: .on)
    return .move
  }

  func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
    guard let path = movingPath(info), let folder = dropFolder(row: row, operation: dropOperation, info: info) else { return false }
    return move(path, into: folder.path)
  }

  /// Moves the file or folder at `path` into `folder`, as a drop does: a name that is there already is asked about
  /// first. Whether it moved, or is waiting for the answer.
  @discardableResult
  func move(_ path: String, into folder: String) -> Bool {
    let url = URL(fileURLWithPath: path), into = URL(fileURLWithPath: folder)
    switch FileActions.checkMove(url, into: into) {
    case .nothing: return false
    case .free: return finishMove(path, into: folder, clash: nil)
    case .clash:
      var isFolder: ObjCBool = false
      FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
      guard let askOnClash else { return false }
      askOnClash(url.lastPathComponent, into.lastPathComponent, isFolder.boolValue) { [weak self] answer in
        guard answer != .stop else { return }
        self?.finishMove(path, into: folder, clash: answer)
      }
      return true
    }
  }

  @discardableResult
  private func finishMove(_ path: String, into folder: String, clash: FileActions.Clash?) -> Bool {
    let url = URL(fileURLWithPath: path), into = URL(fileURLWithPath: folder)
    let pictures = FileActions.picturesFolder(of: url)
    let moved: FileActions.Moved
    do {
      guard let done = try FileActions.move(url, into: into, clash: clash) else { return false }
      moved = done
    } catch {
      tell("\(url.lastPathComponent) could not be moved.", error.localizedDescription)
      return false
    }
    let new = moved.url.path
    // what went to the Trash for it: a window showing it keeps its text as an untitled text
    for gone in moved.replaced { fileReplaced?(gone.url.path, gone.isFolder) }
    // the rows: those that went from the folder it was in, and those that came into the one it went to
    if let node = tree.node(atPath: path) { tree.remove(node) }
    if let pictures, let node = tree.node(atPath: pictures.path) { tree.remove(node) }
    tree.refresh([url.deletingLastPathComponent().path, folder], everything: false)
    store.renameExpandedFolders(from: path, to: new)
    // a document not open in a window, moved under a new name with its pictures folder: its links follow on disk
    if moved.picturesRenamed, !isOpen(path), let text = try? String(contentsOf: moved.url, encoding: .utf8) {
      let rewritten = DocumentPictures.renamedPictures(fromDocument: path, toDocument: new, in: text)
      if rewritten != text { try? rewritten.write(to: moved.url, atomically: true, encoding: .utf8) }
    }
    fileRenamed?(path, new, moved.picturesRenamed)
    if moved.picturesLeft, let pictures {
      tell("\(moved.url.lastPathComponent) was moved. Its pictures stay in \(pictures.deletingLastPathComponent().lastPathComponent)/\(pictures.lastPathComponent).",
           "The links to its pictures lead where they did. Move the folder \(pictures.lastPathComponent) beside it to bring them back.")
    }
    return true
  }

  /// What the rows on screen show again.
  private func restyleVisible() {
    table.enumerateAvailableRowViews { _, row in self.restyle(row) }
  }

  private func restyle(_ row: Int) {
    guard tree.rows.indices.contains(row), palette != nil else { return }
    let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? FilesCellView
    show(cell, node: tree.rows[row])
    (table.rowView(atRow: row, makeIfNecessary: false) as? OutlineRowView)?.current = isCurrent(tree.rows[row])
  }

  private func show(_ cell: FilesCellView?, node: FolderNode) {
    guard let cell, let palette else { return }
    let current = isCurrent(node)
    let unsaved = isUnsaved(node)
    let color = node.isMore || node.isPictures ? palette.textMuted : palette.textSecondary
    cell.show(node, color: current ? palette.text : color, marks: palette.textMuted, unsaved: unsaved)
    // under the field while its name is being typed; a cell used again for another row shows its name
    cell.label.isHidden = node === renaming
  }

  private func isCurrent(_ node: FolderNode) -> Bool {
    guard let current, !node.isFolder, !node.isMore else { return false }
    return node.path == current || node.realPath == currentReal
  }

  private func isUnsaved(_ node: FolderNode) -> Bool { !node.isFolder && !node.isMore && edited.contains(node.realPath) }

  private func rowsChanged(_ change: FolderTree.Change) {
    unreadable = false
    movedRows += change.removed.count + change.inserted.count
    // a row that went from under a name being renamed ends that rename, as a cancel
    if let renaming, tree.row(of: renaming) == nil { endRename(commit: false) }
    if !change.removed.isEmpty { table.removeRows(at: change.removed, withAnimation: []) }
    if !change.inserted.isEmpty { table.insertRows(at: change.inserted, withAnimation: []) }
    showState()
    restyleVisible()
    if renaming != nil { placeRenameField() }
    if pendingRename != nil { revealRename() }
  }

  // MARK: clicks

  /// A click (the mouse let go on the row without a drag): a folder opens or closes, a file is opened. A folder waits
  /// for the click, not the press, so that a drag of it to another folder leaves it as it was.
  private func clicked(_ row: Int, modifiers: NSEvent.ModifierFlags) {
    guard tree.rows.indices.contains(row) else { return }
    let node = tree.rows[row]
    if node.isFolder { toggle(node) } else { open(node, inNewWindow: modifiers.contains(.command)) }
  }

  /// A file is opened, in this window by the one-document rule or in a window of its own.
  private func open(_ node: FolderNode, inNewWindow: Bool) {
    guard !node.isMore, !node.isFolder else { return }
    _ = openFile?(node.path, inNewWindow)
  }

  /// The triangle of the row pressed: the folder there opens or closes.
  private func toggleRow(_ row: Int) {
    guard tree.rows.indices.contains(row), tree.rows[row].isFolder else { return }
    toggle(tree.rows[row])
  }

  private func toggle(_ node: FolderNode) {
    tree.setExpanded(node, !node.expanded)
    store.setFolderExpanded(node.path, node.expanded)
    if let row = tree.row(of: node) { restyle(row) }
  }

  @objc private func plusPressed(_ sender: Any?) { newFile(in: nil) }

  // MARK: the context menu

  private enum Action: Int { case open, openInNewWindow, newFile, newFolder, rename, trash, reveal, copyPath }

  private func menu(_ row: Int?) -> NSMenu {
    let node = row.flatMap { tree.rows.indices.contains($0) ? tree.rows[$0] : nil }
    let menu = NSMenu()
    func add(_ title: String, _ action: Action) {
      let item = NSMenuItem(title: title, action: #selector(chosen(_:)), keyEquivalent: "")
      item.target = self
      item.tag = action.rawValue
      item.representedObject = node
      menu.addItem(item)
    }
    if let node {
      add("Open", .open)
      if !node.isFolder, !node.isMore { add("Open in New Window", .openInNewWindow) }
      menu.addItem(.separator())
    }
    add("New File", .newFile)
    add("New Folder", .newFolder)
    if let node, !node.isMore {
      menu.addItem(.separator())
      add("Rename", .rename)
      add("Move to Trash", .trash)
      menu.addItem(.separator())
      add("Reveal in Finder", .reveal)
      add("Copy Path", .copyPath)
    }
    return menu
  }

  @objc private func chosen(_ sender: NSMenuItem) {
    guard let action = Action(rawValue: sender.tag) else { return }
    let node = sender.representedObject as? FolderNode
    switch action {
    case .open: if let node { node.isFolder ? toggle(node) : open(node, inNewWindow: false) }
    case .openInNewWindow: if let node { open(node, inNewWindow: true) }
    case .newFile: newFile(in: node)
    case .newFolder: newFolder(in: node)
    case .rename: if let node { beginRenaming(node.path) }
    case .trash: if let node { trash(node) }
    case .reveal: if let node { FileActions.revealInFinder(node.url) }
    case .copyPath: if let node { FileActions.copyPath(node.path) }
    }
  }

  /// The folder a new file or folder goes in: inside the folder clicked, beside the file clicked, or the one shown.
  private func parent(of node: FolderNode?) -> FolderNode? {
    guard let node, node.isMore == false else { return tree.root }
    return node.isFolder ? node : node.parent
  }

  private func newFile(in node: FolderNode?) {
    guard let parent = parent(of: node) else { return }
    do {
      let url = try FileActions.newFile(in: parent.url)
      let made = tree.insert(FolderEntry(name: url.lastPathComponent, isFolder: false, isPictures: false), in: parent)
      let window = openFile?(url.path, false)
      beginRenaming(made.path, in: window?.files)
    } catch {
      tell("Untitled.md could not be created.", error.localizedDescription)
    }
  }

  private func newFolder(in node: FolderNode?) {
    guard let parent = parent(of: node) else { return }
    do {
      let url = try FileActions.newFolder(in: parent.url)
      let made = tree.insert(FolderEntry(name: url.lastPathComponent, isFolder: true, isPictures: false), in: parent)
      // made inside a closed folder: the folder opens, so that the new one is there to be named
      if parent !== tree.root, !parent.expanded { toggle(parent) }
      beginRenaming(made.path)
    } catch {
      tell("Untitled Folder could not be created.", error.localizedDescription)
    }
  }

  // MARK: renaming

  /// The name of the file at `path` is selected for renaming, in `view` (the one of the window that shows a new file),
  /// as soon as its row is on screen.
  private func beginRenaming(_ path: String, in view: FilesView? = nil) {
    (view ?? self).pendingRename = path
    (view ?? self).revealRename()
  }

  private func revealRename() {
    guard let path = pendingRename, isShown, !isHiddenOrHasHiddenAncestor else { return }
    guard let node = tree.node(atPath: path), let row = tree.row(of: node) else { return }   // not on screen yet: when it comes
    pendingRename = nil
    table.scrollRowToVisible(row)
    window?.contentView?.layoutSubtreeIfNeeded()
    guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView, cell.label.frame.width > 0 else { return }
    FilesView.renamingView?.endRename(commit: true)
    FilesView.renamingView = self
    renaming = node
    renameField.stringValue = node.name
    renameField.alignment = cell.label.alignment
    placeRenameField()
    renameField.isHidden = false
    window?.makeFirstResponder(renameField)
    // the name without its extension, as Finder selects it; a folder's whole name
    let base = node.isFolder ? node.name : (node.name as NSString).deletingPathExtension
    (renameField.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: 0, length: (base as NSString).length))
  }

  /// The field over the name of the row being renamed, wherever that row is now: exactly where the row's name is, as
  /// wide as the row leaves room, and the row's own name hidden under it. Again after rows come or go above it.
  private func placeRenameField() {
    guard let renaming, let row = tree.row(of: renaming),
          let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FilesCellView else { return }
    cell.layoutSubtreeIfNeeded()
    let label = cell.label.convert(cell.label.bounds, to: table)
    renameField.frame = NSRect(x: label.minX, y: label.minY, width: max(label.width, max(60, table.bounds.width - label.minX - Self.rowInset)), height: label.height)
    cell.label.isHidden = true
  }

  /// The rename ends: committed with the name typed, or cancelled. The keys go back to the text.
  private func endRename(commit: Bool) {
    guard let node = renaming else { return }
    renaming = nil
    restyleVisible()   // the row's own name shown again
    if FilesView.renamingView === self { FilesView.renamingView = nil }
    let typed = renameField.stringValue
    renameField.isHidden = true
    keysToText()
    if commit { rename(node, to: typed) }
  }

  private func rename(_ node: FolderNode, to name: String) {
    let old = node.path
    guard name != node.name else { return }
    do {
      let done = try FileActions.rename(node.url, to: name)
      tree.rename(node, to: done.url.lastPathComponent)
      store.renameExpandedFolders(from: old, to: done.url.path)
      // a file: the windows showing it follow; a folder: those of the files in it
      fileRenamed?(old, done.url.path, node.isFolder ? false : done.pictures)
      if done.picturesLeft {
        let oldPictures = DocumentPictures.assetsFolder(forDocument: old).lastPathComponent
        let newPictures = DocumentPictures.assetsFolder(forDocument: done.url.path).lastPathComponent
        let why = FileManager.default.fileExists(atPath: DocumentPictures.assetsFolder(forDocument: done.url.path).path)
          ? "\(done.url.lastPathComponent) was renamed. Its pictures stay in \(oldPictures), as \(newPictures) exists already."
          : "\(done.url.lastPathComponent) was renamed. Its pictures folder \(oldPictures) could not be renamed with it."
        tell(why, "The links to its pictures work as they did. A picture pasted into it from now on goes to \(newPictures).")
      }
    } catch {
      tell("\(node.name) could not be renamed.", error.localizedDescription)
    }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    switch commandSelector {
    case #selector(NSResponder.insertNewline(_:)): endRename(commit: true); return true
    case #selector(NSResponder.cancelOperation(_:)): endRename(commit: false); return true
    default: return false
    }
  }

  /// The keys left the field some other way (the window was clicked elsewhere): the name typed is kept.
  func controlTextDidEndEditing(_ obj: Notification) {
    if renaming != nil { endRename(commit: true) }
  }

  // MARK: the Trash

  private func trash(_ node: FolderNode) {
    let path = node.path
    askToTrash?(node.name, node.isFolder) { [weak self] yes in
      guard yes, let self, let node = self.tree.node(atPath: path) else { return }
      do {
        try FileActions.moveToTrash(node.url)
        self.tree.remove(node)
        self.fileTrashed?(path, node.isFolder)
      } catch {
        self.tell("\(node.name) could not be moved to the Trash.", error.localizedDescription)
      }
    }
  }
}
