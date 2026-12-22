/* HTML and rich text: the document as the preview reads it, written as a web page in the print look (a white page,
   dark text, the profile's fonts and size). File > Export as HTML writes one file that needs nothing beside it, its
   pictures inside it. Edit > Copy as Rich Text puts the selection on the pasteboard as rich text, HTML and plain words,
   for Mail, Pages, Notes or a web page's editor; Edit > Copy as HTML puts it there as HTML source. Both are written from
   the preview's own reading of the text (PreviewRenderer's parse), never from the system's HTML writer. */
import AppKit
import UniformTypeIdentifiers
import WriteMDEditor

extension NSAttributedString.Key {
  /// The block and the piece the letters were set from, for a rendering that asked for them: an `NSNumber`.
  nonisolated static let previewOrigin = NSAttributedString.Key("WriteMDPreviewOrigin")
}

/// The keys of the menu's copy items, in one place.
enum CopyKeys {
  /// Edit > Copy as Rich Text: ⌥⇧⌘C, Copy's key with the two others held.
  static let richText: (key: String, modifiers: NSEvent.ModifierFlags) = ("c", [.command, .option, .shift])
  /// Edit > Copy as HTML: ⌃⌘C.
  static let html: (key: String, modifiers: NSEvent.ModifierFlags) = ("c", [.command, .control])
}

/// Marks each piece a rendering sets with its block and its place among the block's pieces. A code block, the front
/// matter, `[toc]` and a rule are marked whole, as their piece 0.
nonisolated final class PreviewOrigins {
  /// The number of the block being set, among all the parts' blocks.
  var block = 0

  static func value(block: Int, piece: Int) -> NSNumber { NSNumber(value: Int64(block) << 24 | Int64(piece & 0xFF_FFFF)) }
  static func split(_ value: NSNumber) -> (block: Int, piece: Int) {
    (Int(value.int64Value >> 24), Int(value.int64Value & 0xFF_FFFF))
  }

  func mark(_ out: NSMutableAttributedString, from start: Int, piece: Int) {
    guard out.length > start else { return }
    out.addAttribute(.previewOrigin, value: Self.value(block: block, piece: piece), range: NSRange(location: start, length: out.length - start))
  }

  func markWhole(_ made: NSMutableAttributedString, kind: PreviewRenderer.Kind) {
    switch kind {
    case .code, .frontMatter, .toc, .rule: mark(made, from: 0, piece: 0)
    default: break
    }
  }
}

/// A part of a parsed text: from a place in one piece to a place in another, the end not included. A place's offset is
/// in UTF-16 units of the piece's text as it is set (a code block's: its code).
nonisolated struct HTMLClip: Equatable {
  struct Place: Equatable { var block: Int; var piece: Int; var offset: Int }
  var start: Place
  var end: Place

  /// The part a selection of a marked rendering covers; nil when it covers no piece's letters.
  static func of(_ range: NSRange, in marked: NSAttributedString) -> HTMLClip? {
    let range = NSIntersectionRange(range, NSRange(location: 0, length: marked.length))
    guard range.length > 0 else { return nil }
    var first: NSRange?, last: NSRange?
    marked.enumerateAttribute(.previewOrigin, in: range) { value, run, _ in
      guard value != nil else { return }
      if first == nil { first = run }
      last = run
    }
    guard let first, let last else { return nil }
    func place(at index: Int, end: Bool) -> Place? {
      var full = NSRange()
      guard let value = marked.attribute(.previewOrigin, at: index, longestEffectiveRange: &full,
                                         in: NSRange(location: 0, length: marked.length)) as? NSNumber else { return nil }
      let (block, piece) = PreviewOrigins.split(value)
      return Place(block: block, piece: piece, offset: index - full.location + (end ? 1 : 0))
    }
    guard let start = place(at: first.location, end: false), let end = place(at: NSMaxRange(last) - 1, end: true) else { return nil }
    return HTMLClip(start: start, end: end)
  }
}

// MARK: pictures

/// The pictures a page shows, as the page writes them: inside it as `data:` addresses, a file's from its own bytes, a
/// web picture from what the preview has read of it. A web picture not read stays at its address; a file that cannot be
/// read stays at its path.
nonisolated final class HTMLPictures {
  struct Picture { var src: String; var width: Int?; var data: Data?; var type: UTType? }
  /// The pictures read from the web, and files, already, as they were when the work began.
  let images: PictureStates?
  private var known: [URL: Picture] = [:]

  init(images: PictureStates?) { self.images = images }

  /// The kinds every browser shows as they are; any other picture the Mac reads is written as PNG or JPEG.
  private static let shown: Set<String> = ["public.png", "public.jpeg", "com.compuserve.gif", "org.webmproject.webp", "public.svg-image",
                                           "public.avif", "com.microsoft.bmp"]

  func picture(_ url: URL) -> Picture {
    if let made = known[url] { return made }
    let made = Self.make(url, images: images)
    known[url] = made
    return made
  }

  private static func make(_ url: URL, images: PictureStates?) -> Picture {
    let written = url.baseURL != nil ? url.relativeString : url.absoluteString
    switch url.scheme?.lowercased() {
    case "data":
      return Picture(src: url.absoluteString)
    case "file":
      guard let data = pictureFile(url), let type = kind(of: data, named: url) else { return Picture(src: written) }
      if shown.contains(type.identifier) {
        return Picture(src: dataURL(data, type), width: width(of: data), data: data, type: type)
      }
      // a kind browsers do not all show (HEIC, TIFF, a PDF): the picture the Mac reads of it
      guard let image = NSImage(data: data), let encoded = encode(image) else { return Picture(src: written) }
      return Picture(src: dataURL(encoded.data, encoded.type), width: Int(image.size.width.rounded()), data: encoded.data, type: encoded.type)
    default:
      // a web picture the preview has read, as it is in memory; one it has not stays at its address
      guard let images, case .loaded(let image) = images.state(of: url), let encoded = encode(image) else { return Picture(src: url.absoluteString) }
      return Picture(src: dataURL(encoded.data, encoded.type), width: Int(image.size.width.rounded()), data: encoded.data, type: encoded.type)
    }
  }

  static func dataURL(_ data: Data, _ type: UTType) -> String {
    "data:\(type.preferredMIMEType ?? "application/octet-stream");base64,\(data.base64EncodedString())"
  }

  /// The largest file put in a page, as a picture.
  static let largest = 50 * 1_048_576

  /// A picture file's bytes, as the preview would read it: on this Mac, a regular file (a link to one followed), not
  /// empty and no larger than `largest`. Nil for anything else: a folder, a device, a file too large.
  static func pictureFile(_ url: URL) -> Data? {
    guard PreviewImages.allowed(url) else { return nil }
    let real = url.resolvingSymlinksInPath()
    guard let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
          let size = values.fileSize, size > 0, size <= largest,
          let data = try? Data(contentsOf: real, options: .mappedIfSafe), data.count <= largest else { return nil }
    return data
  }

  /// The kind of a picture's bytes, as the Mac reads them; SVG, which it does not read, by its name and its first tag.
  /// Nil for bytes that are not a picture, whatever the file is named.
  private static func kind(of data: Data, named url: URL) -> UTType? {
    if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
       let type = CGImageSourceGetType(source) as String?, let made = UTType(type), made.conforms(to: .image) {
      return made
    }
    guard url.pathExtension.lowercased() == "svg" else { return nil }
    let start = String(decoding: data.prefix(1024), as: UTF8.self).lowercased()
    return start.contains("<svg") ? .svg : nil
  }

  /// A picture's width in points, as the preview sets it: its pixels at its resolution, turned upright.
  private static func width(of data: Data) -> Int? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
          var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue else { return nil }
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    if (5...8).contains(orientation) { swap(&width, &height) }
    let dpi = (properties[orientation >= 5 ? kCGImagePropertyDPIHeight : kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
    return Int((width * 72 / (dpi > 0 ? dpi : 72)).rounded())
  }

  /// A picture in memory as a file's bytes: PNG when it has see-through parts, JPEG when it has none.
  static func encode(_ image: NSImage) -> (data: Data, type: UTType)? {
    guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let rep = NSBitmapImageRep(cgImage: picture)
    rep.size = image.size
    let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(picture.alphaInfo)
    if !alpha, let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) { return (jpeg, .jpeg) }
    return rep.representation(using: .png, properties: [:]).map { ($0, .png) }
  }
}

