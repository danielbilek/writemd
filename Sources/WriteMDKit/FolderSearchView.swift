/* The Search view of the sidebar (SidebarColumn.swift): a search in the Markdown and text files of the folder the
   Files view shows (FolderSearch.swift), with match case and regular expression as the find panel has them. The results
   come in as they are found, grouped by file, each a line with its match marked; a click on one, or Return, opens the
   file as the Files view does, with the match selected and the find panel carrying the search. The results follow the
   edits to open documents and the changes on disk (FolderWatch.swift), searching again only the files that changed.
   Its sizes are its own, as the outline's and the Files view's are: the text's zoom does not reach it. */
import AppKit
import WriteMDEditor

/// A file of the results: its name, its folder under the folder searched, and its matches.
final class SearchGroup {
  let file: FolderSearchFile
  let name: String
  /// Its folder under the folder searched, or the folder's own name for a file directly in it.
  let folder: String
  /// Its name is the name of another file of the results: its folder is shown beside it.
  var showsFolder = false
  private(set) var results: [SearchResult] = []

  init(_ file: FolderSearchFile, root: String) {
    self.file = file
    name = (file.path as NSString).lastPathComponent
    let parent = (file.path as NSString).deletingLastPathComponent
    folder = parent.count > root.count ? String(parent.dropFirst(root.count + 1)) : (root as NSString).lastPathComponent
    results = file.hits.map { SearchResult(hit: $0, group: self) }
  }

  var path: String { file.path }
}

/// One match of the results.
final class SearchResult {
  let hit: FolderSearchHit
  private(set) weak var group: SearchGroup?

  init(hit: FolderSearchHit, group: SearchGroup) {
    self.hit = hit
    self.group = group
  }
}

/// The results' list: a press on a file's row folds it, a click on a match opens it, and the keys stay in the field.
final class SearchResultsView: NSOutlineView {
  var onClick: ((_ row: Int) -> Void)?
  private var pressed: Int?

  override var acceptsFirstResponder: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// The rows draw their own triangle and indent: the list's own are not used.
  override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }
  override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
    let box = rect(ofRow: row)
    return NSRect(x: 0, y: box.minY, width: bounds.width, height: box.height)
  }

  override func mouseDown(with event: NSEvent) {
    let at = row(at: convert(event.locationInWindow, from: nil))
    pressed = at >= 0 ? at : nil
  }

  override func mouseUp(with event: NSEvent) {
    guard let pressed else { return }
    self.pressed = nil
    if row(at: convert(event.locationInWindow, from: nil)) == pressed { onClick?(pressed) }
  }

  override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }
}

/// A file's row: the triangle that folds it, its name, its folder when the name repeats, and its count at the right.
final class SearchGroupCell: NSTableCellView {
  let triangle = NSImageView()
  let name = NSTextField(labelWithString: "")
  let folder = NSTextField(labelWithString: "")
  let count = NSTextField(labelWithString: "")

  init() {
    super.init(frame: .zero)
    triangle.imageScaling = .scaleNone
    name.font = .systemFont(ofSize: 12, weight: .medium)
    folder.font = .systemFont(ofSize: 11)
    count.font = .systemFont(ofSize: 11)
    for label in [name, folder] {
      label.lineBreakMode = .byTruncatingTail
      label.maximumNumberOfLines = 1
    }
    folder.lineBreakMode = .byTruncatingHead
    name.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
    folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    count.setContentCompressionResistancePriority(.required, for: .horizontal)
    count.setContentHuggingPriority(.required, for: .horizontal)
    for view in [triangle, name, folder, count] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      view.setAccessibilityElement(false)
      addSubview(view)
    }
    textField = name
    NSLayoutConstraint.activate([
      triangle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      triangle.widthAnchor.constraint(equalToConstant: 12),
      triangle.centerYAnchor.constraint(equalTo: centerYAnchor),
      name.leadingAnchor.constraint(equalTo: triangle.trailingAnchor, constant: 2),
      name.centerYAnchor.constraint(equalTo: centerYAnchor),
      folder.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 5),
      folder.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
      count.leadingAnchor.constraint(greaterThanOrEqualTo: folder.trailingAnchor, constant: 6),
      count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      count.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
}

/// A match's row: its line, the match marked in the accent colour.
final class SearchResultCell: NSTableCellView {
  let line = NSTextField(labelWithString: "")

