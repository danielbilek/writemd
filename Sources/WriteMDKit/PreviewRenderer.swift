/* The preview: a Markdown text set as a page. Read by the system's own Markdown reader (GitHub's flavour), and set
   with the sizes, spaces and colours of the Electron app's preview.css. */
import AppKit
import WriteMDEditor

extension NSAttributedString.Key {
  /// Inline code: a rounded tint behind it.
  nonisolated static let previewInlineCode = NSAttributedString.Key("WriteMDPreviewInlineCode")
  /// The lines of one code block: the box drawn around them. The value is a `PreviewBox`.
  nonisolated static let previewCodeBlock = NSAttributedString.Key("WriteMDPreviewCodeBlock")
  /// The x of each quote bar to the left of this text, as `[NSNumber]`.
  nonisolated static let previewQuoteBars = NSAttributedString.Key("WriteMDPreviewQuoteBars")
  /// A rule across the column.
  nonisolated static let previewRule = NSAttributedString.Key("WriteMDPreviewRule")
}

/// One box, shared by every character in it.
nonisolated final class PreviewBox: NSObject {
  /// The space above the box that is the block's margin, not the box.
  let marginTop: CGFloat
  let left: CGFloat
  init(marginTop: CGFloat, left: CGFloat) { self.marginTop = marginTop; self.left = left }
}

struct PreviewRenderer {
  let palette: Palette
  /// Pictures that have been fetched, and the addresses that could not be.
  let images: PreviewImages

  private var theme: CustomTheme { palette.theme }
  private var size: CGFloat { theme.fontSize }
  private var factor: CGFloat { theme.lineHeight }

  private func font(_ size: CGFloat, weight: EditorTheme.Weight = .regular, italic: Bool = false, mono: Bool = false) -> NSFont {
    var look = EditorTheme()
    look.fontFamily = DocumentWindowController.editorFont(theme.fontFamily)
    return look.font(size: size, weight: weight, italic: italic, monospace: mono)
  }

  // MARK: reading

  private struct Piece {
    var text: String
    var inline: InlinePresentationIntent = []
    var link: URL?
    var image: URL?
    var title: String?
  }

  private enum Kind: Equatable {
    case paragraph, heading(Int), code(String?), rule, cell(Int), html
  }

  private struct Block {
    var kind: Kind
    var identity: Int
    /// What the block is in, outermost first.
    var parents: [PresentationIntent.IntentType]
    var pieces: [Piece]
  }

  private func blocks(of markdown: String) -> [Block] {
    let options = AttributedString.MarkdownParsingOptions(
      allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
      return [Block(kind: .paragraph, identity: -1, parents: [], pieces: [Piece(text: markdown)])]
    }
    var blocks: [Block] = []
    var html = -2
    for run in parsed.runs {
      let piece = Piece(text: String(parsed[run.range].characters), inline: run.inlinePresentationIntent ?? [],
                        link: run.link, image: run.imageURL, title: run.alternateDescription)
      guard let intent = run.presentationIntent, let leaf = intent.components.first else {
        // HTML written as a block is shown as its text
        if blocks.last?.kind == .html { blocks[blocks.count - 1].pieces.append(piece) } else {
          blocks.append(Block(kind: .html, identity: html, parents: [], pieces: [piece]))
          html -= 1
        }
        continue
      }
      if let last = blocks.last, last.identity == leaf.identity, last.kind != .html {
        blocks[blocks.count - 1].pieces.append(piece)
        continue
      }
      let kind: Kind
      switch leaf.kind {
      case .header(let level): kind = .heading(level)
      case .codeBlock(let language): kind = .code(language)
      case .thematicBreak: kind = .rule
      case .tableCell(let column): kind = .cell(column)
      default: kind = .paragraph
      }
      blocks.append(Block(kind: kind, identity: leaf.identity, parents: intent.components.dropFirst().reversed().map { $0 }, pieces: [piece]))
    }
    return blocks
  }

  // MARK: setting

  private struct Margins { var top: CGFloat; var bottom: CGFloat }