// MARK: the page's look

/// How a page is styled: by its own style sheet (a file), by a style on each element (the pasteboard's HTML, which
/// editors keep the look of), or not at all (HTML source, for a page with a look of its own).
nonisolated enum HTMLStyling { case sheet, inline, bare }

/// The print look as CSS: each rule by the key its element asks for it by, and the selector it has in a style sheet.
nonisolated struct HTMLLook {
  /// The palette the look was made from, for the code's colours.
  let palette: Palette
  let rules: [(key: String, selector: String, css: String)]
  private let byKey: [String: String]
  /// The colour of each callout's bar and title.
  let calloutColors: [CalloutKind: String]

  init(palette: Palette) {
    self.palette = palette
    let theme = palette.theme
    let size = theme.fontSize
    let text = Self.css(palette.text), lines = Self.css(palette.border), code = Self.css(palette.codeBg)
    let mono = "ui-monospace, SFMono-Regular, Menlo, Monaco, monospace"
    // a highlight is the preview's faint box of the accent, on white
    let highlight = Self.css(NSColor.white.blended(withFraction: palette.accent.alphaComponent * 0.22, of: palette.accent.withAlphaComponent(1)) ?? palette.codeBg)
    var rules: [(String, String, String)] = [
      ("body", "body", "margin: 0; background: #ffffff; color: \(text); font-family: \(Self.fontFamily(theme.fontFamily)); "
        + "font-size: \(Self.number(size))px; line-height: \(Self.number(theme.lineHeight)); -webkit-text-size-adjust: 100%;"),
      ("article", "article", "max-width: \(Self.number(theme.contentWidth))px; margin: 0 auto; padding: 48px 32px 96px; box-sizing: border-box;"),
      ("p", "p", "margin: 0.6em 0;"),
      ("li p", "li > p", "margin: 0.3em 0;"),
      ("ul", "ul", "margin: 0.5em 0; padding-left: 1.6em;"),
      ("ol", "ol", "margin: 0.5em 0; padding-left: 1.6em;"),
      ("li.task", "ul > li.task", "list-style: none;"),
      ("input", "input", "-webkit-appearance: none; appearance: none; font: inherit; width: 0.8em; height: 0.8em; margin: 0 0.45em 0 0; "
        + "vertical-align: -0.05em; border: 1px solid \(Self.css(palette.textMuted)); border-radius: 3px; background: #ffffff;"),
      ("input.task", "ul > li.task input", "margin: 0 0.45em 0 -1.3em;"),
      ("input.checked", "input:checked", "border-color: transparent; background: \(Self.css(palette.accent.withAlphaComponent(0.6))) \(Self.tick(palette.accentForeground)) center / 100% no-repeat;"),
      ("blockquote", "blockquote", "margin: 0.8em 0; padding: 0 0 0 1.2em; border-left: 3px solid \(Self.css(palette.accent)); color: \(Self.css(palette.textSecondary));"),
      ("aside", "aside", "margin: 0.8em 0; padding: 0 0 0 1.2em; border-left: 3px solid \(Self.css(palette.accent)); color: \(text);"),
      ("pre", "pre", "margin: 0.8em 0; padding: 16px 19px; background: \(Self.css(palette.bgElevated)); border: 1px solid \(lines); "
        + "border-radius: 10px; font-family: \(mono); font-size: 0.85em; line-height: \(Self.number(theme.lineHeight)); "
        + "white-space: pre-wrap; overflow-wrap: anywhere;"),
      ("pre.front-matter", "pre.front-matter", "font-size: 0.8em; padding: 10px 14px; color: \(Self.css(palette.textMuted));"),
      ("code.block", "pre code", "font-family: inherit; font-size: 1em; background: none; padding: 0; border: 0;"),
      ("code", "code", "font-family: \(mono); font-size: 0.88em; background: \(code); padding: 0.1em 0.3em; border-radius: 4px;"),
      ("kbd", "kbd", "font-family: \(mono); font-size: 0.85em; background: \(code); border: 1px solid \(lines); border-bottom-width: 2px; "
        + "border-radius: 4px; padding: 0 0.3em;"),
      ("mark", "mark", "background: \(highlight); color: inherit; border-radius: 3px; padding: 0 1px;"),
      ("a", "a", "color: \(Self.css(palette.link)); text-decoration: none;"),
      ("del", "del", "color: \(Self.css(palette.text.withAlphaComponent(0.6)));"),
      ("sup", "sup", "font-size: 0.75em; line-height: 0;"),
      ("sub", "sub", "font-size: 0.75em; line-height: 0;"),
      ("small", "small", "font-size: 0.85em;"),
      ("table", "table", "border-collapse: collapse; margin: 0.8em 0; width: 100%;"),
      ("th", "th", "border: 1px solid \(lines); padding: 0.5em 0.8em; background: \(code); font-weight: 600; text-align: left;"),
      ("td", "td", "border: 1px solid \(lines); padding: 0.5em 0.8em; text-align: left;"),
      ("hr", "hr", "border: 0; border-top: 1px solid \(Self.css(palette.borderStrong)); margin: 1.8em 0;"),
      ("img", "img", "max-width: 100%; height: auto; border: 1px solid \(lines); border-radius: 10px; vertical-align: middle;"),
      ("img.block", "img.block", "display: block; margin: 0.3em 0;"),
      ("figure.mermaid", "figure.mermaid", "margin: 0.8em 0; padding: 0; overflow-x: auto; text-align: center;"),
      ("toc ul", "nav.toc ul", "list-style: none; margin: 0; padding-left: 1.2em;"),
      ("toc ul.top", "nav.toc > ul", "padding-left: 0; margin: 0.6em 0;"),
      ("section.footnotes", "section.footnotes", "margin-top: 1.8em;"),
    ]
    for level in 1...6 {
      let scale = MarkdownTextView.headingScale(level)
      var color = palette.heading
      if level >= 6 { color = color.withAlphaComponent(color.alphaComponent * MarkdownTextView.headingSixAlpha) }
      let spacing = level == 1 ? " letter-spacing: -0.02em;" : level == 2 ? " letter-spacing: -0.01em;" : ""
      rules.append(("h\(level)", "h\(level)", "font-size: \(Self.number(scale))em; font-weight: \(level == 1 ? 700 : 600); "
        + "line-height: \(level == 1 ? "1.3" : Self.number(theme.lineHeight)); margin: \(level == 1 ? "1.2em" : "1em") 0 0.5em; color: \(Self.css(color));\(spacing)"))
    }
    var colors: [CalloutKind: String] = [:]
    for kind in CalloutKind.allCases {
      colors[kind] = Self.css(kind.color(palette))
      rules.append(("aside.callout-\(kind.rawValue)", "aside.callout-\(kind.rawValue)", "border-left-color: \(colors[kind]!);"))
    }
    calloutColors = colors
    self.rules = rules
    byKey = Dictionary(rules.map { ($0.0, $0.2) }, uniquingKeysWith: { $1 })
  }

  func css(_ key: String) -> String? { byKey[key] }

  /// The style sheet of a file: the rules, and on paper the page's own margins with no column.
  var sheet: String {
    var out = rules.map { "\($0.selector) { \($0.css) }" }.joined(separator: "\n")
    out += "\nh1, h2, h3, h4, h5, h6 { break-after: avoid; }\npre, blockquote, aside, tr, img, figure { break-inside: avoid; }"
    out += "\n@media print { article { max-width: none; padding: 0; } }"
    return out
  }

  /// A colour as CSS: `#rrggbb`, or `rgba()` for one that is see-through.
  static func css(_ color: NSColor) -> String {
    guard let c = color.usingColorSpace(.sRGB) else { return "#000000" }
    let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
    if c.alphaComponent < 0.999 { return "rgba(\(r), \(g), \(b), \(number(c.alphaComponent)))" }
    return RGB(max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b))).hex
  }

  /// The preview's tick, as a picture the style sheet draws in a ticked box.
  static func tick(_ color: NSColor) -> String {
    let svg = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path d='M4 7.7 6.9 10.9 12.2 4.5' fill='none' "
      + "stroke='\(css(color))' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>"
    return "url(\"data:image/svg+xml;utf8,\(svg.replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E"))\")"
  }

  static func number(_ value: CGFloat) -> String {
    let rounded = (value * 1000).rounded() / 1000
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%g", Double(rounded))
  }

  /// A name as a CSS string: letters, digits, spaces, `-` and `_` as they are, anything else escaped by its code, so
  /// that no name can end the string, the rule or the style sheet.
  static func cssString(_ name: String) -> String {
    var out = "\""
    for scalar in name.unicodeScalars {
      let plain = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == " " || scalar == "-" || scalar == "_")
      if plain { out.unicodeScalars.append(scalar) } else { out += "\\\(String(scalar.value, radix: 16)) " }
    }
    return out + "\""
  }

  /// The profile's font as CSS, with what a browser falls back to when it is not on the reader's Mac.
  static func fontFamily(_ id: String) -> String {
    switch DocumentWindowController.editorFont(id) {
    case .system: return "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", Helvetica, Arial, sans-serif"
    case .avenir: return "\"Avenir Next\", Avenir, \"Helvetica Neue\", sans-serif"
    case .humanist: return "Optima, Candara, \"Segoe UI\", sans-serif"
    case .serif: return "\"Iowan Old Style\", Baskerville, \"Times New Roman\", serif"
    case .book: return "Charter, Georgia, serif"
    case .contemporarySerif: return "ui-serif, \"New York\", Georgia, serif"
    case .mono: return "ui-monospace, SFMono-Regular, Menlo, monospace"
    case .typewriter: return "Menlo, Monaco, monospace"
    case .local(let name): return "\(cssString(name)), -apple-system, sans-serif"
    }
  }
}

