/* The appearance panel: a floating sheet inside the window, over the text it changes, with one profile's look on
   three cards. Every control saves at once; Done only closes. As the Electron app's AppearanceModal.tsx and
   appearance.css, label for label and number for number. */
import AppKit
import SwiftUI
import WriteMDEditor

// MARK: the panel's own colours, light and dark

struct PanelColors {
  let background, label, secondary, separator, control, controlBorder, controlHover, fill, track: Color
  let swatchBorder, thumbBorder, selected, selectedLabel, button, buttonHover, buttonLabel, error, warning: Color
  let card, segmented, subcard, footer: Color
  let shadow: Double

  init(_ theme: ResolvedTheme, palette: Palette) {
    func hex(_ value: String, _ alpha: Double = 1) -> Color { Color(nsColor: (RGB(hex: value) ?? RGB(0, 0, 0)).color(alpha)) }
    func mix(_ a: String, _ b: String, _ weightOfA: Double) -> Color {
      Color(nsColor: (RGB(hex: b) ?? RGB(0, 0, 0)).mixed(with: RGB(hex: a) ?? RGB(0, 0, 0), weightOfA).color())
    }
    let dark = theme == .dark
    let panel = dark ? "#242428" : "#f5f5f7", controlHex = dark ? "#303035" : "#ffffff"
    background = hex(panel)
    label = hex(dark ? "#f2f2f7" : "#1c1c1e")
    secondary = hex(dark ? "#a1a1a8" : "#6e6e73")
    separator = dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12)
    control = hex(controlHex)
    controlBorder = dark ? Color.white.opacity(0.16) : Color.black.opacity(0.16)
    controlHover = hex(dark ? "#3a3a40" : "#eaeaee")
    fill = hex(dark ? "#8e8e93" : "#636366")
    track = hex(dark ? "#4b4b51" : "#c7c7cc")
    swatchBorder = dark ? Color.white.opacity(0.28) : Color.black.opacity(0.2)
    thumbBorder = dark ? Color.white.opacity(0.4) : Color.black.opacity(0.22)
    selected = hex(dark ? "#0a84ff" : "#007aff")
    selectedLabel = .white
    button = hex(dark ? "#e5e5ea" : "#1c1c1e")
    buttonHover = hex(dark ? "#ffffff" : "#3a3a3c")
    buttonLabel = hex(dark ? "#1c1c1e" : "#ffffff")
    error = Color(nsColor: palette.error)
    warning = Color(nsColor: palette.warning)
    card = hex(controlHex, 0.48)
    segmented = mix(controlHex, panel, 0.72)
    subcard = hex(panel, 0.72)
    footer = mix(panel, controlHex, 0.9)
    shadow = dark ? 0.35 : 0.15
  }
}

// MARK: the model

final class AppearanceModel: ObservableObject {
  enum NameMode { case create, rename }
  enum FontStatus { case idle, loading, loaded }

  let store: SettingsStore
  @Published var settings: Settings
  @Published var resolvedTheme: ResolvedTheme
  @Published var palette: Palette
  @Published var narrow = false
  @Published var menuOpen = false
  @Published var nameMode: NameMode?
  @Published var nameDraft = ""
  @Published var fontStatus = FontStatus.idle
  @Published var families: [String] = []
  @Published var fontSearch = ""
  var onClose: () -> Void = {}
  var onDrag: (CGSize, Bool) -> Void = { _, _ in }
  var pickMedia: (@escaping (BackgroundMedia?) -> Void) -> Void = { $0(nil) }

  init(store: SettingsStore, palette: Palette) {
    self.store = store
    settings = store.settings
    resolvedTheme = palette.resolvedTheme
    self.palette = palette
  }

  var profile: AppearanceProfile { settings.activeProfile }
  /// What the controls show: the profile's theme, or the defaults of light or dark while it is still a default.
  var theme: CustomTheme { Palette.resolvedCustomTheme(settings, resolvedTheme) }
  var colors: PanelColors { PanelColors(resolvedTheme, palette: palette) }

  func refresh(palette: Palette) {
    let before = settings.activeAppearanceProfileId
    settings = store.settings
    resolvedTheme = palette.resolvedTheme
    self.palette = palette
    if settings.activeAppearanceProfileId != before { nameMode = nil; nameDraft = ""; menuOpen = false }
  }

