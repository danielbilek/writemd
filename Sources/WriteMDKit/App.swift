/* The app: its windows and its menu bar, as the Electron app's main process (src/main/index.ts, menu.ts). */
import AppKit
import UniformTypeIdentifiers
import WriteMDEditor

public final class WriteMDApp: NSObject, NSApplicationDelegate {
  public let store: SettingsStore
  public private(set) var controllers: [DocumentWindowController] = []
  private var pendingPaths: [String] = []
  private var launched = false
  private var observer: NSObjectProtocol?
  private var settingsWindow: SettingsWindowController?
  /// Where the Settings window was when it closed, and on which tab, for when it is made again.
  private var settingsPlace: (tab: Int, topLeft: NSPoint)?
  // agents: let in only while the setting is on
  private var agentListener: AgentListener?
  private lazy var agentTools = AgentTools(app: self)
  /// Quick Open's palette (QuickOpen.swift), made the first time it is opened: one for the app, put in the window in front.
  lazy var quickOpen: QuickOpenController = {
    let made = QuickOpenController(store: store, openFile: { [weak self] path, how, from, visibly in
      self?.open(path: path, from: from, visibly: visibly, how: how)
    })
    // a file a window shows already is marked open
    made.openPaths = { [weak self] in
      Set(self?.controllers.compactMap(\.path).flatMap { path -> [String] in
        let url = URL(fileURLWithPath: path)
        return [path, url.standardizedFileURL.path, DocumentPictures.real(url)]
      } ?? [])
    }
    return made
  }()
  /// Tells AppKit whether to quit, after the questions a quit asked were answered. The tests hear it themselves.
  var replyToQuit: @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
  /// The Mac's own setting, in Desktop & Dock: the windows come back at launch only while "Close windows when quitting
  /// an application" is off. The tests give their own answer.
  var keepsWindowsOnQuit: @MainActor () -> Bool = { UserDefaults.standard.bool(forKey: "NSQuitAlwaysKeepsWindows") }
  /// Asks AppKit to quit, as Quit does. The tests ask the app themselves.
  var terminate: @MainActor (Any?) -> Void = { NSApp.terminate($0) }
  /// Set by the Option key's Quit (⌥⌘Q) while that quit goes on: the windows are kept, or not, the other way from the
  /// Mac's setting, for the next launch only.
  private var quittingTheOtherWay = false
  /// The file windows closed since the app started, the last closed last, for File > Reopen Closed File.
  private(set) var closedFiles: [ClosedFile] = []
  /// A file window closed: where it was, and the tab group it was a tab of, while that group is there.
  struct ClosedFile {
    var place: WindowPlace
    weak var tabGroup: NSWindowTabGroup?
    var tabIndex: Int
  }
  /// The displays: each one's whole frame, and the part of it windows go in. The tests give their own.
  var screens: @MainActor () -> [(frame: NSRect, visible: NSRect)] = { NSScreen.screens.map { ($0.frame, $0.visibleFrame) } }
  /// Makes a tab the one its group shows, in place of the one it shows now. The tests listen themselves: it puts the
  /// tab's window on screen.
  var selectTab: @MainActor (NSWindow) -> Void = { window in window.tabGroup?.selectedWindow = window }
  /// Brings a tab chosen in a window's strip to the front, which selects it. The tests listen themselves: choosing a
  /// tab puts its window on screen.
  var showTab: @MainActor (DocumentWindowController) -> Void = { $0.showWindow() }
  /// The tab last opened from a window in front, while that window has not come to the front again since: the next file
  /// opened from it goes after this one, so that files opened together keep their order.
  private weak var lastOpenedFrom: DocumentWindowController?
  private weak var lastOpenedTab: DocumentWindowController?
  private var lastOpenedFromFront = 0
  /// File > Open Folder…: the folder chosen, nil when the panel was cancelled. The tests choose it themselves.
  var chooseFolder: @MainActor () -> URL? = {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Open"
    return panel.runModal() == .OK ? panel.url : nil
  }
  /// The Mac's own setting, in Desktop & Dock: "Prefer tabs when opening documents". The tests give their own answer.
  var tabbingPreference: @MainActor () -> NSWindow.UserTabbingPreference = { NSWindow.userTabbingPreference }
  static let keptClosedFiles = 20
  /// Set once the quit is sure: the windows are kept as they were then, not as the app closes them after.
  private var quitting = false
  /// Set while windows are being reopened: the list is kept once they all are, not after each.
  private var reopening = false
  /// How many agents are connected now.
  public private(set) var agentClients = 0 { didSet { controllers.forEach { $0.statusBar.agentConnected = agentClients > 0 } } }

  /// Opens the socket agents come in by, or closes it, as the setting says. `socketPath` is for the tests.
  func applyAgentAccess(socketPath: String? = nil) {
    let wanted = store.settings.agentAccess
    if wanted, agentListener == nil {
      let path = socketPath ?? AgentSocket.path(in: store.fileURL.deletingLastPathComponent())
      let tools = agentTools
      agentListener = AgentListener(path: path, handle: { tools.answer($0) }, onClients: { [weak self] count in
        DispatchQueue.main.async { self?.agentClients = count }
      })
    } else if !wanted, let listener = agentListener {
      listener.stop()
      agentListener = nil
      agentClients = 0
    }
  }
  /// Its questions are sheets on the window that has the keys, or stand alone when none has.
  public private(set) lazy var updater = Updater(environment: .live(window: { [weak self] in self?.keyController?.window ?? self?.controllers.first?.window }))

  public init(store: SettingsStore = SettingsStore(fileURL: SettingsStore.standardFileURL())) {
    self.store = store
  }

