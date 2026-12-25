/* One window: a text, its file, and the look of the active profile. The layers, from the back: the glass, the picture
   or film, the background colour, then the editor between a header strip as tall as the title area and the status bar of 36, and a
   border over everything. As the Electron app's index.ts, App.tsx, useFile.ts and global.css. */
import AppKit
import VimMode
import WriteMDEditor
import UniformTypeIdentifiers

final class ColorView: NSView {
  var color: NSColor? { didSet { layer?.backgroundColor = color?.cgColor } }
  init() {
    super.init(frame: .zero)
    wantsLayer = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The window's whole content: pictures and Markdown files dropped anywhere the editor and the preview are not (the
/// strip at the top, the status bar) go to the editor, the pictures in at its caret.
final class WindowDropView: NSView {
  weak var editor: MarkdownTextView?

  init() {
    super.init(frame: .zero)
    registerForDraggedTypes(PastedContent.draggedTypes)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    editor?.takesDrop(sender.draggingPasteboard) == true ? .copy : []
  }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    editor?.takesDrop(sender.draggingPasteboard) == true ? .copy : []
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    editor?.takeDrop(sender.draggingPasteboard, at: nil) ?? false
  }
}

/// A document window. As it closes, before the system takes it out of its tab group, it says so: by the time its
/// delegate hears that it will close, it is a tab of no group.
final class DocumentWindow: NSWindow {
  var beforeClosing: (() -> Void)?
  override func close() {
    beforeClosing?()
    super.close()
  }

  /// The app adds no accessory to the title area; the one the system adds is its tab bar, which is kept hidden: the
  /// window's own strip shows its tabs (TabStrip.swift).
  override func addTitlebarAccessoryViewController(_ childViewController: NSTitlebarAccessoryViewController) {
    keepHidden(childViewController)
    super.addTitlebarAccessoryViewController(childViewController)
  }
  override func insertTitlebarAccessoryViewController(_ childViewController: NSTitlebarAccessoryViewController, at index: Int) {
    keepHidden(childViewController)
    super.insertTitlebarAccessoryViewController(childViewController, at: index)
  }

  /// Hidden, and hidden again whenever the system shows it: after Show All Tabs, or a change of full screen.
  private var hiddenAccessories: [NSKeyValueObservation] = []
  private func keepHidden(_ accessory: NSTitlebarAccessoryViewController) {
    accessory.isHidden = true
    hiddenAccessories.append(accessory.observe(\.isHidden) { accessory, _ in
      MainActor.assumeIsolated { if !accessory.isHidden { accessory.isHidden = true } }
    })
  }

  /// The system's tab bar hidden again, should it have been shown.
  func hideSystemTabBar() {
    for accessory in titlebarAccessoryViewControllers where !accessory.isHidden { accessory.isHidden = true }
  }
}

public final class DocumentWindowController: NSObject, NSWindowDelegate {
  /// The strip at the top: as tall as the system makes this window's title area, so that the three buttons, which the
  /// system places, are in the middle of it. 40 points where it cannot be measured.
  public private(set) var headerHeight: CGFloat = 40

  /// How round the system cuts this window's corners. It has no public name for it; where its own is not there, what
  /// it was when this was written. The border and the picture follow it: a border less round is cut off at the corners.
  static func cornerRadius(of window: NSWindow) -> CGFloat {
    let selector = Selector(("_cornerRadius"))
    if window.responds(to: selector), let method = class_getInstanceMethod(type(of: window), selector) {
      typealias Getter = @convention(c) (AnyObject, Selector) -> CGFloat
      let radius = unsafeBitCast(method_getImplementation(method), to: Getter.self)(window, selector)
      if radius.isFinite, radius >= 4, radius <= 40 { return radius }
    }
    if #available(macOS 26, *) { return 16 }
    return 10
  }

  public let window: NSWindow
  /// What an agent calls this window's document by, for as long as the window is open.
  public let agentID = String(UUID().uuidString.prefix(8)).lowercased()
  public let store: SettingsStore
  public let textView: MarkdownTextView
  public let statusBar = StatusBarView()
  /// The active profile's colours and sizes, its text and column scaled by the app's zoom.
  public private(set) var palette: Palette
  /// The zoom the text is drawn at now; nil before it first is.
  private var appliedZoom: Int?

  private let scrollView: NSScrollView
  private let glass = NSVisualEffectView()
  private let media = BackgroundMediaView()
  private let tint = ColorView()
  private let contentTint = ColorView()
  private let headerTint = ColorView()
  let headerTitle = HeaderTitleView()
  /// The window's tabs, in the strip in place of the file's name, while it has more than one.
  let tabStrip = TabStripView()
  /// Where the tabs start: clear of the three buttons; in full screen, which has none, at the strip's left edge.
  static let tabStripLeading: CGFloat = 84, tabStripFullScreenLeading: CGFloat = 12
  private lazy var tabStripLeadingConstraint = tabStrip.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: Self.tabStripLeading)
  private let borderView = ColorView()
  private let panes = NSStackView()
  private let editorPane = NSView()
  public let previewPane = NSView()
  public let preview = PreviewView(frame: .zero)
  /// Find and Replace: the panel over the pane that has the keys.
  let find: FindController
  private var syncingScroll = false
  private let previewBorder = ColorView()
  /// What of the panes is shown: all of it but their top edge, which goes from nothing to all over `topFadeHeight`.
  private let topFade = CALayer(), topFadeBody = CALayer(), topFadeEdge = CAGradientLayer()
  static let topFadeHeight: CGFloat = 16
  private let vimBar: VimBar
  private var vimBarHeight: NSLayoutConstraint!
  /// The sidebar at the window's left (View > Show Outline and Show Files), between the strip at the top and the
  /// status bar: the outline of the text's headings, or the files of the open folder, as the switch at its top says
  /// (SidebarColumn.swift).
  private lazy var sidebar = SidebarColumnView(store: store)
  /// The outline, when it is the sidebar's view.
  var outline: OutlineView { sidebar.outline }
  /// The Files view of the open folder (FilesView.swift).
  var files: FilesView { sidebar.files }
  /// The search in the folder the Files view shows (FolderSearchView.swift).
  var search: FolderSearchView { sidebar.search }
  /// The sidebar's Review view: an agent's suggestions (Suggestions.swift).
  var review: ReviewView { sidebar.review }
  /// An agent's suggestions for this window's text.
  let suggestions = SuggestionList()
  /// What agents changed in this window's document (AgentHistory.swift).
  let history = DocumentHistory()
  /// The folder opened with File > Open Folder…, which the Files view shows whatever the document in the window; nil
  /// while the Files view shows the document's folder.
  public private(set) var folder: URL?
  private let outlineEdge = OutlineEdgeHandle()
  private lazy var outlineWidth = sidebar.widthAnchor.constraint(equalToConstant: 0)
  /// The sidebar's width while its edge is being dragged, before it is kept for every window.
  private var draggedOutlineWidth: CGFloat?
  /// The headings are read again this long after the typing stops.
  static let outlineDelay: TimeInterval = 0.25
  private var outlineTimer: Timer?
  /// The text keeps at least this much room beside the sidebar: in a narrower window the sidebar steps aside until
  /// the window is wide enough again.
  static let minimumTextWidth: CGFloat = 360
  /// Whether the sidebar is on screen now: it is asked for, and the window is wide enough for it.
  public private(set) var isSidebarVisible = false
  /// Whether the outline is the sidebar's view on screen now.
  public private(set) var isOutlineVisible = false
  /// Whether the files of the open folder are the sidebar's view on screen now.
  public private(set) var isFilesVisible = false
  /// Whether the search in the folder is the sidebar's view on screen now.
  public private(set) var isSearchVisible = false
  private var observers: [NSObjectProtocol] = []
  private var appearanceObservation: NSKeyValueObservation?

  // the document
  public private(set) var path: String?
  public private(set) var name = "Untitled.md"
  /// The text as it was last opened or saved. An NSString, as the text view's own is: two of them are told apart by
  /// their lengths at once, and only texts of the same length are read through, after each key.
  private var savedContent: NSString = ""
  private var autosave: Timer?
  /// The name of this window's draft, kept while its text is untitled (Drafts.swift).
  public private(set) var draftID = UUID().uuidString.lowercased()
  private var drafts: Drafts { Drafts(store: store) }
  /// An untitled window with nothing typed in it: a file opened from it goes into it, not into a window beside it.
  /// One with a picture still being written for it is not empty: the picture's link is still to come.
  var isEmptyUntitled: Bool { path == nil && textView.string.isEmpty && !isWritingPictures }
  public var isDirty: Bool { !Self.same(textView.textStorage?.string ?? textView.string, savedContent) }

  static func same(_ text: String, _ other: NSString?) -> Bool {
    guard let other else { return false }
    let string = text as NSString
    return string.length == other.length && string.isEqual(to: other as String)
  }

  // what this window was toggled to: taken from the settings when it opens, as the Electron app's windows took them
  public private(set) var viewMode: ViewMode
  public private(set) var vimMode: Bool

  var onClose: ((DocumentWindowController) -> Void)?
  /// After the text was changed: the searches in the folder of every window follow (FolderSearchView).
  var onTextChange: ((DocumentWindowController) -> Void)?
  /// Markdown and text files dropped on the window: the app opens each, one document to a window.
  var onOpenFiles: (([String], DocumentWindowController) -> Void)?
  /// The texts of the app's other windows: a draft's pictures one of them still names are not put in the Trash.
  var textsOfOtherWindows: (() -> [String])?
  /// After what the app keeps of this window for its next launch has changed: the file it shows, its draft, or that
  /// it came to the front.
  var onPlaceChange: ((DocumentWindowController) -> Void)?
  /// A panel of the app's with a field in this window: the field editor it gives that field, or nil for the window's own
  /// (QuickOpen.swift).
  var fieldEditorFor: ((NSView) -> NSTextView?)?
  /// When the window last came to the front, counted over all the windows: the one with the highest is in front.
  private(set) var frontedAt = DocumentWindowController.nextFront()
  private static var frontCount = 0
  private static func nextFront() -> Int {
    frontCount += 1
    return frontCount
  }
  /// Whether this window's untitled text has a draft on disk.
  private var draftKept = false

