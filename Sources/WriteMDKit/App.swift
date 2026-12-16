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
  /// Tells AppKit whether to quit, after the questions a quit asked were answered. The tests hear it themselves.
  var replyToQuit: @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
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
    if Settings(json: nil).appearanceProfiles.count != 1 { failures.append("the default settings are wrong") }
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
    // the untitled texts the app had when it last ran, kept as drafts because it crashed or was forced to quit
    let drafts = reopenDrafts()
    // a file named on the command line: the first argument that is one, if Finder has not handed one over already
    if pendingPaths.isEmpty {
      for argument in CommandLine.arguments.dropFirst() where !argument.hasPrefix("-") {
        let path = URL(fileURLWithPath: argument).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
           FileManager.default.isReadableFile(atPath: path) {
          pendingPaths.append(path)
          break
        }
      }
    }
    // a new window, for a file opened at launch or for none, unless the drafts have windows and no file is opened
    if drafts.isEmpty || !pendingPaths.isEmpty { flushPending(into: newWindow()) }
    NSApp.activate()
    updater.start()
  }

  // MARK: windows

  @discardableResult
  public func newWindow() -> DocumentWindowController { newWindow(visibly: true) }

  /// `visibly` false is for the tests, whose windows are never put on screen.
  func newWindow(visibly: Bool) -> DocumentWindowController {
    let controller = DocumentWindowController(store: store)
    controller.onClose = { [weak self] closed in self?.controllers.removeAll { $0 === closed } }
    controllers.append(controller)
    controller.statusBar.agentConnected = agentClients > 0
    if visibly { controller.showWindow() }
    return controller
  }

  /// Each draft in an untitled window of its own, the one last written in front.
  @discardableResult
  func reopenDrafts(visibly: Bool = true) -> [DocumentWindowController] {
    Drafts(store: store).all().map { draft in
      let controller = newWindow(visibly: false)
      controller.showDraft(id: draft.id, text: draft.text)
      if visibly { controller.showWindow() }
      return controller
    }
  }

  /// Opens a file in the window given, its own file's changes written first. When that would lose its text (an untitled
  /// text, or a file that could not be written), the file opens in a new window instead. Returns the window it opened
  /// in; nil, with nothing changed, when the file could not be read.
  @discardableResult
  func open(path: String, over controller: DocumentWindowController, visibly: Bool = true) -> DocumentWindowController? {
    if controller.saveWithoutAsking() { return controller.open(path: path) ? controller : nil }
    let made = newWindow(visibly: false)
    guard made.open(path: path) else { made.window.close(); return nil }
    if visibly { made.showWindow() }
    return made
  }

  /// The window the menu acts on: the one that has the keys, and none when none has.
  var keyController: DocumentWindowController? {
    controllers.first { $0.window.isKeyWindow }
  }

  private func targetForFiles() -> DocumentWindowController {
    keyController ?? controllers.first ?? newWindow()
  }

  private func flushPending(into controller: DocumentWindowController? = nil) {
    guard launched, !pendingPaths.isEmpty else { return }
    var target = controller ?? targetForFiles()
    for path in pendingPaths { target = open(path: path, over: target, visibly: false) ?? target }
    pendingPaths = []
    target.showWindow()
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
  @objc func openAction(_ sender: Any?) {
    guard let controller = keyController, let path = DocumentWindowController.chooseFileToOpen() else { return }
    open(path: path, over: controller)
  }
  @objc func saveAction(_ sender: Any?) { keyController?.save() }
  @objc func saveAsAction(_ sender: Any?) { keyController?.saveAs() }
  @objc func toggleSplitAction(_ sender: Any?) { keyController?.toggleSplitView() }
  @objc func togglePreviewAction(_ sender: Any?) { keyController?.togglePreview() }
  @objc func toggleVimAction(_ sender: Any?) { keyController?.toggleVim() }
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
    guard let path = sender.representedObject as? String, let controller = keyController else { return }
    open(path: path, over: controller)
  }
  @objc func clearRecentAction(_ sender: Any?) { store.clearRecentFiles() }
  @objc func checkForUpdatesAction(_ sender: Any?) { updater.check(.manual) }

  /// Quitting: each file's changes are written at once, without a question. Each untitled text, and each file that
  /// could not be written, is asked about in turn, its window brought to the front, and the window closes once it is
  /// answered, as in the system's own apps. Cancel stops the quit, with the windows not yet asked about left as they are.
  public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // a window asking already: that question is answered first
    guard !controllers.contains(where: \.isAsking) else { return .terminateCancel }
    var waiting = controllers.filter { !$0.saveWithoutAsking() }
    guard !waiting.isEmpty else { return .terminateNow }
    func askNext() {
      guard !waiting.isEmpty else { replyToQuit(true); return }
      let controller = waiting.removeFirst()
      controller.askBeforeLosingText { [weak self] canClose in
        guard canClose else { self?.replyToQuit(false); return }
        controller.window.close()
        askNext()
      }
    }
    askNext()
    return .terminateLater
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
      .separator(),
      item("Open...", #selector(openAction(_:)), "o", target: self),
      submenu("Open Recent", recent),
      .separator(),
      item("Close", #selector(NSWindow.performClose(_:)), "w"),   // the window in front, whichever it is
      item("Save", #selector(saveAction(_:)), "s", target: self),
      item("Save As...", #selector(saveAsAction(_:)), "s", [.command, .shift], target: self),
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
      ]),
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

    _ = add("View", [
      item("Toggle Split View", #selector(toggleSplitAction(_:)), "/", target: self),
      item("Toggle Preview", #selector(togglePreviewAction(_:)), "p", target: self),
      item("Toggle Vim Mode", #selector(toggleVimAction(_:)), "v", [.command, .shift], target: self),
      item("Toggle Corrections", #selector(toggleCorrectionsAction(_:)), "c", [.command, .shift], target: self),
      .separator(),
      item("Toggle Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
    ])

    let window = add("Window", [
      item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("Zoom", #selector(NSWindow.performZoom(_:))),
      .separator(),
      item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
    ])
    NSApp.windowsMenu = window
    return main
  }
}
