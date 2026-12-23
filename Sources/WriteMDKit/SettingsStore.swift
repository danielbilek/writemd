/* Where the settings are kept: the Electron app's own file (electron-store's config.json), with its three keys, read
   and written whole. Every change is saved at once and every window is told, as its main process did. */
import AppKit

/// Which view the sidebar at the window's left shows: the outline of the document's headings, the files of the open
/// folder, the search in that folder, or an agent's suggestions to review (SidebarColumn.swift). The switch at its top and the View menu's items are made
/// from all of these.
public enum SidebarViewKind: String, CaseIterable, Sendable {
  case outline, files, search, review

  /// What the switch calls it, and the View menu: "Show Files" and "Hide Files".
  public var title: String {
    switch self {
    case .outline: "Outline"
    case .files: "Files"
    case .search: "Search"
    case .review: "Review"
    }
  }
  /// Its shortcut in the View menu: ⌃⌘O for the outline, ⌃⌘E for the files, ⇧⌘F for the search (a capital letter is
  /// how a key equivalent says Shift is held), ⌃⌘R for the review. A view added later takes a key here that no menu item
  /// has (App.swift).
  var key: String {
    switch self {
    case .outline: "o"
    case .files: "e"
    case .search: "F"
    case .review: "r"
    }
  }
  var keyModifiers: NSEvent.ModifierFlags { self == .search ? [.command] : [.command, .control] }
}

public struct RecentFile: Equatable, Sendable {
  public var path: String
  public var name: String
}

public final class SettingsStore {
  /// Posted after every change to the settings or to the recent files; the object is the store.
  public static let didChange = Notification.Name("WriteMDSettingsDidChange")

  public let fileURL: URL
  /// The histories of what agents changed in each document, in the folder beside the settings (AgentHistory.swift).
  lazy var agentHistory = AgentHistory(settingsFolder: fileURL.deletingLastPathComponent())
  public private(set) var settings: Settings
  public private(set) var recentFiles: [RecentFile]
  /// The media a profile may show, by id; kept as the Electron app kept it, so that it still opens its own file.
  private var mediaAuthorization: [String: BackgroundMedia]
  /// The spelling language chosen for a file, by its path, the last chosen first. A file not here is checked in the
  /// language each paragraph is in.
  private var spellingLanguages: [(path: String, language: String)]
  static let keptSpellingLanguages = 200
  /// How big the text is drawn, in percent of the profile's own size, in every window: View > Zoom In, Zoom Out and
  /// Actual Size. Kept beside the settings, not in a profile, so that a profile's font size stays as it was chosen.
  public private(set) var textZoom: Int
  public static let textZoomRange = 50...300, textZoomStep = 10
  /// Whether every window shows the sidebar at its left (View > Show Outline and Show Files), and how wide it is.
  /// Kept beside the settings, as the zoom is: they are the app's, not a profile's. The key is the one the outline
  /// had when the sidebar showed the outline only, so that a setting kept before still opens the sidebar.
  public private(set) var outlineShown: Bool
  public private(set) var outlineWidth: Double
  /// Which view the sidebar shows: the outline, until Files is chosen.
  public private(set) var sidebarView: SidebarViewKind
  /// The folders left open in a Files view, by their whole paths, so that they open again; the oldest first.
  private(set) var expandedFolders: [String]
  /// The same as a set: a folder's lookup does not walk the list.
  private var expanded: Set<String> = []
  static let keptExpandedFolders = 5_000
  public static let outlineWidthRange = 200.0...360.0, defaultOutlineWidth = 220.0
  /// View > Focus Mode and View > Typewriter Mode, in every window: the app's, as the outline is. Off until chosen.
  public private(set) var focusMode: Bool
  public private(set) var typewriterMode: Bool
  /// The windows open when the app last quit, or when they last changed, the one in front last (WindowPlaces.swift).
  private(set) var openWindows: [WindowPlace]
  /// Set by the Option key's Quit: true after Quit and Keep Windows, false after Quit and Close All Windows. The next
  /// launch does that with the windows, once, whatever the Mac's setting says; nil leaves it to the setting.
  private(set) var windowsAtNextLaunch: Bool?

  /// The Electron app's file when this is the packaged app that replaces it. Run from a build folder it is a file of
  /// its own, copied from the Electron app's the first time, so that trying a build cannot spoil the real settings.
  /// A worktree's dev app (`make dev` there) has an identifier of its own, the main dev one's with the worktree's name
  /// after it, and so a folder of its own: its settings, and the socket agents come in by, are not another dev app's.
  /// It starts from a copy of the main dev app's settings, or of the real ones when there are none.
  public static func standardFileURL() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let real = support.appendingPathComponent("write-md/config.json")
    if Bundle.main.bundleIdentifier == "app.writemd.desktop" { return real }
    let mainDev = support.appendingPathComponent("write-md-native-dev/config.json")
    let dev = support.appendingPathComponent(devFolder(bundleIdentifier: Bundle.main.bundleIdentifier)).appendingPathComponent("config.json")
    let from = [mainDev, real].first { $0 != dev && FileManager.default.fileExists(atPath: $0.path) }
    if !FileManager.default.fileExists(atPath: dev.path), let from {
      try? FileManager.default.createDirectory(at: dev.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? FileManager.default.copyItem(at: from, to: dev)
    }
    return dev
  }