  /// What the person answers when asked whether to keep the changes in a text that would otherwise be lost.
  public enum SaveAnswer { case save, dontSave, cancel }
  /// Asks before a file goes to the Trash from the Files view (Move to Trash): its name, and whether it is a folder.
  /// The tests answer it themselves.
  var askToTrash: @MainActor (DocumentWindowController, _ name: String, _ isFolder: Bool, @escaping (Bool) -> Void) -> Void = DocumentWindowController.askTrashWithSheet
  /// Asks whether to save the changes, in a sheet on the window; `couldNotWrite` is true when the text's own file could
  /// not be written. The tests answer it themselves.
  var askToSave: @MainActor (DocumentWindowController, _ couldNotWrite: Bool, @escaping (SaveAnswer) -> Void) -> Void = DocumentWindowController.askWithSheet
  /// Tells the person of a problem they should know of, such as a picture that could not be kept, in a sheet on the
  /// window. The tests listen themselves.
  var tellPerson: @MainActor (DocumentWindowController, String, String) -> Void = DocumentWindowController.tellWithSheet
  static func tellWithSheet(_ controller: DocumentWindowController, message: String, detail: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = detail
    alert.beginSheetModal(for: controller.window)
  }
  /// The question before the Trash, as Move to Trash shows it: "Move “notes.md” to the Trash?", with Move to Trash
  /// and Cancel.
  static func trashAlert(name: String, isFolder: Bool) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "Move “\(name)” to the Trash\(isFolder ? ", with everything in it" : "")?"
    alert.informativeText = "It can be put back from the Trash."
    alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    return alert
  }

  /// Asks what to do with a file or folder dragged into a folder that has its name already (Replace, Keep Both or
  /// Stop). The tests answer it themselves.
  var askOnClash: @MainActor (DocumentWindowController, _ name: String, _ folder: String, _ isFolder: Bool, @escaping (FileActions.Clash) -> Void) -> Void = DocumentWindowController.askClashWithSheet

  /// The question before a move onto a name that is taken, as Finder asks it: Replace, Keep Both, or Stop.
  static func clashAlert(name: String, folder: String, isFolder: Bool) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "An item named “\(name)” already exists in “\(folder)”. Do you want to replace it with the one you’re moving?"
    alert.informativeText = isFolder ? "Replace moves the folder that is there, with everything in it, to the Trash."
      : "Replace moves the file that is there to the Trash. Keep Both gives the one you’re moving a new name."
    alert.addButton(withTitle: "Replace").hasDestructiveAction = true
    alert.addButton(withTitle: "Keep Both")
    alert.addButton(withTitle: "Stop")
    return alert
  }

  static func askClashWithSheet(_ controller: DocumentWindowController, _ name: String, _ folder: String, _ isFolder: Bool, _ answer: @escaping (FileActions.Clash) -> Void) {
    clashAlert(name: name, folder: folder, isFolder: isFolder).beginSheetModal(for: controller.window) { response in
      switch response {
      case .alertFirstButtonReturn: answer(.replace)
      case .alertSecondButtonReturn: answer(.keepBoth)
      default: answer(.stop)
      }
    }
  }

  /// The question as a sheet on the window; `answer` says whether the file may go.
  static func askTrashWithSheet(_ controller: DocumentWindowController, _ name: String, _ isFolder: Bool, _ answer: @escaping (Bool) -> Void) {
    trashAlert(name: name, isFolder: isFolder).beginSheetModal(for: controller.window) { answer($0 == .alertFirstButtonReturn) }
  }

  /// Where Save As puts the text: what the save panel chose, nil when it was cancelled. The tests choose it themselves.
  var chooseSaveLocation: @MainActor () -> URL? = {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "untitled.md"
    panel.allowedContentTypes = [UTType(filenameExtension: "md")].compactMap { $0 }
    return panel.runModal() == .OK ? panel.url : nil
  }
  /// Print and Export as PDF in this window: one at a time, and its panels, which the tests answer themselves.
  let printing = PrintSession()
  /// Export as HTML and the copies as rich text and HTML in this window, and where they go (HTMLExport.swift).
  let html = HTMLSession()
  /// The long work of this window that is not over yet (LongWork.swift).
  var longJobs: [LongJob] = []
  /// Where long work runs, away from the main thread. The tests give their own, to hold it or to see where it runs.
  var workAway: (@escaping @Sendable () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
  /// Shows the panel of long work over the window, and returns what closes it. The tests never show it.
  var showLongWorkPanel: @MainActor (_ words: String, _ window: NSWindow, _ cancel: (@MainActor () -> Void)?) -> (@MainActor () -> Void)
    = LongWorkPanel.show

  // corrections: asked for 750 ms after the last change; a rule ignored is ignored in this window until it closes
  private var correctionsTimer: Timer?
  private var correctionsSequence = 0
  private var allCorrections: [EditorCorrection] = []
  private var ignoredRules = Set<String>()
  private var correctionPopup: CorrectionPopupController?
  private var checking = false
  public var visibleCorrections: [EditorCorrection] { allCorrections.filter { !ignoredRules.contains($0.ruleID) } }
  /// The language this document is checked in; nil when each paragraph is checked in its own. Kept for the file, so
  /// that it opens in it again.
  public private(set) var spellingLanguage: String?
  /// This window's spelling session with the system's checker, closed with the window.
  private let spellTag = NSSpellChecker.uniqueSpellDocumentTag()

  public init(store: SettingsStore) {
    self.store = store
    viewMode = store.settings.viewMode
    vimMode = store.settings.vimMode
    palette = Palette(settings: store.settings, systemIsDark: Self.systemIsDark)
    (scrollView, textView) = MarkdownTextView.scrollable(frame: NSRect(x: 0, y: 0, width: 900, height: 626))
    vimBar = VimBar(for: textView)
    let window = DocumentWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
    self.window = window
    find = FindController(window: window)
    super.init()
    window.beforeClosing = { [weak self] in self?.readTabGroup() }

    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.isReleasedWhenClosed = false
    // a tab of another document window, as the Mac's setting and the Window menu say; never one of the Settings window
    window.tabbingIdentifier = Self.tabbingIdentifier
    window.tabbingMode = .automatic
    // the traffic lights set in from the corner, as Electron's hiddenInset: an empty toolbar is what moves them
    let toolbar = NSToolbar(identifier: "WriteMD")
    toolbar.showsBaselineSeparator = false
    window.toolbar = toolbar
    window.toolbarStyle = .unifiedCompact   // the low title area: the buttons sit in a strip of about 40 points
    window.delegate = self
    buildViews()
    wireEditor()
    applyAppearance()
    applyViewMode()
    applyVim()
    updateTitle()
    updateCounts()
    window.setContentSize(NSSize(width: 900, height: 700))
    window.contentMinSize = NSSize(width: 500, height: 400)
    window.center()

    applySidebar()
    applyWritingModes()
    observers.append(NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: store, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.applyAppearance()
        self?.applySidebar()
        self?.applyWritingModes()
      }
    })
    appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
      DispatchQueue.main.async { self?.applyAppearance() }
    }
  }

  /// What every document window shares, so that any of them can be a tab of another.
  static let tabbingIdentifier = "WriteMD.document"

  static var systemIsDark: Bool {
    NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
  }

  // MARK: views

  private func buildViews() {
    let root = WindowDropView()
    root.editor = textView
    root.wantsLayer = true
    window.contentView = root

    glass.material = .underWindowBackground
    glass.blendingMode = .behindWindow
    glass.state = .active
    // the title area as the system made it, and its corners
    window.layoutIfNeeded()
    let titleArea = root.frame.height - window.contentLayoutRect.maxY
    if titleArea >= 24, titleArea <= 80 { headerHeight = titleArea }
    let corner = Self.cornerRadius(of: window)
    borderView.layer?.cornerRadius = corner
    borderView.layer?.cornerCurve = .continuous
    media.cornerRadius = corner
    previewPane.isHidden = true

    scrollView.automaticallyAdjustsContentInsets = false
    panes.orientation = .horizontal
    panes.distribution = .fillEqually
    panes.spacing = 0
    panes.addArrangedSubview(editorPane)
    panes.addArrangedSubview(previewPane)

    // the find panel over the panes, not in them: the soft edge at their top does not fade it
    tabStrip.isHidden = true   // until the window has a second tab
    tabStrip.canDetach = { [weak self] in !(self?.isFullScreen ?? false) }
    for view in [glass, media, tint, contentTint, headerTint, headerTitle, tabStrip, sidebar, panes, outlineEdge, statusBar, find.panel, borderView] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    for view in [scrollView, vimBar] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      editorPane.addSubview(view)
    }
    preview.translatesAutoresizingMaskIntoConstraints = false
    previewPane.addSubview(preview)
    previewBorder.translatesAutoresizingMaskIntoConstraints = false
    previewPane.addSubview(previewBorder)

    func pin(_ view: NSView, inset: CGFloat = 0) {
      NSLayoutConstraint.activate([
        view.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset),
        view.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
        view.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
        view.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
      ])
    }
    pin(glass); pin(media); pin(tint); pin(borderView)
    // the text goes out softly under the strip at the top, not cut in a line
    panes.wantsLayer = true
    topFade.addSublayer(topFadeBody)
    topFade.addSublayer(topFadeEdge)
    topFadeBody.backgroundColor = NSColor.black.cgColor
    topFadeEdge.colors = [NSColor.black.cgColor, NSColor.clear.cgColor]
    panes.layer?.mask = topFade
    panes.postsFrameChangedNotifications = true
    observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: panes, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.layOutTopFade() }
    })
    vimBarHeight = vimBar.heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      headerTint.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      headerTint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      headerTint.topAnchor.constraint(equalTo: root.topAnchor),
      // down to the panes: over the tab bar too, when it is shown, which then sits on the strip's colour
      headerTint.bottomAnchor.constraint(equalTo: panes.topAnchor),

      // the file's name in the middle of the strip, clear of the three buttons on its left
      headerTitle.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      headerTitle.centerYAnchor.constraint(equalTo: root.topAnchor, constant: headerHeight / 2),
      headerTitle.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -2 * HeaderTitleView.sideClearance),
      tabStripLeadingConstraint,
      tabStrip.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
      tabStrip.topAnchor.constraint(equalTo: root.topAnchor),
      tabStrip.heightAnchor.constraint(equalToConstant: headerHeight),

      statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),

      // the sidebar at the left, as tall as the panes, which start where it ends
      sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      outline.topAnchor.constraint(equalTo: panes.topAnchor),
      outline.bottomAnchor.constraint(equalTo: panes.bottomAnchor),
      outlineWidth,
      outlineEdge.centerXAnchor.constraint(equalTo: outline.trailingAnchor),
      outlineEdge.topAnchor.constraint(equalTo: outline.topAnchor),
      outlineEdge.bottomAnchor.constraint(equalTo: outline.bottomAnchor),
      outlineEdge.widthAnchor.constraint(equalToConstant: OutlineEdgeHandle.width),

      panes.leadingAnchor.constraint(equalTo: outline.trailingAnchor),
      panes.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      // under the strip, and under the tab bar when the window shows one: where the system's title area ends
      panes.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: headerHeight),
      panesUnderTitleArea,
      panesAtStrip,
      panes.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -StatusBarView.height),

      contentTint.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
      contentTint.trailingAnchor.constraint(equalTo: panes.trailingAnchor),
      contentTint.topAnchor.constraint(equalTo: panes.topAnchor),
      contentTint.bottomAnchor.constraint(equalTo: panes.bottomAnchor),

      scrollView.leadingAnchor.constraint(equalTo: editorPane.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: editorPane.trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: editorPane.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: vimBar.topAnchor),
      vimBar.leadingAnchor.constraint(equalTo: editorPane.leadingAnchor),
      vimBar.trailingAnchor.constraint(equalTo: editorPane.trailingAnchor),
      vimBar.bottomAnchor.constraint(equalTo: editorPane.bottomAnchor),

      preview.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor),
      preview.trailingAnchor.constraint(equalTo: previewPane.trailingAnchor),
      preview.topAnchor.constraint(equalTo: previewPane.topAnchor),
      preview.bottomAnchor.constraint(equalTo: previewPane.bottomAnchor),
      previewBorder.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor),
      previewBorder.topAnchor.constraint(equalTo: previewPane.topAnchor),
      previewBorder.bottomAnchor.constraint(equalTo: previewPane.bottomAnchor),
      previewBorder.widthAnchor.constraint(equalToConstant: 1),
    ])
  }

  /// The title area's end, which the tab bar moves down when it is shown.
  private lazy var panesUnderTitleArea: NSLayoutConstraint = {
    guard let guide = window.contentLayoutGuide as? NSLayoutGuide else {
      return panes.topAnchor.constraint(greaterThanOrEqualTo: window.contentView!.topAnchor, constant: headerHeight)
    }
    return panes.topAnchor.constraint(greaterThanOrEqualTo: guide.topAnchor)
  }()
  /// As high as the two above let them, the strip alone when there is no tab bar.
  private lazy var panesAtStrip: NSLayoutConstraint = {
    let constraint = panes.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: headerHeight)
    constraint.priority = .defaultLow
    return constraint
  }()

  /// How far down the panes start: the strip at the top, and the tab bar when one is shown.
  var panesTopForTests: CGFloat {
    window.contentView?.layoutSubtreeIfNeeded()
    guard let root = window.contentView else { return 0 }
    return root.bounds.height - panes.frame.maxY
  }

  private func wireEditor() {
    textView.findHandler = find
    preview.textView.findHandler = find
    preview.textView.editor = textView
    preview.textView.onTaskClick = { [weak self] place in self?.toggleTask(at: place) }
    find.pane = { [weak self] text in
      guard let self else { return nil }
      return text === self.preview.textView ? self.previewPane : self.editorPane
    }
    textView.onEdit = { [weak self] range, inserted in
      guard let self else { return }
      self.outlineTextEdited(range, inserted: (inserted as NSString).length)
      self.suggestionsTextEdited(range, inserted: (inserted as NSString).length)
      // the storage is still being changed when this is called; edits made together (Save As's links) are gone over once
      guard !self.textChangePending else { return }
      self.textChangePending = true
      DispatchQueue.main.async { [weak self] in
        self?.textChangePending = false
        self?.textChanged()
      }
    }
    textView.onModeChange = { [weak self] _ in self?.showVimMode() }
    // pictures pasted and dropped are kept beside the document; Markdown files dropped open in windows of their own
    textView.storePictures = { [weak self] sources, done in
      guard let self else { return false }
      return self.store(sources, then: done)
    }
    textView.openDocuments = { [weak self] urls in
      guard let self else { return }
      self.onOpenFiles?(urls.map(\.path), self)
    }
    textView.onCorrectionClick = { [weak self] correction, point in self?.showCorrectionPopup(correction, at: point) }
    wireSuggestions()
    statusBar.onLanguageClick = { [weak self] place in self?.showLanguageMenu(at: place) }
    observers.append(NotificationCenter.default.addObserver(forName: SpellingEngine.wordsChanged, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.recheck() }
    })
    // a file dragged from the Files view into the text: a link to it, from the document's folder
    textView.linkFiles = { [weak self] urls in
      urls.map { FileActions.link(to: $0, from: self?.path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }) }
    }
    files.keysToText = { [weak self] in self?.keysBackToText() }
    files.tell = { [weak self] message, detail in
      guard let self else { return }
      self.tellPerson(self, message, detail)
    }
    files.askToTrash = { [weak self] name, isFolder, answer in
      guard let self else { return }
      self.askToTrash(self, name, isFolder, answer)
    }
    files.askOnClash = { [weak self] name, folder, isFolder, answer in
      guard let self else { return }
      self.askOnClash(self, name, folder, isFolder, answer)
    }
    sidebar.onSwitch = { [weak self] kind in self?.store.setSidebarView(kind) }
    search.keysToText = { [weak self] in self?.keysBackToText() }
    search.onOpen = { [weak self] result in self?.open(result) }
    outline.onSelect = { [weak self] row in self?.jump(toRow: row) }
    outlineEdge.currentWidth = { [weak self] in self?.outline.frame.width ?? 0 }
    outlineEdge.onDrag = { [weak self] width in self?.dragOutlineEdge(to: width) }
    outlineEdge.onEnd = { [weak self] in self?.endOutlineDrag() }
    observers.append(NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: textView, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.updateCurrentHeading() }
    })
    preview.onRender = { [weak self] in
      self?.readPreviewHeadings()
      self?.updateCurrentHeading()
    }
    vimBar.onSave = { [weak self] in self?.save() }
    vimBar.onChange = { [weak self] in self?.showVimBar() }
    showVimBar()
    // side by side, the two scroll together: each as far down its own length as the other
    for fromEditor in [true, false] {
      let clip = fromEditor ? scrollView.contentView : preview.scrollView.contentView
      clip.postsBoundsChangedNotifications = true
      observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.scrolled(fromEditor: fromEditor) }
      })
    }
  }

  private func scrolled(fromEditor: Bool) {
    // the preview alone: the heading at its top is the one marked
    if !fromEditor, viewMode == .preview { updateCurrentHeading() }
    guard viewMode == .split, !syncingScroll else { return }
    let from = fromEditor ? scrollView : preview.scrollView
    let target = fromEditor ? preview.scrollView : scrollView
    // the editor's room under its text in Typewriter Mode is left out: the preview is at its end where the text ends
    func room(_ scroll: NSScrollView) -> CGFloat {
      (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height - (scroll === scrollView ? textView.typewriterRoom : 0)
    }
    let sourceRoom = room(from), targetRoom = room(target)
    guard sourceRoom > 0, targetRoom > 0 else { return }
    let ratio = min(1, max(0, from.contentView.bounds.origin.y / sourceRoom))
    syncingScroll = true
    target.contentView.scroll(to: NSPoint(x: target.contentView.bounds.origin.x, y: (ratio * targetRoom).rounded()))
    target.reflectScrolledClipView(target.contentView)
    DispatchQueue.main.async { [weak self] in self?.syncingScroll = false }
  }

  private func updatePreview() {
    guard viewMode != .unified else { return }
    preview.show(textView.string, palette: palette, folder: path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
  }

  /// A click on a task's box in the preview: `[ ]` and `[x]` swapped at the place of its brackets, a change of the
  /// text as any other (one step of undo, styled, saved and counted as unsaved), the selection left where it was.
  func toggleTask(at place: Int) {
    let text = textView.string as NSString
    // a place in the text the preview was made of, which a change not yet shown there may have moved
    guard Self.same(preview.renderedMarkdown, text), place + 3 <= text.length else { return }
    let brackets = text.substring(with: NSRange(location: place, length: 3))
    guard ["[ ]", "[x]", "[X]"].contains(brackets) else { return }
    textView.replaceExternally(NSRange(location: place + 1, length: 1), with: brackets == "[ ]" ? "x" : " ")
  }

  /// Vim's line is there only while it has a command being typed or something to say: the Electron app showed vim's
  /// mode in the status bar and nothing else of it until `:` or `/` was pressed.
  private func showVimBar() {
    let needed = vimMode && (vimBar.isPromptOpen || !vimBar.message.isEmpty)
    vimBar.isHidden = !needed
    vimBarHeight.isActive = !needed
  }

  private func layOutTopFade() {
    let bounds = panes.bounds, edge = min(Self.topFadeHeight, bounds.height)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    topFade.frame = bounds
    // the layer's top is at the largest y unless the view counts from the top
    if panes.isFlipped {
      topFadeEdge.frame = NSRect(x: 0, y: 0, width: bounds.width, height: edge)
      topFadeBody.frame = NSRect(x: 0, y: edge, width: bounds.width, height: bounds.height - edge)
      topFadeEdge.startPoint = CGPoint(x: 0.5, y: 1); topFadeEdge.endPoint = CGPoint(x: 0.5, y: 0)
    } else {
      topFadeBody.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - edge)
      topFadeEdge.frame = NSRect(x: 0, y: bounds.height - edge, width: bounds.width, height: edge)
      topFadeEdge.startPoint = CGPoint(x: 0.5, y: 0); topFadeEdge.endPoint = CGPoint(x: 0.5, y: 1)
    }
    CATransaction.commit()
  }
  var vimBarForTests: VimBar { vimBar }
  var borderCornerRadiusForTests: CGFloat { borderView.layer?.cornerRadius ?? 0 }
  /// For the tests: the part of the panes that is shown whole, and the edge above it that fades.
  var topFadeFramesForTests: (body: CGRect, edge: CGRect) { (topFadeBody.frame, topFadeEdge.frame) }

  // MARK: appearance

  public func applyAppearance() {
    let settings = store.settings
    Self.applyAppAppearance(settings.activeProfile.theme)
    let before = palette
    palette = Self.zoomed(Palette(settings: settings, systemIsDark: Self.systemIsDark), store.textZoom)
    if palette != before { closeCorrectionPopup() }
    // a new zoom: the line at the top of the preview stays at the top once it is drawn again, as the editor's does
    // by itself, so the place being read does not move
    let zoomChanged = appliedZoom != nil && appliedZoom != store.textZoom
    let previewAnchor = zoomChanged && !previewPane.isHidden ? Self.topCharacter(of: preview.textView, in: preview.scrollView) : 0
    if zoomChanged { statusBar.showZoom(store.textZoom) }
    appliedZoom = store.textZoom
    let theme = palette.theme
    let regions = theme.backgroundMode == .regions

    glass.isHidden = theme.backdropMode != .glass
    media.show(theme.backgroundMedia, blur: theme.backgroundMediaBlur)
    // one colour over the whole window, or one for each of its three parts
    tint.isHidden = regions
    tint.color = palette.bg
    contentTint.isHidden = !regions
    contentTint.color = palette.bg
    headerTint.isHidden = !regions
    headerTint.color = palette.headerBg
    borderView.isHidden = !theme.windowBorderVisible
    borderView.layer?.borderWidth = theme.windowBorderWidth
    borderView.layer?.borderColor = palette.windowBorder.cgColor
    previewBorder.color = palette.border
    statusBar.apply(palette)
    sidebar.apply(palette)
    find.apply(palette, seeThrough: theme.backdropMode == .glass || theme.backgroundMedia != nil || theme.backgroundOpacity < 0.95)
    headerTitle.apply(palette)
    tabStrip.apply(palette)
    vimBar.useColors(text: palette.text, secondary: palette.textSecondary, separator: palette.border)

    var editor = EditorTheme()
    editor.text = palette.text
    editor.accent = palette.accent
    editor.codeBackground = palette.codeBg
    editor.selection = palette.selection
    editor.heading = palette.theme.headingColor == nil ? nil : palette.heading
    editor.link = palette.theme.linkColor == nil ? nil : palette.link
    editor.mark = palette.chosenMark
    editor.cursor = palette.chosenCursor
    editor.fontFamily = Self.editorFont(theme.fontFamily)
    editor.fontSize = theme.fontSize
    editor.lineHeight = theme.lineHeight
    editor.contentWidth = theme.contentWidth
    textView.theme = editor
    textView.correctionColors = [.spelling: palette.error, .grammar: palette.info, .style: palette.warning]
    textView.blockCursorLetterColor = palette.cursorForeground
    applySuggestionLook()
    scheduleCorrections()
    updatePreview()
    if previewAnchor > 0 {
      // after the preview's drawing, which waits for the next turn of the app
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.syncingScroll = true
        Self.scroll(self.preview.textView, in: self.preview.scrollView, toCharacter: previewAnchor)
        DispatchQueue.main.async { [weak self] in self?.syncingScroll = false }
      }
    }
  }

  /// The palette with its text `percent` as big, and its column with it, so that a line holds as many words: the
  /// padding at the column's sides stays as it is. The status bar, the strip at the top and the find panel do not
  /// take their sizes from it.
  static func zoomed(_ palette: Palette, _ percent: Int) -> Palette {
    guard percent != 100 else { return palette }
    let scale = Double(percent) / 100
    let width = palette.theme.contentWidth
    let text = Double(MarkdownTextView.column(contentWidth: width, available: .greatestFiniteMagnitude).width)
    var zoomed = palette
    zoomed.theme.fontSize = palette.theme.fontSize * scale
    zoomed.theme.contentWidth = text * scale + (width - text)
    zoomed.zoom = CGFloat(scale)
    return zoomed
  }

  nonisolated static func editorFont(_ id: String) -> EditorFontFamily {
    switch id {
    case "system": return .system
    case "avenir": return .avenir
    case "humanist": return .humanist
    case "serif": return .serif
    case "book": return .book
    case "contemporary-serif": return .contemporarySerif
    case "mono": return .mono
    case "typewriter": return .typewriter
    default: return id.hasPrefix("local:") ? .local(String(id.dropFirst(6))) : .system
    }
  }

  /// Light, dark or the system's, for the whole app, as Electron's nativeTheme.themeSource.
  static func applyAppAppearance(_ mode: ThemeMode) {
    switch mode {
    case .system: if NSApp.appearance != nil { NSApp.appearance = nil }
    case .light: if NSApp.appearance?.name != .aqua { NSApp.appearance = NSAppearance(named: .aqua) }
    case .dark: if NSApp.appearance?.name != .darkAqua { NSApp.appearance = NSAppearance(named: .darkAqua) }
    }
  }

  /// A window tall enough to show the whole of it in one picture.
  func setContentHeightForTests(_ height: CGFloat) { window.setContentSize(NSSize(width: window.frame.width, height: height)) }

  // MARK: views and vim

  private func applyViewMode() {
    editorPane.isHidden = viewMode == .preview
    previewPane.isHidden = viewMode == .unified
    previewBorder.isHidden = viewMode != .split   // the line between the two, not an edge of the preview alone
    updatePreview()
    find.paneHidden()
    applySidebar()   // side by side, it needs room for two panes
    updateCurrentHeading()
  }

  /// ⌘/: the editor beside the preview, or alone.
  public func toggleSplitView() { setViewMode(viewMode == .split ? .unified : .split) }
  /// ⌥⌘P: the preview alone, or the editor alone.
  public func togglePreview() { setViewMode(viewMode == .preview ? .unified : .preview) }

  private func setViewMode(_ mode: ViewMode) {
    show(viewMode: mode)
    try? store.mutate(.viewMode(mode))
    window.makeFirstResponder(shownText)
  }

  /// What the Settings window chose for every window; saving it is the Settings window's.
  func show(viewMode mode: ViewMode) {
    guard mode != viewMode else { return }
    viewMode = mode
    applyViewMode()
    // the keys are not left with a text that is hidden now: Find, Copy and the arrows act on the one that is shown
    if window.firstResponder === textView || window.firstResponder === preview.textView,
       (window.firstResponder as? NSView)?.isHiddenOrHasHiddenAncestor == true {
      window.makeFirstResponder(shownText)
    }
  }

  /// The text that has the keys when the window comes to the front: the editor, or the preview when it is alone.
  private var shownText: NSTextView { viewMode == .preview ? preview.textView : textView }
  /// The same, for a panel over this window that gives the keys back when it closes.
  var textToReturnTo: NSTextView { shownText }

  public func toggleVim() {
    setVim(!vimMode)
    try? store.mutate(.vimMode(vimMode))
  }

  /// Vim on or off in this window, without saving it.
  func setVim(_ on: Bool) {
    guard on != vimMode else { return }
    vimMode = on
    applyVim()
  }

  private func applyVim() {
    if vimMode, !textView.hasVim { textView.attachVim() }
    if !vimMode, textView.hasVim { textView.detachVim() }
    showVimMode()
    showVimBar()
  }

  private func showVimMode() {
    guard vimMode else { statusBar.vim = nil; return }
    // the Electron app knew three: replace counted as insert, and each kind of visual as visual
    statusBar.vim = textView.isInserting ? .insert : textView.mode.isVisual ? .visual : .normal
  }

  /// Focus Mode and Typewriter Mode as the settings ask: the editor's alone, never the preview's.
  func applyWritingModes() {
    if textView.focusMode != store.focusMode { textView.focusMode = store.focusMode }
    if textView.typewriterMode != store.typewriterMode { textView.typewriterMode = store.typewriterMode }
  }

  // MARK: the sidebar

  /// The room the text keeps beside the sidebar: one pane's, or two side by side.
  private var outlineTextRoom: CGFloat { Self.minimumTextWidth * (viewMode == .split ? 2 : 1) }

  /// The sidebar as the settings ask: shown or not, on which view, and how wide, in a window wide enough for it
  /// beside the text. The outline is read when it comes on screen; the Files view watches its folder while it is on.
  func applySidebar() {
    let width = draggedOutlineWidth ?? CGFloat(store.outlineWidth)
    let room = window.contentView?.bounds.width ?? window.frame.width
    let visible = store.outlineShown && room >= width + outlineTextRoom
    let wasOutline = isOutlineVisible
    isSidebarVisible = visible
    isOutlineVisible = visible && store.sidebarView == .outline
    isFilesVisible = visible && store.sidebarView == .files
    // the search's field had the keys: they go back to the text when it goes
    let searchHadKeys = search.hasKeys
    isSearchVisible = visible && store.sidebarView == .search
    sidebar.show(store.sidebarView, visible: visible)
    if searchHadKeys, !isSearchVisible { keysBackToText() }
    outlineEdge.isHidden = !visible
    let constant = visible ? width : 0
    if outlineWidth.constant != constant { outlineWidth.constant = constant }
    if isOutlineVisible, !wasOutline {
      readPreviewHeadings()
      readOutline()
    }
    if !isOutlineVisible { outlineTimer?.invalidate() }
  }

  /// File > Open Folder…: the Files view shows `url` whatever the document in the window, and the window remembers it
  /// for the next launch.
  func open(folder url: URL) {
    setFolder(url)
    onPlaceChange?(self)
  }

  private func setFolder(_ url: URL) {
    folder = url
    files.show(folder: url, reread: true)
    search.show(folder: files.folder)
  }

  /// The Files view after what the window shows changed: the document marked in the tree, and the tree following the
  /// document's folder unless one was opened for the window.
  func filesFollowDocument() {
    files.setCurrentPath(path)
    if folder == nil {
      files.show(folder: path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
    }
    search.show(folder: files.folder)
  }

  /// ⇧⌘F: the search's field has the keys, its text selected.
  func focusSearch() {
    applySidebar()
    guard isSearchVisible else { return }
    window.contentView?.layoutSubtreeIfNeeded()
    search.focus()
  }

  /// Whether the search's field has the keys.
  var searchHasKeys: Bool { isSearchVisible && search.hasKeys }

  /// A result of the search chosen: its file opens as a click in the Files view opens it (a tab of this window, or the
  /// window that shows it already), with the match selected and the find panel carrying the search. A window whose own
  /// search is empty (a tab made for the file) is given this search, on this folder, so that its sidebar goes on
  /// showing the same results.
  private func open(_ result: SearchResult) {
    guard let path = result.group?.path, let target = files.openFile?(path, false) else { return }
    if target !== self, target.search.query.isEmpty {
      if let searched = search.folder, target.files.folder?.standardizedFileURL != searched.standardizedFileURL {
        target.open(folder: searched)
      }
      target.search.adopt(search)
    }
    target.showMatch(of: search, at: result.hit.range)
  }

  /// The match of `search` at `range`, or the next one when the text has changed since: selected, scrolled into sight,
  /// and current in the find panel, which opens with the same search.
  func showMatch(of search: FolderSearchView, at range: NSRange) {
    // the match is in the Markdown: a window showing the preview alone shows the editor for it
    if viewMode == .preview { show(viewMode: .unified) }
    let length = textView.textStorage?.length ?? 0
    window.contentView?.layoutSubtreeIfNeeded()
    find.showMatch(of: search.query, matchCase: search.matchCase, usesRegex: search.usesRegex,
                   at: NSRange(location: min(range.location, length), length: 0), in: textView)
  }

  /// The file at `path` as it is now under a name that begins as `old` did: the file itself, a file in a folder that
  /// was renamed to `new`, or nil when it is neither. Names are compared with links followed, as /var and /private/var.
  private func moved(_ path: String, from old: String, to new: String) -> String? {
    let real = DocumentPictures.real(URL(fileURLWithPath: path)), realOld = DocumentPictures.real(URL(fileURLWithPath: old))
    if WriteMDApp.same(path, old) { return new }
    guard real.hasPrefix(realOld + "/") else { return nil }
    return new + real.dropFirst(realOld.count)
  }

  /// A file, or a folder, was renamed on disk from `old` to `new` (in the Files view, or by another program): this
  /// window goes on showing its file under its new place, and the folder opened in it is followed too. With
  /// `pictures`, the file's pictures folder was renamed with it, and the links in the text that led into it lead into
  /// the new one.
  func fileRenamed(from old: String, to new: String, pictures: Bool) {
    if let folder, let moved = moved(folder.path, from: old, to: new) {
      setFolder(URL(fileURLWithPath: moved))
    }
    guard let path, let moved = moved(path, from: old, to: new) else { return }
    self.path = moved
    name = (moved as NSString).lastPathComponent
    historyPlaceChanged()
    if let spellingLanguage { store.setSpellingLanguage(spellingLanguage, for: moved) }
    store.renameRecentFile(from: old, to: new)
    if pictures {
      let text = DocumentPictures.renamedPictures(fromDocument: old, toDocument: new, in: textView.string)
      if text != textView.string { replaceText(with: text) }
    }
    updateTitle()
    updatePreview()
    onPlaceChange?(self)
    filesFollowDocument()
  }

  /// The file this window shows, or the folder it is in, went to the Trash (the Files view): the window keeps its
  /// text, unsaved, as an untitled text under the file's name, and says so. Its draft is written at once, so that a
  /// crash does not lose it. The tree stays on the file's folder.
  func fileTrashed(_ trashed: String, wasFolder: Bool) {
    // the file itself, or a file in the folder that went: told alike by whether it is under the path
    guard let old = path, moved(old, from: trashed, to: "") != nil else { return }
    if !wasFolder, folder == nil { folder = URL(fileURLWithPath: old).deletingLastPathComponent() }
    self.path = nil
    draftID = UUID().uuidString.lowercased()
    draftKept = false
    savedContent = ""
    keepDraft()
    historyPlaceChanged()
    updateTitle()
    filesFollowDocument()
    onPlaceChange?(self)
    let what = wasFolder ? "\(name) is in a folder that was moved to the Trash." : "\(name) was moved to the Trash."
    tellPerson(self, what, "Its text stays in this window, unsaved.")
  }

  /// The keys go back to the text shown, as after a click in the outline.
  private func keysBackToText() { window.makeFirstResponder(shownText) }

  /// After a change to the text: the headings are read again once the typing stops, not after each key.
  private func scheduleOutline() {
    guard isOutlineVisible else { return }
    outlineTimer?.invalidate()
    outlineTimer = Timer.scheduledTimer(withTimeInterval: Self.outlineDelay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.readOutline() }
    }
  }

  /// Whether the text changed since the headings were last read: their reading is waiting for the typing to stop.
  private var outlineIsStale: Bool { outlineTimer?.isValid == true }

  /// The headings read now from the editor's lines, and the one the caret is in marked.
  func readOutline() {
    outlineTimer?.invalidate()
    guard isOutlineVisible else { return }
    let text = (textView.textStorage?.string ?? textView.string) as NSString
    outline.show(Outline.headings(in: text, lines: textView.lines))
    updateCurrentHeading()
  }

  /// A change to the characters, as it is made: the places of the headings after it move with the text, so that the
  /// caret's heading stays right until they are read again.
  private func outlineTextEdited(_ range: NSRange, inserted: Int) {
    guard isOutlineVisible else { return }
    outline.movePlaces(from: range.location, removed: range.length, inserted: inserted)
  }

  /// The heading the caret is in: the last one at or above it. In the preview alone, the one at the top of what it
  /// shows.
  private func updateCurrentHeading() {
    guard isOutlineVisible else { return }
    if viewMode == .preview {
      outline.setCurrent(previewHeadingLine().flatMap { Outline.item(atLine: $0, in: outline.items) })
    } else {
      outline.setCurrent(Outline.item(at: textView.selectedRange().location, in: outline.items))
    }
  }

  /// The preview's headings, each with the line of the Markdown text it starts on and its place in the preview, in
  /// their order: read once after each rendering (pictures that arrive render it again), not as it is scrolled.
  private var previewHeadings: [(line: Int, location: Int)] = []

  private func readPreviewHeadings() {
    guard isOutlineVisible, let storage = preview.textView.textStorage else { previewHeadings = []; return }
    var found: [(line: Int, location: Int)] = []
    storage.enumerateAttribute(.previewHeading, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
      if let line = value as? NSNumber { found.append((line.intValue, range.location)) }
    }
    previewHeadings = found
  }

  /// The line, in the Markdown text, of the last heading the preview shows at or above its top.
  private func previewHeadingLine() -> Int? {
    guard !previewHeadings.isEmpty, preview.textView.textStorage?.length ?? 0 > 0 else { return nil }
    // the first line read whole: the one under the soft edge at the top, where a click on a heading puts it
    let top = Self.topCharacter(of: preview.textView, in: preview.scrollView, below: Self.topFadeHeight)
    var low = 0, high = previewHeadings.count
    while low < high {
      let mid = (low + high) / 2
      if previewHeadings[mid].location <= top { low = mid + 1 } else { high = mid }
    }
    return low > 0 ? previewHeadings[low - 1].line : nil
  }

  /// Where the preview shows the heading on `line` of the Markdown text. A heading the preview reads otherwise than
  /// the editor (`- Foo` over `---` is a list and a rule to it) is not there: the next heading it has is taken, or the
  /// last when there is none after it.
  private func previewPlace(ofLine line: Int) -> Int? {
    guard !previewHeadings.isEmpty else { return nil }
    var low = 0, high = previewHeadings.count
    while low < high {
      let mid = (low + high) / 2
      if previewHeadings[mid].line < line { low = mid + 1 } else { high = mid }
    }
    return previewHeadings[min(low, previewHeadings.count - 1)].location
  }

  /// A click on the heading in `row`. When the text changed since the headings were read, they are read now, and the
  /// heading clicked is found again among them by its title and level, the nearest to its row.
  func jump(toRow row: Int) {
    guard row >= 0, row < outline.items.count else { return }
    var index = row
    if outlineIsStale {
      let seen = outline.items[row]
      readOutline()
      guard let found = Outline.index(of: seen, near: row, in: outline.items) else { return }
      index = found
    }
    jump(to: outline.items[index])
  }

  /// The caret at the start of the heading's title, the heading near the top of the text shown, and the keys back with
  /// that text. In Typewriter Mode the heading's line goes to the middle of the pane instead, as it does for every move
  /// of the caret, so that the next key does not move the text again. Side by side, the preview follows the editor as
  /// it does when scrolled.
  func jump(to item: OutlineItem) {
    let text = textView.string as NSString
    textView.setSelectedRange(NSRange(location: Self.caretPlace(item.titleStart, in: text), length: 0))
    window.contentView?.layoutSubtreeIfNeeded()
    if viewMode == .preview {
      if !Self.same(preview.renderedMarkdown, text) { preview.renderNow() }
      if let place = previewPlace(ofLine: item.line) {
        Self.scroll(preview.textView, in: preview.scrollView, toCharacter: place, margin: Self.topFadeHeight)
      }
    } else if textView.typewriterMode {
      textView.centerCaretLine()
    } else {
      Self.scroll(textView, in: scrollView, toCharacter: Self.caretPlace(item.location, in: text), margin: Self.topFadeHeight)
    }
    window.makeFirstResponder(shownText)
    if viewMode == .preview { updateCurrentHeading() } else if let row = outline.items.firstIndex(of: item) { outline.setCurrent(row) }
  }

  /// `location` in `text`, at most its length, moved back to the start of the character it is inside: never between
  /// a CR and its LF, nor inside an emoji's two halves.
  static func caretPlace(_ location: Int, in text: NSString) -> Int {
    let place = max(0, min(location, text.length))
    guard place > 0, place < text.length else { return place }
    // the system's characters keep an emoji whole, but not a CR and its LF
    if text.character(at: place) == 0x0A, text.character(at: place - 1) == 0x0D { return place - 1 }
    return text.rangeOfComposedCharacterSequence(at: place).location
  }

  /// The sidebar's edge dragged: this window follows the pointer, between the narrowest and widest the sidebar is.
  /// In a narrow window it goes no further than leaves the text its room, so that it does not step aside under the
  /// pointer.
  private func dragOutlineEdge(to width: CGFloat) {
    let range = SettingsStore.outlineWidthRange
    let room = (window.contentView?.bounds.width ?? window.frame.width) - outlineTextRoom
    draggedOutlineWidth = min(range.upperBound, max(range.lowerBound, room), max(range.lowerBound, width.rounded()))
    applySidebar()
  }

  /// Let go: the width is kept, and every window takes it. A window too narrow for it puts its outline aside until it
  /// is widened.
  private func endOutlineDrag() {
    guard let width = draggedOutlineWidth else { return }
    draggedOutlineWidth = nil
    store.setOutlineWidth(Double(width))
    applySidebar()
  }

  // MARK: corrections

  private var lastCheckedText: NSString?
  private var lastCheckedEnabled: Bool?
  private var lastCheckedLanguage: String??

  /// After a change to the text, or to whether corrections are on.
  private func scheduleCorrections() {
    let enabled = store.settings.correctionsEnabled
    let text = textView.string
    guard !Self.same(text, lastCheckedText) || enabled != lastCheckedEnabled || lastCheckedLanguage != .some(spellingLanguage) else { showCorrections(); return }
    lastCheckedText = NSString(string: text)
    lastCheckedEnabled = enabled
    lastCheckedLanguage = .some(spellingLanguage)
    correctionsTimer?.invalidate()
    guard enabled, !text.allSatisfy(\.isWhitespace) else {
      correctionsSequence += 1
      allCorrections = []
      checking = false
      showCorrections()
      return
    }
    correctionsTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkNow() }
    }
  }

  private func checkNow() {
    correctionsSequence += 1
    let sequence = correctionsSequence
    let text = NSString(string: textView.textStorage?.string ?? textView.string)
    checking = true
    showCorrections()
    SpellingEngine.shared.check(text as String, language: spellingLanguage, tag: spellTag) { [weak self] found in
      guard let self, sequence == self.correctionsSequence else { return }
      // what was typed while the check ran has moved the places; the next check, already waiting, puts them right
      let unchanged = Self.same(self.textView.textStorage?.string ?? self.textView.string, text)
      self.allCorrections = unchanged ? found.filter { self.textView.isSpellChecked($0.range) } : []
      self.checking = false
      self.showCorrections()
    }
  }

  /// The whole text checked again at once: after the language was changed, or a word learned.
  private func recheck() {
    lastCheckedText = nil
    correctionsTimer?.invalidate()
    let enabled = store.settings.correctionsEnabled
    let text = textView.string
    guard enabled, !text.allSatisfy(\.isWhitespace) else { scheduleCorrections(); return }
    lastCheckedText = NSString(string: text)
    lastCheckedEnabled = enabled
    lastCheckedLanguage = .some(spellingLanguage)
    checkNow()
  }

  /// Before the window loads another text: what was found in the text it had is let go, and a check of that text still
  /// running is not taken when it ends. Its marks are at that text's places, so nothing may show them again, not even
  /// a profile switched before the new text is checked.
  private func dropCorrections() {
    correctionsTimer?.invalidate()
    correctionsSequence += 1
    allCorrections = []
    checking = false
    lastCheckedText = nil
    closeCorrectionPopup()
    textView.corrections = []
    // nor its count: the new text is to be checked
    statusBar.correctionsStatus = store.settings.correctionsEnabled ? .checking : nil
  }

  /// nil: each paragraph in its own language. Remembered for the file, when the text has one.
  public func setSpellingLanguage(_ language: String?) {
    spellingLanguage = language
    if let path { store.setSpellingLanguage(language, for: path) }
    statusBar.languageName = language.map(SpellingEngine.name(of:)) ?? "Auto"
    recheck()
  }

  /// The menu of languages, over the language's name in the status bar: Automatic, then the Mac's spelling languages.
  private func showLanguageMenu(at place: NSRect) {
    let menu = NSMenu()
    func item(_ title: String, _ language: String?) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: #selector(languageChosen(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = language
      item.state = language == spellingLanguage ? .on : .off
      return item
    }
    menu.addItem(item("Automatic", nil))
    menu.addItem(.separator())
    for language in SpellingEngine.languages { menu.addItem(item(SpellingEngine.name(of: language), language)) }
    guard let root = window.contentView else { return }
    let chosen = menu.items.first { $0.state == .on }
    menu.popUp(positioning: chosen, at: root.convert(NSPoint(x: place.minX, y: place.minY), from: nil), in: root)
  }

  @objc private func languageChosen(_ sender: NSMenuItem) {
    setSpellingLanguage(sender.representedObject as? String)
  }

  private func showCorrections() {
    let enabled = store.settings.correctionsEnabled
    let visible = enabled ? visibleCorrections : []
    if textView.corrections != visible { textView.corrections = visible }
    statusBar.correctionsStatus = !enabled ? nil : checking ? .checking : visible.isEmpty ? .clean : .issues(visible.count)
  }

  private func showCorrectionPopup(_ correction: EditorCorrection, at point: NSPoint) {
    closeCorrectionPopup()
    guard let root = window.contentView else { return }
    var look = EditorTheme()
    look.fontFamily = Self.editorFont(palette.theme.fontFamily)
    let text = textView.string as NSString
    let word = NSMaxRange(correction.range) <= text.length ? text.substring(with: correction.range) : ""
    correctionPopup = CorrectionPopupController(
      correction: correction, word: word, at: point, root: root, window: window, palette: palette,
      textFont: look.font(size: 14, weight: .regular, italic: false, monospace: false),
      onApply: { [weak self] suggestion in
        guard let self else { return }
        self.closeCorrectionPopup()
        self.allCorrections = self.textView.corrections   // where they are now, after what was typed since
        self.textView.apply(correction, suggestion: suggestion)
      },
      onIgnore: { [weak self] in
        self?.ignoredRules.insert(correction.ruleID)
        self?.closeCorrectionPopup()
        self?.showCorrections()
      },
      onLearn: { [weak self] in
        guard let self else { return }
        self.closeCorrectionPopup()
        // the word where the mark is now, after what was typed since
        let now = self.textView.corrections.first { $0.id == correction.id }?.range ?? correction.range
        let text = self.textView.string as NSString
        guard NSMaxRange(now) <= text.length else { return }
        SpellingEngine.shared.learn(text.substring(with: now))
      },
      onClose: { [weak self] in self?.closeCorrectionPopup() })
  }

  private func closeCorrectionPopup() {
    correctionPopup?.close()
    correctionPopup = nil
  }

  // MARK: the document

  /// A text change is waiting to be gone over on the main queue's next turn.
  private var textChangePending = false

  private func textChanged() {
    updateTitle()
    updateCounts()
    scheduleCorrections()
    updatePreview()
    scheduleOutline()
    onTextChange?(self)
    // a text with a file is saved a second after the typing stops; one without is kept as a draft then
    autosave?.invalidate()
    if path == nil {
      autosave = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated { self?.keepDraft() }
      }
      return
    }
    guard isDirty else { return }
    autosave = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { _ = self?.writeToPath() }
    }
  }

  /// Where the pictures pasted and dropped into this text are kept.
  var pictures: DocumentPictures { DocumentPictures(documentPath: path, draftFolder: drafts.pictures(draftID)) }

  /// Pictures pasted or dropped, written away from the main thread; `done` is handed the Markdown of those written. The
  /// person is told of any that could not be. False, and told, when none could even be read.
  private func store(_ sources: [PictureSource], then done: @escaping @MainActor ([String]) -> Void) -> Bool {
    let pictures = self.pictures
    let (jobs, unreadable) = pictures.jobs(for: sources)
    guard !jobs.isEmpty else {
      tellPicturesNotKept(unreadable, problem: nil)
      return false
    }
    writesInProgress += 1
    Task { @MainActor [weak self] in
      let results = await DocumentPictures.writer.perform(jobs, for: pictures)
      var links: [String] = [], failed = unreadable, problem: Error?
      for result in results {
        switch result {
        case .success(let link): links.append(link)
        case .failure(let error):
          failed += 1
          problem = problem ?? error
        }
      }
      if failed > 0 { self?.tellPicturesNotKept(failed, problem: problem) }
      done(links)
      self?.writeEnded()
    }
    return true
  }

  /// Pictures being written for this window now, their links not yet put in (or let go, when the window has shown
  /// another file since).
  private var writesInProgress = 0
  var isWritingPictures: Bool { writesInProgress > 0 }
  private var waitingForWrites: [@MainActor () -> Void] = []

  /// `then` once no picture is being written for this window: at once when none is. Saving, closing and quitting wait
  /// so, and save the text with the links of the pictures in it.
  func whenPicturesWritten(_ then: @escaping @MainActor () -> Void) {
    guard isWritingPictures else { then(); return }
    waitingForWrites.append(then)
  }

  private func writeEnded() {
    writesInProgress -= 1
    guard writesInProgress == 0 else { return }
    let waiting = waitingForWrites
    waitingForWrites = []
    waiting.forEach { $0() }
  }

  private func tellPicturesNotKept(_ count: Int, problem: Error?) {
    tellPerson(self, count == 1 ? "1 picture could not be kept with the document." : "\(count) pictures could not be kept with the document.",
               problem?.localizedDescription ?? "Its contents could not be read.")
  }

  /// The draft's pictures to the Trash, unless a text still names them: another window's, or with `countingOwnText`
  /// this one's (a file saved while a picture could not be copied beside it).
  private func trashDraftPictures(countingOwnText: Bool) {
    let folder = drafts.pictures(draftID)
    // never one a picture is being written into, nor one a saved file names
    guard FileManager.default.fileExists(atPath: folder.path), !isWritingPictures, !Drafts.isKept(folder) else { return }
    var texts = textsOfOtherWindows?() ?? []
    if countingOwnText { texts.append(textView.string) }
    guard !texts.contains(where: { DocumentPictures.names(folder, in: $0) }) else { return }
    Drafts.moveToTrash(folder)
  }

  /// An untitled text is written to its draft; an empty one has none.
  func keepDraft() {
    autosave?.invalidate()
    guard path == nil else { return }
    // an emptied text keeps its pictures still: an undo can bring their links back
    guard isDirty else { forgetDraft(pictures: false); return }
    drafts.write(textView.string, id: draftID)
    if !draftKept {
      draftKept = true
      onPlaceChange?(self)
    }
  }

  /// The draft goes, and with `pictures` the pictures kept beside it go to the Trash, unless another window uses them.
  private func forgetDraft(pictures: Bool = true) {
    if path == nil { autosave?.invalidate() }
    drafts.remove(id: draftID)
    if pictures { trashDraftPictures(countingOwnText: false) }
    // a draft let go takes its history with it; one saved to a file has carried it there already
    if pictures, path == nil { historyStore.forget(.draft(draftID)) }
    draftKept = false
  }

  /// An untitled text the app had when it last ran, shown again as it was then: untitled, and not saved.
  func showDraft(id: String, text: String) {
    draftID = id
    draftKept = true
    dropCorrections()
    textView.load(text)
    if vimMode { showVimMode() }
    updateTitle()
    updateCounts()
    scheduleCorrections()
    updatePreview()
    readOutline()
    filesFollowDocument()
    historyPlaceChanged()
  }

  private func updateCounts() {
    statusBar.wordCount = StatusBarView.wordCount(of: textView.textStorage?.string ?? textView.string, from: textView.frontMatterEnd)
  }

  private func updateTitle() {
    let dirty = isDirty
    window.title = (dirty ? "● " : "") + name + " — Write.md"
    window.isDocumentEdited = false   // the Electron app's close button never showed a dot
    // the tab, when the window is one, says the file's name, with the dot while it has unsaved changes: in the system's
    // own lists of tabs (Show All Tabs), and in the strip, which the app is told of when it changes
    let tabTitle = (dirty ? "● " : "") + name
    if window.tab.title != tabTitle { window.tab.title = tabTitle }
    let info = TabInfo(name: name, path: path, isEdited: dirty)
    if info != tabInfo {
      tabInfo = info
      onTabsChange?(self)
    }
    headerTitle.name = name
    headerTitle.isEdited = dirty
  }

  private func show(path: String, content: String) {
    // what an export or a copy of the text before hands back is not this document's
    cancelLongWork()
    if self.path != nil, isDirty { writeToPath() }
    autosave?.invalidate()
    self.path = path
    name = (path as NSString).lastPathComponent
    savedContent = NSString(string: content)
    spellingLanguage = store.spellingLanguage(for: path)
    statusBar.languageName = spellingLanguage.map(SpellingEngine.name(of:)) ?? "Auto"
    dropCorrections()
    dropSuggestions()
    textView.load(content)   // no undo back past a file's opening
    if vimMode { showVimMode() }
    updateTitle()
    updateCounts()
    scheduleCorrections()
    updatePreview()
    readOutline()
    historyPlaceChanged()
    onPlaceChange?(self)
    filesFollowDocument()
  }

  /// ⌘O: the file chosen, nil when the panel was cancelled. The app opens it (WriteMDApp.open(path:from:)).
  static func chooseFileToOpen() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = ["md", "markdown", "txt", "mdx"].compactMap { UTType(filenameExtension: $0) }
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    return url.path
  }

  /// The file in this window, in place of its text; a file's changes are written first. Returns false, and changes
  /// nothing, when the file cannot be read.
  /// `remember` false: the file is not put first among the recent files, as when a window is put back, so that the
  /// other windows are not told of a change.
  @discardableResult
  public func open(path: String, remember: Bool = true) -> Bool {
    guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
    open(path: path, text: content, remember: remember)
    return true
  }

  /// The file in this window, its text already read.
  func open(path: String, text content: String, remember: Bool = true) {
    // an emptied untitled text taking the file: nothing names its draft's pictures any more
    if isEmptyUntitled { trashDraftPictures(countingOwnText: false) }
    if remember { store.addRecentFile(path: path) }
    show(path: path, content: content)
  }

  /// ⌘S: to the file, or to one asked for when the text has none yet.
  public func save() {
    whenPicturesWritten { [weak self] in
      guard let self else { return }
      guard self.path != nil else { self.saveAs(); return }
      self.writeToPath()
    }
  }

  /// Returns false when the file could not be written; the text then stays as it is, with its changes.
  @discardableResult
  private func writeToPath() -> Bool {
    autosave?.invalidate()
    guard let path else { return false }
    let content = textView.string
    guard (try? content.write(toFile: path, atomically: false, encoding: .utf8)) != nil else { return false }
    drafts.keepPictures(namedIn: content)
    savedContent = NSString(string: content)
    updateTitle()
    return true
  }

  /// ⇧⌘S. Returns true when it was saved at once; false when nothing was saved (the panel was cancelled, or the file
  /// could not be written) or when its pictures are being copied first. `done` is told, once, whether it was saved.
  @discardableResult
  public func saveAs(done: @escaping @MainActor (Bool) -> Void = { _ in }) -> Bool {
    // a picture still being written: its link is put in first, then the save, which makes it relative
    guard !isWritingPictures else {
      whenPicturesWritten { [weak self] in _ = self?.saveAs(done: done) }
      return false
    }
    guard let url = chooseSaveLocation() else { done(false); return false }
    // an untitled text's pictures are copied beside the file, and a file's own go along to its new folder; the names
    // of those copied are made relative to it
    let carry: (@Sendable (String, [String: String?]) -> DocumentPictures.Carried)?
    let drafts = drafts.folder
    if path == nil, DocumentPictures.names(drafts, in: textView.string) {
      carry = { DocumentPictures.copyDraftPictures(from: drafts, toDocument: url.path, in: $0, known: $1) }
    } else if path == nil {
      // a text that names no draft picture has none to copy, and is saved at once
      carry = nil
    } else if let old = path, !WriteMDApp.same(old, url.path) {
      carry = { DocumentPictures.carryPictures(fromDocument: old, toDocument: url.path, in: $0, known: $1) }
    } else {
      carry = nil
    }
    guard let carry else {
      let saved = finishSaveAs(to: url, DocumentPictures.Carried(text: textView.string))
      done(saved)
      return saved
    }
    // The pictures are copied, and the links read, away from the main thread, from the text as it is now. The window
    // counts as saved only once that is over and the file is written; closing it, or quitting, waits for it, as it
    // waits for a picture being written.
    let text = textView.string
    writesInProgress += 1
    let job = startJob("Saving “\(url.lastPathComponent)”…", onCancel: nil)
    away(job, text, { carry($0, [:]) }, then: { [weak self] first in
      guard let self else { return }
      self.finishJob(job)
      var carried = first
      // what was typed meanwhile is saved too, its links made right with the pictures copied already
      if !Self.same(text, NSString(string: self.textView.string)) {
        let again = carry(self.textView.string, first.copied)
        carried.text = again.text
        carried.edits = again.edits
        carried.failed += again.failed
        carried.problem = carried.problem ?? again.problem
      }
      let saved = self.finishSaveAs(to: url, carried)
      self.writeEnded()
      done(saved)
    })
    return false
  }

  /// Save As's end: the text, its pictures' names made right, written to `url`, which the window is then the file of.
  private func finishSaveAs(to url: URL, _ carried: DocumentPictures.Carried) -> Bool {
    let content = carried.text
    guard (try? content.write(to: url, atomically: false, encoding: .utf8)) != nil else { return false }
    drafts.keepPictures(namedIn: content)
    if !Self.same(content, NSString(string: textView.string)) {
      // the links written again, each where it is, when they were read from the text as it is: a long text is not set
      // again for them
      if !carried.edits.isEmpty, (textView.string as NSString).length + carried.edits.reduce(0, { $0 + ($1.text as NSString).length - $1.range.length }) == (content as NSString).length {
        replaceLinks(carried.edits)
      } else {
        replaceText(with: content)
      }
    }
    store.addRecentFile(path: url.path)
    if let spellingLanguage { store.setSpellingLanguage(spellingLanguage, for: url.path) }
    // the draft's pictures stay until the window closes: an undo of the new names still shows them
    forgetDraft(pictures: false)
    if carried.failed > 0 {
      tellPerson(self, carried.failed == 1 ? "1 picture could not be copied next to the document; it stays where it was."
                   : "\(carried.failed) pictures could not be copied next to the document; they stay where they were.",
                 carried.problem?.localizedDescription ?? "")
    }
    autosave?.invalidate()
    // the history goes along: an untitled text's from its draft, a file's copied to the new one, which the old keeps too
    let wasFile = path != nil
    if let from = history.place { historyStore.move(from: from, to: AgentHistory.place(path: url.path, draftID: draftID), keepingOld: wasFile) }
    path = url.path
    name = url.lastPathComponent
    historyPlaceChanged()
    savedContent = NSString(string: content)
    updateTitle()
    updatePreview()   // its pictures' paths are read from the new folder
    onPlaceChange?(self)
    filesFollowDocument()
    return true
  }

  /// The links `edits` names written again, as one step of undo, the caret kept by the letters it was by.
  private func replaceLinks(_ edits: [(range: NSRange, text: String)]) {
    let caret = textView.selectedRange()
    let before = edits.filter { NSMaxRange($0.range) <= caret.location }.reduce(0) { $0 + ($1.text as NSString).length - $1.range.length }
    textView.replaceExternally(edits)
    textView.setSelectedRange(NSRange(location: caret.location + before, length: caret.length))
  }

  /// The text made `new` as one step of undo: only the part between what the two begin and end with is replaced, and
  /// the caret stays by the letters it was by.
  private func replaceText(with new: String) {
    let old = textView.string as NSString, other = new as NSString
    var start = 0
    while start < old.length, start < other.length, old.character(at: start) == other.character(at: start) { start += 1 }
    var end = 0
    while end < old.length - start, end < other.length - start,
          old.character(at: old.length - 1 - end) == other.character(at: other.length - 1 - end) { end += 1 }
    let changed = NSRange(location: start, length: old.length - start - end)
    let caret = textView.selectedRange()
    textView.replaceExternally(changed, with: other.substring(with: NSRange(location: start, length: other.length - start - end)))
    if caret.location >= NSMaxRange(changed) {
      textView.setSelectedRange(NSRange(location: caret.location + other.length - old.length, length: caret.length))
    }
  }

  /// The standard question about the changes in `controller`'s text, with Save…, Don't Save and Cancel.
  static func saveAlert(for controller: DocumentWindowController, couldNotWrite: Bool) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "Do you want to save the changes you made to \(controller.path == nil ? "Untitled" : controller.name)?"
    alert.informativeText = (couldNotWrite ? "They could not be written to the file. " : "") + "Your changes will be lost if you don't save them."
    alert.addButton(withTitle: "Save…")
    let dontSave = alert.addButton(withTitle: "Don't Save")
    dontSave.keyEquivalent = "d"
    dontSave.keyEquivalentModifierMask = [.command]
    alert.addButton(withTitle: "Cancel")   // a button called Cancel is pressed by Escape too
    return alert
  }

  /// The question as a sheet on the window, which is brought to the front for it.
  static func askWithSheet(_ controller: DocumentWindowController, couldNotWrite: Bool, answer: @escaping (SaveAnswer) -> Void) {
    let alert = saveAlert(for: controller, couldNotWrite: couldNotWrite)
    // a quit from the Dock can come while the app is hidden or behind another
    if NSApp.isHidden { NSApp.unhide(nil) }
    NSApp.activate()
    let window = controller.window
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    alert.beginSheetModal(for: window) { response in
      let answered: SaveAnswer = response == .alertFirstButtonReturn ? .save : response == .alertSecondButtonReturn ? .dontSave : .cancel
      // once the sheet has gone, so that the save panel does not open over it
      DispatchQueue.main.async { answer(answered) }
    }
  }

  /// Whether the question is on the window now.
  public private(set) var isAsking = false

  /// Before the window closes or the app quits, what needs no question: a text with a file is written now, when it has
  /// changes, as its autosave would have. False when the text would be lost without asking: an untitled text, or one
  /// whose file could not be written.
  func saveWithoutAsking() -> Bool {
    guard isDirty else {
      if path == nil { forgetDraft() }
      return true
    }
    guard path != nil else { return false }
    return writeToPath()
  }

  /// Asks about what `saveWithoutAsking` could not keep, then saves it or lets it go. `done` is told whether the window
  /// may close: false when the person cancelled, the question or the save panel.
  func askBeforeLosingText(_ done: @escaping (Bool) -> Void) {
    isAsking = true
    askToSave(self, path != nil) { [weak self] answer in
      guard let self else { return }
      self.isAsking = false
      switch answer {
      case .save: self.saveAs { done($0) }
      case .dontSave:
        self.forgetDraft()
        done(true)
      case .cancel: done(false)
      }
    }
  }

  /// The close button and ⌘W: a file's changes are written first; an untitled text is asked about, and the window
  /// closes once the answer lets it.
  public func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard !isAsking else { return false }
    // a picture still being written: the window closes once its link is in, and saved with it
    guard !isWritingPictures else {
      whenPicturesWritten { [weak self] in self?.window.performClose(nil) }
      return false
    }
    if saveWithoutAsking() { return true }
    askBeforeLosingText { [weak self] canClose in
      if canClose { self?.window.close() }
    }
    return false
  }

  /// What the window's tab shows, as it was last told to the app.
  private struct TabInfo: Equatable { var name: String; var path: String?; var isEdited: Bool }
  private var tabInfo: TabInfo?
  /// Whether the text had unsaved changes when its title was last shown: what its tab shows, without reading the text
  /// again for each of the group's strips.
  var tabIsEdited: Bool { tabInfo?.isEdited ?? isDirty }
  /// After a change to what this window's tab shows, or when it comes to the front: the app shows the tabs of its group
  /// again in each of the group's strips.
  var onTabsChange: ((DocumentWindowController) -> Void)?

  /// The tabs of the window's group in its strip, `selected` its own; with one tab, the file's name as before.
  func showTabs(_ items: [TabItem], selected: Int) {
    let several = items.count > 1
    tabStrip.isHidden = !several
    headerTitle.isHidden = several
    tabStrip.show(several ? items : [], selected: selected)
    (window as? DocumentWindow)?.hideSystemTabBar()
  }

  /// Whether the window shows itself: it is on its own, or the tab selected in its group, not one behind it.
  var isShownTab: Bool {
    guard let group = window.tabGroup, group.windows.count > 1 else { return true }
    return group.selectedWindow === window
  }

  public func showWindow() {
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(shownText)
  }

  public func windowDidBecomeKey(_ notification: Notification) {
    frontedAt = Self.nextFront()
    onTabsChange?(self)
    onPlaceChange?(self)
  }

  /// The window that had the keys keeps where it was left; the list is written when the next one takes them.
  public func windowDidResignKey(_ notification: Notification) {
    readPlace()
  }

  // MARK: where the window is

  /// What is kept of this window to put it back, as it is now: nil for an untitled window with nothing in it, which
  /// is not.
  var place: WindowPlace? {
    guard path != nil || isDirty else { return nil }
    return WindowPlace(path: path, draft: path == nil ? draftID : nil, frame: window.frame, selection: textView.selectedRange(), top: topCharacter,
                       folder: folder?.path)
  }

  /// The place as it was last read: the app's list is made of these, so that a window that did not change is not read
  /// again each time another comes to the front.
  private(set) var keptPlace: WindowPlace?
  private(set) var placeIsKept = false
  /// How many times a place was read, for the tests.
  static var placesComputed = 0

  @discardableResult
  func readPlace() -> WindowPlace? {
    Self.placesComputed += 1
    keptPlace = place
    placeIsKept = true
    return keptPlace
  }

  /// The first character of the line at the top of what the editor shows.
  private var topCharacter: Int { Self.topCharacter(of: textView, in: scrollView) }

  /// The first character of the line at the top of what `text` shows. Only the line there is laid out, if it is not
  /// yet, not the text above it, as drawing it would.
  /// `below`: the line that far under the top, as under the soft edge there.
  static func topCharacter(of text: NSTextView, in scroll: NSScrollView, below: CGFloat = 0) -> Int {
    guard let layout = text.layoutManager, let container = text.textContainer, text.textStorage?.length ?? 0 > 0 else { return 0 }
    let y = scroll.contentView.bounds.minY + below - text.textContainerOrigin.y
    guard y > 0 else { return 0 }
    let top = NSRect(x: 0, y: y + 0.5, width: container.size.width, height: 0.5)
    var glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: top, in: container)
    if glyphs.length == 0 {
      layout.ensureLayout(forBoundingRect: top, in: container)
      glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: top, in: container)
    }
    guard glyphs.length > 0 else { return 0 }
    var line = NSRange()
    layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line, withoutAdditionalLayout: true)
    return layout.characterIndexForGlyph(at: line.length > 0 ? line.location : glyphs.location)
  }

  /// The window where `place` says, moved onto the main screen when its title bar would be on none; the caret and the
  /// scroll where they were, as far as the text still reaches.
  func restore(_ place: WindowPlace) {
    window.setFrame(Self.reachable(place.frame, titleBar: headerHeight), display: false)
    let length = (textView.string as NSString).length
    let start = min(place.selection.location, length)
    textView.setSelectedRange(NSRange(location: start, length: min(place.selection.length, length - start)))
    scroll(toCharacter: min(place.top, length))
    // the folder opened in it with File > Open Folder…, while it is still there
    if let path = place.folder {
      let url = URL(fileURLWithPath: path)
      if folder == nil, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { setFolder(url) }
    }
  }

  /// `frame` when enough of its title bar is on a screen to take hold of it; else the same size on the main screen, as
  /// near to where it was as it fits.
  static func reachable(_ frame: NSRect, titleBar height: CGFloat, screens: [NSRect] = NSScreen.screens.map(\.visibleFrame),
                        main: NSRect? = NSScreen.main?.visibleFrame) -> NSRect {
    let titleBar = NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    let held = screens.contains { screen in
      let shown = screen.intersection(titleBar)
      return shown.width >= min(120, frame.width) && shown.height >= height * 0.75
    }
    guard !held, let main else { return frame }
    let width = min(frame.width, main.width), tall = min(frame.height, main.height)
    return NSRect(x: min(max(frame.minX, main.minX), main.maxX - width), y: min(max(frame.minY, main.minY), main.maxY - tall), width: width, height: tall)
  }

  private func scroll(toCharacter character: Int) {
    window.contentView?.layoutSubtreeIfNeeded()
    Self.scroll(textView, in: scrollView, toCharacter: character)
  }

  /// Scrolls so that the line `character` is on is at the top. Only that paragraph is laid out, not the text above it:
  /// the editor's layout need not be whole, and the rest is laid out as it is scrolled to.
  /// `margin`: that much room is left above the line.
  static func scroll(_ text: NSTextView, in scroll: NSScrollView, toCharacter character: Int, margin: CGFloat = 0) {
    let length = (text.string as NSString).length
    guard character > 0 || margin > 0, character < length, let layout = text.layoutManager else { return }
    let paragraph = (text.string as NSString).paragraphRange(for: NSRange(location: character, length: 0))
    layout.ensureLayout(forCharacterRange: paragraph)
    let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: character), effectiveRange: nil)
    let clip = scroll.contentView
    var bounds = clip.bounds
    bounds.origin.y = line.minY + text.textContainerOrigin.y - margin
    clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
    scroll.reflectScrolledClipView(clip)
  }

  // full screen: the three buttons go, and the tabs start at the left; the system's tab bar stays hidden either way
  /// Whether the window is full screen, or on its way there.
  private var enteringFullScreen = false
  var isFullScreen: Bool { enteringFullScreen || window.styleMask.contains(.fullScreen) }

  public func windowWillEnterFullScreen(_ notification: Notification) {
    enteringFullScreen = true
    tabStripLeadingConstraint.constant = Self.tabStripFullScreenLeading
  }
  public func windowDidEnterFullScreen(_ notification: Notification) {
    (window as? DocumentWindow)?.hideSystemTabBar()
  }
  public func windowWillExitFullScreen(_ notification: Notification) {
    tabStripLeadingConstraint.constant = Self.tabStripLeading
  }
  public func windowDidExitFullScreen(_ notification: Notification) {
    enteringFullScreen = false
    tabStripLeadingConstraint.constant = Self.tabStripLeading
    (window as? DocumentWindow)?.hideSystemTabBar()
  }

  public func windowDidResize(_ notification: Notification) {
    applySidebar()
  }

  /// The tab group the window was a tab of when it closed, and its place among the tabs; nil when it was alone.
  private(set) weak var closedFromTabGroup: NSWindowTabGroup?
  private(set) var closedTabIndex = 0

  /// Read as the window closes, while it is still a tab of its group.
  private func readTabGroup() {
    guard let group = window.tabGroup, group.windows.count > 1, let index = group.windows.firstIndex(of: window) else { return }
    closedFromTabGroup = group
    closedTabIndex = index
  }

  public func windowWillClose(_ notification: Notification) {
    cancelLongWork()
    closeSuggestionPopover()
    if let scrolling = suggestions.scrolling { NotificationCenter.default.removeObserver(scrolling) }
    unwireHistory()
    suggestions.scrolling = nil
    if path == nil, !isDirty { forgetDraft() }
    // a saved text's draft pictures, once nothing names them; an untitled text's are kept with its draft
    if path != nil { trashDraftPictures(countingOwnText: true) }
    autosave?.invalidate()
    outlineTimer?.invalidate()
    files.becameHidden()
    observers.forEach(NotificationCenter.default.removeObserver(_:))
    observers = []
    appearanceObservation = nil
    correctionsTimer?.invalidate()
    closeCorrectionPopup()
    NSSpellChecker.shared.closeSpellDocument(withTag: spellTag)
    media.show(nil, blur: 0)
    find.tearDown()
    search.tearDown()
    onClose?(self)
  }

  /// The find panel's fields are edited by a field editor of their own, which hands the Find menu's items to the panel.
  public func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
    guard let field = client as? NSTextField, field === find.panel.searchField || field === find.panel.replaceField else {
      if let field = client as? NSView, let editor = fieldEditorFor?(field) { return editor }
      return nil
    }
    return find.fieldEditor
  }
}
