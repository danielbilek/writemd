/* The app's settings, as the Electron app kept them (src/shared/types.ts): the same fields, the same defaults and the
   same rules for what is read from the file, so that the file it wrote is read as it read it. */
import Foundation

public enum ViewMode: String, Sendable { case unified, split, preview }
public enum ThemeMode: String, Sendable { case system, dark, light }
public enum ResolvedTheme: String, Sendable { case dark, light }
public enum BackgroundMode: String, Sendable { case unified, regions }
public enum BackdropMode: String, Sendable { case clear, glass }
public enum BackgroundMediaKind: String, Sendable { case image, video }

nonisolated public struct BackgroundMedia: Equatable, Sendable {
  public var id: String
  public var name: String
  public var path: String
  public var kind: BackgroundMediaKind

  static let extensions: Set<String> = [".jpg", ".jpeg", ".png", ".gif", ".mp4"]

  /// The kind a file of this name is, or nil when it is not one the app shows.
  public static func kind(forPath path: String) -> BackgroundMediaKind? {
    let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
    guard let dot = name.lastIndex(of: ".") else { return nil }
    let ext = name[dot...].lowercased()
    return ext == ".mp4" ? .video : extensions.contains(ext) ? .image : nil
  }

  init?(json value: Any?) {
    guard let source = value as? [String: Any] else { return nil }
    guard let id = source["id"] as? String, id.wholeMatch(of: /[a-z0-9_-]{1,128}/) != nil else { return nil }
    guard let rawName = source["name"] as? String, rawName.utf16.count <= 255 else { return nil }
    let name = Settings.trim(rawName)
    guard !name.isEmpty else { return nil }
    guard let path = source["path"] as? String, !path.isEmpty, path.utf16.count <= 4096, !path.contains("\0") else { return nil }
    guard let kind = (source["kind"] as? String).flatMap(BackgroundMediaKind.init(rawValue:)),
          kind == Self.kind(forPath: path) else { return nil }
    self.id = id; self.name = name; self.path = path; self.kind = kind
  }

  public init(id: String, name: String, path: String, kind: BackgroundMediaKind) {
    self.id = id; self.name = name; self.path = path; self.kind = kind
  }

  var json: [String: Any] { ["id": id, "name": name, "path": path, "kind": kind.rawValue] }
}

