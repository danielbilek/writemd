/* Where the settings are kept: the Electron app's own file (electron-store's config.json), with its three keys, read
   and written whole. Every change is saved at once and every window is told, as its main process did. */
import AppKit

public struct RecentFile: Equatable, Sendable {
  public var path: String
  public var name: String
}

public final class SettingsStore {
  /// Posted after every change to the settings or to the recent files; the object is the store.
  public static let didChange = Notification.Name("WriteMDSettingsDidChange")

  public let fileURL: URL
  public private(set) var settings: Settings
  public private(set) var recentFiles: [RecentFile]
  /// The media a profile may show, by id; kept as the Electron app kept it, so that it still opens its own file.
  private var mediaAuthorization: [String: BackgroundMedia]

  /// The Electron app's file when this is the packaged app that replaces it. Run from a build folder it is a file of
  /// its own, copied from the Electron app's the first time, so that trying a build cannot spoil the real settings.
  public static func standardFileURL() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let real = support.appendingPathComponent("write-md/config.json")
    if Bundle.main.bundleIdentifier == "app.writemd.desktop" { return real }
    let dev = support.appendingPathComponent("write-md-native-dev/config.json")
    if !FileManager.default.fileExists(atPath: dev.path), FileManager.default.fileExists(atPath: real.path) {
      try? FileManager.default.createDirectory(at: dev.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? FileManager.default.copyItem(at: real, to: dev)
    }
    return dev
  }

  public init(fileURL: URL) {
    self.fileURL = fileURL
    let root = (try? Data(contentsOf: fileURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    settings = Settings(json: root["settings"])
    recentFiles = (root["recentFiles"] as? [Any] ?? []).compactMap {
      guard let item = $0 as? [String: Any], let path = item["path"] as? String, let name = item["name"] as? String else { return nil }
      return RecentFile(path: path, name: name)
    }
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
    let root: [String: Any] = [
      "settings": settings.json,
      "recentFiles": recentFiles.map { ["path": $0.path, "name": $0.name] },
      "backgroundMediaAuthorization": mediaAuthorization.mapValues(\.json),
    ]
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

  /// Newest first, each path once, ten at most.
  public func addRecentFile(path: String) {
    recentFiles.removeAll { $0.path == path }
    recentFiles.insert(RecentFile(path: path, name: (path as NSString).lastPathComponent), at: 0)
    if recentFiles.count > 10 { recentFiles.removeLast(recentFiles.count - 10) }
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }

  public func clearRecentFiles() {
    recentFiles = []
    save()
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }
}