  init() {
    super.init(frame: .zero)
    line.lineBreakMode = .byTruncatingTail
    line.maximumNumberOfLines = 1
    line.translatesAutoresizingMaskIntoConstraints = false
    line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addSubview(line)
    textField = line
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FolderSearchView.resultIndent),
      line.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
      line.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
}

final class FolderSearchView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate {
  static let fileRowHeight: CGFloat = 24, resultRowHeight: CGFloat = 22, resultIndent: CGFloat = 18, sideInset: CGFloat = 8
  static let lineFont = NSFont.systemFont(ofSize: 12)
  /// How long the typing in the field pauses before the folder is searched, and how long the typing in a document
  /// pauses before its results are searched again.
  static let typingDelay: TimeInterval = 0.2, editDelay: TimeInterval = 0.3

  let field = NSTextField(string: "")
  let caseButton = FindPanel.textButton("Aa", "Match Case")
  let regexButton = FindPanel.textButton(".*", "Regular Expression", monospace: true)
  let fieldBox = NSView()
  /// "5 results in 3 files", "No results", "Invalid pattern", and the notes of a search that stopped or left files out.
  let summary = NSTextField(wrappingLabelWithString: "")
  /// What is said when there is no folder.
  let empty = NSTextField(labelWithString: "")
  let detail = NSTextField(labelWithString: "")
  let scrollView = NSScrollView()
  let results = SearchResultsView()
  private var fieldTop: NSLayoutConstraint!, emptyTop: NSLayoutConstraint!

  /// Opens a result: the window's own way of opening a file of the folder, with the match selected.
  var onOpen: ((SearchResult) -> Void)?
  /// The texts of the documents open in windows, by their path with links followed.
  var openTexts: () -> [String: String] = { [:] }
  /// The keys go back to the text (Escape in the field).
  var keysToText: () -> Void = {}

  /// The folder searched: the one the Files view shows.
  private(set) var folder: URL?
  /// The same, as the results name it, and with links followed.
  private var root: String?, rootReal: String?
  private(set) var query = ""
  private(set) var matchCase = false
  private(set) var usesRegex = false
  private(set) var groups: [SearchGroup] = []
  /// The files of the folder, once listed; kept until the folder changes on disk in a way that was not told.
  private var listing: [String]?
  /// The files whose results are folded, by path.
  private var folded: Set<String> = []
  private(set) var selected: SearchResult?
  private var invalid = false
  private var stopped = false
  private var tooLarge: Set<String> = []
  private var searching = false
  /// A search of every file was asked for and has not handed back anything yet: the results before it stay until it
  /// does, so that the list does not empty and fill with each letter typed.
  private var replacing = false
  private var generation = 0
  private var task: Task<Void, Never>?
  private var timer: Timer?
  /// Files and folders changed while a search ran: searched again when it is done.
  private var pendingPaths: Set<String> = [], pendingFolders: Set<String> = []
  private var isShown = false
  private var watch: FolderWatch?
  private var palette: Palette?
  /// For the speed test: when the last search of every file started, handed back its first results, and was done.
  private(set) var timing: (started: Double, first: Double?, done: Double?) = (0, nil, nil)

  override init(frame: NSRect) {
    super.init(frame: frame)
    field.placeholderString = "Search"
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 12)
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.delegate = self
    field.setAccessibilityLabel("Search in Folder")
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    caseButton.target = self
    caseButton.action = #selector(toggleCase(_:))
    regexButton.target = self
    regexButton.action = #selector(toggleRegex(_:))
    for button in [caseButton, regexButton] { button.refusesFirstResponder = true }
    fieldBox.wantsLayer = true
    fieldBox.layer?.cornerRadius = 6
    fieldBox.layer?.cornerCurve = .continuous
    let row = NSStackView(views: [field, caseButton, regexButton])
    row.spacing = 0
    // the field's own padding reaches past its alignment: room so that its edge does not meet Aa's
    row.setCustomSpacing(4, after: field)
    row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 2)
    row.translatesAutoresizingMaskIntoConstraints = false
    fieldBox.addSubview(row)
    summary.font = .systemFont(ofSize: 11)
    summary.maximumNumberOfLines = 3
    summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    empty.font = FilesView.font
    detail.font = FilesView.font

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
    column.resizingMask = .autoresizingMask
    results.addTableColumn(column)
    results.outlineTableColumn = column
    results.headerView = nil
    results.style = .plain
    results.indentationPerLevel = 0
    results.intercellSpacing = .zero
    results.backgroundColor = .clear
    results.selectionHighlightStyle = .none
    results.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    results.focusRingType = .none
    results.usesAutomaticRowHeights = false
    results.dataSource = self
    results.delegate = self
    results.onClick = { [weak self] row in self?.clicked(row) }
    results.setAccessibilityLabel("Search results")
    scrollView.documentView = results
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.scrollerStyle = .overlay
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentView.drawsBackground = false