  /// "write-md-native-dev", or "write-md-native-dev-<name>" for a worktree's dev app.
  static func devFolder(bundleIdentifier: String?) -> String {
    let prefix = "app.writemd.desktop.native-dev."
    guard let id = bundleIdentifier, id.hasPrefix(prefix), id.count > prefix.count else { return "write-md-native-dev" }
    return "write-md-native-dev-" + id.dropFirst(prefix.count)
  }

  public init(fileURL: URL) {
    self.fileURL = fileURL
    let root = (try? Data(contentsOf: fileURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    settings = Settings(json: root["settings"])
    recentFiles = (root["recentFiles"] as? [Any] ?? []).compactMap {
      guard let item = $0 as? [String: Any], let path = item["path"] as? String, let name = item["name"] as? String else { return nil }
      return RecentFile(path: path, name: name)
    }
    spellingLanguages = (root["spellingLanguages"] as? [Any] ?? []).compactMap {
      guard let item = $0 as? [String: Any], let path = item["path"] as? String, let language = item["language"] as? String else { return nil }
      return (path, language)
    }
    textZoom = Self.textZoom((root["textZoom"] as? NSNumber)?.doubleValue ?? 100)
    outlineShown = CustomTheme.bool(root["outlineShown"]) ?? false
    outlineWidth = Self.outlineWidth(CustomTheme.number(root["outlineWidth"]) ?? Self.defaultOutlineWidth)
    focusMode = CustomTheme.bool(root["focusMode"]) ?? false
    typewriterMode = CustomTheme.bool(root["typewriterMode"]) ?? false
    sidebarView = (root["sidebarView"] as? String).flatMap(SidebarViewKind.init(rawValue:)) ?? .outline
    expandedFolders = (root["expandedFolders"] as? [Any])?.compactMap { $0 as? String } ?? []
    expanded = Set(expandedFolders)
    openWindows = (root["openWindows"] as? [Any] ?? []).compactMap(WindowPlace.init(json:))
    windowsAtNextLaunch = CustomTheme.bool(root["windowsAtNextLaunch"])
    mediaAuthorization = [:]
    if let stored = root["backgroundMediaAuthorization"] as? [String: Any] {
      if let single = BackgroundMedia(json: stored) {   // the first form: one media, not a table of them
        mediaAuthorization[single.id] = single
      } else {
        for (id, value) in stored { if let media = BackgroundMedia(json: value), media.id == id { mediaAuthorization[id] = media } }
      }
    }
  }

  private func save() {
    var root: [String: Any] = [
      "settings": settings.json,
      "recentFiles": recentFiles.map { ["path": $0.path, "name": $0.name] },
      "backgroundMediaAuthorization": mediaAuthorization.mapValues(\.json),
      "spellingLanguages": spellingLanguages.map { ["path": $0.path, "language": $0.language] },
      "openWindows": openWindows.map(\.json),
      "textZoom": textZoom,
      "outlineShown": outlineShown,
      "outlineWidth": outlineWidth,
      "focusMode": focusMode,
      "typewriterMode": typewriterMode,
      "sidebarView": sidebarView.rawValue,
      "expandedFolders": expandedFolders,
    ]
    if let windowsAtNextLaunch { root["windowsAtNextLaunch"] = windowsAtNextLaunch }
    guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return }
    try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: fileURL, options: .atomic)
  }

  @discardableResult
  public func mutate(_ mutation: SettingsMutation) throws -> Settings {
    settings = try settings.applying(mutation)
    // what no profile shows any more is forgotten
    let used = Set(settings.appearanceProfiles.compactMap { $0.customTheme.backgroundMedia?.id })
    mediaAuthorization = mediaAuthorization.filter { used.contains($0.key) }
    for profile in settings.appearanceProfiles {
      if let media = profile.customTheme.backgroundMedia { mediaAuthorization[media.id] = media }
    }
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
    return settings
  }

