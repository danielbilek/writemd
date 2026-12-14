/* What an agent does with appearance profiles: it reads them, makes them and changes them, by the names the settings
   have in the file, and looks at the window to see what came of it. What it gives is checked, and what is wrong with
   it is said, so that it can put it right: nothing is quietly made to fit. It cannot take a profile away. */
import AppKit

enum AgentProfiles {
  struct Problem: Error { var message: String }

  static let colorKeys: [(key: String, path: WritableKeyPath<CustomTheme, String>)] = [
    ("textColor", \.textColor), ("backgroundColor", \.backgroundColor), ("headerBackgroundColor", \.headerBackgroundColor),
    ("footerBackgroundColor", \.footerBackgroundColor), ("accentColor", \.accentColor), ("windowBorderColor", \.windowBorderColor),
  ]
  static let numberKeys: [(key: String, path: WritableKeyPath<CustomTheme, Double>, range: ClosedRange<Double>)] = [
    ("backgroundOpacity", \.backgroundOpacity, 0...1), ("headerBackgroundOpacity", \.headerBackgroundOpacity, 0...1),
    ("footerBackgroundOpacity", \.footerBackgroundOpacity, 0...1), ("windowBorderWidth", \.windowBorderWidth, 0.5...4),
    ("backgroundPictureBlur", \.backgroundMediaBlur, CustomTheme.backgroundMediaBlurRange), ("fontSize", \.fontSize, 12...24),
    ("lineHeight", \.lineHeight, 1.2...2.4), ("contentWidth", \.contentWidth, 480...1200),
  ]
  static let otherKeys = ["backgroundMode", "backdropMode", "windowBorderVisible", "fontFamily", "backgroundPicture"]

  static var allKeys: [String] {
    colorKeys.map(\.key) + CustomTheme.ownColors.map(\.key) + numberKeys.map(\.key) + otherKeys
  }

  /// The installed font families, sorted, each once.
  static func installedFamilies() -> [String] {
    var seen = Set<String>(), found: [String] = []
    for family in NSFontManager.shared.availableFontFamilies {
      guard let local = CustomTheme.localFontFamily("local:" + family) else { continue }
      let name = String(local.dropFirst(6))
      if seen.insert(name).inserted { found.append(name) }
    }
    return found.sorted { $0.localizedCompare($1) == .orderedAscending }
  }

  /// A profile as an agent is told it: the settings by their names, the picture as its path.
  static func describe(_ profile: AppearanceProfile, active: Bool) -> [String: Any] {
    let theme = profile.customTheme
    var settings: [String: Any] = [:]
    for (key, path) in colorKeys { settings[key] = theme[keyPath: path] }
    for (key, path) in CustomTheme.ownColors { settings[key] = theme[keyPath: path] ?? NSNull() }
    for (key, path, _) in numberKeys { settings[key] = theme[keyPath: path] }
    settings["backgroundMode"] = theme.backgroundMode.rawValue
    settings["backdropMode"] = theme.backdropMode.rawValue
    settings["windowBorderVisible"] = theme.windowBorderVisible
    settings["fontFamily"] = theme.fontFamily
    settings["backgroundPicture"] = theme.backgroundMedia?.path ?? NSNull()
    return ["id": profile.id, "name": profile.name, "appearance": profile.theme.rawValue, "active": active, "settings": settings]
  }