  /// A change to some of the profile's own values, saved at once.
  func patch(_ change: (inout CustomTheme) -> Void) {
    var stored = settings.activeProfile.customTheme
    change(&stored)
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
  }

  /// System, Light or Dark. A profile still on a default palette takes the palette of what it now is.
  func setThemeMode(_ mode: ThemeMode) {
    let wasDefault = Palette.hasDefaultColors(theme)
    let next: ResolvedTheme = mode == .system ? resolvedTheme : (mode == .light ? .light : .dark)
    try? store.mutate(.activeProfileTheme(mode))
    if wasDefault { patch { Self.copyColors(from: .defaults(next), to: &$0) } }
  }

  func reset() {
    let mode = profile.theme
    let base: ResolvedTheme = mode == .light ? .light : mode == .dark ? .dark : resolvedTheme
    try? store.mutate(.activeProfileCustomTheme(.defaults(base)))
  }

  func switchProfile(_ id: String) {
    menuOpen = false; nameMode = nil; nameDraft = ""
    try? store.mutate(.switchProfile(id))
  }
  func startNameEdit(_ mode: NameMode) {
    menuOpen = false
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
    menuOpen = false
    try? store.mutate(.duplicateProfile(id: profile.id, newID: UUID().uuidString.lowercased()))
  }
  func delete() {
    menuOpen = false
    try? store.mutate(.deleteProfile(profile.id))
  }

  func browseFonts() {
    guard fontStatus != .loading else { return }
    fontStatus = .loading
    var seen = Set<String>(), found: [String] = []
    for family in NSFontManager.shared.availableFontFamilies {
      guard let local = CustomTheme.localFontFamily("local:" + family) else { continue }
      let name = String(local.dropFirst(6))
      if seen.insert(name).inserted { found.append(name) }
    }
    families = found.sorted { $0.localizedCompare($1) == .orderedAscending }
    fontStatus = .loaded
  }

  var filteredFamilies: [String] {
    let query = Settings.trim(fontSearch).lowercased()
    return query.isEmpty ? families : families.filter { $0.lowercased().contains(query) }
  }

  /// Escape: the open menu first, then the panel.
  func escape() {
    if menuOpen { menuOpen = false } else { onClose() }
  }
}

// MARK: controls

private struct Hoverable<Content: View>: View {
  @State private var hovering = false
  let content: (Bool) -> Content
  var body: some View { content(hovering).onHover { hovering = $0 } }
}

private struct Segmented<Value: Equatable>: View {
  let colors: PanelColors
  let options: [(Value, String)]
  let selection: Value
  let action: (Value) -> Void

  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(options.enumerated()), id: \.offset) { _, option in
        Hoverable { hovering in
          Button { action(option.0) } label: {
            Text(option.1)
              .font(.system(size: 11, weight: option.0 == selection ? .semibold : .regular))
              .foregroundColor(option.0 == selection ? colors.selectedLabel : hovering ? colors.label : colors.secondary)
              .frame(maxWidth: .infinity, minHeight: 32)
              .background(RoundedRectangle(cornerRadius: 5).fill(option.0 == selection ? colors.selected : hovering ? colors.controlHover : .clear))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    }
    .padding(2)
    .background(RoundedRectangle(cornerRadius: 8).fill(colors.segmented))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(colors.controlBorder, lineWidth: 1))
  }
}

/// A round swatch that opens the system's colour panel, as `<input type="color">` did.
private struct ColorSwatch: NSViewRepresentable {
  let hex: String
  let border: NSColor
  let onChange: (String) -> Void

  final class Well: NSView {
    var hex = "#000000" { didSet { needsDisplay = true } }
    var border = NSColor.gray
    var onChange: (String) -> Void = { _ in }

    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 24) }
    override func draw(_ dirtyRect: NSRect) {
      let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
      (RGB(hex: hex) ?? RGB(0, 0, 0)).color().setFill()
      circle.fill()
      border.setStroke()
      circle.stroke()
    }
    override func mouseDown(with event: NSEvent) {
      let panel = NSColorPanel.shared
      panel.showsAlpha = false
      panel.setTarget(nil)
      panel.color = (RGB(hex: hex) ?? RGB(0, 0, 0)).color()
      panel.setTarget(self)
      panel.setAction(#selector(picked(_:)))
      panel.orderFront(nil)
    }
    @objc func picked(_ sender: NSColorPanel) {
      guard let c = sender.color.usingColorSpace(.sRGB) else { return }
      let value = RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded())).hex
      guard value != hex else { return }
      onChange(value)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
      super.viewWillMove(toWindow: newWindow)
      // the shared panel must not go on calling a swatch that is gone
      if newWindow == nil, NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.value(forKey: "target") as AnyObject? === self {
        NSColorPanel.shared.setTarget(nil)
      }
    }
  }

  func makeNSView(context: Context) -> Well { Well() }
  func updateNSView(_ view: Well, context: Context) {
    view.hex = hex
    view.border = border
    view.onChange = onChange
  }
}