  /// `Write.md --self-test`: the built app checks, with no window, that it finds what it carries and that the spelling
  /// check and the code colours work from where it is. Prints what it found; the exit status is 0 only when all is well.
  /// The release is not made unless this passes on the app as it will be sent.
  static func selfTest() -> Never {
    var failures: [String] = []
    for name in AppResources.missing { failures.append("missing file: \(name)") }
    let found = SpellingEngine.shared.checkNow("This is a sentance with one misspelled word.")
    if found.map(\.suggestions.first) != ["sentence"] { failures.append("the spelling check did not correct a misspelled word") }
    let tokens = CodeHighlighter.shared.tokens(code: "let a = 1", language: "swift")
    if tokens?.contains(where: { $0.scopes == ["hljs-keyword"] && $0.text == "let" }) != true { failures.append("the code colours did not mark a keyword") }
    if case .html(let math) = MathTeX.shared.render("\\frac{a}{b}", display: false), math.contains("katex") {} else {
      failures.append("KaTeX did not make a formula")
    }
    if Settings(json: nil).appearanceProfiles.count != 1 { failures.append("the default settings are wrong") }
    // one tiny diagram, drawn by the Mermaid the app carries
    var diagram: MermaidResult?
    let look = Mermaid.look(for: Palette(theme: .light, resolvedTheme: .light))
    MermaidEngine.shared.draw([MermaidKey(code: "flowchart LR\n  A --> B", look: look)], timeout: 20) { diagram = $0.values.first }
    let drawBy = Date(timeIntervalSinceNow: 20)
    while diagram == nil, Date() < drawBy { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    switch diagram {
    case .drawn(let made)?:
      if !made.svg.contains("<svg") || made.image.size.width <= 0 { failures.append("the diagram was drawn empty") }
    case .failed(let message)?: failures.append("the diagram was not drawn: \(message)")
    case nil: failures.append("the diagram was not drawn in 20 seconds")
    }
    // what a person does first: a window, a file opened, a moment for the corrections, a change, a save
    _ = NSApplication.shared
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-self-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("note.md")
    try? "# A note\n\nWith a sentance in it.\n".write(to: file, atomically: true, encoding: .utf8)
    let controller = DocumentWindowController(store: SettingsStore(fileURL: folder.appendingPathComponent("config.json")))
    if !controller.open(path: file.path) { failures.append("a file could not be opened") }
    let until = Date(timeIntervalSinceNow: 2)
    while Date() < until { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    if controller.visibleCorrections.count != 1 { failures.append("an opened file's misspelled word was not marked (\(controller.visibleCorrections.count) marks)") }
    controller.textView.insertText("More. ", replacementRange: NSRange(location: 0, length: 0))
    controller.save()
    if (try? String(contentsOf: file, encoding: .utf8))?.hasPrefix("More. # A note") != true { failures.append("a changed file was not saved") }
    controller.window.close()
    // a formula drawn as the preview draws it: KaTeX's style sheet and fonts, laid out by WebKit
    var formula: NSImage?
    var asked = false
    MathPictures.shared.draw(MathKey(tex: "x^2", display: false, color: "#000000")) { image in formula = image; asked = true }
    let drawUntil = Date(timeIntervalSinceNow: 20)
    while !asked, Date() < drawUntil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    if !((formula?.size.width ?? 0) > 0) { failures.append("a formula was not drawn") }
    try? FileManager.default.removeItem(at: folder)
    print("Write.md \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") self-test, resources in \(AppResources.folder?.path ?? "nowhere")")
    failures.forEach { print("FAILED: \($0)") }
    if failures.isEmpty { print("PASSED") }
    exit(failures.isEmpty ? 0 : 1)
  }

  /// The editor's text is drawn by the processor, not the graphics chip. Drawn by the graphics chip (AppKit's default
  /// for a text view of TextKit 1, as the editor's is), the first text the window shows takes about 120 MB more, for
  /// several seconds after each file is opened, whatever its length: measured 144 MB against 27 MB on opening a 70 KB
  /// file. `NSViewCanUseGPUAcceleration` is AppKit's own setting for this; it is not documented, and if a later macOS
  /// stops reading it, the text is drawn as before. Set before the first view is made.
  static func useLessMemoryToDraw() {
    UserDefaults.standard.register(defaults: ["NSViewCanUseGPUAcceleration": false])
  }

  /// Starts the app; does not return.
  public static func run() -> Never {
    useLessMemoryToDraw()
    if CommandLine.arguments.contains("--self-test") { selfTest() }
    if CommandLine.arguments.contains("--mcp") {
      MCPServer.run(socketPath: AgentSocket.path(in: SettingsStore.standardFileURL().deletingLastPathComponent()),
                    version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")
    }
    let app = NSApplication.shared
    // the app puts windows in tabs itself, as the Mac's setting says, and has the Window menu's tab items of its own
    NSWindow.allowsAutomaticWindowTabbing = false
    let delegate = WriteMDApp()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
    exit(0)
  }

  public func applicationDidFinishLaunching(_ notification: Notification) {
    launched = true
    rebuildMenu()
    observer = NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: store, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.rebuildMenu(); self?.applyAgentAccess() }
    }
    applyAgentAccess()
    openWindowsAtLaunch(arguments: CommandLine.arguments)
    NSApp.activate()
    updater.start()
  }

  /// The windows the app starts with: those it had when it last quit, as the Mac's setting allows, with the untitled
  /// texts kept as drafts; then a file opened from Finder or named on the command line, in front of them. A new empty
  /// window when there is nothing else. `visibly` false is for the tests.
  @discardableResult
  func openWindowsAtLaunch(arguments: [String], visibly: Bool = true) -> [DocumentWindowController] {
    launched = true
    // the Option key's Quit decided for this launch; after it, the Mac's setting again
    let keep = store.windowsAtNextLaunch ?? keepsWindowsOnQuit()
    store.setWindowsAtNextLaunch(nil)
    let restored = reopenWindows(places: keep ? store.openWindows : [], visibly: visibly)
    // a file named on the command line: the first argument that is one, if Finder has not handed one over already
    if pendingPaths.isEmpty {
      for argument in arguments.dropFirst() where !argument.hasPrefix("-") {
        let path = URL(fileURLWithPath: argument).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
           FileManager.default.isReadableFile(atPath: path) {
          pendingPaths.append(path)
          break
        }
      }
    }
    // a file a restored window shows already is brought to the front, not opened a second time, by whichever name
    let shown = pendingPaths.compactMap { path in restored.first { Self.same($0.path, path) } }
    pendingPaths.removeAll { path in restored.contains { Self.same($0.path, path) } }
    // a new window, for a file opened at launch or for none, unless windows came back and no file is opened; with the
    // Mac set to prefer tabs, a file opened at launch is a tab of the window in front
    if restored.isEmpty {
      flushPending(into: newWindow(visibly: false), visibly: visibly)
    } else if !pendingPaths.isEmpty {
      flushPending(into: opensAsTab(of: frontController) ? nil : newWindow(visibly: false), visibly: visibly)
    } else if visibly, let front = shown.last {
      front.showWindow()
    }
    recordWindows()
    return controllers
  }

  // MARK: windows

  /// ⌘N: a new window, or a new tab of the window in front when the Mac is set to prefer tabs.
  @discardableResult
  public func newWindow() -> DocumentWindowController { newWindowOrTab(visibly: true) }

  func newWindowOrTab(visibly: Bool) -> DocumentWindowController {
    let front = frontController
    return newWindow(visibly: visibly, tabOf: opensAsTab(of: front) ? front : nil)
  }

  /// ⌘T: a new untitled text in a tab of the window in front, whatever the Mac's setting; a window of its own when
  /// there is none.
  /// `from`: the window whose strip's + was pressed.
  @discardableResult
  func newTab(visibly: Bool = true, from: DocumentWindowController? = nil) -> DocumentWindowController {
    newWindow(visibly: visibly, tabOf: from ?? frontController)
  }

  /// Whether a document opened now goes in a tab of `front` rather than in a window of its own: as the Mac's setting
  /// says, always, or while `front` is full screen.
  func opensAsTab(of front: DocumentWindowController?) -> Bool {
    guard let front else { return false }
    switch tabbingPreference() {
    case .always: return true
    case .inFullScreen: return front.window.styleMask.contains(.fullScreen)
    default: return false
    }
  }

  /// `visibly` false is for the tests, whose windows are never put on screen. `tabOf`: the window the new one is a tab
  /// of, put after it, or after `after` when that is a tab of the same group.
  func newWindow(visibly: Bool, tabOf: DocumentWindowController? = nil, after: DocumentWindowController? = nil) -> DocumentWindowController {
    let controller = DocumentWindowController(store: store)
    controller.onClose = { [weak self] closed in self?.closed(closed) }
    controller.onTabsChange = { [weak self] changed in
      self?.refreshTabs(of: [changed.window])
      self?.filesMarksChanged()   // a file's unsaved dot in every Files view
    }
    controller.tabStrip.onSelect = { [weak self, weak controller] index in
      guard let self, let tab = controller.flatMap({ self.tab(index, besides: $0) }) else { return }
      self.showTab(tab)
    }
    controller.tabStrip.onClose = { [weak self, weak controller] index in
      _ = controller.flatMap { self?.tab(index, besides: $0) }?.window.performClose(nil)
    }
    controller.tabStrip.onMove = { [weak self, weak controller] from, to in
      guard let controller else { return }
      self?.moveTab(from: from, to: to, besides: controller)
    }
    controller.tabStrip.onDetach = { [weak self, weak controller] index, point in
      guard let self, let tab = controller.flatMap({ self.tab(index, besides: $0) }) else { return }
      self.detachTab(tab, at: point)
    }
    controller.tabStrip.onNewTab = { [weak self, weak controller] in
      guard let self else { return }
      self.showTab(self.newTab(visibly: false, from: controller))
    }
    controller.onPlaceChange = { [weak self] changed in self?.recordWindows(changed: changed) }
    controller.onOpenFiles = { [weak self] paths, window in self?.openDropped(paths, on: window) }
    controller.fieldEditorFor = { [weak self] field in self?.quickOpen.fieldEditor(for: field) }
    // the Files view of the open folder (FilesView.swift): a click opens the file in a tab, ⌘-click in a window of
    // its own; a rename or the Trash reaches every window
    controller.files.openFile = { [weak self, weak controller] path, ownWindow in
      guard let self else { return nil }
      // shown when the window the file was chosen in is (the tests' are not)
      let visibly = controller?.window.isVisible ?? false
      let windows = self.controllers.count
      guard let opened = self.open(path: path, from: controller, visibly: false, how: ownWindow ? .inItsOwnWindow : .inATab) else { return nil }
      // a new window or tab on the same folder takes this tree over before it shows: it is whole on its first frame
      if let controller, self.controllers.count > windows, opened !== controller { opened.files.adoptTree(from: controller.files) }
      if visibly { opened.showWindow() }
      return opened
    }
    controller.files.editedPaths = { [weak self] in self?.editedPaths() ?? [] }
    // the search in the folder reads open documents as their text is now, and follows their edits in every window
    controller.search.openTexts = { [weak self] in self?.openTexts() ?? [:] }
    controller.onTextChange = { [weak self] changed in self?.textChanged(in: changed) }
    controller.files.fileRenamed = { [weak self] old, new, pictures in self?.fileRenamed(from: old, to: new, pictures: pictures) }
    controller.files.fileTrashed = { [weak self] path, folder in self?.fileTrashed(path, folder: folder) }
    controller.files.fileReplaced = { [weak self] path, folder in self?.fileReplaced(path, folder: folder) }
    controller.files.isOpen = { [weak self] path in self?.controllers.contains { Self.same($0.path, path) } ?? false }
    controller.textsOfOtherWindows = { [weak self, weak controller] in
      guard let self else { return [] }
      return self.controllers.filter { $0 !== controller }.map(\.textView.string)
    }
    controllers.append(controller)
    controller.statusBar.agentConnected = agentClients > 0
    if let tabOf {
      let anchor = after.flatMap { $0.window.tabGroup === tabOf.window.tabGroup ? $0 : nil } ?? tabOf
      anchor.window.addTabbedWindow(controller.window, ordered: .above)
      tabsChanged([controller.window])
    } else {
      // its strip as its group has it, now that the window hears of changes: a window on its own shows its name
      refreshTabs(of: [controller.window])
    }
    if visibly { controller.showWindow() }
    return controller
  }

  // MARK: tabs

  /// The window of the tab at `index` in `controller`'s tab group.
  func tab(_ index: Int, besides controller: DocumentWindowController) -> DocumentWindowController? {
    let windows = controller.window.tabGroup?.windows ?? [controller.window]
    guard windows.indices.contains(index) else { return nil }
    return controllers.first { $0.window === windows[index] }
  }

  /// The tabs of each of the groups `windows` are in, shown again in every strip of the group: each window's own tab
  /// selected in its strip, as it is the one on screen when that strip is.
  func refreshTabs(of windows: [NSWindow]) {
    var done = Set<ObjectIdentifier>()
    for window in windows {
      let group = window.tabGroup?.windows ?? [window]
      guard let first = group.first, done.insert(ObjectIdentifier(first)).inserted else { continue }
      let members = group.compactMap { member in controllers.first { $0.window === member } }
      let titles = TabTitles.titles(members.map { ($0.name, $0.path) })
      let items = members.indices.map { TabItem(title: titles[$0], tooltip: members[$0].path ?? "Untitled", isEdited: members[$0].tabIsEdited) }
      for (index, member) in members.enumerated() { member.showTabs(items, selected: index) }
    }
  }

  /// After the tab groups changed: their strips shown again, and the windows kept for the next launch as they are now.
  func tabsChanged(_ windows: [NSWindow]) {
    refreshTabs(of: windows)
    recordWindows()
  }

  /// A tab dragged out of its strip and let go at `point` on the screen: a window of its own there, on the display under
  /// the pointer, its title area under it. It is taken out of its group while it is a tab behind the one shown, which
  /// leaves it off screen until it is shown where it was dropped: the selected tab first hands its place to the tab next
  /// to it, so that it never shows where it was before it moves. Never from full screen, where it would take the full
  /// screen's frame and Space with it; Move Tab to New Window does that the system's way.
  func detachTab(_ tab: DocumentWindowController, at point: NSPoint) {
    guard let group = tab.window.tabGroup, group.windows.count > 1, !tab.isFullScreen,
          let at = group.windows.firstIndex(of: tab.window) else { return }
    if group.selectedWindow === tab.window {
      selectTab(group.windows[at + 1 < group.windows.count ? at + 1 : at - 1])
      // still the one shown: taken out now, it would show where it is
      guard group.selectedWindow !== tab.window else { return }
    }
    let others = group.windows.filter { $0 !== tab.window }
    group.removeWindow(tab.window)
    tab.window.setFrame(Self.frame(droppedAt: point, size: tab.window.frame.size, titleBar: tab.headerHeight, on: screens()), display: false)
    tabsChanged(others + [tab.window])
    showTab(tab)
  }

  /// Where a window of `size` goes for a tab dropped at `point`: on the display under the point, or the nearest one, its
  /// title area under the point, and wholly in the part of that display windows go in.
  static func frame(droppedAt point: NSPoint, size: NSSize, titleBar: CGFloat, on screens: [(frame: NSRect, visible: NSRect)]) -> NSRect {
    func distance(_ rect: NSRect) -> CGFloat {
      hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }
    let left = point.x - DocumentWindowController.tabStripLeading - 40, top = point.y + titleBar / 2
    guard let screen = screens.first(where: { $0.frame.contains(point) }) ?? screens.min(by: { distance($0.frame) < distance($1.frame) }) else {
      return NSRect(x: left, y: top - size.height, width: size.width, height: size.height)
    }
    let visible = screen.visible
    let width = min(size.width, visible.width), height = min(size.height, visible.height)
    let x = min(max(left, visible.minX), visible.maxX - width)
    let y = min(max(top, visible.minY + height), visible.maxY) - height
    return NSRect(x: x, y: y, width: width, height: height)
  }

  /// A tab dragged in a strip, from `from` to `to` among the tabs of `controller`'s group. Only the tabs that change
  /// place are moved, each taken out of the group and put back: a tab behind the selected one is moved itself; the
  /// selected tab's window stays in the group, and the tabs it passes are moved to its other side, since taken out it
  /// would be put on screen as a window of its own.
  func moveTab(from: Int, to: Int, besides controller: DocumentWindowController) {
    guard let group = controller.window.tabGroup, from != to, group.windows.indices.contains(from), group.windows.indices.contains(to) else { return }
    let moved = group.windows[from]
    if moved !== group.selectedWindow {
      group.removeWindow(moved)
      group.insertWindow(moved, at: to)
    } else if to > from {
      // the tabs it passes, in their order, each put just before it
      for window in group.windows[(from + 1)...to] {
        group.removeWindow(window)
        group.insertWindow(window, at: group.windows.firstIndex(of: moved) ?? 0)
      }
    } else {
      // the tabs it passes, in their order, each put after it and after those put there before
      for (count, window) in group.windows[to..<from].enumerated() {
        group.removeWindow(window)
        group.insertWindow(window, at: (group.windows.firstIndex(of: moved) ?? 0) + 1 + count)
      }
    }
    tabsChanged(group.windows)
  }

  /// Each draft in an untitled window of its own, the one last written in front.
  @discardableResult
  func reopenDrafts(visibly: Bool = true) -> [DocumentWindowController] {
    reopenWindows(places: [], visibly: visibly)
  }

  /// The windows `places` names, in their order, each where it was, the last in front; a file that is gone, and a
  /// draft that is, are left out. The drafts no place names come first, behind them, the one last written last.
  @discardableResult
  func reopenWindows(places: [WindowPlace], visibly: Bool = true) -> [DocumentWindowController] {
    reopening = true
    defer {
      reopening = false
      recordWindows()
    }
    let drafts = Drafts(store: store).all()
    let named = Set(places.compactMap(\.draft))
    var made: [DocumentWindowController] = []
    for draft in drafts where !named.contains(draft.id) {
      let controller = newWindow(visibly: false)
      controller.showDraft(id: draft.id, text: draft.text)
      made.append(controller)
    }
    var tabs: [Int: [(controller: DocumentWindowController, tab: WindowPlace.Tab)]] = [:]
    // a group's tabs share its frame, the selected tab's: each is put back at that width, so that its caret and scroll
    // are where they were for the width it is shown at
    var groupFrames: [Int: NSRect] = [:]
    for place in places {
      guard let tab = place.tab else { continue }
      if tab.selected || groupFrames[tab.group] == nil { groupFrames[tab.group] = place.frame }
    }
    for var place in places {
      if let tab = place.tab, let frame = groupFrames[tab.group] { place.frame = frame }
      let controller: DocumentWindowController
      if let path = place.path {
        guard FileManager.default.isReadableFile(atPath: path) else { continue }
        controller = newWindow(visibly: false)
        guard controller.open(path: path, remember: false) else { controller.window.close(); continue }
      } else if let draft = drafts.first(where: { $0.id == place.draft }) {
        controller = newWindow(visibly: false)
        controller.showDraft(id: draft.id, text: draft.text)
      } else {
        continue
      }
      controller.restore(place)
      made.append(controller)
      if let tab = place.tab { tabs[tab.group, default: []].append((controller, tab)) }
    }
    // the windows that were tabs together are tabs together again, in their order, the one that was selected selected
    for members in tabs.values where members.count > 1 {
      let ordered = members.sorted { $0.tab.index < $1.tab.index }
      // the others are put around the tab that was selected: a group's first window stays its selected one, and
      // choosing another would put that window on screen at once, before the windows are shown in their order
      let selected = (ordered.first { $0.tab.selected } ?? ordered[ordered.count - 1]).controller
      guard let group = selected.window.tabGroup else { continue }
      for (position, member) in ordered.enumerated() where member.controller !== selected {
        group.insertWindow(member.controller.window, at: min(position, group.windows.count))
      }
      refreshTabs(of: [selected.window])
    }
    // each window shown, in its order; of a tab group, the tab selected, which shows the others in its tab bar
    if visibly { made.filter(\.isShownTab).forEach { $0.showWindow() } }
    return made
  }

  /// The places of `windows`, in their order, read by `read`; each tab of a group of more than one marked with its
  /// group, where it is among the group's tabs, and whether it is the one selected. The groups are counted in the order
  /// they come in.
  func places(of windows: [DocumentWindowController], read: (DocumentWindowController) -> WindowPlace?) -> [WindowPlace] {
    let tabs = self.tabs(of: windows)
    return windows.compactMap { controller in
      guard var place = read(controller) else { return nil }
      place.tab = tabs[ObjectIdentifier(controller)]
      return place
    }
  }

  /// What `places(of:read:)` marks each tab with, by its window, as the groups are now.
  func tabs(of windows: [DocumentWindowController]) -> [ObjectIdentifier: WindowPlace.Tab] {
    var groups: [ObjectIdentifier: Int] = [:], tabs: [ObjectIdentifier: WindowPlace.Tab] = [:]
    for controller in windows {
      guard let group = controller.window.tabGroup, group.windows.count > 1, let index = group.windows.firstIndex(of: controller.window) else { continue }
      let number = groups[ObjectIdentifier(group)] ?? groups.count
      groups[ObjectIdentifier(group)] = number
      tabs[ObjectIdentifier(controller)] = WindowPlace.Tab(group: number, index: index, selected: group.selectedWindow === controller.window)
    }
    return tabs
  }

  /// The windows from the back to the front.
  var windowsBackToFront: [DocumentWindowController] { controllers.sorted { $0.frontedAt < $1.frontedAt } }

  /// What the next launch reopens: the windows as they are now. `changed` is read again; the others as they were last
  /// read, which was when they last had the keys.
  func recordWindows(changed: DocumentWindowController? = nil) {
    guard !quitting, !reopening else { return }
    changed?.readPlace()
    store.setOpenWindows(places(of: windowsBackToFront) { $0.placeIsKept ? $0.keptPlace : $0.readPlace() })
  }

  /// Whether two paths are one file: by their real names, links followed, as /var and /private/var.
  static func same(_ one: String?, _ other: String?) -> Bool {
    guard let one, let other else { return false }
    func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path }
    return one == other || real(one) == real(other)
  }

