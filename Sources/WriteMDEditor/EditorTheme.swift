/* The editor's look: what the Electron app's CSS variables and CodeMirror theme gave it. The values are the app's
   dark defaults; the appearance settings replace them. */
import AppKit

nonisolated public enum EditorFontFamily: Equatable, Sendable {
  /// The eight presets of the Settings window, by their ids.
  case system, avenir, humanist, serif, book, contemporarySerif, mono, typewriter
  /// An installed family, by its name.
  case local(String)
}

nonisolated public struct EditorTheme: Equatable, Sendable {
  public var text = NSColor(srgbRed: 0xEB / 255, green: 0xEB / 255, blue: 0xF5 / 255, alpha: 1)
  public var accent = NSColor(srgbRed: 0x7C / 255, green: 0x83 / 255, blue: 0xFF / 255, alpha: 1)
  /// `--code-bg`: behind inline code and the lines of a code block.
  public var codeBackground = NSColor(white: 1, alpha: 0.07)
  /// `--accent-soft`: the selection.
  public var selection = NSColor(srgbRed: 0x7C / 255, green: 0x83 / 255, blue: 0xFF / 255, alpha: 0.18)
  /// Colours of single things, each nil until one is chosen: headings are then the text's colour, links the accent's,
  /// the marks the text's faded, the bar cursor the text's and the block cursor the accent's.
  public var heading: NSColor?
  public var link: NSColor?
  public var mark: NSColor?
  public var cursor: NSColor?
  public var fontFamily = EditorFontFamily.system
  public var fontSize: CGFloat = 16
  /// A multiple of the font size, as CSS `line-height`.
  public var lineHeight: CGFloat = 1.75
  /// The widest the column of text gets, its side padding included.
  public var contentWidth: CGFloat = 720

  public init() {}
  public static let dark = EditorTheme()

  public enum Weight: Sendable { case regular, semibold, bold }

  public func font(size: CGFloat, weight: Weight, italic: Bool, monospace: Bool) -> NSFont {
    let family = monospace ? EditorFontFamily.mono : fontFamily
    let systemWeight: NSFont.Weight = weight == .bold ? .bold : weight == .semibold ? .semibold : .regular
    var font: NSFont?
    switch family {
    case .system: font = .systemFont(ofSize: size, weight: systemWeight)
    case .mono: font = .monospacedSystemFont(ofSize: size, weight: systemWeight)
    case .contemporarySerif:   // New York
      let base = NSFont.systemFont(ofSize: size, weight: systemWeight)
      font = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
    case .avenir: font = Self.named(["Avenir Next", "Avenir"], size, weight, italic)
    case .humanist: font = Self.named(["Optima", "Candara"], size, weight, italic)
    case .serif: font = Self.named(["Iowan Old Style", "Baskerville", "Times New Roman"], size, weight, italic)
    case .book: font = Self.named(["Charter", "Georgia"], size, weight, italic)
    case .typewriter: font = Self.named(["Menlo", "Monaco"], size, weight, italic)
    case .local(let name): font = Self.named([name], size, weight, italic)
    }
    var result = font ?? .systemFont(ofSize: size, weight: systemWeight)
    if italic, !result.fontDescriptor.symbolicTraits.contains(.italic) {
      let descriptor = result.fontDescriptor.withSymbolicTraits(result.fontDescriptor.symbolicTraits.union(.italic))
      result = NSFont(descriptor: descriptor, size: size) ?? result
    }
    return result
  }

  /// The first of `families` that is installed.
  private static func named(_ families: [String], _ size: CGFloat, _ weight: Weight, _ italic: Bool) -> NSFont? {
    let manager = NSFontManager.shared
    // NSFontManager's scale: 5 is regular, 8 semibold, 9 bold
    let w = weight == .bold ? 9 : weight == .semibold ? 8 : 5
    for family in families {
      if let font = manager.font(withFamily: family, traits: italic ? .italicFontMask : [], weight: w, size: size) { return font }
      if let font = manager.font(withFamily: family, traits: [], weight: w, size: size) { return font }
    }
    return nil
  }
}
