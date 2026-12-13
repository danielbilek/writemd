/* The colours everything is drawn in, worked out from a profile's few as the Electron app worked out its CSS variables
   (src/renderer/src/hooks/useTheme.ts): the same mixing, the same contrast rule, the same numbers. */
import AppKit

/// A colour as the Electron app held it: three whole numbers, so that mixing rounds where its hex strings did.
struct RGB: Equatable {
  var red: Int, green: Int, blue: Int

  init(_ red: Int, _ green: Int, _ blue: Int) { self.red = red; self.green = green; self.blue = blue }

  init?(hex: String) {
    guard hex.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil, let value = Int(hex.dropFirst(), radix: 16) else { return nil }
    self.init((value >> 16) & 255, (value >> 8) & 255, value & 255)
  }

  var hex: String { String(format: "#%02x%02x%02x", red, green, blue) }

  func mixed(with other: RGB, _ weight: Double) -> RGB {
    let w = min(1, max(0, weight))
    func channel(_ a: Int, _ b: Int) -> Int { Int(min(255, max(0, (Double(a) + Double(b - a) * w).rounded()))) }
    return RGB(channel(red, other.red), channel(green, other.green), channel(blue, other.blue))
  }

  var luminance: Double {
    func linear(_ value: Int) -> Double {
      let c = Double(value) / 255
      return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  func contrast(with other: RGB) -> Double {
    let a = luminance, b = other.luminance
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }

  /// This colour, or it mixed towards white or black until it stands out from `background`.
  func readable(on background: RGB, dark: Bool, minimum: Double = 3) -> RGB {
    if contrast(with: background) >= minimum { return self }
    let toward = dark ? RGB(255, 255, 255) : RGB(0, 0, 0)
    var candidate = self
    for step in 1...10 {
      candidate = mixed(with: toward, Double(step) / 10)
      if candidate.contrast(with: background) >= minimum { return candidate }
    }
    return candidate
  }

  func color(_ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255,
            alpha: CGFloat(alpha.isFinite ? min(1, max(0, alpha)) : 0))
  }
}

/// Each of the Electron app's CSS variables, by its name there.
public struct Palette: Equatable {
  public var resolvedTheme: ResolvedTheme
  public var theme: CustomTheme
  /// Whether the background colour is a dark one, which decides most of the rest; not whether the mode is dark.
  public var darkBackground: Bool

  public var text, textSecondary, textMuted, footerTextSecondary, footerTextMuted: NSColor
  public var windowBorder: NSColor
  public var bg, headerBg, footerBg, bgElevated, bgGlass, bgGlassStrong: NSColor
  public var codeBg, border, borderStrong, surfaceHover: NSColor
  public var accent, accentHover, accentSoft, borderAccent, accentForeground: NSColor
  public var syntaxComment, syntaxKeyword, syntaxString, syntaxNumber, syntaxTitle, syntaxMeta, syntaxDeletion: NSColor
  public var vimNormalBg, vimInsertBg, vimInsertBorder, vimVisualBg, vimVisualBorder: NSColor
  public var success, warning, error, info: NSColor

  /// A profile whose colours are still one of the two defaults follows light and dark; one that was changed stays.
  public static func hasDefaultColors(_ theme: CustomTheme) -> Bool {
    [CustomTheme.dark, CustomTheme.light].contains { d in
      theme.backgroundMode == d.backgroundMode && theme.backdropMode == d.backdropMode
        && theme.windowBorderVisible == d.windowBorderVisible && theme.windowBorderColor == d.windowBorderColor
        && theme.windowBorderWidth == d.windowBorderWidth && theme.textColor == d.textColor
        && theme.backgroundColor == d.backgroundColor && theme.headerBackgroundColor == d.headerBackgroundColor
        && theme.footerBackgroundColor == d.footerBackgroundColor && theme.accentColor == d.accentColor
        && theme.backgroundOpacity == d.backgroundOpacity && theme.headerBackgroundOpacity == d.headerBackgroundOpacity
        && theme.footerBackgroundOpacity == d.footerBackgroundOpacity && theme.backgroundMedia == d.backgroundMedia
    }
  }

  public static func resolvedCustomTheme(_ settings: Settings, _ resolved: ResolvedTheme) -> CustomTheme {
    var theme = CustomTheme(json: settings.activeProfile.customTheme.json, fallback: resolved)
    guard hasDefaultColors(theme) else { return theme }
    let base = CustomTheme.defaults(resolved)
    theme.backgroundMode = base.backgroundMode; theme.backdropMode = base.backdropMode
    theme.windowBorderVisible = base.windowBorderVisible; theme.windowBorderColor = base.windowBorderColor
    theme.windowBorderWidth = base.windowBorderWidth; theme.textColor = base.textColor
    theme.backgroundColor = base.backgroundColor; theme.headerBackgroundColor = base.headerBackgroundColor
    theme.footerBackgroundColor = base.footerBackgroundColor; theme.accentColor = base.accentColor
    theme.backgroundOpacity = base.backgroundOpacity; theme.headerBackgroundOpacity = base.headerBackgroundOpacity
    theme.footerBackgroundOpacity = base.footerBackgroundOpacity; theme.backgroundMedia = base.backgroundMedia
    return theme
  }