  private func closed(_ controller: DocumentWindowController) {
    controllers.removeAll { $0 === controller }
    guard !quitting else { return }
    if let place = controller.readPlace(), let path = place.path {
      closedFiles.removeAll { Self.same($0.place.path, path) }   // a file closed from two windows is reopened once
      closedFiles.append(ClosedFile(place: place, tabGroup: controller.closedFromTabGroup, tabIndex: controller.closedTabIndex))
      if closedFiles.count > Self.keptClosedFiles { closedFiles.removeFirst(closedFiles.count - Self.keptClosedFiles) }
    }
    // the tabs left in its group, without it
    if let group = controller.closedFromTabGroup { refreshTabs(of: group.windows) }
    filesMarksChanged()
    // its text is not open any more: the searches read its file as it is on disk
    if let path = controller.path { controllers.forEach { $0.search.fileEdited(path) } }
    recordWindows()
  }

  /// ⇧⌘T: the file window closed last, opened again where it was; pressed again, the one closed before it. A tab goes
  /// back into the tab group it was closed from, at its place, while a window of that group is still open. A file that
  /// is gone is passed over, and one another window shows still is brought to the front. Nil when there is none left.
  /// The recent files are left as they are, so the other windows are not told of a change.
  @discardableResult
  func reopenClosedFile(visibly: Bool = true) -> DocumentWindowController? {
    while let closed = closedFiles.popLast() {
      var place = closed.place
      guard let path = place.path, FileManager.default.isReadableFile(atPath: path) else { continue }
      if let shown = controllers.first(where: { Self.same($0.path, path) }) {
        if visibly { shown.showWindow() }
        return shown
      }
      let group = closed.tabGroup.flatMap { group in controllers.contains { $0.window.tabGroup === group } ? group : nil }
      // an empty untitled window in front takes the file, as ⌘O and Open Recent do, rather than a second window beside
      // it; one of the group the tab came from, when that is still there
      let empty = frontController.flatMap { $0.isEmptyUntitled && (group == nil || $0.window.tabGroup === group) ? $0 : nil }
      let controller = empty ?? newWindow(visibly: false)
      guard controller.open(path: path, remember: false) else {
        if controller !== empty { controller.window.close() }
        continue
      }
      if controller !== empty, let group, let frame = group.selectedWindow?.frame ?? group.windows.first?.frame {
        // as big as its group's tabs, so that its caret and scroll are put back for the width it is shown at
        place.frame = frame
        controller.restore(place)
        group.insertWindow(controller.window, at: min(closed.tabIndex, group.windows.count))
        tabsChanged(group.windows)
      } else {
        controller.restore(place)
      }
      if visibly { controller.showWindow() }
      return controller
    }
    return nil
  }