  /// A file, or a folder, was renamed on disk: the recent files under `old` are under `new`, where they were in the
  /// list. Names are compared with links followed, as /var and /private/var.
  public func renameRecentFile(from old: String, to new: String) {
    let realOld = DocumentPictures.real(URL(fileURLWithPath: old))
    var changed = false
    for index in recentFiles.indices {
      let real = DocumentPictures.real(URL(fileURLWithPath: recentFiles[index].path))
      guard real == realOld || real.hasPrefix(realOld + "/") else { continue }
      let path = new + real.dropFirst(realOld.count)
      recentFiles[index] = RecentFile(path: path, name: (path as NSString).lastPathComponent)
      changed = true
    }
    guard changed else { return }
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// Newest first, each path once, ten at most.
  public func addRecentFile(path: String) {
    recentFiles.removeAll { $0.path == path }
    recentFiles.insert(RecentFile(path: path, name: (path as NSString).lastPathComponent), at: 0)
    if recentFiles.count > 10 { recentFiles.removeLast(recentFiles.count - 10) }
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// The spelling language chosen for the file at `path`; nil when none was, and each paragraph's own is used.
  public func spellingLanguage(for path: String) -> String? {
    spellingLanguages.first { $0.path == path }?.language
  }

  /// Remembers the language chosen for a file, or forgets it with nil. Nothing else changes, so no window is told.
  public func setSpellingLanguage(_ language: String?, for path: String) {
    spellingLanguages.removeAll { $0.path == path }
    if let language { spellingLanguages.insert((path, language), at: 0) }
    if spellingLanguages.count > Self.keptSpellingLanguages { spellingLanguages.removeLast(spellingLanguages.count - Self.keptSpellingLanguages) }
    save()
  }

  /// A step of 10 from 50 to 300, the nearest to `value`; 100 for what is not a number.
  static func textZoom(_ value: Double) -> Int {
    guard value.isFinite else { return 100 }
    let step = Double(textZoomStep)
    return min(textZoomRange.upperBound, max(textZoomRange.lowerBound, Int((value / step).rounded() * step)))
  }

  /// Every window is told, to draw its text at the new size.
  public func setTextZoom(_ percent: Int) {
    let zoom = Self.textZoom(Double(percent))
    guard zoom != textZoom else { return }
    textZoom = zoom
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// View > Show Outline and View > Show Files: the sidebar shows `view` in every window, or goes away when it shows
  /// that view already. Every window is told.
  public func toggleSidebar(_ view: SidebarViewKind) {
    if outlineShown && sidebarView == view { setOutlineShown(false) } else { setSidebarView(view) }
  }

  /// The sidebar on `view` in every window, shown when it was not. Every window is told.
  public func setSidebarView(_ view: SidebarViewKind) {
    guard !outlineShown || sidebarView != view else { return }
    sidebarView = view
    outlineShown = true
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// The sidebar shown or hidden in every window. Every window is told.
  public func setOutlineShown(_ shown: Bool) {
    guard shown != outlineShown else { return }
    outlineShown = shown
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// Focus Mode on or off in every window. Every window is told.
  public func setFocusMode(_ on: Bool) {
    guard on != focusMode else { return }
    focusMode = on
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// Typewriter Mode on or off in every window. Every window is told.
  public func setTypewriterMode(_ on: Bool) {
    guard on != typewriterMode else { return }
    typewriterMode = on
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// A width between 200 and 360 points, whole; the default for what is not a number. The sidebar has three views
  /// side by side in its switch, which need 200: a width kept from before (150 at the least) opens at 200.
  static func outlineWidth(_ value: Double) -> Double {
    guard value.isFinite else { return defaultOutlineWidth }
    return min(outlineWidthRange.upperBound, max(outlineWidthRange.lowerBound, value.rounded()))
  }

  /// The outline's width in every window, as its edge was dragged to in one. Every window is told.
  public func setOutlineWidth(_ width: Double) {
    let width = Self.outlineWidth(width)
    guard width != outlineWidth else { return }
    outlineWidth = width
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  /// Whether the folder at `path` was left expanded in a Files view.
  public func isFolderExpanded(_ path: String) -> Bool { expandedFolders.contains(path) }

  /// A folder was expanded or closed in a Files view: remembered, the oldest let go past a few thousand. Nothing any
  /// window shows changes now, so none is told.
  public func setFolderExpanded(_ path: String, _ open: Bool) {
    expandedFolders.removeAll { $0 == path }
    if open {
      expandedFolders.append(path)
      if expandedFolders.count > Self.keptExpandedFolders { expandedFolders.removeFirst(expandedFolders.count - Self.keptExpandedFolders) }
    }
    expanded = Set(expandedFolders)
    save()
  }

  /// A folder was renamed: what was remembered of it and of the folders in it is remembered under the new names.
  func renameExpandedFolders(from old: String, to new: String) {
    let before = expandedFolders
    expandedFolders = expandedFolders.map { $0 == old || $0.hasPrefix(old + "/") ? new + $0.dropFirst(old.count) : $0 }
    if expandedFolders != before {
      expanded = Set(expandedFolders)
      save()
    }
  }

  /// Remembers the windows that are open, for the next launch. Nothing a window shows changes, so none is told.
  func setOpenWindows(_ places: [WindowPlace]) {
    guard places != openWindows else { return }
    openWindows = places
    save()
  }

  /// What the next launch does with the windows kept at quit, once: see `windowsAtNextLaunch`.
  func setWindowsAtNextLaunch(_ keep: Bool?) {
    guard keep != windowsAtNextLaunch else { return }
    windowsAtNextLaunch = keep
    save()
  }

  public func clearRecentFiles() {
    recentFiles = []
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }
}
