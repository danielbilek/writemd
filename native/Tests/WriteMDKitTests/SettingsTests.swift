import AppKit
import Foundation
import Testing
@testable import WriteMDKit

@MainActor struct SettingsTests {
  @Test func nothingReadsAsTheDefaults() {
    let settings = Settings(json: nil)
    #expect(settings.appearanceProfiles.count == 1)
    #expect(settings.appearanceProfiles[0].id == "default")
    #expect(settings.appearanceProfiles[0].name == "Default")
    #expect(settings.appearanceProfiles[0].theme == .dark)   // the settings of before profiles were dark
    #expect(settings.appearanceProfiles[0].customTheme == .dark)
    #expect(settings.viewMode == .unified)
    #expect(settings.vimMode == false)
    #expect(settings.correctionsEnabled == true)
  }

  @Test func wrongValuesTakeTheirDefaultsAndNumbersAreClamped() {
    let theme = CustomTheme(json: [
      "textColor": "#ABCDEF", "accentColor": "red", "fontSize": 99, "lineHeight": 0.1, "contentWidth": "wide",
      "windowBorderWidth": 0.1, "backgroundOpacity": 2, "backdropMode": "frosted", "backgroundMode": "regions",
      "windowBorderVisible": 1, "fontFamily": "local:  My Font  ",
    ] as [String: Any])
    #expect(theme.textColor == "#abcdef")
    #expect(theme.accentColor == "#7c83ff")
    #expect(theme.fontSize == 24)
    #expect(theme.lineHeight == 1.2)
    #expect(theme.contentWidth == 720)
    #expect(theme.windowBorderWidth == 0.5)
    #expect(theme.backgroundOpacity == 1)
    #expect(theme.backdropMode == .glass)
    #expect(theme.backgroundMode == .regions)
    #expect(theme.windowBorderVisible == false)   // a number is not true or false
    #expect(theme.fontFamily == "local:My Font")
  }

  @Test func headerAndFooterFallBackToTheBackground() {
    let theme = CustomTheme(json: ["backgroundColor": "#112233", "backgroundOpacity": 0.4] as [String: Any])
    #expect(theme.headerBackgroundColor == "#112233")
    #expect(theme.footerBackgroundColor == "#112233")
    #expect(theme.headerBackgroundOpacity == 0.4)
    #expect(theme.footerBackgroundOpacity == 0.4)
  }

  @Test func mediaMustBeOfAKindItsNameSays() {
    #expect(BackgroundMedia(json: ["id": "a1", "name": "x.mp4", "path": "/t/x.mp4", "kind": "video"]) != nil)
    #expect(BackgroundMedia(json: ["id": "a1", "name": "x.mp4", "path": "/t/x.mp4", "kind": "image"]) == nil)
    #expect(BackgroundMedia(json: ["id": "A1", "name": "x.png", "path": "/t/x.png", "kind": "image"]) == nil)
    #expect(BackgroundMedia(json: ["id": "a1", "name": "x.txt", "path": "/t/x.txt", "kind": "image"]) == nil)
  }

  @Test func profileIDsAreMadeUnique() {
    let settings = Settings(json: ["appearanceProfiles": [["id": "a"], ["id": "a"], ["id": "bad id"]], "activeAppearanceProfileId": "zzz"])
    #expect(settings.appearanceProfiles.map(\.id) == ["a", "a-2", "profile-3"])
    #expect(settings.appearanceProfiles.map(\.name) == ["Profile 1", "Profile 2", "Profile 3"])
    #expect(settings.activeAppearanceProfileId == "a")
  }

  @Test func settingsSurviveBeingWrittenAndReadBack() throws {
    var settings = Settings.default
    settings = try settings.applying(.createProfile(id: "p2", name: "  Night  ", resolvedTheme: .light))
    settings = try settings.applying(.vimMode(true))
    let data = try JSONSerialization.data(withJSONObject: settings.json)
    #expect(Settings(json: try JSONSerialization.jsonObject(with: data)) == settings)
  }

  @Test func profileChanges() throws {
    var s = Settings.default
    s = try s.applying(.createProfile(id: "p2", name: "", resolvedTheme: .light))
    #expect(s.appearanceProfiles.last?.name == "New Profile")
    #expect(s.appearanceProfiles.last?.theme == .system)
    #expect(s.appearanceProfiles.last?.customTheme == .light)
    #expect(s.activeAppearanceProfileId == "p2")
    #expect(throws: SettingsError.profileIDInUse) { try s.applying(.createProfile(id: "p2", name: "x", resolvedTheme: .dark)) }
    s = try s.applying(.renameProfile(id: "p2", name: "   "))
    #expect(s.appearanceProfiles.last?.name == "New Profile")
    s = try s.applying(.duplicateProfile(id: "p2", newID: "p3"))
    #expect(s.appearanceProfiles.last?.name == "New Profile Copy")
    #expect(s.activeAppearanceProfileId == "p3")
    s = try s.applying(.deleteProfile("p3"))
    #expect(s.activeAppearanceProfileId == "p2")   // the one now in its place, or the last
    s = try s.applying(.deleteProfile("p2"))
    s = try s.applying(.deleteProfile("default"))
    #expect(s.appearanceProfiles.count == 1)       // the last profile stays
    s = try s.applying(.switchProfile("nope"))
    #expect(s.activeAppearanceProfileId == "default")
  }