  var canReopenClosedFile: Bool {
    closedFiles.contains { $0.place.path.map(FileManager.default.isReadableFile(atPath:)) ?? false }
  }

  /// How a file opens when no window shows it already. `asTheMacSets`: as the Mac's tab setting says, a new window or
  /// a tab of the window in front (⌘O, Open Recent, Finder). `inATab`: always a new tab of the window in front, after
  /// its current tab, whatever the setting; a window of its own when no window is open (a click in the Files view,
  /// Quick Open, a new file made from the sidebar). `inItsOwnWindow`: always a window of its own (⌘-click, Open in New
  /// Window, Quick Open's ⌘Return).
  enum Opening { case asTheMacSets, inATab, inItsOwnWindow }

  /// Opens a file as Mac apps do, one document to a window: a window that shows it already is brought to the front; the
  /// window in front takes it when it is an empty untitled one (not when a window of its own is asked for); any other
  /// window keeps what it has, and the file opens as `how` says. Returns the window it is in; nil, with nothing
  /// changed, when the file could not be read.
  @discardableResult
  func open(path: String, from front: DocumentWindowController?, visibly: Bool = true, how: Opening = .asTheMacSets) -> DocumentWindowController? {
    if let shown = controllers.first(where: { Self.same($0.path, path) }) {
      if visibly { shown.showWindow() }
      return shown
    }
    // read before any window is made for it: a file that cannot be read leaves nothing behind, not even for a moment
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    if how != .inItsOwnWindow, let front, front.isEmptyUntitled {
      front.open(path: path, text: text)
      if visibly { front.showWindow() }
      return front
    }
    let tabOf: DocumentWindowController?
    switch how {
    case .asTheMacSets: tabOf = opensAsTab(of: front) ? front : nil
    case .inATab: tabOf = front   // no window open: one of its own
    case .inItsOwnWindow: tabOf = nil
    }
    // after the tab opened from the same window last, while that window has stayed in front: files opened together are
    // in their order
    let after = tabOf.flatMap { front in
      lastOpenedFrom === front && lastOpenedFromFront == front.frontedAt ? lastOpenedTab : nil
    }
    let made = newWindow(visibly: false, tabOf: tabOf, after: after)
    made.open(path: path, text: text)
    if let tabOf {
      lastOpenedFrom = tabOf
      lastOpenedFromFront = tabOf.frontedAt
      lastOpenedTab = made
    }
    if visibly { made.showWindow() }
    return made
  }

