/* The three tabs of the Settings window, in the system's own controls: General, Appearance and Typography. */
import AppKit
import SwiftUI
import WriteMDEditor

// A method of the model is never handed over by its name here (`set: model.setVimMode`): it is called in a closure
// (`set: { model.setVimMode($0) }`). Swift 6.3, which GitHub builds the release with, stops with an error of its own
// on the first form.

// MARK: rows

/// A colour well for one of a profile's colours, held as "#rrggbb".
private struct ColorRow: View {
  let label: String
  let value: String
  let onChange: (String) -> Void

  var body: some View {
    ColorPicker(label, selection: Binding(
      get: { Color(nsColor: (RGB(hex: value) ?? RGB(0, 0, 0)).color()) },
      set: { color in
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
        let hex = RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded())).hex
        if hex != value { onChange(hex) }
      }), supportsOpacity: false)
  }
}

private struct SliderRow: View {
  let label: String
  let value: Double
  let range: ClosedRange<Double>
  let step: Double
  let display: String
  let onChange: (Double) -> Void

  var body: some View {
    LabeledContent(label) {
      HStack(spacing: 8) {
        Slider(value: Binding(get: { value }, set: { next in
          // to the step, without the dust that adding fractions leaves
          let stepped = (next / step).rounded() * step
          let clean = (stepped * 1000).rounded() / 1000
          if clean != value { onChange(min(range.upperBound, max(range.lowerBound, clean))) }
        }), in: range)
          .frame(width: 170)
          .accessibilityLabel(label)
        Text(display).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
      }
    }
  }
}

private struct ProfileRow: View {
  @ObservedObject var model: SettingsModel
  let editable: Bool

  var body: some View {
    LabeledContent("Profile") {
      HStack(spacing: 6) {
        Picker("Profile", selection: Binding(get: { model.settings.activeAppearanceProfileId }, set: { model.switchProfile($0) })) {
          ForEach(model.settings.appearanceProfiles, id: \.id) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .fixedSize()
        if editable {
          Menu {
            Button("New Profile...") { model.startNameEdit(.create) }
            Button("Rename...") { model.startNameEdit(.rename) }
            Button("Duplicate") { model.duplicate() }
            Divider()
            Button("Delete", role: .destructive) { model.delete() }
              .disabled(model.settings.appearanceProfiles.count <= 1)
          } label: {
            Image(systemName: "ellipsis")
          }
          .menuIndicator(.hidden)
          .fixedSize()
          .accessibilityLabel("Profile actions")
        }
      }
    }
  }
}

/// A colour that is the app's to work out until one is chosen: the well shows what it is now, and Reset gives it back.
private struct OwnColorRow: View {
  let label: String
  var detail: String?
  let chosen: String?
  /// What the app makes it when none is chosen, and in a few words where that comes from.
  let automatic: NSColor
  let source: String
  /// The background's colour: what a faded automatic colour is seen over, so that the well shows it as it looks.
  let over: String
  let onChange: (String?) -> Void

  private var automaticHex: String {
    let c = automatic.usingColorSpace(.sRGB) ?? .gray
    let solid = RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    return (RGB(hex: over) ?? RGB(0, 0, 0)).mixed(with: solid, Double(c.alphaComponent)).hex
  }

  var body: some View {
    LabeledContent {
      HStack(spacing: 8) {
        if chosen == nil {
          Text(source.isEmpty ? "Automatic" : "Automatic · \(source)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
        } else {
          Button("Reset") { onChange(nil) }.controlSize(.small)
            .accessibilityLabel("Reset \(label) to automatic")
        }
        ColorRow(label: label, value: chosen ?? automaticHex) { onChange($0) }.labelsHidden()
      }
    } label: {
      Text(label)
      if let detail { Text(detail) }
    }
  }
}

private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

// MARK: general

struct GeneralSettingsTab: View {
  @ObservedObject var model: SettingsModel
  @State private var setup = AgentSetup.command
  /// The one last copied, so that its button says so until another is chosen.
  @State private var copied: AgentSetup?

