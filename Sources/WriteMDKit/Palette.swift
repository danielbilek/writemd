/* The colours everything is drawn in, worked out from a profile's few as the Electron app worked out its CSS variables
   (src/renderer/src/hooks/useTheme.ts): the same mixing, the same contrast rule, the same numbers. */
import AppKit

/// A colour as the Electron app held it: three whole numbers, so that mixing rounds where its hex strings did.
nonisolated struct RGB: Equatable {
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

/// What a background picture looks like, roughly: its colour on the whole, and at its top and its foot, where the
/// file's name and the status bar are read on it. Worked out once for a picture and kept.
struct PictureColors: Equatable {
  var whole: RGB, top: RGB, bottom: RGB

  nonisolated(unsafe) private static var known: [String: PictureColors] = [:]

  /// nil for a file that is not a picture that can be read.
  static func of(path: String) -> PictureColors? {
    let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    let key = path + "|" + String(modified?.timeIntervalSince1970 ?? 0)
    if let colors = known[key] { return colors }
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 64,
    ]
    guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    // drawn into 16 rows of 16, the first row in memory the picture's top
    let side = 16
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    context.interpolationQuality = .medium
    context.draw(small, in: CGRect(x: 0, y: 0, width: side, height: side))
    func average(rows: Range<Int>) -> RGB {
      var red = 0, green = 0, blue = 0
      for row in rows { for column in 0..<side {
        let i = (row * side + column) * 4
        red += Int(pixels[i]); green += Int(pixels[i + 1]); blue += Int(pixels[i + 2])
      } }
      let count = max(1, rows.count * side)
      return RGB(red / count, green / count, blue / count)
    }
    let colors = PictureColors(whole: average(rows: 0..<side), top: average(rows: 0..<2), bottom: average(rows: (side - 2)..<side))
    known[key] = colors
    return colors
  }
}