private struct ColorRow: View {
  let colors: PanelColors
  let label: String
  let value: String
  let swatchBorder: NSColor
  let onChange: (String) -> Void

  var body: some View {
    HStack(spacing: 12) {
      Text(label).foregroundColor(colors.label)
      Spacer(minLength: 0)
      HStack(spacing: 8) {
        Text(value.uppercased()).font(.system(size: 10, design: .monospaced)).kerning(0.2).foregroundColor(colors.secondary)
        ColorSwatch(hex: value, border: swatchBorder, onChange: onChange).frame(width: 24, height: 24)
      }
    }
    .frame(minHeight: 40)
  }
}

/// A slider drawn as the app's: a thin track and a small round thumb, moving in steps.
private struct RangeRow: View {
  let colors: PanelColors
  let label: String
  let value: Double
  let range: ClosedRange<Double>
  let step: Double
  let display: String
  let onChange: (Double) -> Void

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        Text(label).foregroundColor(colors.label)
        Spacer(minLength: 0)
        Text(display).font(.system(size: 10, design: .monospaced)).kerning(0.2).foregroundColor(colors.secondary)
      }
      GeometryReader { geometry in
        let width = max(1, geometry.size.width - 13)
        let fraction = (min(range.upperBound, max(range.lowerBound, value)) - range.lowerBound) / (range.upperBound - range.lowerBound)
        ZStack(alignment: .leading) {
          RoundedRectangle(cornerRadius: 2).fill(colors.track).frame(height: 3)
          Circle().fill(colors.fill)
            .overlay(Circle().strokeBorder(colors.thumbBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .frame(width: 13, height: 13)
            .offset(x: width * fraction)
        }
        .frame(height: 14)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
          let raw = range.lowerBound + Double((drag.location.x - 6.5) / width) * (range.upperBound - range.lowerBound)
          let stepped = (range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step)
          // steps of 0.05 and 0.01 must not leave a tail of binary digits in the file
          let clean = (min(range.upperBound, max(range.lowerBound, stepped)) * 10000).rounded() / 10000
          if clean != value { onChange(clean) }
        })
      }
      .frame(height: 14)
    }
    .padding(.vertical, 12)
  }
}

private struct PlainButton: View {
  let colors: PanelColors
  let title: String
  var minHeight: CGFloat = 28
  var fontSize: CGFloat = 11
  var horizontal: CGFloat = 8
  var filled = true
  var disabled = false
  let action: () -> Void

  var body: some View {
    Hoverable { hovering in
      Button(action: action) {
        Text(title)
          .font(.system(size: fontSize))
          .foregroundColor(hovering ? colors.label : (filled && fontSize > 11 ? colors.label : colors.secondary))
          .lineLimit(1)
          .padding(.horizontal, horizontal)
          .frame(minHeight: minHeight)
          .frame(maxWidth: .infinity)
          .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? colors.controlHover : filled ? colors.control : .clear))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(colors.controlBorder, lineWidth: 1))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(disabled)
      .opacity(disabled ? 0.65 : 1)
    }
  }
}

private struct Separator: View {
  let colors: PanelColors
  var body: some View { Rectangle().fill(colors.separator).frame(height: 1) }
}

// MARK: the panel

struct AppearancePanel: View {
  @ObservedObject var model: AppearanceModel
  @State private var dragging = false

  private var colors: PanelColors { model.colors }
  private var theme: CustomTheme { model.theme }
  private var swatchBorder: NSColor { NSColor(colors.swatchBorder) }