  /// Opens a file in a window of its own, whatever the Mac's tab setting: from the Files view's Open in New Window and
  /// a ⌘-click. A window that shows it already is brought to the front, as one document has one window.
  @discardableResult
  func openInOwnWindow(path: String, visibly: Bool = true) -> DocumentWindowController? {
    open(path: path, from: nil, visibly: visibly, how: .inItsOwnWindow)
  }

  /// The paths of the files shown in a window that have unsaved changes: what the Files view puts its dot on.
  func editedPaths() -> Set<String> { Set(controllers.filter(\.tabIsEdited).compactMap(\.path)) }

  /// The texts of the documents open in windows, by their path with links followed, as the search in the folder reads
  /// them: copies, which it reads away from the main thread while the texts go on changing.
  func openTexts() -> [String: String] {
    var texts: [String: String] = [:]
    for controller in controllers {
      guard let path = controller.path, let storage = controller.textView.textStorage else { continue }
      texts[DocumentPictures.real(URL(fileURLWithPath: path))] = (storage.mutableString.copy() as? NSString ?? "") as String
    }
    return texts
  }

  /// A document's text changed in a window: the search of each window follows once the typing pauses.
  func textChanged(in changed: DocumentWindowController) {
    guard let path = changed.path else { return }
    controllers.forEach { $0.search.fileEdited(path) }
  }

  /// Which files have unsaved changes changed: every Files view's dots again.
  func filesMarksChanged() { controllers.forEach { $0.files.refreshMarks() } }

  /// A file, or a folder, was renamed on disk from `old` to `new`: each window showing it, or a file in it, follows
  /// (DocumentWindowController).
  func fileRenamed(from old: String, to new: String, pictures: Bool) {
    // its history first, so that the windows that follow it read it from its new place
    var isFolder: ObjCBool = false
    _ = FileManager.default.fileExists(atPath: new, isDirectory: &isFolder)
    store.agentHistory.renamed(from: old, to: new, folder: isFolder.boolValue)
    controllers.forEach { $0.fileRenamed(from: old, to: new, pictures: pictures) }
    filesMarksChanged()
    recordWindows()
  }

  /// A file, or a folder with what is in it, went to the Trash: a window showing one of them keeps its text as an
  /// untitled text.
  func fileTrashed(_ path: String, folder: Bool) {
    controllers.forEach { $0.fileTrashed(path, wasFolder: folder) }
    filesMarksChanged()
    recordWindows()
  }

  /// A file, or a folder with what is in it, went to the Trash for one dragged in its place (Replace). Called before
  /// the windows of the file that moved follow it, so a window still on this path is one of the replaced file's: it
  /// closes when it has no unsaved changes, and keeps its text, unsaved, as an untitled text when it has, so that no
  /// two windows show the new file and none saves over it.
  func fileReplaced(_ path: String, folder: Bool) {
    let real = DocumentPictures.real(URL(fileURLWithPath: path))
    let showing = controllers.filter { controller in
      guard let shown = controller.path else { return false }
      return Self.same(shown, path) || (folder && DocumentPictures.real(URL(fileURLWithPath: shown)).hasPrefix(real + "/"))
    }
    for controller in showing where !controller.isDirty { controller.window.close() }
    for controller in showing where controller.isDirty { controller.fileTrashed(path, wasFolder: folder) }
    filesMarksChanged()
    recordWindows()
  }

  /// Markdown and text files dropped on a window, each opened as ⌘O opens it: the first in that window when it is an
  /// empty untitled one, the others in windows of their own. Shown when the window dropped on is (the tests' are not).
  func openDropped(_ paths: [String], on window: DocumentWindowController) {
    let visibly = window.window.isVisible
    for path in paths { open(path: path, from: window, visibly: visibly) }
  }

  /// The window in front: the one with the keys, or the one that came to the front last.
  var frontController: DocumentWindowController? { keyController ?? windowsBackToFront.last }

  /// The window the menu acts on: the one that has the keys, and none when none has.
  var keyController: DocumentWindowController? {
    controllers.first { $0.window.isKeyWindow }
  }

  /// The files Finder or the command line handed over, each in a window of its own (the first in `controller`, or in
  /// the window in front, when that is empty). `controller` is shown when no file could be opened.
  private func flushPending(into controller: DocumentWindowController? = nil, visibly: Bool = true) {
    guard launched, !pendingPaths.isEmpty || controller != nil else { return }
    var opened: [DocumentWindowController] = []
    for path in pendingPaths {
      if let window = open(path: path, from: controller ?? frontController, visibly: false), !opened.contains(where: { $0 === window }) {
        opened.append(window)
      }
    }
    pendingPaths = []
    if visibly { (opened.isEmpty ? [controller].compactMap { $0 } : opened).forEach { $0.showWindow() } }
  }

  /// From Finder, the Dock or "Open With".
  public func application(_ application: NSApplication, open urls: [URL]) {
    pendingPaths.append(contentsOf: urls.filter(\.isFileURL).map(\.path))
    flushPending()
  }