  var body: some View {
    Form {
      Section {
        Toggle(isOn: Binding(get: { model.settings.vimMode }, set: { model.setVimMode($0) })) {
          Text("Vim mode")
          Text("Edit with Vim keys")
        }
        Toggle(isOn: Binding(get: { model.settings.correctionsEnabled }, set: { model.setCorrections($0) })) {
          Text("Check spelling")
          Text("Underline misspelled words as you write")
        }
      }
      Section {
        Picker(selection: Binding(get: { model.settings.viewMode }, set: { model.setViewMode($0) })) {
          Text("Editor").tag(ViewMode.unified)
          Text("Split").tag(ViewMode.split)
          Text("Preview").tag(ViewMode.preview)
        } label: {
          Text("View")
          Text("What a window shows")
        }
        .pickerStyle(.segmented)
      }
      Section {
        Toggle(isOn: Binding(get: { model.settings.agentAccess }, set: { model.setAgentAccess($0) })) {
          Text("Allow agents (MCP)")
          Text("An AI agent on this Mac can read and change what is open here. What it reads goes to that agent's provider.")
          Text(SettingsModel.agentHistoryNote)
        }
        if model.settings.agentAccess {
          let text = setup.text(program: SettingsModel.agentProgram)
          LabeledContent {
            HStack(spacing: 6) {
              Picker("Set up for", selection: $setup) {
                ForEach(AgentSetup.allCases) { Text($0.title).tag($0) }
              }
              .labelsHidden()
              .fixedSize()
              Button(copied == setup ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = setup
              }
            }
          } label: {
            Text("Connect an agent")
            Text(setup.hint)
          }
          // what will be copied, to read and to select
          Text(text)
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("What is copied")
        }
      }
    }
    .formStyle(.grouped)
  }
}

// MARK: appearance

struct AppearanceSettingsTab: View {
  @ObservedObject var model: SettingsModel

  var body: some View {
    let theme = model.theme
    let regions = theme.backgroundMode == .regions
    Form {
      Section {
        ProfileRow(model: model, editable: true)
        Picker(selection: Binding(get: { model.profile.theme }, set: { model.setThemeMode($0) })) {
          Text("System").tag(ThemeMode.system)
          Text("Light").tag(ThemeMode.light)
          Text("Dark").tag(ThemeMode.dark)
        } label: {
          Text("Base appearance")
          Text("Follow macOS or stay fixed")
        }
        .pickerStyle(.segmented)
      }

      Section("Surface") {
        Picker(selection: Binding(get: { theme.backgroundMode }, set: { mode in model.patch { $0.backgroundMode = mode } })) {
          Text("Unified").tag(BackgroundMode.unified)
          Text("Regions").tag(BackgroundMode.regions)
        } label: {
          Text("Layout")
          Text("One surface or separate window regions")
        }
        .pickerStyle(.segmented)
        SliderRow(label: regions ? "Editor opacity" : "Background opacity", value: theme.backgroundOpacity, range: 0...1, step: 0.01,
                  display: percent(theme.backgroundOpacity)) { v in model.patch { $0.backgroundOpacity = v } }
        if regions {
          SliderRow(label: "Header opacity", value: theme.headerBackgroundOpacity, range: 0...1, step: 0.01,
                    display: percent(theme.headerBackgroundOpacity)) { v in model.patch { $0.headerBackgroundOpacity = v } }
          SliderRow(label: "Footer opacity", value: theme.footerBackgroundOpacity, range: 0...1, step: 0.01,
                    display: percent(theme.footerBackgroundOpacity)) { v in model.patch { $0.footerBackgroundOpacity = v } }
        }
      }

      Section("Window") {
        LabeledContent {
          HStack(spacing: 6) {
            Button("Choose...") {
              model.pickMedia { media in if let media { model.patch { $0.backgroundMedia = media } } }
            }
            if theme.backgroundMedia != nil {
              Button("Remove") { model.patch { $0.backgroundMedia = nil } }
            }
          }
        } label: {
          Text("Background picture")
          Text(theme.backgroundMedia?.name ?? "None selected").lineLimit(1).truncationMode(.middle)
        }
        if theme.backgroundMedia?.kind == .image {
          SliderRow(label: "Picture blur", value: theme.backgroundMediaBlur, range: CustomTheme.backgroundMediaBlurRange, step: 1,
                    display: theme.backgroundMediaBlur == 0 ? "Off" : SettingsModel.number(theme.backgroundMediaBlur)) { v in
            model.patch { $0.backgroundMediaBlur = v }
          }
        }
        Picker(selection: Binding(get: { theme.backdropMode }, set: { mode in model.patch { $0.backdropMode = mode } })) {
          Text("Clear").tag(BackdropMode.clear)
          Text("Glass").tag(BackdropMode.glass)
        } label: {
          Text("Backdrop")
          Text("Native window material")
        }
        .pickerStyle(.segmented)
        Toggle("Window border", isOn: Binding(get: { theme.windowBorderVisible }, set: { on in model.patch { $0.windowBorderVisible = on } }))
        if theme.windowBorderVisible {
          ColorRow(label: "Border colour", value: theme.windowBorderColor) { v in model.patch { $0.windowBorderColor = v } }
          SliderRow(label: "Border width", value: theme.windowBorderWidth, range: 0.5...4, step: 0.5,
                    display: SettingsModel.number(theme.windowBorderWidth) + " px") { v in model.patch { $0.windowBorderWidth = v } }
        }
      }

      Section {
        HStack {
          Spacer()
          Button("Reset Profile to Defaults") { model.reset() }
            .accessibilityHint("Colours, window and typography go back to the \(model.profile.theme == .system ? model.resolvedTheme.rawValue : model.profile.theme.rawValue) defaults")
        }
      }
    }
    .formStyle(.grouped)
    .alert(model.nameMode == .rename ? "Rename Profile" : "New Profile",
           isPresented: Binding(get: { model.nameMode != nil }, set: { if !$0 { model.nameMode = nil } })) {
      TextField("Profile name", text: $model.nameDraft)
      Button(model.nameMode == .rename ? "Rename" : "Create") { model.submitName() }
        .disabled(Settings.trim(model.nameDraft).isEmpty)
      Button("Cancel", role: .cancel) { model.nameMode = nil }
    }
  }
}

// MARK: colours

struct ColoursSettingsTab: View {
  @ObservedObject var model: SettingsModel