  var body: some View {
    VStack(spacing: 0) {
      header
      heading.zIndex(1)
      ScrollView(.vertical) {
        VStack(spacing: 12) {
          baseCard
          canvasCard
          typographyCard
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .padding(.init(top: model.narrow ? 16 : 20, leading: model.narrow ? 16 : 24, bottom: model.narrow ? 16 : 24, trailing: model.narrow ? 16 : 24))
      }
      footer
    }
    .font(.system(size: 13))
    .background(colors.background)
    .clipShape(RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(colors.separator, lineWidth: 1))
    .environment(\.colorScheme, model.resolvedTheme == .dark ? .dark : .light)
  }

  private var header: some View {
    VStack(spacing: 0) {
      Text("Appearance").font(.system(size: 13, weight: .semibold)).kerning(-0.13).foregroundColor(colors.label)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      Separator(colors: colors)
    }
    .frame(height: 48)
    .contentShape(Rectangle())
    .onHover { inside in
      if inside { (dragging ? NSCursor.closedHand : NSCursor.openHand).set() } else { NSCursor.arrow.set() }
    }
    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
      .onChanged { drag in
        if !dragging { dragging = true; NSCursor.closedHand.set() }
        model.onDrag(drag.translation, false)
      }
      .onEnded { drag in
        dragging = false
        NSCursor.openHand.set()
        model.onDrag(drag.translation, true)
      })
  }