// MARK: writing

/// Writes a parsed text as HTML: its body, or a whole page.
nonisolated final class HTMLWriter {
  let parsed: PreviewRenderer.Parsed
  let look: HTMLLook
  let styling: HTMLStyling
  let pictures: HTMLPictures
  /// The part written; nil for the whole text.
  let clip: HTMLClip?

  private var out = ""
  /// Each heading's id, by its block's number, and the id `[toc]`'s anchors stand for.
  private var headingIDs: [Int: String] = [:]
  private var anchorIDs: [String: String] = [:]
  /// For a part copied: the ids of the elements written, which its links to places may go to. Nil for the whole text.
  private var present: Set<String>?
  /// The formulas' HTML written in a page with a style sheet, whose fonts the sheet carries; and whether a formula
  /// KaTeX could not make was written as its TeX.
  private var mathHTML = ""
  private var mathErrors = false
  /// How many diagrams have been written, which names each one.
  private var diagrams = 0

  init(parsed: PreviewRenderer.Parsed, palette: Palette, styling: HTMLStyling, pictures: HTMLPictures, clip: HTMLClip? = nil) {
    self.parsed = parsed
    look = HTMLLook(palette: palette)
    self.styling = styling
    self.pictures = pictures
    self.clip = clip
    nameHeadings()
    if clip != nil { present = idsWritten() }
  }

  /// A whole page: the style sheet in its head, the text in an article.
  func page(title: String) -> String {
    let body = self.body()
    var page = "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\" />\n"
    page += "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n"
    page += "<meta name=\"generator\" content=\"Write.md\" />\n"
    page += "<title>\(Self.escape(title))</title>\n"
    if styling == .sheet { page += "<style>\n\(look.sheet)\n</style>\n" }
    // KaTeX's look and the fonts its formulas use, only in a page that has math: still no script and nothing fetched
    if styling == .sheet, !mathHTML.isEmpty, let sheet = MathTeX.styleSheet(for: mathHTML) { page += "<style>\n\(sheet)\n</style>\n" }
    if styling == .sheet, mathErrors { page += "<style>\ncode.math-error { \(mathErrorStyle) }\n</style>\n" }
    page += "</head>\n<body\(style(["body"]))>\n<article\(style(["article"]))>\n"
    page += body
    page += "</article>\n</body>\n</html>\n"
    return page
  }

  /// The text's elements alone; for inline styles, in a `div` with the body's look.
  func fragment() -> String {
    let body = self.body()
    return styling == .inline ? "<div\(style(["body"]))>\n\(body)</div>\n" : body
  }

  // MARK: blocks

  private func body() -> String {
    out = ""
    var first = 0
    for part in parsed.parts {
      defer { first += part.blocks.count }
      if let clip, first + part.blocks.count <= clip.start.block || first > clip.end.block { continue }
      if part.notes { out += "<section class=\"footnotes\"\(style(["section.footnotes"]))>\n" }
      write(part, first: first)
      if part.notes { out += "</section>\n" }
    }
    return out
  }

  private struct Open { var identity: Int; var close: String; var unordered: Bool = false }

  private func write(_ part: PreviewRenderer.Part, first: Int) {
    var stack: [Open] = []
    var seenItems = Set<Int>()
    var index = 0
    while index < part.blocks.count {
      let number = first + index
      let block = part.blocks[index]
      if let clip, number < clip.start.block || number > clip.end.block { index += 1; continue }
      let path = block.parents.filter { parent in
        switch parent.kind {
        case .blockQuote, .orderedList, .unorderedList, .listItem: return true
        default: return false
        }
      }
      // the containers it shares with the block before it stay open; the others are closed, and its own opened
      var shared = 0
      while shared < min(stack.count, path.count), stack[shared].identity == path[shared].identity { shared += 1 }
      while stack.count > shared { out += stack.removeLast().close }
      for (depth, parent) in path.enumerated().dropFirst(shared) {
        stack.append(open(parent, next: depth + 1 < path.count ? path[depth + 1] : nil, block: block, part: part,
                          inBullets: stack.last?.unordered ?? false))
      }
      if case .cell = block.kind {
        let table = block.parents.first { if case .table = $0.kind { return true } else { return false } }
        var end = index
        while end < part.blocks.count, part.blocks[end].parents.contains(where: { $0.identity == table?.identity }) { end += 1 }
        writeTable(part.blocks[index..<max(end, index + 1)], first: first + index)
        index = max(end, index + 1)
        continue
      }
      // in a list of bullets a task's box is the item's mark; in a numbered list it comes after the number
      let list = path.last { if case .orderedList = $0.kind { return true }; if case .unorderedList = $0.kind { return true }; return false }
      let inBullets: Bool = { if case .unorderedList = list?.kind { return true } else { return false } }()
      writeBlock(block, number: number, part: part, seenItems: &seenItems, inBullets: inBullets)
      index += 1
    }
    while let last = stack.popLast() { out += last.close }
  }

  /// Opens a container: a quote or a callout, a list, an item (a task's item without its bullet).
  private func open(_ parent: PresentationIntent.IntentType, next: PresentationIntent.IntentType?, block: PreviewRenderer.Block,
                    part: PreviewRenderer.Part, inBullets: Bool) -> Open {
    switch parent.kind {
    case .blockQuote:
      if let kind = part.callouts[parent.identity] {
        out += "<aside class=\"callout callout-\(kind.rawValue)\"\(style(["aside", "aside.callout-\(kind.rawValue)"], extra: styling == .bare ? nil : "border-left-color: \(look.calloutColors[kind]!);"))>\n"
        return Open(identity: parent.identity, close: "</aside>\n")
      }
      out += "<blockquote\(style(["blockquote"]))>\n"
      return Open(identity: parent.identity, close: "</blockquote>\n")
    case .unorderedList:
      out += "<ul\(style(["ul"]))>\n"
      return Open(identity: parent.identity, close: "</ul>\n", unordered: true)
    case .orderedList:
      var start = ""
      if let next, case .listItem(let ordinal) = next.kind, ordinal != 1 { start = " start=\"\(ordinal)\"" }
      out += "<ol\(start)\(style(["ol"]))>\n"
      return Open(identity: parent.identity, close: "</ol>\n")
    case .listItem:
      let task = inBullets && block.parents.last?.identity == parent.identity && Self.task(in: block) != nil
      out += task ? "<li class=\"task\"\(style(["li.task"]))>" : "<li>"
      return Open(identity: parent.identity, close: "</li>\n")
    default:
      return Open(identity: parent.identity, close: "")
    }
  }

  /// Whether a paragraph starts with a task's brackets, and whether its box is ticked.
  private static func task(in block: PreviewRenderer.Block) -> Bool? {
    guard case .paragraph = block.kind, let first = block.pieces.first, first.inline.isEmpty, first.link == nil, first.image == nil else { return nil }
    if first.text.hasPrefix("[ ] ") { return false }
    if first.text.hasPrefix("[x] ") || first.text.hasPrefix("[X] ") { return true }
    return nil
  }

  private func writeBlock(_ block: PreviewRenderer.Block, number: Int, part: PreviewRenderer.Part, seenItems: inout Set<Int>, inBullets: Bool) {
    let id = part.anchors[block.identity].map { " id=\"\(Self.escape(headingIDs[number] ?? $0, quotes: true))\"" } ?? ""
    switch block.kind {
    case .rule:
      out += "<hr\(style(["hr"])) />\n"
    case .toc:
      writeTOC()
    case .frontMatter:
      let text = clipped(block.pieces.map(\.text).joined(), block: number)
      out += "<pre class=\"front-matter\"\(style(["pre", "pre.front-matter"]))>\(Self.escape(text))</pre>\n"
    case .code(let language):
      var code = block.pieces.map(\.text).joined()
      if code.hasSuffix("\n") { code.removeLast() }
      if Mermaid.isDiagram(language), case .drawn(let diagram)? = pictures.images?.diagrams.results[code] {
        // the diagram as the SVG Mermaid drew, in the page: no script, and a name of its own for each one shown
        diagrams += 1
        out += "<figure class=\"mermaid\"\(style(["figure.mermaid"]))>\(diagram.svg(named: "mermaid-\(diagrams)"))</figure>\n"
      } else {
        writeCode(code, language: language, block: number)
      }
    case .heading(let level):
      let heading = headingIDs[number].map { " id=\"\(Self.escape($0, quotes: true))\"" } ?? id
      out += "<h\(level)\(heading)\(style(["h\(level)"]))>"
      writeInline(block.pieces, block: number)
      out += "</h\(level)>\n"
    case .paragraph, .html, .cell:
      var pieces = block.pieces
      var box = ""
      let inItem: Bool = { if case .listItem = block.parents.last?.kind { return true } else { return false } }()
      if inItem, let item = block.parents.last, seenItems.insert(item.identity).inserted, let ticked = Self.task(in: block) {
        pieces[0].text = String(pieces[0].text.dropFirst(4))
        // a box selected from its own start, or before it
        if clip.map({ $0.start.block < number || ($0.start.piece == 0 && $0.start.offset == 0) }) ?? true {
          var keys = ["input"]
          if inBullets { keys.append("input.task") }
          if ticked { keys.append("input.checked") }
          box = "<input type=\"checkbox\" disabled=\"disabled\"\(ticked ? " checked=\"checked\"" : "")\(style(keys)) /> "
        }
      }
      out += "<p\(id)\(style(inItem ? ["p", "li p"] : ["p"]))>\(box)"
      writeInline(pieces, block: number, literal: block.kind == .html)
      out += "</p>\n"
    }
  }

  private func writeCode(_ code: String, language: String?, block: Int) {
    let range = clipRange(in: (code as NSString).length, block: block)
    let attribute = language.flatMap { $0.isEmpty ? nil : " class=\"language-\(Self.escape($0, quotes: true))\"" } ?? ""
    out += "<pre\(style(["pre"]))><code\(attribute)\(style(["code", "code.block"]))>"
    if let language, !language.isEmpty, let tokens = CodeHighlighter.shared.tokens(code: code, language: language) {
      var at = 0
      for token in tokens {
        let length = (token.text as NSString).length
        defer { at += length }
        let part = NSIntersectionRange(range, NSRange(location: at, length: length))
        guard part.length > 0 else { continue }
        let text = Self.escape((token.text as NSString).substring(with: NSRange(location: part.location - at, length: part.length)))
        if let color = CodeHighlighter.color(for: token.scopes, palette: look.palette) {
          out += "<span style=\"color: \(HTMLLook.css(color));\">\(text)</span>"
        } else {
          out += text
        }
      }
    } else {
      out += Self.escape((code as NSString).substring(with: range))
    }
    out += "</code></pre>\n"
  }

  /// The headings, each a link to it (or its words, for a heading not in the part copied), a deeper one in a list in
  /// the item before it: a list is only ever in an item, whatever the order of the levels.
  private func writeTOC() {
    let entries = parsed.headings.filter { !$0.text.isEmpty }
    guard !entries.isEmpty else { return }
    out += "<nav class=\"toc\">\n<ul class=\"top\"\(style(["toc ul", "toc ul.top"]))>\n"
    // the level of each open list, and whether its last item is open
    var levels: [Int] = [entries[0].level], itemOpen = [false]
    for entry in entries {
      while levels.count > 1, entry.level < levels[levels.count - 1] {
        if itemOpen.removeLast() { out += "</li>\n" }
        levels.removeLast()
        out += "</ul>\n"
      }
      if entry.level > levels[levels.count - 1] {
        if !itemOpen[itemOpen.count - 1] { out += "<li>"; itemOpen[itemOpen.count - 1] = true }
        out += "\n<ul\(style(["toc ul"]))>\n"
        levels.append(entry.level)
        itemOpen.append(false)
      } else if itemOpen[itemOpen.count - 1] {
        out += "</li>\n"
      }
      let words = Self.escape(entry.text)
      if let href = href(PreviewAnchor.url(entry.anchor)) {
        out += "<li><a href=\"\(Self.escape(href, quotes: true))\"\(style(["a"]))>\(words)</a>"
      } else {
        out += "<li>\(words)"
      }
      itemOpen[itemOpen.count - 1] = true
    }
    while !levels.isEmpty {
      if itemOpen.removeLast() { out += "</li>\n" }
      levels.removeLast()
      out += "</ul>\n"
    }
    out += "</nav>\n"
  }

  /// A table's cells, `first` the number of the first; the rows the clip leaves out are left out.
  private func writeTable(_ cells: ArraySlice<PreviewRenderer.Block>, first: Int) {
    var columns: [PresentationIntent.TableColumn] = []
    for parent in cells.first?.parents ?? [] { if case .table(let c) = parent.kind { columns = c } }
    out += "<table\(style(["table"]))>\n"
    var row = Int.min, section = ""
    for (offset, cell) in cells.enumerated() {
      let number = first + offset
      if let clip, number < clip.start.block || number > clip.end.block { continue }
      guard case .cell(let column) = cell.kind else { continue }
      var header = false, identity = Int.min
      for parent in cell.parents {
        switch parent.kind {
        case .tableHeaderRow: header = true; identity = parent.identity
        case .tableRow: identity = parent.identity
        default: break
        }
      }
      if identity != row {
        if row != Int.min { out += "</tr>\n" }
        let wanted = header ? "thead" : "tbody"
        if section != wanted {
          if !section.isEmpty { out += "</\(section)>\n" }
          out += "<\(wanted)>\n"
          section = wanted
        }
        out += "<tr>"
        row = identity
      }
      let tag = header ? "th" : "td"
      var align: String?
      switch column < columns.count ? columns[column].alignment : .left {
      case .center: align = "text-align: center;"
      case .right: align = "text-align: right;"
      default: align = nil
      }
      out += "<\(tag)\(style([tag], extra: align))>"
      writeInline(cell.pieces, block: number)
      out += "</\(tag)>"
    }
    if row != Int.min { out += "</tr>\n" }
    if !section.isEmpty { out += "</\(section)>\n" }
    out += "</table>\n"
  }

  // MARK: inline

  private func writeInline(_ pieces: [PreviewRenderer.Piece], block: Int, literal: Bool = false) {
    for (index, piece) in pieces.enumerated() {
      if let clip {
        if block == clip.start.block, index < clip.start.piece { continue }
        if block == clip.end.block, index > clip.end.piece { continue }
      }
      if let url = piece.image {
        writePicture(url, alt: piece.text, link: piece.link, decoration: piece.decoration)
        continue
      }
      if let math = piece.math {
        writeMath(math, link: piece.link)
        continue
      }
      // a callout's symbol: its title says what it is
      if piece.symbol != nil { continue }
      // a display formula stands on a line of its own, with no space beside it
      if PreviewRenderer.breakBesideDisplayMath(pieces, index) { continue }
      var text = piece.text
      if piece.inline.contains(.softBreak) { text = "\n" }
      if piece.inline.contains(.lineBreak) { text = "\u{2028}" }
      if literal, text.hasSuffix("\n") { text.removeLast() }
      if let clip {
        let length = (text as NSString).length
        var from = 0, to = length
        if block == clip.start.block, index == clip.start.piece { from = min(length, clip.start.offset) }
        if block == clip.end.block, index == clip.end.piece { to = max(from, min(length, clip.end.offset)) }
        if from > 0 || to < length { text = (text as NSString).substring(with: NSRange(location: from, length: to - from)) }
      }
      // the title after a callout's symbol, without the space that stood between them; taken off after the clip, whose
      // places count it
      if index > 0, pieces[index - 1].symbol != nil { text = String(text.drop { $0 == " " }) }
      guard !text.isEmpty else { continue }
      var html = Self.escape(text).replacingOccurrences(of: "\u{2028}", with: "<br />")
      // the marks, innermost first
      let decoration = piece.decoration
      if piece.inline.contains(.code) { html = wrap("code", html) }
      if decoration.contains(.key) { html = wrap("kbd", html) }
      if decoration.contains(.highlight) { html = wrap("mark", html) }
      if decoration.contains(.underline) { html = "<u>\(html)</u>" }
      if decoration.contains(.small) { html = wrap("small", html) }
      if decoration.contains(.superscript) { html = wrap("sup", html) }
      if decoration.contains(.subscript) { html = wrap("sub", html) }
      if piece.inline.contains(.strikethrough) { html = wrap("del", html) }
      if piece.inline.contains(.emphasized) { html = "<em>\(html)</em>" }
      if piece.inline.contains(.stronglyEmphasized) || decoration.contains(.bold) { html = "<strong>\(html)</strong>" }
      if let color = piece.color, styling != .bare || piece.link == nil {
        html = "<span style=\"color: \(HTMLLook.css(color));\">\(html)</span>"
      }
      let id = piece.anchor.map { " id=\"\(Self.escape($0, quotes: true))\"" } ?? ""
      if let link = piece.link, let href = href(link) {
        html = "<a href=\"\(Self.escape(href, quotes: true))\"\(id)\(style(["a"]))>\(html)</a>"
      } else if !id.isEmpty {
        html = "<span\(id)>\(html)</span>"
      }
      out += html
    }
  }

  /// A formula as KaTeX writes it, no script: in a page with a style sheet, its HTML (drawn with KaTeX's look and
  /// fonts, which the page carries) and its MathML for screen readers; in a copy, its MathML alone, which browsers and
  /// mail draw themselves and which needs no style sheet or fonts. One KaTeX cannot make is its TeX as written.
  private func writeMath(_ span: MathSpan, link: URL?) {
    var html: String
    switch MathTeX.shared.render(span.tex, display: span.display, output: styling == .sheet ? .htmlAndMathml : .mathml) {
    case .html(let made):
      html = made
      if styling == .sheet { mathHTML += made }
    case .error(let message):
      mathErrors = true
      html = "<code class=\"math-error\" title=\"\(Self.escape("Math error: " + message, quotes: true))\""
        + "\(style(["code"], extra: styling == .sheet ? nil : mathErrorStyle))>\(Self.escape(span.original))</code>"
    }
    if let link, let href = href(link) { html = "<a href=\"\(Self.escape(href, quotes: true))\"\(style(["a"]))>\(html)</a>" }
    out += html
  }

  private var mathErrorStyle: String {
    "color: \(HTMLLook.css(look.palette.textMuted)); text-decoration: underline dotted \(HTMLLook.css(look.palette.error.withAlphaComponent(0.7)));"
  }

  private func wrap(_ tag: String, _ html: String) -> String { "<\(tag)\(style([tag]))>\(html)</\(tag)>" }

  private func writePicture(_ url: URL, alt: String, link: URL?, decoration: PreviewDecoration) {
    let picture = pictures.picture(url)
    let block = !alt.isEmpty
    var html = "<img src=\"\(Self.escape(picture.src, quotes: true))\" alt=\"\(Self.escape(alt, quotes: true))\""
    if let width = picture.width { html += " width=\"\(width)\"" }
    if block { html += " class=\"block\"" }
    html += style(block ? ["img", "img.block"] : ["img"]) + " />"
    if let link, let href = href(link) { html = "<a href=\"\(Self.escape(href, quotes: true))\"\(style(["a"]))>\(html)</a>" }
    out += html
  }

  /// Where a link goes in the page: a place in it, the address written relative to the document's folder as it was
  /// written, or a web, mail or file address. Nil for anything that would run a script.
  private func href(_ url: URL) -> String? {
    if let anchor = PreviewAnchor.name(of: url) {
      let id = anchorIDs[anchor] ?? anchor
      // a part copied links only to places in it
      if let present, !present.contains(id) { return nil }
      return "#" + id
    }
    if url.baseURL != nil {
      let relative = url.relativeString
      let scheme = relative.prefix { $0 != ":" && $0 != "/" && $0 != "?" && $0 != "#" }.lowercased()
      if relative.contains(":"), ["javascript", "vbscript", "data"].contains(scheme) { return nil }
      return relative
    }
    switch url.scheme?.lowercased() {
    case nil, "http", "https", "mailto", "file", "ftp", "tel", "sms": return url.absoluteString
    default: return nil
    }
  }

  // MARK: helpers

  /// The part of a block's text the clip keeps.
  private func clipRange(in length: Int, block: Int) -> NSRange {
    guard let clip else { return NSRange(location: 0, length: length) }
    let from = block == clip.start.block ? min(length, clip.start.offset) : 0
    let to = block == clip.end.block ? max(from, min(length, clip.end.offset)) : length
    return NSRange(location: from, length: to - from)
  }

  private func clipped(_ text: String, block: Int) -> String {
    let ns = text as NSString
    let range = clipRange(in: ns.length, block: block)
    return range.length == ns.length ? text : ns.substring(with: range)
  }

  /// A style attribute of the rules `keys` name (for inline styling) and `extra`, which every styling but bare has.
  private func style(_ keys: [String], extra: String? = nil) -> String {
    var css: [String] = []
    if styling == .inline { css = keys.compactMap(look.css) }
    if let extra { css.append(extra) }
    return css.isEmpty ? "" : " style=\"\(Self.escape(css.joined(separator: " "), quotes: true))\""
  }

  /// Whether the clip writes a block, and a piece of it.
  private func writes(block: Int, piece: Int? = nil) -> Bool {
    guard let clip else { return true }
    guard block >= clip.start.block, block <= clip.end.block else { return false }
    guard let piece else { return true }
    return !(block == clip.start.block && piece < clip.start.piece) && !(block == clip.end.block && piece > clip.end.piece)
  }

  /// The ids the clip writes: its headings', its notes', and its footnotes' first references'.
  private func idsWritten() -> Set<String> {
    var ids = Set<String>(), first = 0
    for part in parsed.parts {
      defer { first += part.blocks.count }
      for (index, block) in part.blocks.enumerated() where writes(block: first + index) {
        if let id = headingIDs[first + index] { ids.insert(id) } else if let anchor = part.anchors[block.identity] { ids.insert(anchor) }
        for (number, piece) in block.pieces.enumerated() where piece.anchor != nil && writes(block: first + index, piece: number) {
          ids.insert(piece.anchor!)
        }
      }
    }
    return ids
  }

  /// An id for each heading of the document, from its words as GitHub makes them, each once and none a footnote's;
  /// `[toc]`'s links go to them.
  private func nameHeadings() {
    var used = Set<String>(), first = 0
    var byAnchor: [String: String] = [:]
    // the footnotes' ids: their notes' and their first references'
    for part in parsed.parts {
      if part.notes { used.formUnion(part.anchors.values) }
      for block in part.blocks { for piece in block.pieces { if let anchor = piece.anchor { used.insert(anchor) } } }
    }
    for part in parsed.parts {
      defer { first += part.blocks.count }
      for (index, block) in part.blocks.enumerated() {
        guard case .heading = block.kind, !part.notes else { continue }
        let words = block.pieces.filter { $0.link.flatMap(PreviewAnchor.name(of:)) == nil }.map(\.text).joined()
        var slug = Self.slug(words)
        if slug.isEmpty { slug = "section" }
        var unique = slug, count = 0
        while used.contains(unique) { count += 1; unique = "\(slug)-\(count)" }
        used.insert(unique)
        headingIDs[first + index] = unique
        if let anchor = part.anchors[block.identity] { byAnchor[anchor] = unique }
      }
    }
    anchorIDs = byAnchor
  }

  static func slug(_ words: String) -> String {
    var out = ""
    for scalar in words.lowercased().unicodeScalars {
      if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" { out.unicodeScalars.append(scalar) }
      else if scalar == " " { out.append("-") }
    }
    return out
  }

  /// Text made safe in HTML: `&`, `<` and `>`, and in an attribute's value `"` too. Characters XML does not allow are left out.
  static func escape(_ text: String, quotes: Bool = false) -> String {
    var out = ""
    out.reserveCapacity(text.utf8.count + 16)
    for scalar in text.unicodeScalars {
      switch scalar {
      case "&": out += "&amp;"
      case "<": out += "&lt;"
      case ">": out += "&gt;"
      case "\"" where quotes: out += "&quot;"
      case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
      default:
        if scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF { continue }
        out.unicodeScalars.append(scalar)
      }
    }
    return out
  }
}