/// Each of the Electron app's CSS variables, by its name there.
nonisolated public struct Palette: Equatable, Sendable {
  public var resolvedTheme: ResolvedTheme
  public var theme: CustomTheme
  /// Whether the background colour is a dark one, which decides most of the rest; not whether the mode is dark.
  public var darkBackground: Bool

  public var text, textSecondary, textMuted, footerTextSecondary, footerTextMuted, headerTextSecondary, headerTextMuted: NSColor
  public var windowBorder: NSColor
  public var bg, headerBg, footerBg, bgElevated, bgGlass, bgGlassStrong: NSColor
  public var codeBg, border, borderStrong, surfaceHover: NSColor
  public var accent, accentHover, accentSoft, borderAccent, accentForeground: NSColor
  /// Single things that can each have a colour of their own choosing; without one: headings the text's, links and the
  /// cursor the accent's, the marks the text's faded, the selection the accent's faded.
  public var heading, link, mark, selection, cursor, cursorForeground: NSColor
  /// nil when the marks are the text faded, as they are unless a colour is chosen for them.
  public var chosenMark: NSColor?
  /// nil when the bar cursor is the text's colour and the block cursor the accent's, as they are unless one is chosen.
  public var chosenCursor: NSColor?
  /// The status bar's surface as it is seen, which its coloured words are made readable on.
  var seenFooter: RGB
  /// The background as it is seen behind the text: the colour chosen over the picture or the glass behind it.
  var seenBackground: RGB
  /// How many times the profile's own size the text is drawn at: the window's zoom, which the preview's pictures follow.
  var zoom: CGFloat = 1

  /// `color` as it is, or moved towards black or white until it can be read in the status bar.
  func onFooter(_ color: NSColor) -> NSColor {
    guard let c = color.usingColorSpace(.sRGB) else { return color }
    let rgb = RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    return rgb.readable(on: seenFooter, dark: seenFooter.luminance < 0.5, minimum: 3).color()
  }
  public var syntaxComment, syntaxKeyword, syntaxString, syntaxNumber, syntaxTitle, syntaxMeta, syntaxDeletion: NSColor
  public var vimNormalBg, vimInsertBg, vimInsertBorder, vimVisualBg, vimVisualBorder: NSColor
  public var success, warning, error, info: NSColor

  /// A profile whose colours are still one of the two defaults follows light and dark; one that was changed stays.
  public static func hasDefaultColors(_ theme: CustomTheme) -> Bool {
    !theme.hasOwnColors && [CustomTheme.dark, CustomTheme.light].contains { d in
      theme.backgroundMode == d.backgroundMode && theme.backdropMode == d.backdropMode
        && theme.windowBorderVisible == d.windowBorderVisible && theme.windowBorderColor == d.windowBorderColor
        && theme.windowBorderWidth == d.windowBorderWidth && theme.textColor == d.textColor
        && theme.backgroundColor == d.backgroundColor && theme.headerBackgroundColor == d.headerBackgroundColor
        && theme.footerBackgroundColor == d.footerBackgroundColor && theme.accentColor == d.accentColor
        && theme.backgroundOpacity == d.backgroundOpacity && theme.headerBackgroundOpacity == d.headerBackgroundOpacity
        && theme.footerBackgroundOpacity == d.footerBackgroundOpacity && theme.backgroundMedia == d.backgroundMedia
    }
  }

  @MainActor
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

  @MainActor
  public init(settings: Settings, systemIsDark: Bool) {
    let mode = settings.activeProfile.theme
    let resolved: ResolvedTheme = mode == .system ? (systemIsDark ? .dark : .light) : (mode == .light ? .light : .dark)
    self.init(theme: Self.resolvedCustomTheme(settings, resolved), resolvedTheme: resolved)
  }

  @MainActor
  public init(theme t: CustomTheme, resolvedTheme: ResolvedTheme) {
    self.resolvedTheme = resolvedTheme
    self.theme = t
    let black = RGB(0, 0, 0), white = RGB(255, 255, 255)
    let text = RGB(hex: t.textColor) ?? black, chosenBg = RGB(hex: t.backgroundColor) ?? black
    let footer = RGB(hex: t.footerBackgroundColor) ?? chosenBg, header = RGB(hex: t.headerBackgroundColor) ?? chosenBg
    let accent = RGB(hex: t.accentColor) ?? black
    // What is seen is not the colour chosen but that colour as far as its opacity lets it cover what is behind it.
    // Behind it is the profile's picture, whose colours are looked at; with no picture it is the glass or the
    // desktop, which cannot be known and is taken to be the default background of the profile's light or dark, the
    // nearest thing to the glass. Everything that has to be read on the background is worked out from what is seen:
    // at full opacity that is the colour itself, and the untouched defaults come out as they always did.
    let plain = RGB(hex: CustomTheme.defaults(resolvedTheme).backgroundColor) ?? black
    let picture = t.backgroundMedia.flatMap { $0.kind == .image ? PictureColors.of(path: $0.path) : nil }
    let behind = picture?.whole ?? plain
    let bg = behind.mixed(with: chosenBg, t.backgroundOpacity)
    let regions = t.backgroundMode == .regions
    let seenFooter = (picture?.bottom ?? plain).mixed(with: regions ? footer : chosenBg, regions ? t.footerBackgroundOpacity : t.backgroundOpacity)
    let seenHeader = (picture?.top ?? plain).mixed(with: regions ? header : chosenBg, regions ? t.headerBackgroundOpacity : t.backgroundOpacity)
    self.seenFooter = seenFooter
    seenBackground = bg
    let dark = bg.luminance < 0.5
    darkBackground = dark
    let tone = dark ? white : black
    func secondary(on surface: RGB) -> RGB { text.mixed(with: surface, 0.3).readable(on: surface, dark: surface.luminance < 0.5, minimum: 3) }
    func muted(on surface: RGB) -> RGB { text.mixed(with: surface, 0.58).readable(on: surface, dark: surface.luminance < 0.5, minimum: 2) }

    self.text = text.color()
    textSecondary = secondary(on: bg).color()
    textMuted = muted(on: bg).color()
    footerTextSecondary = secondary(on: seenFooter).color()
    footerTextMuted = muted(on: seenFooter).color()
    headerTextSecondary = secondary(on: seenHeader).color()
    headerTextMuted = muted(on: seenHeader).color()
    windowBorder = (RGB(hex: t.windowBorderColor) ?? black).color()
    self.bg = chosenBg.color(t.backgroundOpacity)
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
    // the single things: the chosen colour as it is, or what the app works out
    func own(_ hex: String?) -> RGB? { hex.flatMap(RGB.init(hex:)) }
    heading = (own(t.headingColor) ?? text).color()
    link = (own(t.linkColor) ?? accent).color()
    chosenMark = own(t.markColor)?.color()
    mark = chosenMark ?? text.color(0.35)
    selection = own(t.selectionColor)?.color() ?? accentSoft
    let cursorRGB = own(t.cursorColor) ?? accent
    chosenCursor = own(t.cursorColor)?.color()
    cursor = cursorRGB.color()
    cursorForeground = (cursorRGB.luminance > 0.45 ? RGB(0x1C, 0x1C, 0x1E) : white).color()
    if let chosen = own(t.codeBackgroundColor) { codeBg = chosen.color() }
    if let chosen = own(t.titleColor) { headerTextSecondary = chosen.color(); headerTextMuted = chosen.color(0.6) }
    if let chosen = own(t.statusTextColor) { footerTextSecondary = chosen.color(); footerTextMuted = chosen.color(0.6) }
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