  private var headingCopy: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Theme").font(.system(size: model.narrow ? 18 : 20, weight: .semibold)).kerning(-0.6).foregroundColor(colors.label)
      Text("Design the window, editor surface, and reading experience.").font(.system(size: 11)).foregroundColor(colors.secondary)
    }
  }

  private var heading: some View {
    VStack(spacing: 0) {
      Group {
        if model.narrow {
          VStack(alignment: .leading, spacing: 8) { headingCopy; profileCard }
        } else {
          HStack(alignment: .center, spacing: 16) { headingCopy; Spacer(minLength: 0); profileCard.frame(width: 220) }
        }
      }
      .padding(.vertical, model.narrow ? 16 : 20)
      .padding(.horizontal, model.narrow ? 20 : 24)
      .frame(minHeight: model.narrow ? 72 : 80)
      Separator(colors: colors)
    }
  }

  private var profileCard: some View {
    VStack(spacing: 12) {
      HStack(spacing: 8) {
        HStack {
          Text(model.profile.name).font(.system(size: 12)).foregroundColor(colors.label).lineLimit(1)
          Spacer(minLength: 4)
          Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundColor(colors.secondary)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(RoundedRectangle(cornerRadius: 6).fill(colors.control))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(colors.controlBorder, lineWidth: 1))
        .overlay(PopUpAnchor(items: model.settings.appearanceProfiles.map { ($0.id, $0.name) }, selected: model.profile.id,
                             onPick: model.switchProfile))
        .accessibilityLabel("Appearance profile")

        PlainButton(colors: colors, title: "•••") { model.menuOpen.toggle() }
          .frame(width: 32)
          .accessibilityLabel("Profile actions")
          .overlay(alignment: .topTrailing) {
            if model.menuOpen { profileMenu.offset(y: 32).fixedSize() }
          }
      }
      if let mode = model.nameMode {
        VStack(spacing: 8) {
          NameField(text: $model.nameDraft, colors: colors, onSubmit: model.submitName)
            .frame(height: 32)
            .accessibilityLabel(mode == .create ? "New profile name" : "Profile name")
          HStack(spacing: 4) {
            PlainButton(colors: colors, title: "Save", action: model.submitName)
            PlainButton(colors: colors, title: "Cancel") { model.nameMode = nil }
          }
        }
      }
    }
  }

  private var profileMenu: some View {
    VStack(spacing: 0) {
      menuItem("New profile") { model.startNameEdit(.create) }
      menuItem("Rename") { model.startNameEdit(.rename) }
      menuItem("Duplicate") { model.duplicate() }
      menuItem("Delete", destructive: true, disabled: model.settings.appearanceProfiles.count <= 1) { model.delete() }
    }
    .padding(4)
    .frame(width: 144)
    .background(RoundedRectangle(cornerRadius: 8).fill(colors.background))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(colors.controlBorder, lineWidth: 1))
    .shadow(color: .black.opacity(model.resolvedTheme == .dark ? 0.25 : 0.1), radius: 16, y: 8)
  }

  private func menuItem(_ title: String, destructive: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
    Hoverable { hovering in
      Button(action: action) {
        Text(title).font(.system(size: 12)).foregroundColor(destructive ? colors.error : colors.label)
          .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
          .padding(.horizontal, 8)
          .background(RoundedRectangle(cornerRadius: 4).fill(hovering && !disabled ? colors.controlHover : .clear))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(disabled)
      .opacity(disabled ? 0.4 : 1)
    }
  }

  private func card<Content: View>(_ title: String, _ subtitle: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 13, weight: .semibold)).kerning(-0.13).foregroundColor(colors.label)
        Text(subtitle).font(.system(size: 11)).foregroundColor(colors.secondary)
      }
      content()
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10).fill(colors.card))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(colors.controlBorder, lineWidth: 1))
  }

  private func subcard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 0) { content() }
      .padding(.vertical, 4).padding(.horizontal, 12)
      .background(RoundedRectangle(cornerRadius: 8).fill(colors.subcard))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(colors.separator, lineWidth: 1))
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundColor(colors.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// A label with a line of help under it, and a control at the right (under it in a narrow window).
  private func modeRow<Control: View>(_ label: String, _ help: String, @ViewBuilder control: () -> Control) -> some View {
    let copy = VStack(alignment: .leading, spacing: 2) {
      Text(label).foregroundColor(colors.label)
      Text(help).font(.system(size: 10)).foregroundColor(colors.secondary).lineLimit(1).truncationMode(.tail)
    }
    return Group {
      if model.narrow {
        VStack(alignment: .leading, spacing: 8) { copy; control() }
      } else {
        HStack(spacing: 16) { copy; Spacer(minLength: 0); control() }
      }
    }
    .frame(minHeight: 40)
  }

  private var baseCard: some View {
    card("Base appearance", "Choose whether this profile follows macOS or keeps a fixed appearance.") {
      Segmented(colors: colors, options: [(ThemeMode.system, "System"), (.light, "Light"), (.dark, "Dark")],
                selection: model.profile.theme, action: model.setThemeMode)
    }
  }

  private var canvasCard: some View {
    let regions = theme.backgroundMode == .regions
    return card("Canvas", "Build the surface behind your writing, from color through material.") {
      VStack(spacing: 16) {
        modeRow("Layout", "One surface or separate window regions") {
          Segmented(colors: colors, options: [(BackgroundMode.unified, "Unified"), (.regions, "Regions")],
                    selection: theme.backgroundMode) { mode in model.patch { $0.backgroundMode = mode } }
            .frame(width: model.narrow ? nil : 178)
        }

        VStack(spacing: 8) {
          sectionTitle("Palette")
          subcard {
            ColorRow(colors: colors, label: "Text", value: theme.textColor, swatchBorder: swatchBorder) { v in model.patch { $0.textColor = v } }
            Separator(colors: colors)
            ColorRow(colors: colors, label: regions ? "Editor" : "Background", value: theme.backgroundColor, swatchBorder: swatchBorder) { v in
              let opaque = theme.backgroundOpacity == 0
              model.patch { $0.backgroundColor = v; if opaque { $0.backgroundOpacity = 1 } }
            }
            if regions {
              Separator(colors: colors)
              ColorRow(colors: colors, label: "Header", value: theme.headerBackgroundColor, swatchBorder: swatchBorder) { v in
                let opaque = theme.headerBackgroundOpacity == 0
                model.patch { $0.headerBackgroundColor = v; if opaque { $0.headerBackgroundOpacity = 1 } }
              }
              Separator(colors: colors)
              ColorRow(colors: colors, label: "Footer", value: theme.footerBackgroundColor, swatchBorder: swatchBorder) { v in
                let opaque = theme.footerBackgroundOpacity == 0
                model.patch { $0.footerBackgroundColor = v; if opaque { $0.footerBackgroundOpacity = 1 } }
              }
            }
            Separator(colors: colors)
            ColorRow(colors: colors, label: "Accent", value: theme.accentColor, swatchBorder: swatchBorder) { v in model.patch { $0.accentColor = v } }
          }
        }

        Separator(colors: colors)
        VStack(spacing: 8) {
          sectionTitle("Opacity")
          subcard {
            RangeRow(colors: colors, label: regions ? "Editor opacity" : "Background opacity", value: theme.backgroundOpacity,
                     range: 0...1, step: 0.01, display: "\(Int((theme.backgroundOpacity * 100).rounded()))%") { v in model.patch { $0.backgroundOpacity = v } }
            if regions {
              Separator(colors: colors)
              RangeRow(colors: colors, label: "Header opacity", value: theme.headerBackgroundOpacity, range: 0...1, step: 0.01,
                       display: "\(Int((theme.headerBackgroundOpacity * 100).rounded()))%") { v in model.patch { $0.headerBackgroundOpacity = v } }
              Separator(colors: colors)
              RangeRow(colors: colors, label: "Footer opacity", value: theme.footerBackgroundOpacity, range: 0...1, step: 0.01,
                       display: "\(Int((theme.footerBackgroundOpacity * 100).rounded()))%") { v in model.patch { $0.footerBackgroundOpacity = v } }
            }
          }
        }

        Separator(colors: colors)
        modeRow("Background media", theme.backgroundMedia?.name ?? "No image selected") {
          HStack(spacing: 4) {
            PlainButton(colors: colors, title: "Choose") {
              model.pickMedia { media in if let media { model.patch { $0.backgroundMedia = media } } }
            }.fixedSize()
            if theme.backgroundMedia != nil {
              PlainButton(colors: colors, title: "Remove") { model.patch { $0.backgroundMedia = nil } }.fixedSize()
            }
          }
        }

        Separator(colors: colors)
        modeRow("Backdrop", "Native window material") {
          Segmented(colors: colors, options: [(BackdropMode.clear, "Clear"), (.glass, "Glass")], selection: theme.backdropMode) { mode in
            model.patch { $0.backdropMode = mode }
          }
          .frame(width: model.narrow ? nil : 178)
        }

        Separator(colors: colors)
        modeRow("Window border", "A subtle edge around the window") {
          Segmented(colors: colors, options: [(true, "Show"), (false, "Hide")], selection: theme.windowBorderVisible) { visible in
            model.patch { $0.windowBorderVisible = visible }
          }
          .frame(width: model.narrow ? nil : 178)
        }

        if theme.windowBorderVisible {
          subcard {
            ColorRow(colors: colors, label: "Border color", value: theme.windowBorderColor, swatchBorder: swatchBorder) { v in model.patch { $0.windowBorderColor = v } }
            RangeRow(colors: colors, label: "Border width", value: theme.windowBorderWidth, range: 0.5...4, step: 0.5,
                     display: Self.number(theme.windowBorderWidth) + "px") { v in model.patch { $0.windowBorderWidth = v } }
          }
        }
      }
    }
  }

  /// A number as JavaScript writes it: no ".0" on a whole one.
  static func number(_ value: Double) -> String {
    value == value.rounded() ? String(Int(value)) : String(value)
  }

  static let presets: [(id: String, label: String)] = [
    ("system", "System Sans"), ("avenir", "Avenir"), ("humanist", "Humanist"), ("serif", "Classic Serif"), ("book", "Book"),
    ("contemporary-serif", "Contemporary Serif"), ("mono", "Monospace"), ("typewriter", "Typewriter"),
  ]

  private func face(_ id: String, size: CGFloat) -> Font {
    var look = EditorTheme()
    look.fontFamily = DocumentWindowController.editorFont(id)
    return Font(look.font(size: size, weight: .regular, italic: false, monospace: false))
  }

  private func fontButton(_ title: String, id: String) -> some View {
    let selected = theme.fontFamily == id
    return Hoverable { hovering in
      Button { model.patch { $0.fontFamily = id } } label: {
        Text(title).font(face(id, size: 12)).foregroundColor(selected ? colors.selectedLabel : colors.label).lineLimit(1)
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
          .background(RoundedRectangle(cornerRadius: 6).fill(selected ? colors.selected : hovering ? colors.controlHover : .clear))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private var typographyCard: some View {
    let localName = theme.fontFamily.hasPrefix("local:") ? String(theme.fontFamily.dropFirst(6)) : nil
    let unavailable = localName != nil && (model.fontStatus != .loaded || !model.families.contains(localName!))
    return card("Typography", "Set the typeface, reading rhythm, and line length together.") {
      subcard {
        VStack(spacing: 12) {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: model.narrow ? 1 : 2), spacing: 4) {
            ForEach(Self.presets, id: \.id) { preset in fontButton(preset.label, id: preset.id) }
          }
          Separator(colors: colors)
          HStack(spacing: 12) {
            PlainButton(colors: colors, title: model.fontStatus == .loading ? "Loading Installed Fonts..." : "Browse Installed Fonts",
                        minHeight: 32, horizontal: 12, disabled: model.fontStatus == .loading, action: model.browseFonts)
              .fixedSize()
            Spacer(minLength: 0)
            Text(model.fontStatus == .loaded ? "\(model.families.count) installed font families found." : "Curated presets are available immediately.")
              .font(.system(size: 10)).foregroundColor(colors.secondary).multilineTextAlignment(.trailing)
          }
          if unavailable, let localName {
            (Text("Selected installed font: ") + Text(localName).font(face(theme.fontFamily, size: 11)).bold()
              + Text(model.fontStatus == .loaded ? " is not currently available." : " has not been loaded yet."))
              .font(.system(size: 11)).foregroundColor(colors.secondary)
              .padding(.vertical, 8).padding(.horizontal, 12)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(RoundedRectangle(cornerRadius: 6).fill(colors.warning.opacity(0.1)))
          }
          if model.fontStatus == .loaded {
            VStack(spacing: 8) {
              HStack(spacing: 12) {
                Text("Installed fonts").font(.system(size: 11)).foregroundColor(colors.secondary)
                Spacer(minLength: 0)
                NameField(text: $model.fontSearch, colors: colors, placeholder: "Search families", fontSize: 11, focuses: false, onSubmit: {})
                  .frame(width: 220, height: 30)
                  .accessibilityLabel("Search installed font families")
              }
              ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                  ForEach(model.filteredFamilies, id: \.self) { family in fontButton(family, id: "local:" + family) }
                  if model.filteredFamilies.isEmpty {
                    Text("No matching installed fonts.").font(.system(size: 11)).foregroundColor(colors.secondary)
                      .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                  }
                }
                .padding(4)
              }
              .frame(minHeight: 44, maxHeight: 220)
              .background(RoundedRectangle(cornerRadius: 8).fill(colors.subcard))
              .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(colors.separator, lineWidth: 1))
            }
          }
        }
        .padding(.vertical, 8)
        Separator(colors: colors)
        RangeRow(colors: colors, label: "Font size", value: theme.fontSize, range: 12...24, step: 1,
                 display: Self.number(theme.fontSize) + "px") { v in model.patch { $0.fontSize = v } }
        Separator(colors: colors)
        RangeRow(colors: colors, label: "Line height", value: theme.lineHeight, range: 1.2...2.4, step: 0.05,
                 display: String(format: "%.2f", theme.lineHeight)) { v in model.patch { $0.lineHeight = v } }
        Separator(colors: colors)
        RangeRow(colors: colors, label: "Content width", value: theme.contentWidth, range: 480...1200, step: 20,
                 display: Self.number(theme.contentWidth) + "px") { v in model.patch { $0.contentWidth = v } }
      }
    }
  }

  private var footer: some View {
    VStack(spacing: 0) {
      Separator(colors: colors)
      HStack(spacing: 12) {
        PlainButton(colors: colors, title: "Reset defaults", minHeight: 32, fontSize: 12, horizontal: 12, filled: false, action: model.reset)
          .fixedSize()
          .accessibilityLabel("Reset to \(model.profile.theme == .system ? model.resolvedTheme.rawValue : model.profile.theme.rawValue) appearance defaults")
        Spacer(minLength: 0)
        Hoverable { hovering in
          Button(action: model.onClose) {
            Text("Done").font(.system(size: 12, weight: .semibold)).foregroundColor(colors.buttonLabel)
              .padding(.horizontal, 12).frame(minHeight: 32)
              .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? colors.buttonHover : colors.button))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.vertical, 12).padding(.horizontal, 20)
      .background(colors.footer)
    }
  }
}