// MARK: rich text

/// The page as rich text for the pasteboard: what the preview draws itself (the tint of code, a highlight, a rule, a task's
/// box) made what other apps read, its pictures made files, and its own links to places in it taken off.
nonisolated enum RichText {
  static func make(from rendered: NSAttributedString, palette: Palette) -> NSAttributedString {
    let out = NSMutableAttributedString(attributedString: rendered)
    let whole = NSRange(location: 0, length: out.length)
    guard whole.length > 0 else { return out }
    let highlight = NSColor.white.blended(withFraction: palette.accent.alphaComponent * 0.22, of: palette.accent.withAlphaComponent(1)) ?? palette.codeBg
    out.removeAttribute(.toolTip, range: whole)
    out.removeAttribute(.cursor, range: whole)
    // the letters on the line, not lifted to the middle of a line of fixed height: only raised and lowered ones move
    out.removeAttribute(.baselineOffset, range: whole)
    out.enumerateAttribute(.previewShift, in: whole) { value, range, _ in
      if let shift = value as? NSNumber { out.addAttribute(.baselineOffset, value: shift, range: range) }
    }
    for (key, color) in [(NSAttributedString.Key.previewCodeBlock, palette.bgElevated), (.previewInlineCode, palette.codeBg),
                         (.previewKey, palette.codeBg), (.previewHighlight, highlight)] {
      out.enumerateAttribute(key, in: whole) { value, range, _ in
        if value != nil { out.addAttribute(.backgroundColor, value: color, range: range) }
      }
    }
    out.enumerateAttribute(.link, in: whole) { value, range, _ in
      if let url = value as? URL, PreviewAnchor.name(of: url) != nil { out.removeAttribute(.link, range: range) }
    }
    // lines as tall as the preview's, by the room between them rather than a fixed height other apps read differently
    let measure = NSLayoutManager()
    var natural: [NSFont: CGFloat] = [:]
    out.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
      guard let style = value as? NSParagraphStyle, style.minimumLineHeight > 1, style.minimumLineHeight == style.maximumLineHeight,
            let font = out.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
      let height = natural[font] ?? measure.defaultLineHeight(for: font)
      natural[font] = height
      let made = style.mutableCopy() as! NSMutableParagraphStyle
      made.lineSpacing = max(0, style.minimumLineHeight - height)
      made.minimumLineHeight = 0
      made.maximumLineHeight = 0
      out.addAttribute(.paragraphStyle, value: made, range: range)
    }
    // from the end, as each changes the length of what is after it
    var changes: [(NSRange, NSAttributedString)] = []
    out.enumerateAttribute(.previewRule, in: whole) { value, range, _ in
      guard value != nil else { return }
      // a rule: a tab across the column, underlined
      let style = NSMutableParagraphStyle()
      style.paragraphSpacingBefore = 0.9 * palette.theme.fontSize
      style.paragraphSpacing = 0.9 * palette.theme.fontSize
      style.tabStops = [NSTextTab(textAlignment: .right, location: 460)]
      // the rule's own character, not the line's end, which keeps the next paragraph a paragraph of its own
      let text = out.string as NSString
      var character = range
      while character.length > 0, text.character(at: NSMaxRange(character) - 1) == 0x0A { character.length -= 1 }
      out.addAttribute(.paragraphStyle, value: style, range: range)
      guard character.length > 0 else { return }
      changes.append((character, NSAttributedString(string: "\t", attributes: [
        .font: NSFont.systemFont(ofSize: 6), .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: palette.borderStrong,
        .paragraphStyle: style,
      ])))
    }
    out.enumerateAttribute(.attachment, in: whole) { value, range, _ in
      guard let attachment = value as? NSTextAttachment else { return }
      if let math = out.attribute(.previewMath, at: range.location, effectiveRange: nil) as? MathDrawn {
        // a formula as a sharp picture on the line, at the size it was set at
        guard let data = math.rep?.png(scale: 3 * attachment.bounds.width / max(1, math.image.size.width)) else {
          changes.append((range, NSAttributedString(string: math.source)))
          return
        }
        let file = FileWrapper(regularFileWithContents: data)
        file.preferredFilename = "math.png"
        let made = NSTextAttachment(fileWrapper: file)
        made.bounds = attachment.bounds
        changes.append((range, NSAttributedString(attachment: made)))
        return
      }
      if let picture = out.attribute(.previewPicture, at: range.location, effectiveRange: nil) as? NSImage {
        guard let encoded = HTMLPictures.encode(picture) else { changes.append((range, NSAttributedString())); return }
        let file = FileWrapper(regularFileWithContents: encoded.data)
        file.preferredFilename = "picture.\(encoded.type.preferredFilenameExtension ?? "png")"
        let made = NSTextAttachment(fileWrapper: file)
        let size = picture.size, scale = min(1, 600 / max(1, size.width))
        made.bounds = NSRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        changes.append((range, NSAttributedString(attachment: made)))
        return
      }
      // a task's box as the character of one; a callout's symbol is left out, its title says what it is
      let words = attachment.image?.accessibilityDescription
      let box = words == PreviewRenderer.tickedBox ? "\u{2611}" : words == PreviewRenderer.emptyBox ? "\u{2610}" : ""
      var attributes = out.attributes(at: range.location, effectiveRange: nil)
      attributes[.attachment] = nil
      // in the letters of the words after it
      if NSMaxRange(range) < out.length, let font = out.attribute(.font, at: NSMaxRange(range), effectiveRange: nil) { attributes[.font] = font }
      changes.append((range, NSAttributedString(string: box, attributes: attributes)))
    }
    for (range, made) in changes.sorted(by: { $0.0.location > $1.0.location }) { out.replaceCharacters(in: range, with: made) }
    // the preview's own marks mean nothing elsewhere
    let all = NSRange(location: 0, length: out.length)
    var own = Set<NSAttributedString.Key>()
    out.enumerateAttributes(in: all) { attributes, _, _ in
      for key in attributes.keys where key.rawValue.hasPrefix("WriteMDPreview") { own.insert(key) }
    }
    for key in own { out.removeAttribute(key, range: all) }
    return out
  }

  /// The words of a rendering, for apps that take plain text: a list's mark before its item's words, a task's box as
  /// the character of one, a line for a rule, no pictures.
  static func words(of rendered: NSAttributedString) -> String {
    let text = NSMutableString(string: rendered.string)
    var changes: [(NSRange, String)] = []
    let whole = NSRange(location: 0, length: rendered.length)
    rendered.enumerateAttribute(.attachment, in: whole) { value, range, _ in
      guard let attachment = value as? NSTextAttachment else { return }
      if let math = rendered.attribute(.previewMath, at: range.location, effectiveRange: nil) as? MathDrawn {
        changes.append((range, math.source))
        return
      }
      let words = attachment.image?.accessibilityDescription
      changes.append((range, words == PreviewRenderer.tickedBox ? "\u{2611}" : words == PreviewRenderer.emptyBox ? "\u{2610}" : ""))
    }
    rendered.enumerateAttribute(.previewRule, in: whole) { value, range, _ in
      guard value != nil else { return }
      var character = range
      while character.length > 0, text.character(at: NSMaxRange(character) - 1) == 0x0A { character.length -= 1 }
      changes.append((character, "\t"))
    }
    for (range, made) in changes.sorted(by: { $0.0.location > $1.0.location }) { text.replaceCharacters(in: range, with: made) }
    var lines: [String] = []
    for line in (text as String).replacingOccurrences(of: "\u{2028}", with: "\n")
      .components(separatedBy: "\n") {
      if line == "\t" { lines.append("* * *"); continue }
      // "\t•\tWords", "\t☐\tWords", "\t1.\t☐ Words"
      if line.hasPrefix("\t") {
        let rest = line.dropFirst()
        if let tab = rest.firstIndex(of: "\t") {
          lines.append(String(rest[..<tab]) + " " + String(rest[rest.index(after: tab)...]))
          continue
        }
      }
      lines.append(line)
    }
    return lines.joined(separator: "\n")
  }
}