  /// A block's own space above and below, as preview.css gives its element.
  private func margins(_ block: Block) -> Margins {
    switch block.kind {
    case .heading(let level):
      let s = headingSize(level)
      return Margins(top: (level == 1 ? 1.2 : 1) * s, bottom: 0.5 * s)
    case .code: return Margins(top: 0.8 * size, bottom: 0.8 * size)
    case .rule: return Margins(top: 1.8 * size, bottom: 1.8 * size)
    case .cell: return Margins(top: 0.8 * size, bottom: 0.8 * size)
    case .paragraph, .html:
      // a paragraph straight in a list item is the item's own line
      if case .listItem = block.parents.last?.kind { return Margins(top: 0.3 * size, bottom: 0.3 * size) }
      return Margins(top: 0.6 * size, bottom: 0.6 * size)
    }
  }

  private func margin(of parent: PresentationIntent.IntentType) -> CGFloat {
    switch parent.kind {
    case .blockQuote: return 0.8 * size
    case .orderedList, .unorderedList: return 0.5 * size
    case .listItem: return 0.3 * size
    case .table: return 0.8 * size
    default: return 0
    }
  }

  private func headingSize(_ level: Int) -> CGFloat { size * (level == 1 ? 2 : level == 2 ? 1.5 : level == 3 ? 1.25 : 1) }

  private func paragraphStyle(fontSize: CGFloat, lineFactor: CGFloat) -> (style: NSMutableParagraphStyle, baseline: CGFloat) {
    let style = NSMutableParagraphStyle()
    let height = (lineFactor * fontSize).rounded()
    style.minimumLineHeight = height
    style.maximumLineHeight = height
    let natural = NSLayoutManager().defaultLineHeight(for: font(fontSize))
    return (style, ((height - natural) / 2).rounded(.down))
  }

  func render(_ markdown: String) -> NSAttributedString {
    let out = NSMutableAttributedString()
    let blocks = blocks(of: markdown)
    guard !blocks.isEmpty else { return out }

    // the space between two blocks is the larger of what each asks for, with what they are in counted
    var tops: [CGFloat] = [], bottoms: [CGFloat] = []
    for (index, block) in blocks.enumerated() {
      var m = margins(block)
      let before = index > 0 ? Set(blocks[index - 1].parents.map(\.identity)) : []
      let after = index + 1 < blocks.count ? Set(blocks[index + 1].parents.map(\.identity)) : []
      for parent in block.parents {
        if !before.contains(parent.identity) { m.top = max(m.top, margin(of: parent)) }
        if !after.contains(parent.identity) { m.bottom = max(m.bottom, margin(of: parent)) }
      }
      tops.append(m.top); bottoms.append(m.bottom)
    }
    func spaceBefore(_ index: Int) -> CGFloat { index == 0 ? tops[0] : max(bottoms[index - 1], tops[index]) }

    var seenItems = Set<Int>()
    var index = 0
    while index < blocks.count {
      let block = blocks[index]
      if case .cell = block.kind {
        var end = index
        let table = block.parents.first { if case .table = $0.kind { return true } else { return false } }
        while end < blocks.count, blocks[end].parents.contains(where: { $0.identity == table?.identity }) { end += 1 }
        out.append(self.table(Array(blocks[index..<end]), spaceBefore: spaceBefore(index)))
        index = max(end, index + 1)
        continue
      }
      out.append(set(block, spaceBefore: spaceBefore(index), seenItems: &seenItems))
      index += 1
    }
    // the last block's own space below it, which nothing follows to hold
    if out.length > 0, out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
    return out
  }

  /// Where a block's text starts, and the quote bars to its left.
  private func indent(_ block: Block) -> (text: CGFloat, bars: [CGFloat], listDepth: Int, bulletDepth: Int) {
    var x: CGFloat = 0, bars: [CGFloat] = [], lists = 0, bullets = 0
    for parent in block.parents {
      switch parent.kind {
      case .blockQuote:
        bars.append(x)
        x += 3 + 1.2 * size
      case .unorderedList:
        x += 1.6 * size; lists += 1; bullets += 1
      case .orderedList:
        x += 1.6 * size; lists += 1
      default: break
      }
    }
    return (x, bars, lists, bullets)
  }