/// The list a `<select>` opened: the system's own menu, under what was pressed.
private struct PopUpAnchor: NSViewRepresentable {
  let items: [(id: String, title: String)]
  let selected: String
  let onPick: (String) -> Void

  final class Anchor: NSView {
    var items: [(id: String, title: String)] = []
    var selected = ""
    var onPick: (String) -> Void = { _ in }

    override func mouseDown(with event: NSEvent) {
      let menu = NSMenu()
      var current: NSMenuItem?
      for item in items {
        let entry = NSMenuItem(title: item.title, action: #selector(pick(_:)), keyEquivalent: "")
        entry.target = self
        entry.representedObject = item.id
        entry.state = item.id == selected ? .on : .off
        if item.id == selected { current = entry }
        menu.addItem(entry)
      }
      menu.minimumWidth = bounds.width
      menu.popUp(positioning: current, at: NSPoint(x: 0, y: bounds.height), in: self)
    }
    @objc func pick(_ sender: NSMenuItem) {
      if let id = sender.representedObject as? String, id != selected { onPick(id) }
    }
  }

  func makeNSView(context: Context) -> Anchor { Anchor() }
  func updateNSView(_ view: Anchor, context: Context) {
    view.items = items
    view.selected = selected
    view.onPick = onPick
  }
}

/// A one-line text field in the panel's own colours: the box is drawn here, 8 points of room each side of the text,
/// the text in the middle of its height, and a ring round it while it is typed in.
private struct NameField: View {
  @Binding var text: String
  let colors: PanelColors
  var placeholder = ""
  var fontSize: CGFloat = 12
  var focuses = true
  let onSubmit: () -> Void
  @State private var editing = false