// MARK: the window's commands

/// A window's HTML: one export at a time, and the panel, the file's writing and the pasteboard, which the tests give
/// their own.
final class HTMLSession {
  var busy = false
  /// Where Export as HTML writes, given the name and folder it suggests: what the save panel chose, nil when cancelled.
  var chooseLocation: @MainActor (_ name: String, _ folder: URL?) -> URL? = DocumentWindowController.askWhereToSaveHTML
  var showError: @MainActor (_ message: String, _ detail: String, NSWindow) -> Void = PrintSession.alert
  /// The pasteboard the copies go on.
  var pasteboard: @MainActor () -> NSPasteboard = { .general }
  /// The number of the last copy asked for, in any window: a copy that took longer than a later one is dropped.
  static var lastCopy = 0
  /// The rich copy on a pasteboard, which makes its rich text and HTML when an app asks for them: held until the
  /// pasteboard has another copy.
  static var held: RichCopy?
  /// Writes the page beside the file it replaces.
  var write: @MainActor (Data, URL) throws -> Void = { data, url in try data.write(to: url) }
}

/// What a copy command puts on the pasteboard.
nonisolated enum CopyKind { case richText, html }

/// A copy as it is made away from the main thread: the HTML source, or the rich copy's words, rich text and HTML.
nonisolated enum CopyMade {
  case source(String)
  case rich(words: String, data: [NSPasteboard.PasteboardType: Data])

  /// The copy of `parsed`, or of the part `clip` names, in the print look. `rendered` is the part as rich text, made
  /// only for a rich copy.
  static func make(_ kind: CopyKind, _ parsed: PreviewRenderer.Parsed, _ rendered: () -> NSAttributedString, _ clip: HTMLClip?,
                   pictures: PictureStates?, palette: Palette, title: String) -> CopyMade {
    let made = HTMLPictures(images: pictures)
    switch kind {
    case .html:
      return .source(HTMLWriter(parsed: parsed, palette: palette, styling: .bare, pictures: made, clip: clip).fragment())
    case .richText:
      // one after another, each let go before the next is made: the part as rich text, then the page as HTML
      var data: [NSPasteboard.PasteboardType: Data] = [:]
      let words: String = autoreleasepool {
        let part = rendered()
        let rich = RichText.make(from: part, palette: palette)
        let whole = NSRange(location: 0, length: rich.length)
        data[.rtfd] = rich.rtfd(from: whole, documentAttributes: [:])
        data[.rtf] = rich.rtf(from: whole, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return RichText.words(of: part)
      }
      autoreleasepool {
        data[.html] = Data(HTMLWriter(parsed: parsed, palette: palette, styling: .inline, pictures: made, clip: clip).page(title: title).utf8)
      }
      return .rich(words: words, data: data)
    }
  }
}

/// A copy, made: the HTML source, or a rich copy.
enum HTMLCopy {
  case source(String)
  case rich(RichCopy)

  init(_ made: CopyMade) {
    switch made {
    case .source(let source): self = .source(source)
    case .rich(let words, let data): self = .rich(RichCopy(words: words, data: data))
    }
  }

  func put(on pasteboard: NSPasteboard) {
    pasteboard.clearContents()
    switch self {
    case .source(let source):
      pasteboard.setString(source, forType: .string)
    case .rich(let copy):
      // the words at once; rich text and HTML, which are larger, when an app asks for them
      let item = NSPasteboardItem()
      item.setDataProvider(copy, forTypes: [.rtfd, .rtf, .html])
      item.setString(copy.words, forType: .string)
      pasteboard.writeObjects([item])
      HTMLSession.held = copy
    }
  }
}

/// A rich copy: the part copied as rich text, RTF and HTML, made away from the main thread before it was put on the
/// pasteboard, and its words. An app that asks for one of them is given it at once.
final class RichCopy: NSObject, NSPasteboardItemDataProvider {
  let words: String
  private let made: [NSPasteboard.PasteboardType: Data]

  init(words: String, data: [NSPasteboard.PasteboardType: Data]) {
    self.words = words
    made = data
  }

  func data(for type: NSPasteboard.PasteboardType) -> Data? { made[type] }

  nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
    // asked on the main thread, by the app that pastes it here, or by the pasteboard for another app
    let made: Data? = MainActor.assumeIsolated { data(for: type) }
    if let made { item.setData(made, forType: type) }
  }

  nonisolated func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
    MainActor.assumeIsolated { if HTMLSession.held === self { HTMLSession.held = nil } }
  }
}