nonisolated public struct CustomTheme: Equatable, Sendable {
  public var textColor: String
  public var backgroundMode: BackgroundMode
  public var backdropMode: BackdropMode
  public var windowBorderVisible: Bool
  public var windowBorderColor: String
  public var windowBorderWidth: Double
  public var backgroundColor: String
  public var headerBackgroundColor: String
  public var footerBackgroundColor: String
  public var accentColor: String
  public var backgroundOpacity: Double
  public var headerBackgroundOpacity: Double
  public var footerBackgroundOpacity: Double
  public var backgroundMedia: BackgroundMedia?
  /// How far the picture behind the text is blurred, in points; 0 is not at all. New in the native app: a file
  /// without it reads as 0.
  public var backgroundMediaBlur: Double = 0
  public static let backgroundMediaBlurRange = 0.0...40.0
  /// Colours of single things, each nil until it is chosen: until then the app works it out, as it always did.
  /// New in the native app: a file without them reads as none chosen.
  public var headingColor: String?
  public var linkColor: String?
  public var markColor: String?
  public var codeBackgroundColor: String?
  public var selectionColor: String?
  public var cursorColor: String?
  public var titleColor: String?
  public var statusTextColor: String?

  /// The chosen colours of single things, by the name each has in the file.
  nonisolated(unsafe) static let ownColors: [(key: String, path: WritableKeyPath<CustomTheme, String?>)] = [
    ("headingColor", \.headingColor), ("linkColor", \.linkColor), ("markColor", \.markColor),
    ("codeBackgroundColor", \.codeBackgroundColor), ("selectionColor", \.selectionColor), ("cursorColor", \.cursorColor),
    ("titleColor", \.titleColor), ("statusTextColor", \.statusTextColor),
  ]
  public var hasOwnColors: Bool { Self.ownColors.contains { self[keyPath: $0.path] != nil } }
  /// A preset's id, or `local:` and an installed family's name.
  public var fontFamily: String
  public var fontSize: Double
  public var lineHeight: Double
  public var contentWidth: Double

  public static let dark = CustomTheme(
    textColor: "#ebebf5", backgroundMode: .unified, backdropMode: .glass, windowBorderVisible: false,
    windowBorderColor: "#7a7a80", windowBorderWidth: 1, backgroundColor: "#1e1e26", headerBackgroundColor: "#1e1e26",
    footerBackgroundColor: "#1e1e26", accentColor: "#7c83ff", backgroundOpacity: 0, headerBackgroundOpacity: 0,
    footerBackgroundOpacity: 0, backgroundMedia: nil, fontFamily: "system", fontSize: 16, lineHeight: 1.75, contentWidth: 720)

  public static let light = CustomTheme(
    textColor: "#1c1c1e", backgroundMode: .unified, backdropMode: .glass, windowBorderVisible: false,
    windowBorderColor: "#8e8e93", windowBorderWidth: 1, backgroundColor: "#ffffff", headerBackgroundColor: "#ffffff",
    footerBackgroundColor: "#ffffff", accentColor: "#4f46e5", backgroundOpacity: 0, headerBackgroundOpacity: 0,
    footerBackgroundOpacity: 0, backgroundMedia: nil, fontFamily: "system", fontSize: 16, lineHeight: 1.75, contentWidth: 720)

  public static func defaults(_ theme: ResolvedTheme) -> CustomTheme { theme == .light ? .light : .dark }

  public static let fontPresets = ["system", "avenir", "humanist", "serif", "book", "contemporary-serif", "mono", "typewriter"]

  /// `local:Name`, the name trimmed, or nil when it is not a name a font can have.
  public static func localFontFamily(_ value: Any?) -> String? {
    guard let string = value as? String, string.hasPrefix("local:") else { return nil }
    let family = Settings.trim(String(string.dropFirst(6)))
    guard family.utf16.count >= 1, family.utf16.count <= 128 else { return nil }
    for unit in family.utf16 where unit <= 0x1F || (unit >= 0x7F && unit <= 0x9F) { return nil }
    return "local:" + family
  }

  static func fontFamily(_ value: Any?, fallback: String) -> String {
    if let string = value as? String, fontPresets.contains(string) { return string }
    if let local = localFontFamily(value) { return local }
    return fontPresets.contains(fallback) || localFontFamily(fallback) == fallback ? fallback : "system"
  }

  static func color(_ value: Any?) -> String? {
    guard let string = value as? String, string.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil else { return nil }
    return string.lowercased()
  }

  static func number(_ value: Any?) -> Double? {
    // a JSON true is not a number, though NSNumber holds both
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    let double = number.doubleValue
    return double.isFinite ? double : nil
  }

  static func bool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
    return number.boolValue
  }

  static func clamped(_ value: Any?, _ fallback: Double, _ low: Double, _ high: Double) -> Double {
    number(value).map { min(high, max(low, $0)) } ?? fallback
  }

  public init(json value: Any?, fallback fallbackTheme: ResolvedTheme = .dark) {
    let source = value as? [String: Any] ?? [:]
    let fallback = CustomTheme.defaults(fallbackTheme)
    let backgroundColor = Self.color(source["backgroundColor"]) ?? fallback.backgroundColor
    let backgroundOpacity = Self.clamped(source["backgroundOpacity"], fallback.backgroundOpacity, 0, 1)
    self.textColor = Self.color(source["textColor"]) ?? fallback.textColor
    self.backgroundMode = (source["backgroundMode"] as? String).flatMap(BackgroundMode.init(rawValue:)) ?? fallback.backgroundMode
    self.backdropMode = (source["backdropMode"] as? String).flatMap(BackdropMode.init(rawValue:)) ?? .glass
    self.windowBorderVisible = Self.bool(source["windowBorderVisible"]) ?? fallback.windowBorderVisible
    self.windowBorderColor = Self.color(source["windowBorderColor"]) ?? fallback.windowBorderColor
    self.windowBorderWidth = Self.clamped(source["windowBorderWidth"], fallback.windowBorderWidth, 0.5, 4)
    self.backgroundColor = backgroundColor
    self.headerBackgroundColor = Self.color(source["headerBackgroundColor"]) ?? backgroundColor
    self.footerBackgroundColor = Self.color(source["footerBackgroundColor"]) ?? backgroundColor
    self.accentColor = Self.color(source["accentColor"]) ?? fallback.accentColor
    self.backgroundOpacity = backgroundOpacity
    self.headerBackgroundOpacity = Self.number(source["headerBackgroundOpacity"]).map { min(1, max(0, $0)) } ?? backgroundOpacity
    self.footerBackgroundOpacity = Self.number(source["footerBackgroundOpacity"]).map { min(1, max(0, $0)) } ?? backgroundOpacity
    self.backgroundMedia = BackgroundMedia(json: source["backgroundMedia"])
    self.backgroundMediaBlur = Self.clamped(source["backgroundMediaBlur"], 0, Self.backgroundMediaBlurRange.lowerBound, Self.backgroundMediaBlurRange.upperBound)
    self.fontFamily = Self.fontFamily(source["fontFamily"], fallback: fallback.fontFamily)
    self.fontSize = Self.clamped(source["fontSize"], fallback.fontSize, 12, 24)
    self.lineHeight = Self.clamped(source["lineHeight"], fallback.lineHeight, 1.2, 2.4)
    self.contentWidth = Self.clamped(source["contentWidth"], fallback.contentWidth, 480, 1200)
    for (key, path) in Self.ownColors { self[keyPath: path] = Self.color(source[key]) }
  }

  init(textColor: String, backgroundMode: BackgroundMode, backdropMode: BackdropMode, windowBorderVisible: Bool,
       windowBorderColor: String, windowBorderWidth: Double, backgroundColor: String, headerBackgroundColor: String,
       footerBackgroundColor: String, accentColor: String, backgroundOpacity: Double, headerBackgroundOpacity: Double,
       footerBackgroundOpacity: Double, backgroundMedia: BackgroundMedia?, fontFamily: String, fontSize: Double,
       lineHeight: Double, contentWidth: Double) {
    self.textColor = textColor; self.backgroundMode = backgroundMode; self.backdropMode = backdropMode
    self.windowBorderVisible = windowBorderVisible; self.windowBorderColor = windowBorderColor
    self.windowBorderWidth = windowBorderWidth; self.backgroundColor = backgroundColor
    self.headerBackgroundColor = headerBackgroundColor; self.footerBackgroundColor = footerBackgroundColor
    self.accentColor = accentColor; self.backgroundOpacity = backgroundOpacity
    self.headerBackgroundOpacity = headerBackgroundOpacity; self.footerBackgroundOpacity = footerBackgroundOpacity
    self.backgroundMedia = backgroundMedia; self.fontFamily = fontFamily; self.fontSize = fontSize
    self.lineHeight = lineHeight; self.contentWidth = contentWidth
  }

  public var json: [String: Any] {
    var json = baseJSON
    for (key, path) in Self.ownColors { json[key] = self[keyPath: path] ?? NSNull() }
    return json
  }

  private var baseJSON: [String: Any] {
    [
      "textColor": textColor, "backgroundMode": backgroundMode.rawValue, "backdropMode": backdropMode.rawValue,
      "windowBorderVisible": windowBorderVisible, "windowBorderColor": windowBorderColor,
      "windowBorderWidth": windowBorderWidth, "backgroundColor": backgroundColor,
      "headerBackgroundColor": headerBackgroundColor, "footerBackgroundColor": footerBackgroundColor,
      "accentColor": accentColor, "backgroundOpacity": backgroundOpacity,
      "headerBackgroundOpacity": headerBackgroundOpacity, "footerBackgroundOpacity": footerBackgroundOpacity,
      "backgroundMedia": backgroundMedia?.json ?? NSNull(), "backgroundMediaBlur": backgroundMediaBlur, "fontFamily": fontFamily, "fontSize": fontSize,
      "lineHeight": lineHeight, "contentWidth": contentWidth,
    ]
  }
}