  /// The app stays open with no window, as Mac apps do.
  public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if controllers.isEmpty { newWindow() }
    return true
  }

  // MARK: the menu's actions

  @objc func newWindowAction(_ sender: Any?) { newWindow() }
  @objc func newTabAction(_ sender: Any?) { newTab() }
  /// Merge All Windows and Move Tab to New Window, by the window in front, with the strips shown again after.
  @objc func mergeAllWindowsAction(_ sender: Any?) {
    keyController?.window.mergeAllWindows(sender)
    tabsChanged(controllers.map(\.window))
  }
  @objc func moveTabToNewWindowAction(_ sender: Any?) {
    guard let key = keyController else { return }
    let group = key.window.tabGroup?.windows ?? []
    key.window.moveTabToNewWindow(sender)
    tabsChanged(group + [key.window])
  }
  /// The + at the end of the tab bar.
  @objc func newWindowForTab(_ sender: Any?) { newTab() }
  @objc func openAction(_ sender: Any?) {
    guard let path = DocumentWindowController.chooseFileToOpen() else { return }
    open(path: path, from: frontController)
  }
  /// ⇧⌘O: Quick Open over the window in front.
  @objc func quickOpenAction(_ sender: Any?) {
    if let front = frontController { quickOpen.show(in: front) }
  }

  /// File > Open Folder…: the folder goes to the window that has the keys, or the one in front, or a new window, and
  /// the sidebar shows its Files view.
  @objc func openFolderAction(_ sender: Any?) {
    guard let url = chooseFolder() else { return }
    store.setSidebarView(.files)
    (keyController ?? frontController ?? newWindow()).open(folder: url)
  }
  @objc func reopenClosedFileAction(_ sender: Any?) { reopenClosedFile() }
  @objc func saveAction(_ sender: Any?) { keyController?.save() }
  @objc func saveAsAction(_ sender: Any?) { keyController?.saveAs() }
  @objc func pageSetupAction(_ sender: Any?) { NSApp.runPageLayout(sender) }
  @objc func printAction(_ sender: Any?) { keyController?.printDocument() }
  @objc func exportPDFAction(_ sender: Any?) { keyController?.exportAsPDF() }
  @objc func exportHTMLAction(_ sender: Any?) { keyController?.exportAsHTML() }
  @objc func copyRichTextAction(_ sender: Any?) { keyController?.copyAsRichText() }
  @objc func copyHTMLAction(_ sender: Any?) { keyController?.copyAsHTML() }
  @objc func toggleSplitAction(_ sender: Any?) { keyController?.toggleSplitView() }
  @objc func togglePreviewAction(_ sender: Any?) { keyController?.togglePreview() }
  @objc func toggleVimAction(_ sender: Any?) { keyController?.toggleVim() }
  /// View > Show Outline, View > Show Files: for every window, with or without one in front. Each shows the sidebar
  /// on its view; the one already shown hides the sidebar.
  @objc func toggleOutlineAction(_ sender: Any?) { store.toggleSidebar(.outline) }
  @objc func toggleFilesAction(_ sender: Any?) { store.toggleSidebar(.files) }
  /// View > Show Search: the sidebar on the search in the folder, its field with the keys; Hide Search hides it.
  @objc func toggleSearchAction(_ sender: Any?) {
    if store.outlineShown && store.sidebarView == .search {
      store.setOutlineShown(false)
    } else {
      store.setSidebarView(.search)
      (keyController ?? frontController)?.focusSearch()
    }
  }
  /// Edit > Find > Find in Folder... (⇧⌘F): the sidebar on the search in the folder, its field with the keys and its
  /// text selected. Pressed again while the field has the keys, it hides the sidebar, as ⌃⌘O and ⌃⌘E do for theirs.
  @objc func findInFolderAction(_ sender: Any?) {
    let front = keyController ?? frontController
    if store.outlineShown && store.sidebarView == .search, front?.searchHasKeys == true {
      store.setOutlineShown(false)
      return
    }
    store.setSidebarView(.search)
    front?.focusSearch()
  }
  /// View > Show Review (⌃⌘R): the sidebar on an agent's suggestions, the list with the keys; Hide Review hides it.
  @objc func toggleReviewAction(_ sender: Any?) {
    if store.outlineShown && store.sidebarView == .review {
      store.setOutlineShown(false)
    } else {
      (keyController ?? frontController)?.showReview()
      store.setSidebarView(.review)
    }
  }
  /// Edit > Next Suggestion (⌥⌘]) and Previous Suggestion (⌥⌘[): the next one to decide, its popover open.
  @objc func nextSuggestionAction(_ sender: Any?) { keyController?.showNextSuggestion(forward: true) }
  @objc func previousSuggestionAction(_ sender: Any?) { keyController?.showNextSuggestion(forward: false) }
  @objc func toggleFocusModeAction(_ sender: Any?) { store.setFocusMode(!store.focusMode) }
  @objc func toggleTypewriterModeAction(_ sender: Any?) { store.setTypewriterMode(!store.typewriterMode) }
  @objc func zoomInAction(_ sender: Any?) { store.setTextZoom(store.textZoom + SettingsStore.textZoomStep) }
  @objc func zoomOutAction(_ sender: Any?) { store.setTextZoom(store.textZoom - SettingsStore.textZoomStep) }
  @objc func actualSizeAction(_ sender: Any?) { store.setTextZoom(100) }
  @objc func toggleCorrectionsAction(_ sender: Any?) {
    guard keyController != nil else { return }
    try? store.mutate(.correctionsEnabled(!store.settings.correctionsEnabled))
  }
  @objc func settingsAction(_ sender: Any?) { showSettings() }

  /// ⌘, : the Settings window, one for the app, with or without a document window open.
  @discardableResult
  func showSettings(visibly: Bool = true) -> SettingsWindowController {
    let settings = settingsWindow ?? {
      let made = SettingsWindowController(store: store)
      made.model.applyVimMode = { [weak self] on in self?.controllers.forEach { $0.setVim(on) } }
      made.model.applyViewMode = { [weak self] mode in self?.controllers.forEach { $0.show(viewMode: mode) } }
      // made again after it was closed: on the tab, and in the place, it was left
      if let place = settingsPlace {
        made.selectTab(place.tab)
        made.window.setFrameTopLeftPoint(place.topLeft)
      }
      made.onClose = { [weak self] closed in
        self?.settingsPlace = (closed.selectedTab, NSPoint(x: closed.window.frame.minX, y: closed.window.frame.maxY))
        if self?.settingsWindow === closed { self?.settingsWindow = nil }
      }
      settingsWindow = made
      return made
    }()
    if visibly { settings.show() }
    return settings
  }
  @objc func switchProfileAction(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    try? store.mutate(.switchProfile(id))
  }
  @objc func openRecentAction(_ sender: NSMenuItem) {
    guard let path = sender.representedObject as? String else { return }
    open(path: path, from: frontController)
  }
  @objc func clearRecentAction(_ sender: Any?) { store.clearRecentFiles() }
  @objc func checkForUpdatesAction(_ sender: Any?) { updater.check(.manual) }
  /// ⌥⌘Q, the Option key's Quit, as in Apple's apps: Quit and Keep Windows while the Mac is set to close windows when
  /// quitting, Quit and Close All Windows while it is not. Unsaved changes are asked about as with Quit.
  @objc func quitTheOtherWayAction(_ sender: Any?) {
    quittingTheOtherWay = true
    terminate(sender)
  }

  /// The Option key's Quit as the Mac's setting makes it now.
  var quitTheOtherWayTitle: String { keepsWindowsOnQuit() ? "Quit and Close All Windows" : "Quit and Keep Windows" }

  /// The quit was cancelled: the next Quit is a plain one again.
  private func quitCancelled() {
    quittingTheOtherWay = false
    replyToQuit(false)
  }

  /// Quitting: each file's changes are written at once, without a question. Each untitled text, and each file that
  /// could not be written, is asked about in turn, its window brought to the front, and the window closes once it is
  /// answered, as in the system's own apps. Cancel stops the quit, with the windows not yet asked about left as they are.
  public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // a window asking already: that question is answered first
    guard !controllers.contains(where: \.isAsking) else {
      quittingTheOtherWay = false
      return .terminateCancel
    }
    // pictures still being written are put in first, so that what is saved has their links
    let writing = controllers.filter(\.isWritingPictures)
    if !writing.isEmpty {
      var left = writing.count
      for controller in writing {
        controller.whenPicturesWritten { [weak self] in
          left -= 1
          guard left == 0, let self else { return }
          switch self.applicationShouldTerminate(sender) {
          case .terminateNow: self.replyToQuit(true)
          case .terminateCancel: self.quitCancelled()
          default: break   // asking: the questions reply
          }
        }
      }
      return .terminateLater
    }
    // the windows as they are before the questions close any: those saved to a file in answer come back too
    let atQuit = windowsBackToFront
    // which were tabs together, read before the questions: each question selects its tab, and a tab closes once answered
    let tabsAtQuit = tabs(of: atQuit)
    var waiting = controllers.filter { !$0.saveWithoutAsking() }
    guard !waiting.isEmpty else { keepWindows(atQuit, tabs: tabsAtQuit); return .terminateNow }
    func askNext() {
      guard !waiting.isEmpty else { keepWindows(atQuit, tabs: tabsAtQuit); replyToQuit(true); return }
      let controller = waiting.removeFirst()
      controller.askBeforeLosingText { [weak self] canClose in
        guard canClose else { self?.quitCancelled(); return }
        controller.window.close()
        askNext()
      }
    }
    askNext()
    return .terminateLater
  }

  /// The quit is sure: the windows it began with are kept for the next launch, but for those the person let go.
  /// `tabs`: the groups as they were when the quit began.
  private func keepWindows(_ atQuit: [DocumentWindowController], tabs: [ObjectIdentifier: WindowPlace.Tab]) {
    let kept = atQuit.filter { controller in controller.path != nil || controllers.contains { $0 === controller } }
    store.setOpenWindows(kept.compactMap { controller in
      guard var place = controller.readPlace() else { return nil }
      place.tab = tabs[ObjectIdentifier(controller)]
      return place
    })
    if quittingTheOtherWay { store.setWindowsAtNextLaunch(!keepsWindowsOnQuit()) }
    quitting = true
  }

  public func applicationWillTerminate(_ notification: Notification) {
    updater.installOnQuit()
    agentListener?.stop()
  }

  // MARK: the menu bar

  public func rebuildMenu() {
    NSApp.mainMenu = makeMenu()
  }

  func makeMenu() -> NSMenu {
    let main = NSMenu()
    func add(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
      let item = NSMenuItem(), menu = NSMenu(title: title)
      items.forEach(menu.addItem)
      item.submenu = menu
      main.addItem(item)
      return menu
    }
    func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = [.command],
              target: AnyObject? = nil) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = modifiers
      item.target = target
      return item
    }
    func checked(_ item: NSMenuItem, _ on: Bool) -> NSMenuItem {
      item.state = on ? .on : .off
      return item
    }
    func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let menu = NSMenu(title: title)
      items.forEach(menu.addItem)
      item.submenu = menu
      return item
    }
    func disabled(_ title: String) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.isEnabled = false
      return item
    }
    // View > Show Outline (⌃⌘O), Show Files (⌃⌘E) and Show Search (⇧⌘F): the view shown reads Hide; a view added later
    // adds a line here
    func sidebarItem(_ view: SidebarViewKind) -> NSMenuItem {
      let action: Selector
      switch view {
      case .outline: action = #selector(toggleOutlineAction(_:))
      case .files: action = #selector(toggleFilesAction(_:))
      case .search: action = #selector(toggleSearchAction(_:))
      case .review: action = #selector(toggleReviewAction(_:))
      }
      let shown = store.outlineShown && store.sidebarView == view
      return item(shown ? "Hide \(view.title)" : "Show \(view.title)", action, view.key, view.keyModifiers, target: self)
    }

    // Write.md
    let profiles: [NSMenuItem] = store.settings.appearanceProfiles.isEmpty ? [disabled("No Profiles")]
      : store.settings.appearanceProfiles.map { profile in
        let entry = item(profile.name, #selector(switchProfileAction(_:)), target: self)
        entry.representedObject = profile.id
        entry.state = profile.id == store.settings.activeAppearanceProfileId ? .on : .off
        return entry
      }
    let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
    services.submenu = NSMenu(title: "Services")
    NSApp.servicesMenu = services.submenu
    _ = add("Write.md", [
      item("About Write.md", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
      item("Check for Updates...", #selector(checkForUpdatesAction(_:)), target: self),
      .separator(),
      item("Settings...", #selector(settingsAction(_:)), ",", target: self),
      submenu("Profiles", profiles),
      .separator(),
      services,
      .separator(),
      item("Hide Write.md", #selector(NSApplication.hide(_:)), "h"),
      item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
      item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
      .separator(),
      item("Quit Write.md", #selector(NSApplication.terminate(_:)), "q"),
      // shown in its place while Option is held, as in Apple's apps
      {
        let other = item(quitTheOtherWayTitle, #selector(quitTheOtherWayAction(_:)), "q", [.command, .option], target: self)
        other.isAlternate = true
        return other
      }(),
    ])

    // File
    var recent: [NSMenuItem] = []
    if store.recentFiles.isEmpty {
      recent = [disabled("No Recent Files")]
    } else {
      for (index, file) in store.recentFiles.enumerated() {
        // the first nine take their number as their key
        let entry = item(index < 9 ? "\(index + 1)  \(file.name)" : file.name, #selector(openRecentAction(_:)), target: self)
        entry.representedObject = file.path
        recent.append(entry)
      }
      recent.append(.separator())
      recent.append(item("Clear Recent Files", #selector(clearRecentAction(_:)), target: self))
    }
    _ = add("File", [
      item("New Window", #selector(newWindowAction(_:)), "n", target: self),
      item("New Tab", #selector(newTabAction(_:)), "t", target: self),
      .separator(),
      item("Open...", #selector(openAction(_:)), "o", target: self),
      // no shortcut: ⌘⇧O is kept for Quick Open
      item("Open Folder...", #selector(openFolderAction(_:)), target: self),
      // ⇧⌘O: a capital letter is how a key equivalent says Shift is held, as the system's own menus write ⇧⌘Z
      item("Quick Open...", #selector(quickOpenAction(_:)), "O", target: self),
      submenu("Open Recent", recent),
      item("Reopen Closed File", #selector(reopenClosedFileAction(_:)), "t", [.command, .shift], target: self),
      .separator(),
      item("Close", #selector(NSWindow.performClose(_:)), "w"),   // the window in front, whichever it is
      item("Save", #selector(saveAction(_:)), "s", target: self),
      item("Save As...", #selector(saveAsAction(_:)), "s", [.command, .shift], target: self),
      .separator(),
      item("Export as PDF...", #selector(exportPDFAction(_:)), target: self),
      item("Export as HTML...", #selector(exportHTMLAction(_:)), target: self),
      .separator(),
      item("Page Setup...", #selector(pageSetupAction(_:)), PrintKeys.pageSetup.key, PrintKeys.pageSetup.modifiers, target: self),
      item("Print...", #selector(printAction(_:)), PrintKeys.print.key, PrintKeys.print.modifiers, target: self),
    ])

    // the Mac's own Find items: each is sent to the text that has the keys, which opens the system's find bar over it
    func find(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
      let entry = item(title, #selector(NSResponder.performTextFinderAction(_:)), key, modifiers)
      entry.tag = action.rawValue
      return entry
    }
    _ = add("Edit", [
      item("Undo", Selector(("undo:")), "z"),
      item("Redo", Selector(("redo:")), "z", [.command, .shift]),
      .separator(),
      item("Cut", #selector(NSText.cut(_:)), "x"),
      item("Copy", #selector(NSText.copy(_:)), "c"),
      item("Copy as Rich Text", #selector(copyRichTextAction(_:)), CopyKeys.richText.key, CopyKeys.richText.modifiers, target: self),
      item("Copy as HTML", #selector(copyHTMLAction(_:)), CopyKeys.html.key, CopyKeys.html.modifiers, target: self),
      item("Paste", #selector(NSText.paste(_:)), "v"),
      item("Select All", #selector(NSText.selectAll(_:)), "a"),
      .separator(),
      submenu("Find", [
        find("Find...", .showFindInterface, "f"),
        find("Find and Replace...", .showReplaceInterface, "f", [.command, .option]),
        find("Find Next", .nextMatch, "g"),
        find("Find Previous", .previousMatch, "g", [.command, .shift]),
        .separator(),
        find("Use Selection for Find", .setSearchString, "e"),
        item("Jump to Selection", #selector(NSTextView.centerSelectionInVisibleArea(_:)), "j"),
        .separator(),
        // ⇧⌘F, as View > Show Search has it: this one comes first to the key
        item("Find in Folder...", #selector(findInFolderAction(_:)), SidebarViewKind.search.key, SidebarViewKind.search.keyModifiers, target: self),
      ]),
      .separator(),
      // an agent's suggestions, in the order of their places in the text (Suggestions.swift)
      item("Next Suggestion", #selector(nextSuggestionAction(_:)), SuggestionKeys.next.key, SuggestionKeys.next.modifiers, target: self),
      item("Previous Suggestion", #selector(previousSuggestionAction(_:)), SuggestionKeys.previous.key, SuggestionKeys.previous.modifiers, target: self),
    ])

    // sent to the text that has the keys: the editor marks its selection, or the word at its caret
    _ = add("Format", [
      item("Bold", #selector(MarkdownTextView.formatBold(_:)), "b"),
      item("Italic", #selector(MarkdownTextView.formatItalic(_:)), "i"),
      item("Strikethrough", #selector(MarkdownTextView.formatStrikethrough(_:)), "x", [.command, .shift]),
      item("Inline Code", #selector(MarkdownTextView.formatInlineCode(_:)), "k", [.command, .shift]),
      .separator(),
      item("Link", #selector(MarkdownTextView.formatLink(_:)), "k"),
    ])

    // ⌘= zooms in too: the key that has + on it, without Shift
    let zoomInWithoutShift = item("Zoom In", #selector(zoomInAction(_:)), "=", target: self)
    zoomInWithoutShift.isHidden = true
    zoomInWithoutShift.allowsKeyEquivalentWhenHidden = true
    _ = add("View", [
      item("Toggle Split View", #selector(toggleSplitAction(_:)), "/", target: self),
      item("Toggle Preview", #selector(togglePreviewAction(_:)), PrintKeys.togglePreview.key, PrintKeys.togglePreview.modifiers, target: self),
      item("Toggle Vim Mode", #selector(toggleVimAction(_:)), "v", [.command, .shift], target: self),
      item("Toggle Spelling", #selector(toggleCorrectionsAction(_:)), "c", [.command, .shift], target: self),
      sidebarItem(.outline), sidebarItem(.files), sidebarItem(.search), sidebarItem(.review),
      .separator(),
      // the editor's two ways of writing, for every window; ticked while on
      checked(item("Focus Mode", #selector(toggleFocusModeAction(_:)), "j", [.command, .control], target: self), store.focusMode),
      checked(item("Typewriter Mode", #selector(toggleTypewriterModeAction(_:)), "t", [.command, .control], target: self), store.typewriterMode),
      .separator(),
      // Zoom In, Zoom Out and Actual Size, as in Safari: the Window menu's Zoom sizes the window, these the text
      item("Zoom In", #selector(zoomInAction(_:)), "+", target: self),
      zoomInWithoutShift,
      item("Zoom Out", #selector(zoomOutAction(_:)), "-", target: self),
      item("Actual Size", #selector(actualSizeAction(_:)), "0", target: self),
      .separator(),
      // the window's own strip shows its tabs, and the system's tab bar is kept hidden: there is no Show Tab Bar
      item("Show All Tabs", #selector(NSWindow.toggleTabOverview(_:)), "\\", [.command, .shift]),
      .separator(),
      item("Toggle Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
    ])

    let window = add("Window", [
      item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("Zoom", #selector(NSWindow.performZoom(_:))),
      .separator(),
      // the tabs of the window in front, as the Mac's own apps have them
      item("Show Previous Tab", #selector(NSWindow.selectPreviousTab(_:)), "\t", [.control, .shift]),
      item("Show Next Tab", #selector(NSWindow.selectNextTab(_:)), "\t", [.control]),
      item("Move Tab to New Window", #selector(moveTabToNewWindowAction(_:)), target: self),
      item("Merge All Windows", #selector(mergeAllWindowsAction(_:)), target: self),
      .separator(),
      item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
    ])
    NSApp.windowsMenu = window
    return main
  }
}

extension WriteMDApp: NSMenuItemValidation {
  /// Print and Export as PDF need a window, and none of the three while that window prints; Page Setup with no window
  /// is the app's.
  static func printingAllowed(_ action: Selector?, front: DocumentWindowController?) -> Bool {
    guard let front else { return action == #selector(pageSetupAction(_:)) }
    return !front.printing.busy
  }

  /// Move Tab to New Window while the window in front has other tabs, Merge All Windows while there is more than one
  /// window to merge. Reopen Closed File only while there is a file to reopen, Quick Open and Find in Folder while a
  /// document window is in front, Print and Export as PDF while a document window has the keys and is not printing
  /// already (Page Setup too, while it prints), Export as HTML and the two copies while a document window has the keys, the zoom's items while
  /// they would change it; the rest of the app's own items always.
  public func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(reopenClosedFileAction(_:)): return canReopenClosedFile
    case #selector(quitTheOtherWayAction(_:)):
      // the Mac's setting can change while the app runs: the title follows it each time the menu opens
      item.title = quitTheOtherWayTitle
      return true
    case #selector(quickOpenAction(_:)), #selector(findInFolderAction(_:)): return frontController != nil
    case #selector(moveTabToNewWindowAction(_:)): return (keyController?.window.tabGroup?.windows.count ?? 0) > 1
    case #selector(mergeAllWindowsAction(_:)):
      // a document window in front, to merge into, and more than one window or tab group to put together
      guard keyController != nil else { return false }
      let groups = controllers.map { controller in controller.window.tabGroup.map(ObjectIdentifier.init) ?? ObjectIdentifier(controller.window) }
      return Set(groups).count > 1
    case #selector(printAction(_:)), #selector(exportPDFAction(_:)), #selector(pageSetupAction(_:)):
      return Self.printingAllowed(item.action, front: keyController)
    case #selector(exportHTMLAction(_:)): return keyController.map { !$0.html.busy } ?? false
    case #selector(copyRichTextAction(_:)), #selector(copyHTMLAction(_:)): return keyController != nil
    case #selector(nextSuggestionAction(_:)), #selector(previousSuggestionAction(_:)): return !(keyController?.suggestions.open.isEmpty ?? true)
    case #selector(zoomInAction(_:)): return store.textZoom < SettingsStore.textZoomRange.upperBound
    case #selector(zoomOutAction(_:)): return store.textZoom > SettingsStore.textZoomRange.lowerBound
    case #selector(actualSizeAction(_:)): return store.textZoom != 100
    default: return true
    }
  }
}