    for view in [fieldBox, summary, scrollView, empty, detail] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    fieldTop = fieldBox.topAnchor.constraint(equalTo: topAnchor, constant: 10)
    emptyTop = empty.topAnchor.constraint(equalTo: topAnchor, constant: 10)
    NSLayoutConstraint.activate([
      fieldTop,
      fieldBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset + 2),
      fieldBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset - 2),
      fieldBox.heightAnchor.constraint(equalToConstant: 26),
      row.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor), row.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor),
      row.topAnchor.constraint(equalTo: fieldBox.topAnchor), row.bottomAnchor.constraint(equalTo: fieldBox.bottomAnchor),
      summary.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 4),
      summary.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -4),
      summary.topAnchor.constraint(equalTo: fieldBox.bottomAnchor, constant: 6),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
      scrollView.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 4),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      empty.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset + FilesView.rowInset),
      emptyTop,
      detail.leadingAnchor.constraint(equalTo: empty.leadingAnchor),
      detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.sideInset - FilesView.rowInset),
      detail.topAnchor.constraint(equalTo: empty.bottomAnchor, constant: 2),
    ])
    setAccessibilityElement(false)
    showState()
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The field as far from the top as the switch above it leaves room.
  func insetCaption(by top: CGFloat) {
    fieldTop.constant = top
    emptyTop.constant = top + 4
  }

  // MARK: the folder

  /// Searches `folder`: the one the Files view shows. The same folder again is left as it is.
  func show(folder: URL?) {
    guard folder?.standardizedFileURL != self.folder?.standardizedFileURL else { return }
    self.folder = folder
    root = folder?.standardizedFileURL.path
    rootReal = folder.map(DocumentPictures.real)
    listing = nil
    restartWatch()
    clearResults()
    showState()
    if isShown { searchAll() }
  }

  /// Shown in its window: searched again, as the folder and the documents may have changed while it was not, and
  /// watched.
  func becameVisible() {
    isShown = true
    restartWatch()
    listing = nil
    if !query.isEmpty { searchAll() }
  }

  /// Hidden: nothing is watched or searched while nothing can be seen.
  func becameHidden() {
    isShown = false
    timer?.invalidate()
    watch?.stop()
    watch = nil
  }

  private func restartWatch() {
    watch?.stop()
    watch = nil
    guard isShown, let rootReal else { return }
    watch = FolderWatch(path: rootReal) { [weak self] paths, everything in self?.diskChanged(paths, everything: everything) }
    watch?.start()
  }

  // MARK: the field

  /// The keys to the field, its text selected: ⇧⌘F.
  func focus() {
    // no folder, no field: the keys stay where they are
    guard !fieldBox.isHidden else { return }
    window?.makeFirstResponder(field)
    field.currentEditor()?.selectAll(nil)
  }

  /// Whether the field has the keys.
  var hasKeys: Bool {
    guard let editor = window?.firstResponder as? NSText else { return false }
    return editor.delegate === field
  }

  func controlTextDidChange(_ notification: Notification) {
    query = field.stringValue
    schedule(after: Self.typingDelay) { [weak self] in self?.searchAll() }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveDown(_:)): move(by: 1); return true
    case #selector(NSResponder.moveUp(_:)): move(by: -1); return true
    case #selector(NSResponder.insertNewline(_:)):
      if timer != nil { searchAll() }   // typed and not searched yet: the results for what is typed first
      if selected == nil { move(by: 1) }
      if let selected { onOpen?(selected) }
      return true
    case #selector(NSResponder.cancelOperation(_:)):
      keysToText()
      return true
    default:
      return false
    }
  }

  @objc func toggleCase(_ sender: Any?) {
    matchCase.toggle()
    styleControls()
    searchAll()
  }

  @objc func toggleRegex(_ sender: Any?) {
    usesRegex.toggle()
    styleControls()
    searchAll()
  }

  /// What is typed and chosen, set from elsewhere: another window's search carried to the one a result opened in.
  func adopt(_ other: FolderSearchView) {
    query = other.query
    field.stringValue = other.query
    matchCase = other.matchCase
    usesRegex = other.usesRegex
    styleControls()
    folded = other.folded
    if other.folder?.standardizedFileURL == folder?.standardizedFileURL, let root {
      generation += 1
      task?.cancel()
      task = nil
      groups = other.groups.map { SearchGroup($0.file, root: root) }
      listing = other.listing
      stopped = other.stopped
      tooLarge = other.tooLarge
      invalid = other.invalid
      searching = other.searching
      replacing = false
      markRepeatedNames()
      selected = other.selected.flatMap { result in result.group.flatMap { find(result.hit.range, in: $0.path) } }
      reload()
      // a search still running there goes on here
      if other.searching { searchAll() }
    } else if isShown {
      searchAll()
    }
  }

  // MARK: searching

  private func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
    timer?.invalidate()
    let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.timer = nil
        work()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// The pattern for what is typed, as the find panel reads it; nil when it cannot be read.
  private var pattern: (String, NSRegularExpression.Options)? {
    FindController.pattern(for: query, matchCase: matchCase, usesRegex: usesRegex)
  }

  /// The texts of the documents open in windows that are in the folder.
  private func textsInFolder() -> [String: String] {
    guard let rootReal else { return [:] }
    return openTexts().filter { $0.key.hasPrefix(rootReal + "/") }
  }

  /// Every file of the folder searched again for what is typed. A search still running is let go.
  func searchAll() {
    timer?.invalidate()
    timer = nil
    task?.cancel()
    task = nil
    generation += 1
    pendingPaths = []
    pendingFolders = []
    invalid = false
    stopped = false
    guard let root, let rootReal, !query.isEmpty else {
      searching = false
      clearResults()
      showState()
      return
    }
    guard let (pattern, options) = pattern else {
      invalid = true
      searching = false
      clearResults()
      showState()
      return
    }
    searching = true
    replacing = true
    tooLarge = []
    timing = (ProcessInfo.processInfo.systemUptime, nil, nil)
    let job = FolderSearchJob(root: root, rootReal: rootReal, paths: listing, folders: nil, pattern: pattern, options: options,
                              texts: textsInFolder(), limit: FolderSearch.cap)
    start(job, full: true)
    showState()
  }

  /// Some files searched again: those of a document edited, or those in folders that changed on disk. Waits for a
  /// search that is running.
  private func searchAgain(paths: Set<String>, folders: Set<String>) {
    guard let root, let rootReal, !query.isEmpty, !invalid, let (pattern, options) = pattern else { return }
    if task != nil {
      pendingPaths.formUnion(paths)
      pendingFolders.formUnion(folders)
      return
    }
    let others = groups.filter { !paths.contains($0.path) && !folders.contains(($0.path as NSString).deletingLastPathComponent) }
    let kept = others.reduce(0) { $0 + $1.results.count }
    let job = FolderSearchJob(root: root, rootReal: rootReal, paths: FolderSearch.sorted(Array(paths)),
                              folders: folders.isEmpty ? nil : Array(folders), pattern: pattern, options: options,
                              texts: textsInFolder(), limit: max(0, FolderSearch.cap - kept))
    start(job, full: false)
  }

  private func start(_ job: FolderSearchJob, full: Bool) {
    let generation = generation
    let changedFolders = job.folders ?? []
    task = Task.detached(priority: .userInitiated) { [weak self] in
      await FolderSearch.run(job) { [weak self] batch in
        await self?.receive(batch, full: full, folders: changedFolders, generation: generation) ?? false
      }
    }
  }

  /// Takes in what a search found. False when the search is no longer wanted.
  private func receive(_ batch: FolderSearchBatch, full: Bool, folders: [String], generation: Int) -> Bool {
    guard generation == self.generation, let root else { return false }
    // a search of some files that reaches the cap would leave the results of the files after it as they were: all of
    // the folder is searched again instead
    if !full, batch.stopped {
      listing = nil
      searchAll()
      return false
    }
    if let listed = batch.listed {
      if full {
        listing = listed
      } else {
        // the folders that changed: their files are those listed now, and a file that went loses its results
        let changed = Set(folders)
        if var known = listing {
          known.removeAll { changed.contains(($0 as NSString).deletingLastPathComponent) }
          listing = FolderSearch.sorted(known + listed)
        }
        groups.removeAll { changed.contains(($0.path as NSString).deletingLastPathComponent) }
      }
    }
    tooLarge.formUnion(batch.tooLarge)
    let place = selected.flatMap { result in result.group.map { ($0.path, result.hit.range) } }
    // the files found by a search going on come after those it found before: only their rows are made
    var appendedFrom: Int?
    if full {
      if replacing, !batch.files.isEmpty || batch.done {
        replacing = false
        groups = []
      } else if !replacing {
        appendedFrom = groups.count
      }
      groups += batch.files.map { SearchGroup($0, root: root) }
      if !batch.files.isEmpty, timing.first == nil { timing.first = ProcessInfo.processInfo.systemUptime }
    } else {
      // the files searched lose their old results; those with matches now come back where they sort
      let searched = Set(batch.searched)
      groups.removeAll { searched.contains($0.path) }
      for file in batch.files {
        let index = groups.firstIndex { FolderSearch.comesFirst(file.path, $0.path) } ?? groups.count
        groups.insert(SearchGroup(file, root: root), at: index)
      }
    }
    if batch.stopped { stopped = true }
    if batch.done {
      task = nil
      searching = false
      if full { timing.done = ProcessInfo.processInfo.systemUptime }
    }
    let renamed = markRepeatedNames()
    selected = place.flatMap { find($0.1, in: $0.0) }
    if let from = appendedFrom {
      if groups.count > from {
        results.insertItems(at: IndexSet(from..<groups.count), inParent: nil, withAnimation: [])
        for group in groups[from...] where !folded.contains(group.path) { results.expandItem(group) }
      }
      // a file found now with the name of one shown before: that one shows its folder too
      for group in renamed where results.row(forItem: group) >= 0 { results.reloadItem(group) }
      showState()
    } else {
      reload()
    }
    if batch.done, !pendingPaths.isEmpty || !pendingFolders.isEmpty {
      let paths = pendingPaths, folders = pendingFolders
      pendingPaths = []
      pendingFolders = []
      searchAgain(paths: paths, folders: folders)
    }
    return true
  }

  private func clearResults() {
    groups = []
    selected = nil
    stopped = false
    tooLarge = []
    reload()
  }

  /// A path with links followed, as one under the folder searched names it; nil when it is not under it.
  private func inRoot(_ real: String) -> String? {
    guard let root, let rootReal else { return nil }
    if real == rootReal { return root }
    guard real.hasPrefix(rootReal + "/") else { return nil }
    return root + real.dropFirst(rootReal.count)
  }

  // MARK: what changed

  /// A document open in a window was edited (or its window closed): its results follow once the typing pauses.
  func fileEdited(_ path: String) {
    guard isShown, !query.isEmpty, let inRoot = inRoot(DocumentPictures.real(URL(fileURLWithPath: path))),
          FolderSearch.isSearched(folder: (inRoot as NSString).deletingLastPathComponent, under: root ?? "") else { return }
    editedPaths.insert(inRoot)
    editTimer?.invalidate()
    let timer = Timer(timeInterval: Self.editDelay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let paths = self.editedPaths
        self.editedPaths = []
        self.searchAgain(paths: paths, folders: [])
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    editTimer = timer
  }
  private var editedPaths: Set<String> = []
  private var editTimer: Timer?

  /// Folders changed on disk: the files in them are searched again; all of the folder when FSEvents could not say
  /// where.
  private func diskChanged(_ paths: [String], everything: Bool) {
    guard isShown, let root else { return }
    if everything {
      listing = nil
      if !query.isEmpty { searchAll() }
      return
    }
    let folders = Set(paths.compactMap { path -> String? in
      // named as the app names a place, as FolderTree reads the same events
      let real = DocumentPictures.real(URL(fileURLWithPath: path))
      guard let folder = inRoot(real), FolderSearch.isSearched(folder: folder, under: root) else { return nil }
      return folder
    })
    guard !folders.isEmpty, !query.isEmpty else { return }
    searchAgain(paths: [], folders: folders)
  }

  // MARK: the list

  /// The result at `range` in the file at `path`, if the results have it.
  private func find(_ range: NSRange, in path: String) -> SearchResult? {
    groups.first { $0.path == path }?.results.first { $0.hit.range == range }
  }

  /// A file whose name another file of the results has shows its folder. Hands back the files that changed.
  @discardableResult
  private func markRepeatedNames() -> [SearchGroup] {
    var counts: [String: Int] = [:]
    for group in groups { counts[group.name, default: 0] += 1 }
    var changed: [SearchGroup] = []
    for group in groups {
      let shows = counts[group.name, default: 0] > 1
      if group.showsFolder != shows { changed.append(group) }
      group.showsFolder = shows
    }
    return changed
  }

  var resultCount: Int { groups.reduce(0) { $0 + $1.results.count } }

  private func reload() {
    results.reloadData()
    for group in groups where !folded.contains(group.path) { results.expandItem(group) }
    showState()
  }

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    if let group = item as? SearchGroup { return group.results.count }
    return item == nil ? groups.count : 0
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    if let group = item as? SearchGroup { return group.results[index] }
    return groups[index]
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item is SearchGroup }

  func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
    item is SearchGroup ? Self.fileRowHeight : Self.resultRowHeight
  }

  func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { false }

  func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
    let id = NSUserInterfaceItemIdentifier("SearchRow")
    let view = outlineView.makeView(withIdentifier: id, owner: nil) as? OutlineRowView ?? {
      let made = OutlineRowView()
      made.identifier = id
      return made
    }()
    view.fill = (palette?.accent ?? .controlAccentColor).withAlphaComponent(0.22)
    view.current = (item as? SearchResult) === selected && selected != nil
    return view
  }

  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
    if let group = item as? SearchGroup {
      let id = NSUserInterfaceItemIdentifier("SearchGroup")
      let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? SearchGroupCell ?? {
        let made = SearchGroupCell()
        made.identifier = id
        return made
      }()
      show(cell, group: group)
      return cell
    }
    guard let result = item as? SearchResult else { return nil }
    let id = NSUserInterfaceItemIdentifier("SearchResult")
    let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? SearchResultCell ?? {
      let made = SearchResultCell()
      made.identifier = id
      return made
    }()
    show(cell, result: result)
    return cell
  }

  func outlineViewItemDidExpand(_ notification: Notification) { restyleGroup(notification) }
  func outlineViewItemDidCollapse(_ notification: Notification) { restyleGroup(notification) }

  private func restyleGroup(_ notification: Notification) {
    guard let group = notification.userInfo?["NSObject"] as? SearchGroup else { return }
    let row = results.row(forItem: group)
    if row >= 0, let cell = results.view(atColumn: 0, row: row, makeIfNecessary: false) as? SearchGroupCell { show(cell, group: group) }
  }

  private func show(_ cell: SearchGroupCell, group: SearchGroup) {
    let open = !folded.contains(group.path)
    let muted = palette?.textMuted ?? .tertiaryLabelColor
    cell.triangle.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
    cell.triangle.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
    cell.triangle.contentTintColor = muted
    cell.name.stringValue = group.name
    cell.name.textColor = palette?.text ?? .labelColor
    cell.folder.stringValue = group.showsFolder ? group.folder : ""
    cell.folder.isHidden = !group.showsFolder
    cell.folder.textColor = muted
    let count = group.results.count.formatted() + (group.file.more ? "+" : "")
    cell.count.stringValue = count
    cell.count.textColor = muted
    cell.toolTip = group.path
    let results = group.results.count == 1 && !group.file.more ? "1 result" : "\(count) results"
    let spoken = [group.name, group.showsFolder ? "in \(group.folder)" : nil, results, open ? "expanded" : "collapsed"].compactMap { $0 }
    cell.setAccessibilityLabel(spoken.joined(separator: ", "))
  }

  private func show(_ cell: SearchResultCell, result: SearchResult) {
    let line = NSMutableAttributedString(string: result.hit.line, attributes: [
      .font: Self.lineFont, .foregroundColor: palette?.textSecondary ?? .secondaryLabelColor])
    let mark = NSIntersectionRange(result.hit.mark, NSRange(location: 0, length: line.length))
    if mark.length > 0, let palette {
      line.addAttributes([.backgroundColor: palette.accent.withAlphaComponent(0.32), .foregroundColor: palette.text], range: mark)
    }
    cell.line.attributedStringValue = line
    cell.toolTip = result.hit.line
    cell.setAccessibilityLabel("\(result.hit.line), \(result.group?.name ?? "")")
  }

  // MARK: choosing a result

  /// A press on a file's row folds it or opens it out; a click on a match opens it.
  private func clicked(_ row: Int) {
    let item = results.item(atRow: row)
    if let group = item as? SearchGroup {
      toggle(group)
    } else if let result = item as? SearchResult {
      choose(result)
      onOpen?(result)
    }
  }

  func toggle(_ group: SearchGroup) {
    if folded.contains(group.path) {
      folded.remove(group.path)
      results.expandItem(group)
    } else {
      folded.insert(group.path)
      results.collapseItem(group)
    }
  }

  private func choose(_ result: SearchResult?) {
    let old = selected
    selected = result
    for item in [old, result] {
      guard let item else { continue }
      let row = results.row(forItem: item)
      if row >= 0 { (results.rowView(atRow: row, makeIfNecessary: false) as? OutlineRowView)?.current = item === selected }
    }
    if let result {
      let row = results.row(forItem: result)
      if row >= 0 { results.scrollRowToVisible(row) }
    }
  }

  /// Up and Down in the field: the result above or below the one chosen, those of folded files passed over.
  private func move(by step: Int) {
    let count = results.numberOfRows
    guard count > 0 else { return }
    var row = selected.map { results.row(forItem: $0) } ?? -1
    if row < 0 { row = step > 0 ? -1 : count }
    var next = row + step
    while next >= 0, next < count, !(results.item(atRow: next) is SearchResult) { next += step }
    guard next >= 0, next < count, let result = results.item(atRow: next) as? SearchResult else { return }
    choose(result)
  }

  // MARK: the look

  func apply(_ palette: Palette) {
    self.palette = palette
    field.textColor = palette.text
    fieldBox.layer?.backgroundColor = palette.text.withAlphaComponent(palette.darkBackground ? 0.08 : 0.06).cgColor
    fieldBox.layer?.borderColor = palette.error.cgColor
    empty.textColor = palette.textSecondary
    detail.textColor = palette.textMuted
    styleControls()
    showState()
    reload()
  }

  private func styleControls() {
    guard let palette else { return }
    for (button, on) in [(caseButton, matchCase), (regexButton, usesRegex)] {
      button.state = on ? .on : .off
      button.setAccessibilityValue(on)
      button.attributedTitle = NSAttributedString(string: button.title, attributes: [
        .foregroundColor: on ? palette.accent : palette.textMuted, .font: button.font ?? .systemFont(ofSize: 12)])
    }
  }

  /// The words in the field when it is empty, the summary under it, and what is said when there is no folder.
  private func showState() {
    let name = folder?.lastPathComponent
    let hint = name.map { "Search in \($0)" } ?? "Search"
    field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [
      .foregroundColor: palette?.textMuted ?? .placeholderTextColor, .font: field.font ?? .systemFont(ofSize: 12)])
    let none = folder == nil
    empty.isHidden = !none
    detail.isHidden = !none
    empty.stringValue = "No folder open"
    detail.stringValue = "Choose File > Open Folder…"
    fieldBox.isHidden = none
    summary.isHidden = none
    scrollView.isHidden = none || groups.isEmpty
    fieldBox.layer?.borderWidth = invalid ? 1 : 0
    var lines: [String] = []
    let files = groups.count, count = resultCount
    if invalid {
      lines.append("Invalid pattern")
    } else if query.isEmpty {
      lines.append("")
    } else if groups.isEmpty || replacing {
      lines.append(searching ? "Searching…" : "No results")
    } else {
      lines.append("\(count == 1 ? "1 result" : "\(count.formatted()) results") in \(files == 1 ? "1 file" : "\(files.formatted()) files")")
      if searching { lines.append("Searching…") }
    }
    if stopped { lines.append("Search stopped at \(FolderSearch.cap.formatted()) results") }
    if !tooLarge.isEmpty {
      lines.append(tooLarge.count == 1 ? "1 file over 10 MB not searched" : "\(tooLarge.count.formatted()) files over 10 MB not searched")
    }
    let text = lines.joined(separator: "\n")
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 2
    summary.attributedStringValue = NSAttributedString(string: text, attributes: [
      .font: NSFont.systemFont(ofSize: 11), .paragraphStyle: paragraph,
      .foregroundColor: invalid ? (palette?.error ?? .systemRed) : (palette?.textMuted ?? .secondaryLabelColor)])
    summary.setAccessibilityLabel(text)
  }

  /// What the summary says, for the tests.
  var summaryText: String { summary.isHidden ? "" : summary.stringValue }

  func tearDown() {
    timer?.invalidate()
    editTimer?.invalidate()
    task?.cancel()
    generation += 1
    watch?.stop()
    watch = nil
  }
}