public struct AppearanceProfile: Equatable, Sendable {
  public var id: String
  public var name: String
  public var theme: ThemeMode
  public var customTheme: CustomTheme

  public static func isValidID(_ value: Any?) -> Bool {
    (value as? String)?.wholeMatch(of: /[A-Za-z0-9_-]{1,128}/) != nil
  }

  /// Trimmed and cut to 64; `fallback` when nothing is left.
  public static func name(_ value: Any?, fallback: String = "Profile") -> String {
    let name = (value as? String).map { String(Settings.trim($0).prefix(64)) } ?? ""
    return name.isEmpty ? String(fallback.prefix(64)) : name
  }

  var json: [String: Any] { ["id": id, "name": name, "theme": theme.rawValue, "customTheme": customTheme.json] }
}

public struct Settings: Equatable, Sendable {
  public var appearanceProfiles: [AppearanceProfile]
  public var activeAppearanceProfileId: String
  public var viewMode: ViewMode
  public var vimMode: Bool
  public var correctionsEnabled: Bool
  public var ignoredRules: [String]
  /// Whether an agent on this Mac may reach the app. New in the native app, and off unless it is turned on.
  public var agentAccess = false

  public static let `default` = Settings(
    appearanceProfiles: [AppearanceProfile(id: "default", name: "Default", theme: .dark, customTheme: .dark)],
    activeAppearanceProfileId: "default", viewMode: .unified, vimMode: false, correctionsEnabled: true, ignoredRules: [])