  private func set(_ block: Block, spaceBefore: CGFloat, seenItems: inout Set<Int>) -> NSAttributedString {
    let (x, bars, listDepth, bulletDepth) = indent(block)
    let quoted = !bars.isEmpty
    let textColor = quoted ? palette.textSecondary : palette.text
    let out = NSMutableAttributedString()

    func finish(_ style: NSMutableParagraphStyle, baseline: CGFloat) {
      out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
      out.addAttribute(.baselineOffset, value: baseline, range: NSRange(location: 0, length: out.length))
      if quoted { out.addAttribute(.previewQuoteBars, value: bars.map { NSNumber(value: Double($0)) }, range: NSRange(location: 0, length: out.length)) }
    }

    switch block.kind {
    case .rule:
      let style = NSMutableParagraphStyle()
      style.minimumLineHeight = 1; style.maximumLineHeight = 1
      style.paragraphSpacingBefore = spaceBefore
      style.firstLineHeadIndent = x; style.headIndent = x
      out.append(NSAttributedString(string: "\u{00A0}\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .previewRule: true]))
      finish(style, baseline: 0)
      return out

    case .code(let language):
      var code = block.pieces.map(\.text).joined()
      if code.hasSuffix("\n") { code.removeLast() }
      let fontSize = 0.85 * size
      let mono = font(fontSize, mono: true)
      let pad: CGFloat = 16, side = 1.2 * 16
      let box = PreviewBox(marginTop: spaceBefore, left: x)
      let (base, baseline) = paragraphStyle(fontSize: fontSize, lineFactor: factor)
      base.firstLineHeadIndent = x + side; base.headIndent = x + side; base.tailIndent = -side
      base.lineBreakMode = .byCharWrapping
      let colored = NSMutableAttributedString()
      if let language, !language.isEmpty, let tokens = CodeHighlighter.shared.tokens(code: code, language: language) {
        for token in tokens {
          colored.append(NSAttributedString(string: token.text, attributes: [
            .font: mono, .foregroundColor: CodeHighlighter.color(for: token.scopes, palette: palette) ?? textColor,
          ]))
        }
      } else {
        colored.append(NSAttributedString(string: code, attributes: [.font: mono, .foregroundColor: textColor]))
      }
      colored.append(NSAttributedString(string: "\n", attributes: [.font: mono, .foregroundColor: textColor]))
      // each line is a paragraph: the first holds the room above the letters, the last the room below
      let ns = colored.string as NSString
      var location = 0, first = true
      while location < ns.length {
        let line = ns.paragraphRange(for: NSRange(location: location, length: 0))
        let style = base.mutableCopy() as! NSMutableParagraphStyle
        if first { style.paragraphSpacingBefore = spaceBefore + pad }
        if NSMaxRange(line) >= ns.length { style.paragraphSpacing = pad }
        colored.addAttribute(.paragraphStyle, value: style, range: line)
        first = false
        location = NSMaxRange(line)
      }
      colored.addAttribute(.baselineOffset, value: baseline, range: NSRange(location: 0, length: colored.length))
      colored.addAttribute(.previewCodeBlock, value: box, range: NSRange(location: 0, length: colored.length))
      if quoted { colored.addAttribute(.previewQuoteBars, value: bars.map { NSNumber(value: Double($0)) }, range: NSRange(location: 0, length: colored.length)) }
      return colored

    case .heading(let level):
      let fontSize = headingSize(level)
      let (style, baseline) = paragraphStyle(fontSize: fontSize, lineFactor: level == 1 ? 1.3 : factor)
      style.paragraphSpacingBefore = spaceBefore
      style.firstLineHeadIndent = x; style.headIndent = x
      appendInline(block.pieces, to: out, size: fontSize, weight: level == 1 ? .bold : .semibold, color: quoted ? textColor : palette.heading,
                   kern: level == 1 ? -0.02 * fontSize : level == 2 ? -0.01 * fontSize : 0)
      out.append(NSAttributedString(string: "\n", attributes: [.font: font(fontSize)]))
      finish(style, baseline: baseline)
      return out

    case .paragraph, .html, .cell:
      let (style, baseline) = paragraphStyle(fontSize: size, lineFactor: factor)
      style.paragraphSpacingBefore = spaceBefore
      style.headIndent = x
      style.firstLineHeadIndent = x
      var pieces = block.pieces
      // the mark of a list item goes before its first paragraph, in the space the list sets its text in by
      if listDepth > 0, let item = block.parents.last(where: { if case .listItem = $0.kind { return true } else { return false } }),
         block.parents.last?.identity == item.identity, seenItems.insert(item.identity).inserted {
        var marker = "•"
        if case .listItem(let ordinal) = item.kind,
           let list = block.parents.last(where: { if case .orderedList = $0.kind { return true }; if case .unorderedList = $0.kind { return true }; return false }) {
          if case .orderedList = list.kind { marker = "\(ordinal)." } else { marker = bulletDepth <= 1 ? "•" : bulletDepth == 2 ? "◦" : "▪" }
        }
        style.firstLineHeadIndent = max(0, x - 1.6 * size)
        style.tabStops = [NSTextTab(textAlignment: .right, location: x - 0.4 * size), NSTextTab(textAlignment: .left, location: x)]
        // a task: the brackets taken off the text, and a box in their place
        var box: NSAttributedString?
        if let first = pieces.first, first.inline.isEmpty, first.link == nil, first.image == nil {
          for (prefix, checked) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where first.text.hasPrefix(prefix) {
            pieces[0].text = String(first.text.dropFirst(4))
            let attachment = NSTextAttachment()
            attachment.image = Self.checkbox(checked: checked, palette: palette, size: (size * 0.8).rounded())
            let side = (size * 0.8).rounded()
            attachment.bounds = NSRect(x: 0, y: -1, width: side, height: side)
            box = NSAttributedString(attachment: attachment)
            break
          }
        }
        let ordered = marker != "•" && marker != "◦" && marker != "▪"
        if let box, !ordered {
          // in a list of bullets the box is the item's mark: it stands where the bullet would, not beside one
          out.append(NSAttributedString(string: "\t", attributes: [.font: font(size), .foregroundColor: textColor]))
          out.append(box)
          out.append(NSAttributedString(string: "\t", attributes: [.font: font(size), .foregroundColor: textColor]))
        } else {
          out.append(NSAttributedString(string: "\t\(marker)\t", attributes: [.font: font(size), .foregroundColor: textColor]))
          if let box {
            // a numbered task keeps its number, which says something, and has its box after it
            out.append(box)
            out.append(NSAttributedString(string: " ", attributes: [.font: font(size), .kern: 0.5 * size - font(size).advancement(forGlyph: font(size).glyph(withName: "space")).width]))
          }
        }
      }
      appendInline(pieces, to: out, size: size, weight: .regular, color: textColor, kern: 0, literal: block.kind == .html)
      if !out.string.hasSuffix("\n") { out.append(NSAttributedString(string: "\n", attributes: [.font: font(size)])) }
      finish(style, baseline: baseline)
      return out
    }
  }

  private func appendInline(_ pieces: [Piece], to out: NSMutableAttributedString, size: CGFloat, weight: EditorTheme.Weight,
                            color: NSColor, kern: CGFloat, literal: Bool = false) {
    for piece in pieces {
      if let url = piece.image {
        appendImage(url, alt: piece.text, to: out, size: size, color: color, link: piece.link)
        continue
      }
      var text = piece.text
      if piece.inline.contains(.softBreak) { text = " " }
      if piece.inline.contains(.lineBreak) { text = "\u{2028}" }
      if literal, text.hasSuffix("\n") { text.removeLast() }
      let code = piece.inline.contains(.code)
      var attributes: [NSAttributedString.Key: Any] = [
        .font: font(code ? 0.88 * size : size, weight: piece.inline.contains(.stronglyEmphasized) ? .bold : weight,
                    italic: piece.inline.contains(.emphasized), mono: code),
        .foregroundColor: color,
      ]
      if kern != 0 { attributes[.kern] = kern }
      if code { attributes[.previewInlineCode] = true }
      if piece.inline.contains(.strikethrough) {
        attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        attributes[.foregroundColor] = color.withAlphaComponent(color.alphaComponent * 0.6)
      }
      if let link = piece.link {
        attributes[.link] = link
        attributes[.foregroundColor] = palette.link
      }
      out.append(NSAttributedString(string: text, attributes: attributes))
    }
  }

  private func appendImage(_ url: URL, alt: String, to out: NSMutableAttributedString, size: CGFloat, color: NSColor, link: URL?) {
    switch images.state(of: url) {
    case .loaded(let image):
      let attachment = NSTextAttachment()
      attachment.attachmentCell = PreviewImageCell(image: image, border: palette.border)
      // a picture with words for it stands on a line of its own
      let own = !alt.isEmpty
      if own, out.length > 0, !out.string.hasSuffix("\u{2028}"), !out.string.hasSuffix("\t") { out.append(NSAttributedString(string: "\u{2028}", attributes: [.font: font(size)])) }
      let piece = NSMutableAttributedString(attachment: attachment)
      if let link { piece.addAttribute(.link, value: link, range: NSRange(location: 0, length: piece.length)) }
      piece.addAttribute(.toolTip, value: alt, range: NSRange(location: 0, length: piece.length))
      out.append(piece)
      if own { out.append(NSAttributedString(string: "\u{2028}", attributes: [.font: font(size)])) }
    case .failed:
      // what a browser shows of a picture it cannot load: its words, faint
      out.append(NSAttributedString(string: alt.isEmpty ? "\u{FFFC}" : alt, attributes: [
        .font: font(size), .foregroundColor: color.withAlphaComponent(color.alphaComponent * 0.3),
        .toolTip: "Failed to load: \(url.absoluteString)",
      ]))
    case .loading:
      break
    }
  }

  private func table(_ cells: [Block], spaceBefore: CGFloat) -> NSAttributedString {
    let out = NSMutableAttributedString()
    var columns: [PresentationIntent.TableColumn] = []
    for parent in cells.first?.parents ?? [] { if case .table(let c) = parent.kind { columns = c } }
    guard !columns.isEmpty else { return out }
    let table = NSTextTable()
    table.numberOfColumns = columns.count
    table.collapsesBorders = false   // each line is drawn once below, which is what collapsing is; margins hold only without it
    table.hidesEmptyCells = false
    table.setContentWidth(100, type: .percentageValueType)
    let x = indent(cells[0]).text
    var row = -1, rowIdentity = Int.min
    for cell in cells {
      guard case .cell(let column) = cell.kind else { continue }
      var header = false
      for parent in cell.parents {
        switch parent.kind {
        case .tableHeaderRow: header = true; if parent.identity != rowIdentity { rowIdentity = parent.identity; row += 1 }
        case .tableRow: if parent.identity != rowIdentity { rowIdentity = parent.identity; row += 1 }
        default: break
        }
      }
      let block = NSTextTableBlock(table: table, startingRow: max(0, row), rowSpan: 1, startingColumn: column, columnSpan: 1)
      block.setWidth(1, type: .absoluteValueType, for: .border)
      if column > 0 { block.setWidth(0, type: .absoluteValueType, for: .border, edge: .minX) }
      if row > 0 { block.setWidth(0, type: .absoluteValueType, for: .border, edge: .minY) }
      block.setBorderColor(palette.border)
      block.setWidth(0.5 * size, type: .absoluteValueType, for: .padding, edge: .minY)
      block.setWidth(0.5 * size, type: .absoluteValueType, for: .padding, edge: .maxY)
      block.setWidth(0.8 * size, type: .absoluteValueType, for: .padding, edge: .minX)
      block.setWidth(0.8 * size, type: .absoluteValueType, for: .padding, edge: .maxX)
      if row <= 0 { block.setWidth(spaceBefore, type: .absoluteValueType, for: .margin, edge: .minY) }
      if column == 0, x > 0 { block.setWidth(x, type: .absoluteValueType, for: .margin, edge: .minX) }
      if header { block.backgroundColor = palette.codeBg }
      let (style, baseline) = paragraphStyle(fontSize: size, lineFactor: factor)
      style.textBlocks = [block]
      switch column < columns.count ? columns[column].alignment : .left {
      case .center: style.alignment = .center
      case .right: style.alignment = .right
      default: style.alignment = .left
      }
      let text = NSMutableAttributedString()
      appendInline(cell.pieces, to: text, size: size, weight: header ? .semibold : .regular, color: palette.text, kern: 0)
      text.append(NSAttributedString(string: "\n", attributes: [.font: font(size)]))
      text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
      text.addAttribute(.baselineOffset, value: baseline, range: NSRange(location: 0, length: text.length))
      out.append(text)
    }
    return out
  }

  /// A task's box: empty, or filled with the accent and ticked. It cannot be clicked, as in the Electron app.
  static func checkbox(checked: Bool, palette: Palette, size: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
      let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: 3, yRadius: 3)
      if checked {
        palette.accent.withAlphaComponent(0.6).setFill()
        path.fill()
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: rect.width * 0.25, y: rect.height * 0.52))
        tick.line(to: NSPoint(x: rect.width * 0.43, y: rect.height * 0.32))
        tick.line(to: NSPoint(x: rect.width * 0.76, y: rect.height * 0.72))
        tick.lineWidth = max(1.2, size / 8)
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        palette.accentForeground.setStroke()
        tick.stroke()
      } else {
        palette.textMuted.setStroke()
        path.lineWidth = 1
        path.stroke()
      }
      return true
    }
  }
}