  var body: some View {
    let theme = model.theme
    let regions = theme.backgroundMode == .regions
    let auto = model.automatic
    Form {
      Section {
        ProfileRow(model: model, editable: false)
      }
      Section("Base") {
        ColorRow(label: "Text", value: theme.textColor) { v in model.patch { $0.textColor = v } }
        // a colour chosen for a surface that is still see-through makes it show
        ColorRow(label: regions ? "Editor" : "Background", value: theme.backgroundColor) { v in
          let hidden = theme.backgroundOpacity == 0
          model.patch { $0.backgroundColor = v; if hidden { $0.backgroundOpacity = 1 } }
        }
        if regions {
          ColorRow(label: "Header", value: theme.headerBackgroundColor) { v in
            let hidden = theme.headerBackgroundOpacity == 0
            model.patch { $0.headerBackgroundColor = v; if hidden { $0.headerBackgroundOpacity = 1 } }
          }
          ColorRow(label: "Footer", value: theme.footerBackgroundColor) { v in
            let hidden = theme.footerBackgroundOpacity == 0
            model.patch { $0.footerBackgroundColor = v; if hidden { $0.footerBackgroundOpacity = 1 } }
          }
        }
        LabeledContent {
          ColorRow(label: "Accent", value: theme.accentColor) { v in model.patch { $0.accentColor = v } }.labelsHidden()
        } label: {
          Text("Accent")
          Text("What links, the cursor and the selection use when left on Automatic")
        }
      }
      Section("Writing") {
        OwnColorRow(label: "Headings", chosen: theme.headingColor, automatic: auto.heading, source: "text", over: theme.backgroundColor) { v in model.patch { $0.headingColor = v } }
        OwnColorRow(label: "Links", chosen: theme.linkColor, automatic: auto.link, source: "accent", over: theme.backgroundColor) { v in model.patch { $0.linkColor = v } }
        OwnColorRow(label: "Markdown marks", detail: "# ** ` [ ] and the like", chosen: theme.markColor, automatic: auto.mark, source: "faded text", over: theme.backgroundColor) { v in
          model.patch { $0.markColor = v }
        }
        OwnColorRow(label: "Code background", chosen: theme.codeBackgroundColor, automatic: auto.codeBg, source: "", over: theme.backgroundColor) { v in model.patch { $0.codeBackgroundColor = v } }
        OwnColorRow(label: "Selection", chosen: theme.selectionColor, automatic: auto.selection, source: "accent", over: theme.backgroundColor) { v in model.patch { $0.selectionColor = v } }
        OwnColorRow(label: "Cursor", chosen: theme.cursorColor, automatic: auto.cursor, source: "accent", over: theme.backgroundColor) { v in model.patch { $0.cursorColor = v } }
      }
      Section("Window") {
        OwnColorRow(label: "File name", chosen: theme.titleColor, automatic: auto.headerTextSecondary,
                    source: theme.backgroundMedia == nil ? "readable" : "readable on the picture", over: theme.backgroundColor) { v in model.patch { $0.titleColor = v } }
        OwnColorRow(label: "Status bar text", detail: "Word count, reading time, Vim badge", chosen: theme.statusTextColor,
                    automatic: auto.footerTextSecondary, source: theme.backgroundMedia == nil ? "readable" : "readable on the picture", over: theme.backgroundColor) { v in
          model.patch { $0.statusTextColor = v }
        }
      }
    }
    .formStyle(.grouped)
  }
}

// MARK: typography

struct TypographySettingsTab: View {
  @ObservedObject var model: SettingsModel