  /// As JavaScript's `trim`.
  nonisolated static func trim(_ string: String) -> String {
    string.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
  }

  public var activeProfile: AppearanceProfile {
    appearanceProfiles.first { $0.id == activeAppearanceProfileId } ?? appearanceProfiles.first
      ?? AppearanceProfile(id: "default", name: "Default", theme: .system, customTheme: .dark)
  }

  init(appearanceProfiles: [AppearanceProfile], activeAppearanceProfileId: String, viewMode: ViewMode, vimMode: Bool,
       correctionsEnabled: Bool, ignoredRules: [String]) {
    self.appearanceProfiles = appearanceProfiles; self.activeAppearanceProfileId = activeAppearanceProfileId
    self.viewMode = viewMode; self.vimMode = vimMode; self.correctionsEnabled = correctionsEnabled
    self.ignoredRules = ignoredRules
  }

  /// What the file holds, read as the Electron app read it: anything missing or wrong takes its default.
  public init(json value: Any?) {
    let source = value as? [String: Any] ?? [:]
    var used = Set<String>()
    var profiles: [AppearanceProfile] = []
    for (index, item) in (source["appearanceProfiles"] as? [Any] ?? []).enumerated() {
      let profile = item as? [String: Any] ?? [:]
      let theme = (profile["theme"] as? String).flatMap(ThemeMode.init(rawValue:)) ?? .system
      let sourceID = AppearanceProfile.isValidID(profile["id"]) ? profile["id"] as! String : ""
      let stem = sourceID.isEmpty ? "profile-\(index + 1)" : sourceID
      var id = stem, suffix = 2
      while used.contains(id) { id = "\(stem)-\(suffix)"; suffix += 1 }
      used.insert(id)
      profiles.append(AppearanceProfile(
        id: id, name: AppearanceProfile.name(profile["name"], fallback: "Profile \(index + 1)"), theme: theme,
        customTheme: CustomTheme(json: profile["customTheme"], fallback: theme == .light ? .light : .dark)))
    }
    if profiles.isEmpty {
      // the settings of before there were profiles
      let legacy = (source["theme"] as? String).flatMap(ThemeMode.init(rawValue:)) ?? .dark
      profiles = [AppearanceProfile(id: "default", name: "Default", theme: legacy,
                                    customTheme: CustomTheme(json: source["customTheme"], fallback: legacy == .light ? .light : .dark))]
    }
    let requested = source["activeAppearanceProfileId"] as? String ?? ""
    self.appearanceProfiles = profiles
    self.activeAppearanceProfileId = profiles.contains { $0.id == requested } ? requested : profiles[0].id
    self.viewMode = (source["viewMode"] as? String).flatMap(ViewMode.init(rawValue:)) ?? .unified
    self.vimMode = CustomTheme.bool(source["vimMode"]) ?? false
    self.correctionsEnabled = CustomTheme.bool(source["correctionsEnabled"]) ?? true
    self.ignoredRules = (source["ignoredRules"] as? [Any] ?? []).compactMap { $0 as? String }
    self.agentAccess = CustomTheme.bool(source["agentAccess"]) ?? false
  }

  public var json: [String: Any] {
    [
      "appearanceProfiles": appearanceProfiles.map(\.json), "activeAppearanceProfileId": activeAppearanceProfileId,
      "viewMode": viewMode.rawValue, "vimMode": vimMode, "correctionsEnabled": correctionsEnabled,
      "ignoredRules": ignoredRules, "agentAccess": agentAccess,
    ]
  }
}