/// A picture in the text: never wider than the column, with rounded corners and a thin border.
final class PreviewImageCell: NSTextAttachmentCell {
  let picture: NSImage
  let border: NSColor
  /// The column's width, set by the view before it lays the text out.
  nonisolated(unsafe) static var maxWidth: CGFloat = 720

  init(image: NSImage, border: NSColor) {
    picture = image
    self.border = border
    super.init()
  }
  required init(coder: NSCoder) { fatalError() }

  override nonisolated func cellSize() -> NSSize {
    let natural = picture.size
    guard natural.width > 0, natural.height > 0 else { return .zero }
    let scale = min(1, Self.maxWidth / natural.width)
    return NSSize(width: (natural.width * scale).rounded(), height: (natural.height * scale).rounded())
  }

  override nonisolated func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
    let path = NSBezierPath(roundedRect: cellFrame.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    picture.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    border.setStroke()
    path.stroke()
  }
}

/// The pictures of a preview: fetched once, kept while the window is open.
final class PreviewImages {
  enum State { case loading, loaded(NSImage), failed }

  private var states: [URL: State] = [:]
  var onChange: () -> Void = {}

  /// What the Electron app's page was let load a picture from: https, a file by its whole path, or data in the text.
  static func allowed(_ url: URL) -> Bool {
    switch url.scheme?.lowercased() {
    case "https", "data": return true
    case "file": return url.path.hasPrefix("/")
    default: return false
    }
  }

  func state(of url: URL) -> State {
    if let known = states[url] { return known }
    guard Self.allowed(url) else { states[url] = .failed; return .failed }
    states[url] = .loading
    if url.isFileURL {
      let state: State = NSImage(contentsOf: url).map { .loaded($0) } ?? .failed
      states[url] = state
      return state
    }
    let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
      let image = data.flatMap { NSImage(data: $0) }
      DispatchQueue.main.async {
        guard let self else { return }
        self.states[url] = image.map { .loaded($0) } ?? .failed
        self.onChange()
      }
    }
    task.resume()
    return .loading
  }
}