  var body: some View {
    RawField(text: $text, colors: colors, placeholder: placeholder, fontSize: fontSize, focuses: focuses, limit: focuses ? 64 : nil,
             onSubmit: onSubmit, onEditing: { editing = $0 })
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(RoundedRectangle(cornerRadius: 6).fill(colors.control))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(colors.controlBorder, lineWidth: 1))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(colors.selected, lineWidth: 2).padding(-4).opacity(editing ? 1 : 0))
  }
}

private struct RawField: NSViewRepresentable {
  @Binding var text: String
  let colors: PanelColors
  let placeholder: String
  let fontSize: CGFloat
  let focuses: Bool
  let limit: Int?
  let onSubmit: () -> Void
  let onEditing: (Bool) -> Void

  /// A field whose text sits in the middle of whatever height it is given.
  final class CenteredCell: NSTextFieldCell {
    private func centered(_ rect: NSRect) -> NSRect {
      let height = cellSize(forBounds: rect).height
      return NSRect(x: rect.minX, y: rect.minY + ((rect.height - height) / 2).rounded(.down), width: rect.width, height: min(rect.height, height))
    }
    override func drawingRect(forBounds rect: NSRect) -> NSRect { super.drawingRect(forBounds: centered(rect)) }
    override func edit(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
      super.edit(withFrame: centered(rect), in: controlView, editor: editor, delegate: delegate, event: event)
    }
    override func select(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
      super.select(withFrame: centered(rect), in: controlView, editor: editor, delegate: delegate, start: start, length: length)
    }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: RawField
    var focused = false
    init(_ parent: RawField) { self.parent = parent }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      if let limit = parent.limit, field.stringValue.count > limit { field.stringValue = String(field.stringValue.prefix(limit)) }
      parent.text = field.stringValue
    }
    func controlTextDidBeginEditing(_ notification: Notification) { parent.onEditing(true) }
    func controlTextDidEndEditing(_ notification: Notification) { parent.onEditing(false) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      if selector == #selector(NSResponder.insertNewline(_:)) { parent.onSubmit(); return true }
      return false
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSTextField {
    let field = NSTextField()
    let cell = CenteredCell(textCell: "")
    cell.isEditable = true
    cell.isSelectable = true
    cell.isScrollable = true
    cell.usesSingleLineMode = true
    cell.lineBreakMode = .byTruncatingTail
    field.cell = cell
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.delegate = context.coordinator
    field.setContentHuggingPriority(.defaultLow, for: .vertical)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.parent = self
    if field.stringValue != text { field.stringValue = text }
    field.font = .systemFont(ofSize: fontSize)
    field.textColor = NSColor(colors.label)
    field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
      .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor(colors.secondary).withAlphaComponent(0.7),
    ])
    if focuses, !context.coordinator.focused {
      context.coordinator.focused = true
      DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
    CGSize(width: proposal.width ?? 100, height: proposal.height ?? 22)
  }
}