/// A change to the settings, as the Electron app's windows asked its main process for (src/main/ipc/settings.ts).
public enum SettingsMutation: Sendable {
  case viewMode(ViewMode)
  case vimMode(Bool)
  case correctionsEnabled(Bool)
  case ignoredRules([String])
  case agentAccess(Bool)
  case activeProfileTheme(ThemeMode)
  /// The whole theme of the active profile, as it is after the change.
  case activeProfileCustomTheme(CustomTheme)
  case switchProfile(String)
  case createProfile(id: String, name: String, resolvedTheme: ResolvedTheme)
  case renameProfile(id: String, name: String)
  case duplicateProfile(id: String, newID: String)
  case deleteProfile(String)
  /// A profile, active or not, with what is given of its name, its light or dark and its look put in place.
  case updateProfile(id: String, name: String?, theme: ThemeMode?, customTheme: CustomTheme?)
}

public enum SettingsError: Error, Equatable {
  case profileIDInUse
  case invalid
}

extension Settings {
  public func applying(_ mutation: SettingsMutation) throws -> Settings {
    var next = self
    func activeIndex() -> Int? { next.appearanceProfiles.firstIndex { $0.id == next.activeAppearanceProfileId } }
    switch mutation {
    case .viewMode(let mode): next.viewMode = mode
    case .vimMode(let on): next.vimMode = on
    case .correctionsEnabled(let on): next.correctionsEnabled = on
    case .ignoredRules(let rules): next.ignoredRules = rules
    case .agentAccess(let on): next.agentAccess = on
    case .activeProfileTheme(let theme):
      if let i = activeIndex() { next.appearanceProfiles[i].theme = theme }
    case .activeProfileCustomTheme(let theme):
      if let i = activeIndex() {
        let fallback: ResolvedTheme = next.appearanceProfiles[i].theme == .light ? .light : .dark
        next.appearanceProfiles[i].customTheme = CustomTheme(json: theme.json, fallback: fallback)
      }
    case .switchProfile(let id):
      if next.appearanceProfiles.contains(where: { $0.id == id }) { next.activeAppearanceProfileId = id }
    case .createProfile(let id, let name, let resolved):
      guard AppearanceProfile.isValidID(id) else { throw SettingsError.invalid }
      guard !next.appearanceProfiles.contains(where: { $0.id == id }) else { throw SettingsError.profileIDInUse }
      next.appearanceProfiles.append(AppearanceProfile(
        id: id, name: AppearanceProfile.name(name, fallback: "New Profile"), theme: .system, customTheme: .defaults(resolved)))
      next.activeAppearanceProfileId = id
    case .renameProfile(let id, let name):
      guard let i = next.appearanceProfiles.firstIndex(where: { $0.id == id }) else { break }
      next.appearanceProfiles[i].name = AppearanceProfile.name(name, fallback: next.appearanceProfiles[i].name)
    case .duplicateProfile(let id, let newID):
      guard AppearanceProfile.isValidID(newID) else { throw SettingsError.invalid }
      guard !next.appearanceProfiles.contains(where: { $0.id == newID }) else { throw SettingsError.profileIDInUse }
      guard let source = next.appearanceProfiles.first(where: { $0.id == id }) else { break }
      next.appearanceProfiles.append(AppearanceProfile(
        id: newID, name: AppearanceProfile.name(source.name + " Copy", fallback: "Profile Copy"), theme: source.theme,
        customTheme: source.customTheme))
      next.activeAppearanceProfileId = newID
    case .updateProfile(let id, let name, let theme, let customTheme):
      guard let i = next.appearanceProfiles.firstIndex(where: { $0.id == id }) else { throw SettingsError.invalid }
      if let name { next.appearanceProfiles[i].name = AppearanceProfile.name(name, fallback: next.appearanceProfiles[i].name) }
      if let theme { next.appearanceProfiles[i].theme = theme }
      if let customTheme {
        let fallback: ResolvedTheme = next.appearanceProfiles[i].theme == .light ? .light : .dark
        next.appearanceProfiles[i].customTheme = CustomTheme(json: customTheme.json, fallback: fallback)
      }
    case .deleteProfile(let id):
      guard next.appearanceProfiles.count > 1, let i = next.appearanceProfiles.firstIndex(where: { $0.id == id }) else { break }
      next.appearanceProfiles.remove(at: i)
      if next.activeAppearanceProfileId == id {
        next.activeAppearanceProfileId = next.appearanceProfiles[min(i, next.appearanceProfiles.count - 1)].id
      }
    }
    return next
  }
}