  public init(settings: Settings, systemIsDark: Bool) {
    let mode = settings.activeProfile.theme
    let resolved: ResolvedTheme = mode == .system ? (systemIsDark ? .dark : .light) : (mode == .light ? .light : .dark)
    self.init(theme: Self.resolvedCustomTheme(settings, resolved), resolvedTheme: resolved)
  }

  public init(theme t: CustomTheme, resolvedTheme: ResolvedTheme) {
    self.resolvedTheme = resolvedTheme
    self.theme = t
    let black = RGB(0, 0, 0), white = RGB(255, 255, 255)
    let text = RGB(hex: t.textColor) ?? black, bg = RGB(hex: t.backgroundColor) ?? black
    let footer = RGB(hex: t.footerBackgroundColor) ?? bg, header = RGB(hex: t.headerBackgroundColor) ?? bg
    let accent = RGB(hex: t.accentColor) ?? black
    let dark = bg.luminance < 0.5, footerDark = footer.luminance < 0.5
    darkBackground = dark
    let tone = dark ? white : black
    let secondary = text.mixed(with: bg, 0.3).readable(on: bg, dark: dark, minimum: 3)
    let muted = text.mixed(with: bg, 0.58).readable(on: bg, dark: dark, minimum: 2)
    let plainFooter = t.backgroundMode == .unified || t.footerBackgroundOpacity == 0

    self.text = text.color()
    textSecondary = secondary.color()
    textMuted = muted.color()
    footerTextSecondary = (plainFooter ? secondary : text.mixed(with: footer, 0.3).readable(on: footer, dark: footerDark, minimum: 3)).color()
    footerTextMuted = (plainFooter ? muted : text.mixed(with: footer, 0.58).readable(on: footer, dark: footerDark, minimum: 2)).color()
    windowBorder = (RGB(hex: t.windowBorderColor) ?? black).color()
    self.bg = bg.color(t.backgroundOpacity)
    headerBg = header.color(t.headerBackgroundOpacity)
    footerBg = footer.color(t.footerBackgroundOpacity)
    bgElevated = bg.color(dark ? 0.48 : 0.6)
    bgGlass = bg.color(dark ? 0.58 : 0.68)
    bgGlassStrong = bg.color(dark ? 0.78 : 0.84)
    codeBg = tone.color(dark ? 0.07 : 0.045)
    border = tone.color(dark ? 0.1 : 0.08)
    borderStrong = tone.color(dark ? 0.17 : 0.14)
    surfaceHover = tone.color(dark ? 0.1 : 0.06)
    self.accent = accent.color()
    accentHover = accent.mixed(with: dark ? white : black, dark ? 0.18 : 0.12).color()
    accentSoft = accent.color(dark ? 0.18 : 0.12)
    borderAccent = accent.color(dark ? 0.38 : 0.28)
    accentForeground = (accent.luminance > 0.45 ? RGB(0x1C, 0x1C, 0x1E) : white).color()
    syntaxComment = text.mixed(with: bg, 0.5).readable(on: bg, dark: dark, minimum: 2.2).color()
    func syntax(_ weight: Double) -> NSColor { accent.mixed(with: text, weight).readable(on: bg, dark: dark).color() }
    syntaxKeyword = syntax(0.15); syntaxString = syntax(0.48); syntaxNumber = syntax(0.72)
    syntaxTitle = syntax(0.32); syntaxMeta = syntax(0.6)
    syntaxDeletion = accent.mixed(with: dark ? RGB(0xFF, 0x45, 0x3A) : RGB(0xD7, 0x00, 0x15), 0.35).readable(on: bg, dark: dark).color()
    let insert = accent.mixed(with: dark ? RGB(0x64, 0xD2, 0xFF) : RGB(0x5A, 0xC8, 0xFA), 0.45)
    let visual = accent.mixed(with: dark ? RGB(0xFF, 0x9F, 0x0A) : RGB(0xFF, 0x95, 0x00), 0.45)
    vimNormalBg = accent.color(dark ? 0.08 : 0.06)
    vimInsertBg = insert.color(dark ? 0.14 : 0.1); vimInsertBorder = insert.color(dark ? 0.28 : 0.22)
    vimVisualBg = visual.color(dark ? 0.14 : 0.1); vimVisualBorder = visual.color(dark ? 0.28 : 0.22)
    success = (dark ? RGB(0x30, 0xD1, 0x58) : RGB(0x34, 0xC7, 0x59)).color()
    warning = (dark ? RGB(0xFF, 0x9F, 0x0A) : RGB(0xFF, 0x95, 0x00)).color()
    error = (dark ? RGB(0xFF, 0x45, 0x3A) : RGB(0xFF, 0x3B, 0x30)).color()
    info = (dark ? RGB(0x64, 0xD2, 0xFF) : RGB(0x5A, 0xC8, 0xFA)).color()
  }
}
