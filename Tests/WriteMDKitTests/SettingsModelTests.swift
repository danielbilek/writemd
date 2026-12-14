import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the Settings window does to the settings, control by control.
@MainActor struct SettingsModelTests {
  let folder: URL
  let store: SettingsStore
  let model: SettingsModel

  init() {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    model = SettingsModel(store: store, palette: Palette(settings: store.settings, systemIsDark: true))
  }

  func sync(systemIsDark: Bool = true) { model.refresh(palette: Palette(settings: store.settings, systemIsDark: systemIsDark)) }

  @Test func everyChangeIsSavedAtOnce() {
    model.patch { $0.fontSize = 19 }
    #expect(SettingsStore(fileURL: store.fileURL).settings.activeProfile.customTheme.fontSize == 19)
  }

  @Test func anUntouchedProfileTakesThePaletteOfTheModeItIsSwitchedTo() {
    model.setThemeMode(.light)
    sync()
    #expect(store.settings.activeProfile.theme == .light)
    #expect(store.settings.activeProfile.customTheme.textColor == "#1c1c1e")
    #expect(store.settings.activeProfile.customTheme.backgroundColor == "#ffffff")
    #expect(model.resolvedTheme == .light)
  }

  @Test func aChangedProfileKeepsItsColoursWhenItsModeChanges() {
    model.patch { $0.accentColor = "#ff0000" }
    sync()
    model.setThemeMode(.light)
    sync()
    #expect(store.settings.activeProfile.customTheme.textColor == "#ebebf5")
    #expect(store.settings.activeProfile.customTheme.accentColor == "#ff0000")
  }

  @Test func resetGivesTheDefaultsOfTheProfilesMode() {
    model.patch { $0.accentColor = "#ff0000"; $0.fontSize = 22; $0.fontFamily = "mono" }
    sync()
    model.reset()
    #expect(store.settings.activeProfile.customTheme == .dark)
    try? store.mutate(.activeProfileTheme(.system))
    sync(systemIsDark: false)
    model.reset()
    #expect(store.settings.activeProfile.customTheme == .light)   // on System: what the system is now
  }

  @Test func profilesAreMadeRenamedCopiedAndDeleted() {
    model.startNameEdit(.create)
    #expect(model.nameDraft == "")
    model.nameDraft = "   "
    model.submitName()
    #expect(store.settings.appearanceProfiles.count == 1)   // a blank name does nothing
    #expect(model.nameMode == .create)
    model.nameDraft = "  Night  "
    model.submitName()
    sync()
    #expect(store.settings.appearanceProfiles.map(\.name) == ["Default", "Night"])
    #expect(model.profile.name == "Night")
    #expect(model.profile.theme == .system)
    #expect(model.profile.id.wholeMatch(of: /[0-9a-f-]{36}/) != nil)
    #expect(model.nameMode == nil)

    model.startNameEdit(.rename)
    #expect(model.nameDraft == "Night")
    model.nameDraft = "Dusk"
    model.submitName()
    sync()
    #expect(model.profile.name == "Dusk")

    model.duplicate()
    sync()
    #expect(store.settings.appearanceProfiles.map(\.name) == ["Default", "Dusk", "Dusk Copy"])
    #expect(model.profile.name == "Dusk Copy")

    model.delete()
    sync()
    #expect(store.settings.appearanceProfiles.map(\.name) == ["Default", "Dusk"])
    #expect(model.profile.name == "Dusk")
    model.switchProfile(store.settings.appearanceProfiles[0].id)
    sync()
    #expect(model.profile.name == "Default")
  }

  @Test func installedFontsAreListedSortedEachOnce() {
    #expect(model.families.isEmpty)
    model.loadFonts()
    #expect(model.families.count > 10)
    #expect(model.families == model.families.sorted { $0.localizedCompare($1) == .orderedAscending })
    #expect(Set(model.families).count == model.families.count)
  }

  @Test func theGeneralSwitchesAreSavedAndHandedToTheOpenWindows() {
    var vim: [Bool] = [], views: [ViewMode] = []
    model.applyVimMode = { vim.append($0) }
    model.applyViewMode = { views.append($0) }
    model.setVimMode(true)
    model.setViewMode(.split)
    model.setCorrections(false)
    let saved = SettingsStore(fileURL: store.fileURL).settings
    #expect(saved.vimMode)
    #expect(saved.viewMode == .split)
    #expect(!saved.correctionsEnabled)
    #expect(vim == [true])
    #expect(views == [.split])
  }

  @Test func aChangeThatChangesNothingIsNotSaved() {
    model.patch { $0.fontSize = 16 }
    #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    model.patch { $0.fontSize = 17 }
    #expect(FileManager.default.fileExists(atPath: store.fileURL.path))
  }

  @Test func aColourOfItsOwnIsChosenAndGivenBack() {
    model.patch { $0.linkColor = "#00aa00" }
    sync()
    #expect(store.settings.activeProfile.customTheme.linkColor == "#00aa00")
    #expect(model.theme.linkColor == "#00aa00")
    // "Automatic" still shows what the app would make it: the accent
    #expect(model.automatic.link.isSame(as: model.automatic.accent))
    #expect(model.automatic.theme.linkColor == nil)
    model.patch { $0.linkColor = nil }
    sync()
    #expect(store.settings.activeProfile.customTheme.linkColor == nil)
    // Reset Profile takes them all away
    model.patch { $0.headingColor = "#123456"; $0.cursorColor = "#654321" }
    sync()
    model.reset()
    sync()
    #expect(!store.settings.activeProfile.customTheme.hasOwnColors)
  }

  @Test func numbersAreShownAsJavaScriptWroteThem() {
    #expect(SettingsModel.number(1) == "1")
    #expect(SettingsModel.number(1.5) == "1.5")
    #expect(SettingsModel.number(720) == "720")
  }
}