extension DocumentWindowController {
  /// The page's name, beside the document: its own name with .html, "Untitled.html" for a text with no file.
  var htmlName: String { htmlTitle + ".html" }

  /// The page's title: the file's name without its extension.
  var htmlTitle: String {
    let base = (name as NSString).deletingPathExtension
    return base.isEmpty ? "Untitled" : base
  }

  static func askWhereToSaveHTML(name: String, folder: URL?) -> URL? {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    if let folder { panel.directoryURL = folder }
    panel.allowedContentTypes = [.html]
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url : nil
  }

  var printLook: Palette { PrintLook.palette(for: Palette.resolvedCustomTheme(store.settings, palette.resolvedTheme)) }
  var documentFolder: URL? { path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() } }

  /// `markdown` read away from the main thread, in the print look; then, on the main thread, the pictures it shows
  /// that the window has not read are read (`webOnly` for HTML, which reads a file's picture from its file itself), and
  /// `done` is called once they are in (at most `timeout` seconds later) with a renderer that answers with the pictures
  /// as they were then, and may be used away from the main thread. Nothing is called once the job is over.
  func readAway(_ markdown: String, webOnly: Bool, timeout: TimeInterval, job: LongJob,
                _ done: @escaping @MainActor (PreviewRenderer, PreviewRenderer.Parsed) -> Void) {
    let images = PreviewImages()
    images.adopt(from: preview.readPictures)
    let renderer = PreviewRenderer(palette: printLook, images: images, folder: documentFolder)
    away(job, renderer, { renderer -> (PreviewRenderer.Parsed, [URL]) in
      let parsed = autoreleasepool { renderer.parse(markdown) }
      var wanted: [URL] = []
      for part in parsed.parts {
        for block in part.blocks {
          for url in block.pieces.lazy.compactMap(\.image) where !webOnly || !url.isFileURL { wanted.append(url) }
        }
      }
      return (parsed, wanted)
    }, then: { made in
      if renderer.extras.askedForEmoji { EmojiTable.shared.keep() }
      for url in made.1 { _ = images.state(of: url) }
      images.whenRead(timeout: timeout) {
        images.onChange = {}
        guard job.isLive else { return }
        // the diagrams are drawn in the same look, and waited for as the pictures are
        MermaidEngine.shared.drawn(in: made.0, palette: renderer.palette, timeout: timeout) { diagrams in
          guard job.isLive else { return }
          var ready = renderer
          ready.frozen = images.snapshot().with(diagrams)
          done(ready, made.0)
        }
      }
    })
  }

  /// File > Export as HTML: asks where, then writes the page beside the file it replaces, which takes its place only
  /// once it is whole: a page that could not be written leaves the old file as it was, and says so. The page is made
  /// away from the main thread from the text as it was when the command was chosen; Cancel, or the window closing,
  /// writes nothing. `done` is told whether it was written.
  func exportAsHTML(done: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard !html.busy else { done(false); return }
    html.busy = true
    guard let url = html.chooseLocation(htmlName, documentFolder) else {
      html.busy = false
      done(false)
      return
    }
    let title = htmlTitle
    let job = startJob("Exporting “\(url.lastPathComponent)”…") { [weak self] in
      self?.html.busy = false
      done(false)
    }
    readAway(textView.string, webOnly: true, timeout: Self.printPictureTimeout, job: job) { [weak self] renderer, parsed in
      self?.away(job, (renderer, parsed), { input -> Data in
        autoreleasepool {
          Data(HTMLWriter(parsed: input.1, palette: input.0.palette, styling: .sheet, pictures: HTMLPictures(images: input.0.frozen))
            .page(title: title).utf8)
        }
      }, then: { [weak self] page in
        guard let self else { return }
        self.finishJob(job)
        self.html.busy = false
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString.prefix(8)).html")
        do {
          try self.html.write(page, temporary)
          try Self.place(temporary, at: url)
          done(true)
        } catch {
          try? FileManager.default.removeItem(at: temporary)
          self.html.showError("The HTML file could not be written.", "\(url.lastPathComponent) was left as it was. \(error.localizedDescription)", self.window)
          done(false)
        }
      })
    }
  }

  /// Whether a copy is the preview's: when it has the keys, or is shown alone.
  var copiesFromPreview: Bool { viewMode == .preview || window.firstResponder === preview.textView }

  /// Edit > Copy as Rich Text: the selection, or the whole text when nothing is selected, as rich text, HTML and words.
  func copyAsRichText(done: @escaping @MainActor (Bool) -> Void = { _ in }) { copy(.richText, done: done) }

  /// Edit > Copy as HTML: the selection, or the whole text, as HTML source, which the pasteboard holds as text.
  func copyAsHTML(done: @escaping @MainActor (Bool) -> Void = { _ in }) { copy(.html, done: done) }

  /// A copy goes on the pasteboard only while it is the last one asked for and nothing else has been put there since it
  /// was asked for: one that waited for its pictures never lands over a newer copy, here or in another app. It is made
  /// away from the main thread; Cancel, or the window closing, puts nothing there. `done` is told whether it was put
  /// there.
  private func copy(_ kind: CopyKind, done: @escaping @MainActor (Bool) -> Void) {
    HTMLSession.lastCopy += 1
    let number = HTMLSession.lastCopy
    let pasteboard = html.pasteboard()
    let count = pasteboard.changeCount
    let job = startJob(kind == .richText ? "Copying as rich text…" : "Copying as HTML…") { done(false) }
    makeCopy(kind, job: job) { [weak self] copy in
      self?.finishJob(job)
      guard number == HTMLSession.lastCopy, pasteboard.changeCount == count else { done(false); return }
      copy.put(on: pasteboard)
      done(true)
    }
  }

  /// The copy of what is selected: in the preview, the part of the page selected, found in the page as it is drawn; in
  /// the editor, the Markdown selected, read as a text of its own. Nothing selected is the whole text. Only what the
  /// command puts on the pasteboard is made: for HTML, no rich text. What is selected, and the text, are taken now;
  /// the copy is made away from the main thread.
  func makeCopy(_ kind: CopyKind, job: LongJob, _ done: @escaping @MainActor (HTMLCopy) -> Void) {
    let palette = printLook, title = htmlTitle
    if copiesFromPreview {
      // the page as the preview drew it, with the pictures it had then, each piece marked with where it was read from,
      // and the selection found in it; nothing of the preview is asked for, so it is not set again
      var renderer = PreviewRenderer(palette: palette, images: preview.readPictures, folder: documentFolder)
      renderer.origins = PreviewOrigins()
      let pictures = preview.readPictures.asDrawn(), shown = preview.drawnDiagrams
      let markdown = preview.renderedMarkdown
      let wanted = preview.textView.selectedRange()
      away(job, renderer, { renderer in renderer.parse(markdown) }, then: { [weak self] parsed in
        // the diagrams in the copy's own look, as the words around them are: the preview's are in the window's look,
        // light lines in a dark profile, which would all but vanish on white paper. Those drawn already are kept, so a
        // second copy waits for nothing.
        MermaidEngine.shared.drawn(in: parsed, palette: palette, timeout: Self.printPictureTimeout) { diagrams in
          guard let self, job.isLive else { return }
          var ready = renderer
          ready.frozen = pictures.with(Self.inPreviewShape(diagrams, shown: shown))
          self.away(job, (ready, parsed), { input -> CopyMade in
            let renderer = input.0, parsed = input.1
            func made(_ rendered: @autoclosure () -> NSAttributedString, _ clip: HTMLClip?) -> CopyMade {
              CopyMade.make(kind, parsed, rendered, clip, pictures: renderer.frozen, palette: palette, title: title)
            }
            if wanted.length == 0, kind == .html { return made(NSAttributedString(), nil) }
            let marked = renderer.render(parsed)
            let selected = NSIntersectionRange(wanted, NSRange(location: 0, length: marked.length))
            guard selected.length > 0 else { return made(marked, nil) }
            // a selection of no piece's letters, only a list's marks or the space between blocks, is none of the blocks
            let clip = HTMLClip.of(selected, in: marked)
              ?? HTMLClip(start: .init(block: Int.max, piece: 0, offset: 0), end: .init(block: -1, piece: 0, offset: 0))
            return made(marked.attributedSubstring(from: selected), clip)
          }, then: { done(HTMLCopy($0)) })
        }
      })
      return
    }
    let range = textView.selectedRange()
    let markdown = range.length > 0 ? (textView.string as NSString).substring(with: range) : textView.string
    // HTML reads a file's picture from its file; rich text sets the pictures, which are read first, unless the window
    // has them already
    readAway(markdown, webOnly: kind == .html, timeout: Self.printPictureTimeout, job: job) { [weak self] renderer, parsed in
      self?.away(job, (renderer, parsed), { input -> CopyMade in
        CopyMade.make(kind, input.1, { input.0.render(input.1) }, nil, pictures: input.0.frozen, palette: palette, title: title)
      }, then: { done(HTMLCopy($0)) })
    }
  }

  /// The diagrams drawn for a copy, in the shape the preview showed them: the selection is found in the page as the
  /// preview drew it, so a diagram is a picture in the copy only where it was one there, and its code where its code
  /// was. A picture the copy's look could not draw in time is the preview's own.
  nonisolated static func inPreviewShape(_ drawn: MermaidDrawn, shown: MermaidDrawn) -> MermaidDrawn {
    var shaped = MermaidDrawn()
    for (code, was) in shown.results {
      switch (was, drawn.results[code]) {
      case (.drawn, .drawn?), (.failed, .failed?): shaped.results[code] = drawn.results[code]
      default: shaped.results[code] = was
      }
    }
    return shaped
  }
}