  static let presets: [(id: String, label: String)] = [
    ("system", "System"), ("avenir", "Avenir"), ("humanist", "Humanist"), ("serif", "Serif"), ("book", "Book"),
    ("contemporary-serif", "Contemporary"), ("mono", "Mono"), ("typewriter", "Typewriter"),
  ]

  private func face(_ id: String, size: CGFloat) -> Font {
    var look = EditorTheme()
    look.fontFamily = DocumentWindowController.editorFont(id)
    return Font(look.font(size: size, weight: .regular, italic: false, monospace: false))
  }

  private func presetButton(_ preset: (id: String, label: String), selected: Bool) -> some View {
    Button { model.patch { $0.fontFamily = preset.id } } label: {
      VStack(spacing: 2) {
        Text("Ag").font(face(preset.id, size: 19)).foregroundStyle(.primary)
        Text(preset.label).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
      }
      .frame(maxWidth: .infinity, minHeight: 50)
      .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
      .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(preset.label)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  var body: some View {
    let theme = model.theme
    let local = theme.fontFamily.hasPrefix("local:") ? String(theme.fontFamily.dropFirst(6)) : ""
    let missing = !local.isEmpty && !model.families.isEmpty && !model.families.contains(local)
    Form {
      Section {
        ProfileRow(model: model, editable: false)
      }
      Section("Typeface") {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
          ForEach(Self.presets, id: \.id) { preset in presetButton(preset, selected: theme.fontFamily == preset.id) }
        }
        .padding(.vertical, 2)
        Picker(selection: Binding(get: { local }, set: { family in
          if !family.isEmpty { model.patch { $0.fontFamily = "local:" + family } }
        })) {
          Text("None").tag("")
          if missing { Text("\(local) (not installed)").tag(local) }
          Divider()
          ForEach(model.families, id: \.self) { Text($0).tag($0) }
        } label: {
          Text("Installed font")
          Text("Any font on this Mac")
        }
      }
      Section("Rhythm") {
        SliderRow(label: "Font size", value: theme.fontSize, range: 12...24, step: 1,
                  display: SettingsModel.number(theme.fontSize) + " px") { v in model.patch { $0.fontSize = v } }
        SliderRow(label: "Line height", value: theme.lineHeight, range: 1.2...2.4, step: 0.05,
                  display: String(format: "%.2f", theme.lineHeight)) { v in model.patch { $0.lineHeight = v } }
        SliderRow(label: "Content width", value: theme.contentWidth, range: 480...1200, step: 20,
                  display: SettingsModel.number(theme.contentWidth) + " px") { v in model.patch { $0.contentWidth = v } }
      }
    }
    .formStyle(.grouped)
    .onAppear { model.loadFonts() }
  }
}