  /// `settings` put into `theme`; every problem with them is said at once.
  static func apply(_ settings: [String: Any], to theme: inout CustomTheme) throws {
    var problems: [String] = []
    let known = Set(allKeys)
    for key in settings.keys.sorted() where !known.contains(key) {
      problems.append("\"\(key)\" is not a setting. The settings are: \(allKeys.joined(separator: ", ")).")
    }
    func hex(_ value: Any?) -> String? { CustomTheme.color(value) }
    for (key, path) in colorKeys {
      guard let value = settings[key] else { continue }
      if let color = hex(value) { theme[keyPath: path] = color } else { problems.append("\(key) has to be a colour as \"#rrggbb\".") }
    }
    for (key, path) in CustomTheme.ownColors {
      guard let value = settings[key] else { continue }
      if value is NSNull { theme[keyPath: path] = nil } else if let color = hex(value) { theme[keyPath: path] = color } else {
        problems.append("\(key) has to be a colour as \"#rrggbb\", or null to leave it to the app.")
      }
    }
    for (key, path, range) in numberKeys {
      guard let value = settings[key] else { continue }
      if let number = CustomTheme.number(value), range.contains(number) { theme[keyPath: path] = number } else {
        problems.append("\(key) has to be a number from \(range.lowerBound) to \(range.upperBound).")
      }
    }
    if let value = settings["backgroundMode"] {
      if let mode = (value as? String).flatMap(BackgroundMode.init(rawValue:)) { theme.backgroundMode = mode } else {
        problems.append("backgroundMode has to be \"unified\" or \"regions\".")
      }
    }
    if let value = settings["backdropMode"] {
      if let mode = (value as? String).flatMap(BackdropMode.init(rawValue:)) { theme.backdropMode = mode } else {
        problems.append("backdropMode has to be \"glass\" or \"clear\".")
      }
    }
    if let value = settings["windowBorderVisible"] {
      if let visible = CustomTheme.bool(value) { theme.windowBorderVisible = visible } else { problems.append("windowBorderVisible has to be true or false.") }
    }
    if let value = settings["fontFamily"] {
      // a preset by its id, or an installed family by its name, with or without "local:" before it
      let name = (value as? String).map { $0.hasPrefix("local:") ? String($0.dropFirst(6)) : $0 } ?? ""
      if let preset = value as? String, CustomTheme.fontPresets.contains(preset) {
        theme.fontFamily = preset
      } else if let family = installedFamilies().first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
        theme.fontFamily = "local:" + family
      } else {
        problems.append("fontFamily \"\(name)\" is neither a preset (\(CustomTheme.fontPresets.joined(separator: ", "))) nor a font installed on this Mac. list_fonts gives them.")
      }
    }
    if let value = settings["backgroundPicture"] {
      if value is NSNull {
        theme.backgroundMedia = nil
      } else if let given = value as? String, !given.isEmpty {
        let path = URL(fileURLWithPath: (given as NSString).expandingTildeInPath).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) || isDirectory.boolValue {
          problems.append("backgroundPicture: there is no file at \(path).")
        } else if let kind = BackgroundMedia.kind(forPath: path) {
          if theme.backgroundMedia?.path != path {
            theme.backgroundMedia = BackgroundMedia(id: UUID().uuidString.lowercased(), name: (path as NSString).lastPathComponent, path: path, kind: kind)
          }
        } else {
          problems.append("backgroundPicture has to be a jpg, jpeg, png, gif or mp4 file.")
        }
      } else {
        problems.append("backgroundPicture has to be the path of a file, or null for none.")
      }
    }
    if !problems.isEmpty { throw Problem(message: problems.joined(separator: " ")) }
  }

  /// A picture of a window's content as it is now, for an agent to look at: a JPEG no longer than `longest` pixels a
  /// side. What is behind a see-through window (the glass, the desktop) is not the app's to draw; in its place is the
  /// plain dark or light the app takes it for. The three buttons and the window's rounded corners are not in it.
  static func picture(of controller: DocumentWindowController, longest: CGFloat = 1400) -> Data? {
    guard let view = controller.window.contentView else { return nil }
    controller.window.layoutIfNeeded()
    view.layoutSubtreeIfNeeded()
    let size = view.bounds.size
    guard size.width > 0, size.height > 0 else { return nil }
    let scale = min(2, longest / max(size.width, size.height))
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = size
    if let context = NSGraphicsContext(bitmapImageRep: rep) {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      (RGB(hex: CustomTheme.defaults(controller.palette.resolvedTheme).backgroundColor) ?? RGB(0, 0, 0)).color().setFill()
      NSRect(origin: .zero, size: size).fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
  }
}