  @Test func thePaletteIsWorkedOutAsTheElectronAppDid() {
    let palette = Palette(theme: .dark, resolvedTheme: .dark)
    #expect(palette.darkBackground)
    // #ebebf5 mixed 30% towards #1e1e26
    #expect(palette.textSecondary.isSame(as: RGB(hex: "#aeaeb7")!.color()))
    #expect(palette.codeBg.isSame(as: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.07)))
    #expect(palette.accentSoft.isSame(as: RGB(hex: "#7c83ff")!.color(0.18)))
    #expect(palette.accentForeground.isSame(as: .white))
    #expect(palette.bg.alphaComponent == 0)
    #expect(palette.success.isSame(as: RGB(hex: "#30d158")!.color()))
    let light = Palette(theme: .light, resolvedTheme: .light)
    #expect(!light.darkBackground)
    #expect(light.border.isSame(as: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08)))
    #expect(light.error.isSame(as: RGB(hex: "#ff3b30")!.color()))
  }

  @Test func mixingRoundsAsHexStringsDid() {
    #expect(RGB(hex: "#ebebf5")!.mixed(with: RGB(hex: "#1e1e26")!, 0.3).hex == "#aeaeb7")
    #expect(RGB(hex: "#000000")!.mixed(with: RGB(hex: "#ffffff")!, 0.5).hex == "#808080")
  }

  @Test func aColourTooCloseToItsBackgroundIsMovedUntilItReads() {
    let background = RGB(hex: "#1e1e26")!
    let faint = RGB(hex: "#222230")!
    let readable = faint.readable(on: background, dark: true, minimum: 3)
    #expect(readable.contrast(with: background) >= 3)
    #expect(RGB(hex: "#ffffff")!.readable(on: background, dark: true) == RGB(hex: "#ffffff")!)
  }

  @Test func anUntouchedPaletteFollowsLightAndDark() {
    var settings = Settings.default
    settings.appearanceProfiles[0].theme = .system
    #expect(Palette(settings: settings, systemIsDark: false).theme.textColor == "#1c1c1e")
    #expect(Palette(settings: settings, systemIsDark: true).theme.textColor == "#ebebf5")
    settings.appearanceProfiles[0].customTheme.accentColor = "#ff0000"
    #expect(Palette(settings: settings, systemIsDark: false).theme.textColor == "#ebebf5")   // changed: it stays as it is
  }

  @Test func theStoreKeepsTenRecentFilesNewestFirst() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)/config.json")
    let store = SettingsStore(fileURL: url)
    for i in 0..<12 { store.addRecentFile(path: "/tmp/f\(i).md") }
    store.addRecentFile(path: "/tmp/f5.md")
    #expect(store.recentFiles.count == 10)
    #expect(store.recentFiles[0].path == "/tmp/f5.md")
    #expect(store.recentFiles[0].name == "f5.md")
    #expect(store.recentFiles.filter { $0.path == "/tmp/f5.md" }.count == 1)
    try store.mutate(.vimMode(true))
    let again = SettingsStore(fileURL: url)
    #expect(again.settings.vimMode)
    #expect(again.recentFiles == store.recentFiles)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
  }

  /// The settings the Electron app has written on this Mac, if it has: every profile is read, and nothing is written.
  @Test func theElectronAppsOwnFileIsRead() throws {
    let real = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("write-md/config.json")
    guard let data = try? Data(contentsOf: real), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let raw = root["settings"] as? [String: Any], let rawProfiles = raw["appearanceProfiles"] as? [[String: Any]] else { return }
    let settings = Settings(json: raw)
    #expect(settings.appearanceProfiles.count == rawProfiles.count)
    for (profile, source) in zip(settings.appearanceProfiles, rawProfiles) {
      #expect(profile.id == source["id"] as? String)
      #expect(profile.name == source["name"] as? String)
      let theme = source["customTheme"] as? [String: Any] ?? [:]
      #expect(profile.customTheme.accentColor == theme["accentColor"] as? String)
      #expect(profile.customTheme.fontFamily == theme["fontFamily"] as? String)
      #expect((profile.customTheme.backgroundMedia != nil) == (theme["backgroundMedia"] is [String: Any]))
    }
  }
}

extension NSColor {
  func isSame(as other: NSColor) -> Bool {
    guard let a = usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) < 0.003 && abs(a.greenComponent - b.greenComponent) < 0.003
      && abs(a.blueComponent - b.blueComponent) < 0.003 && abs(a.alphaComponent - b.alphaComponent) < 0.003
  }
}
