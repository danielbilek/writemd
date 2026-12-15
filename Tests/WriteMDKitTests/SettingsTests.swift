import AppKit
import Foundation
import Testing
@testable import WriteMDKit

@MainActor struct SettingsTests {
  @Test func aWorktreesDevAppKeepsItsSettingsInAFolderOfItsOwn() {
    #expect(SettingsStore.devFolder(bundleIdentifier: "app.writemd.desktop.native-dev") == "write-md-native-dev")
    #expect(SettingsStore.devFolder(bundleIdentifier: "app.writemd.desktop.native-dev.find-replace") == "write-md-native-dev-find-replace")
    #expect(SettingsStore.devFolder(bundleIdentifier: "app.writemd.desktop.native-dev.") == "write-md-native-dev")
    #expect(SettingsStore.devFolder(bundleIdentifier: nil) == "write-md-native-dev")
    #expect(SettingsStore.devFolder(bundleIdentifier: "com.apple.dt.xctest.tool") == "write-md-native-dev")
  }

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

  @Test func whatIsReadOnTheBackgroundFollowsWhatIsSeenOfIt() {
    // a light colour at 15% over the dark behind it: what is seen is dark, and the lesser text stays light on it
    var theme = CustomTheme.dark
    theme.backgroundColor = "#f5f0e6"; theme.backgroundOpacity = 0.15; theme.textColor = "#f2f2f7"
    let faint = Palette(theme: theme, resolvedTheme: .dark)
    #expect(faint.darkBackground)
    let seen = RGB(hex: "#1e1e26")!.mixed(with: RGB(hex: "#f5f0e6")!, 0.15)
    func rgb(_ color: NSColor) -> RGB {
      let c = color.usingColorSpace(.sRGB)!
      return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    #expect(rgb(faint.textSecondary).contrast(with: seen) >= 3)
    #expect(rgb(faint.footerTextSecondary).contrast(with: seen) >= 3)
    #expect(rgb(faint.headerTextSecondary).contrast(with: seen) >= 3)
    // the same colour at full opacity is a light background, as it was
    theme.backgroundOpacity = 1; theme.textColor = "#1c1c1e"
    let solid = Palette(theme: theme, resolvedTheme: .dark)
    #expect(!solid.darkBackground)
    #expect(rgb(solid.textSecondary).contrast(with: RGB(hex: "#f5f0e6")!) >= 3)
    // regions: the strip at the top is read on its own colour only as far as that colour is seen
    theme.backgroundMode = .regions; theme.headerBackgroundColor = "#000000"; theme.headerBackgroundOpacity = 1
    #expect(rgb(Palette(theme: theme, resolvedTheme: .dark).headerTextSecondary).contrast(with: RGB(0, 0, 0)) >= 3)
  }

  @Test func thePopupStaysInsideTheWindow() {
    let bounds = CGRect(x: 0, y: 0, width: 900, height: 420), size = CGSize(width: 240, height: 230)
    // room under the click: its top left corner at the click
    #expect(CorrectionPopupController.frame(size: size, click: CGPoint(x: 300, y: 380), in: bounds) == CGRect(x: 300, y: 150, width: 240, height: 230))
    // too far right: moved left to fit
    #expect(CorrectionPopupController.frame(size: size, click: CGPoint(x: 820, y: 380), in: bounds).maxX == 892)
    // no room under it: above the click
    let above = CorrectionPopupController.frame(size: size, click: CGPoint(x: 820, y: 60), in: bounds)
    #expect(above.minY == 74)
    #expect(bounds.contains(above))
    // a window too small for it: as much inside as can be, from the bottom left
    let small = CorrectionPopupController.frame(size: size, click: CGPoint(x: 100, y: 100), in: CGRect(x: 0, y: 0, width: 200, height: 200))
    #expect(small.origin == CGPoint(x: 8, y: 8))
  }

  @Test func thePicturesBlurIsKeptAndAFileWithoutItHasNone() {
    #expect(CustomTheme(json: [:]).backgroundMediaBlur == 0)                       // a file of before there was one
    #expect(CustomTheme(json: ["backgroundMediaBlur": 12]).backgroundMediaBlur == 12)
    #expect(CustomTheme(json: ["backgroundMediaBlur": 500]).backgroundMediaBlur == 40)
    #expect(CustomTheme(json: ["backgroundMediaBlur": -3]).backgroundMediaBlur == 0)
    #expect(CustomTheme(json: ["backgroundMediaBlur": "much"]).backgroundMediaBlur == 0)
    var theme = CustomTheme.dark
    theme.backgroundMediaBlur = 18
    #expect(CustomTheme(json: theme.json).backgroundMediaBlur == 18)
  }

  @Test func whatIsReadOverAPictureFollowsThePicture() throws {
    // white above, black below
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setFill(); NSRect(x: 0, y: 0, width: 400, height: 200).fill()
    NSColor.white.setFill(); NSRect(x: 0, y: 200, width: 400, height: 200).fill()
    NSGraphicsContext.restoreGraphicsState()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("half.png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)

    let colors = try #require(PictureColors.of(path: url.path))
    #expect(colors.top.luminance > 0.9)
    #expect(colors.bottom.luminance < 0.05)
    #expect(colors.whole.luminance > 0.1 && colors.whole.luminance < 0.5)
    #expect(PictureColors.of(path: folder.appendingPathComponent("none.png").path) == nil)

    func rgb(_ color: NSColor) -> RGB {
      let c = color.usingColorSpace(.sRGB)!
      return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    // the default dark profile with this picture behind it and nothing over it
    var theme = CustomTheme.dark
    theme.backgroundMedia = BackgroundMedia(id: "half", name: "half.png", path: url.path, kind: .image)
    theme.accentColor = "#e8e8ff"   // an accent as light as the top of the picture
    let palette = Palette(theme: theme, resolvedTheme: .dark)
    // the name at the top is read on white, the status bar on black
    #expect(rgb(palette.headerTextSecondary).contrast(with: colors.top) >= 3)
    #expect(rgb(palette.footerTextSecondary).contrast(with: colors.bottom) >= 3)
    #expect(rgb(palette.headerTextSecondary).luminance < rgb(palette.footerTextSecondary).luminance)
    #expect(rgb(palette.onFooter(palette.warning)).contrast(with: colors.bottom) >= 3)
    // the accent is the person's own choice and is used as it is, readable or not
    #expect(rgb(palette.accent) == RGB(hex: "#e8e8ff")!)
  }

  @Test func aColourOfItsOwnIsKeptAndNoneIsTheAppsToWorkOut() {
    // a file of before there were any: none chosen, and everything as it was
    let plain = CustomTheme(json: CustomTheme.dark.json)
    #expect(!plain.hasOwnColors)
    #expect(plain == .dark)
    #expect(Palette.hasDefaultColors(plain))
    func rgb(_ color: NSColor) -> RGB {
      let c = color.usingColorSpace(.sRGB)!
      return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    let automatic = Palette(theme: .dark, resolvedTheme: .dark)
    #expect(rgb(automatic.heading) == RGB(hex: "#ebebf5")!)    // the text's
    #expect(rgb(automatic.link) == RGB(hex: "#7c83ff")!)       // the accent's
    #expect(rgb(automatic.cursor) == RGB(hex: "#7c83ff")!)
    #expect(automatic.mark.alphaComponent < 0.4)                 // the text's, faded
    #expect(automatic.chosenMark == nil && automatic.chosenCursor == nil)
    #expect(automatic.selection.isSame(as: automatic.accentSoft))

    var theme = CustomTheme.dark
    theme.headingColor = "#ff0000"; theme.linkColor = "#00ff00"; theme.markColor = "#0000ff"; theme.codeBackgroundColor = "#111111"
    theme.selectionColor = "#222222"; theme.cursorColor = "#ffff00"; theme.titleColor = "#abcdef"; theme.statusTextColor = "#fedcba"
    let read = CustomTheme(json: theme.json)
    #expect(read == theme)
    #expect(read.hasOwnColors)
    #expect(!Palette.hasDefaultColors(read))                     // it is not followed into light and dark any more
    let chosen = Palette(theme: read, resolvedTheme: .dark)
    #expect(rgb(chosen.heading) == RGB(hex: "#ff0000")!)
    #expect(rgb(chosen.link) == RGB(hex: "#00ff00")!)
    #expect(rgb(chosen.mark) == RGB(hex: "#0000ff")! && chosen.mark.alphaComponent == 1)
    #expect(rgb(chosen.codeBg) == RGB(hex: "#111111")! && chosen.codeBg.alphaComponent == 1)
    #expect(rgb(chosen.selection) == RGB(hex: "#222222")!)
    #expect(rgb(chosen.cursor) == RGB(hex: "#ffff00")!)
    #expect(rgb(chosen.cursorForeground) == RGB(0x1C, 0x1C, 0x1E))   // a dark letter on a light cursor
    #expect(rgb(chosen.headerTextSecondary) == RGB(hex: "#abcdef")!)
    #expect(rgb(chosen.footerTextSecondary) == RGB(hex: "#fedcba")!)
    #expect(rgb(chosen.accent) == RGB(hex: "#7c83ff")!)          // the accent is still itself

    // what is not a colour is none chosen
    #expect(CustomTheme(json: ["linkColor": "blue"]).linkColor == nil)
    #expect(CustomTheme(json: ["linkColor": NSNull()]).linkColor == nil)
    #expect(CustomTheme(json: ["linkColor": "#AABBCC"]).linkColor == "#aabbcc")
  }

  @Test func aTaskInTheBulletListHasItsBoxAndNoBullet() {
    let renderer = PreviewRenderer(palette: Palette(theme: .dark, resolvedTheme: .dark), images: PreviewImages())
    let shown = renderer.render("- [ ] to do\n- [x] done\n- plain\n\n1. [ ] numbered task\n")
    let text = shown.string
    func attachments(in line: String) -> Int {
      let range = (text as NSString).lineRange(for: (text as NSString).range(of: line))
      var count = 0
      shown.enumerateAttribute(.attachment, in: range) { value, _, _ in if value != nil { count += 1 } }
      return count
    }
    func line(_ containing: String) -> String {
      (text as NSString).substring(with: (text as NSString).lineRange(for: (text as NSString).range(of: containing)))
    }
    // a task: a box, and no bullet beside it; the brackets are gone from the text
    #expect(attachments(in: "to do") == 1 && attachments(in: "done") == 1)
    #expect(!line("to do").contains("•") && !line("done").contains("•"))
    #expect(!text.contains("[ ]") && !text.contains("[x]"))
    // an item that is no task keeps its bullet and has no box
    #expect(line("plain").contains("•") && attachments(in: "plain") == 0)
    // a numbered task keeps its number, with the box after it
    #expect(line("numbered task").contains("1.") && attachments(in: "numbered task") == 1)
  }
}
