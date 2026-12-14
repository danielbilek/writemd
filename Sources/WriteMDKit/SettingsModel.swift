/* What the Settings window changes, control by control. Every control saves at once; there is nothing to confirm. */
import AppKit
import SwiftUI

final class SettingsModel: ObservableObject {
  enum NameMode { case create, rename }

  let store: SettingsStore
  @Published var settings: Settings
  @Published var resolvedTheme: ResolvedTheme
  @Published var nameMode: NameMode?
  @Published var nameDraft = ""
  @Published var families: [String] = []
  /// Vim and the view are each window's own once it is open: a change made here is handed to every open window.
  var applyVimMode: (Bool) -> Void = { _ in }
  var applyViewMode: (ViewMode) -> Void = { _ in }
  var pickMedia: (@escaping (BackgroundMedia?) -> Void) -> Void = { $0(nil) }

  init(store: SettingsStore, palette: Palette) {
    self.store = store
    settings = store.settings
    resolvedTheme = palette.resolvedTheme
  }

  var profile: AppearanceProfile { settings.activeProfile }
  /// What the controls show: the profile's theme, or the defaults of light or dark while it is still a default.
  var theme: CustomTheme { Palette.resolvedCustomTheme(settings, resolvedTheme) }
  /// The colours the app works out when none of the single ones is chosen: what "Automatic" shows.
  var automatic: Palette {
    var plain = theme
    for (_, path) in CustomTheme.ownColors { plain[keyPath: path] = nil }
    return Palette(theme: plain, resolvedTheme: resolvedTheme)
  }

  func refresh(palette: Palette) {
    let before = settings.activeAppearanceProfileId
    settings = store.settings
    resolvedTheme = palette.resolvedTheme
    if settings.activeAppearanceProfileId != before { nameMode = nil; nameDraft = "" }
  }

  // MARK: general

  func setVimMode(_ on: Bool) {
    try? store.mutate(.vimMode(on))
    applyVimMode(on)
  }

  func setCorrections(_ on: Bool) {
    try? store.mutate(.correctionsEnabled(on))
  }

  func setViewMode(_ mode: ViewMode) {
    try? store.mutate(.viewMode(mode))
    applyViewMode(mode)
  }

  // MARK: the profile's look

  /// A change to some of the profile's own values, saved at once.
  func patch(_ change: (inout CustomTheme) -> Void) {
    var stored = settings.activeProfile.customTheme
    change(&stored)
    guard stored != settings.activeProfile.customTheme else { return }
    try? store.mutate(.activeProfileCustomTheme(stored))
  }

  static func copyColors(from base: CustomTheme, to theme: inout CustomTheme) {
    theme.backgroundMode = base.backgroundMode; theme.backdropMode = base.backdropMode
    theme.windowBorderVisible = base.windowBorderVisible; theme.windowBorderColor = base.windowBorderColor
    theme.windowBorderWidth = base.windowBorderWidth; theme.textColor = base.textColor
    theme.backgroundColor = base.backgroundColor; theme.headerBackgroundColor = base.headerBackgroundColor
    theme.footerBackgroundColor = base.footerBackgroundColor; theme.accentColor = base.accentColor
    theme.backgroundOpacity = base.backgroundOpacity; theme.headerBackgroundOpacity = base.headerBackgroundOpacity
    theme.footerBackgroundOpacity = base.footerBackgroundOpacity; theme.backgroundMedia = base.backgroundMedia
    theme.backgroundMediaBlur = base.backgroundMediaBlur
    for (_, path) in CustomTheme.ownColors { theme[keyPath: path] = base[keyPath: path] }
  }

  /// System, Light or Dark. A profile still on a default palette takes the palette of what it now is.
  func setThemeMode(_ mode: ThemeMode) {
    let wasDefault = Palette.hasDefaultColors(theme)
    let next: ResolvedTheme = mode == .system ? resolvedTheme : (mode == .light ? .light : .dark)
    try? store.mutate(.activeProfileTheme(mode))
    settings = store.settings
    if wasDefault { patch { Self.copyColors(from: .defaults(next), to: &$0) } }
  }

  func reset() {
    let mode = profile.theme
    let base: ResolvedTheme = mode == .light ? .light : mode == .dark ? .dark : resolvedTheme
    try? store.mutate(.activeProfileCustomTheme(.defaults(base)))
  }

  // MARK: profiles

  func switchProfile(_ id: String) {
    nameMode = nil; nameDraft = ""
    try? store.mutate(.switchProfile(id))
  }
  func startNameEdit(_ mode: NameMode) {
    nameDraft = mode == .rename ? profile.name : ""
    nameMode = mode
  }
  func submitName() {
    let name = Settings.trim(nameDraft)
    guard !name.isEmpty, let mode = nameMode else { return }
    if mode == .create {
      try? store.mutate(.createProfile(id: UUID().uuidString.lowercased(), name: name, resolvedTheme: resolvedTheme))
    } else {
      try? store.mutate(.renameProfile(id: profile.id, name: name))
    }
    nameMode = nil; nameDraft = ""
  }
  func duplicate() {
    try? store.mutate(.duplicateProfile(id: profile.id, newID: UUID().uuidString.lowercased()))
  }
  func delete() {
    try? store.mutate(.deleteProfile(profile.id))
  }

  // MARK: fonts

  /// The families installed on this Mac, sorted, each once.
  func loadFonts() {
    guard families.isEmpty else { return }
    var seen = Set<String>(), found: [String] = []
    for family in NSFontManager.shared.availableFontFamilies {
      guard let local = CustomTheme.localFontFamily("local:" + family) else { continue }
      let name = String(local.dropFirst(6))
      if seen.insert(name).inserted { found.append(name) }
    }
    families = found.sorted { $0.localizedCompare($1) == .orderedAscending }
  }

  /// A number without ".0" on a whole one.
  static func number(_ value: Double) -> String {
    value == value.rounded() ? String(Int(value)) : String(value)
  }
}
