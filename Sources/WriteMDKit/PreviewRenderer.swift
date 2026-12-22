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
  /// A task's box: where its brackets are in the Markdown text, in UTF-16 units, as an `NSNumber`.
  nonisolated static let previewTask = NSAttributedString.Key("WriteMDPreviewTask")
  /// A heading: the line it starts on in the Markdown text, counted from 1, as an `NSNumber`. The outline finds it by it.
  nonisolated static let previewHeading = NSAttributedString.Key("WriteMDPreviewHeading")
  /// A picture: its `NSImage`, on the character of its attachment. Rich text and paper make their own of it; a
  /// rendering away from the main thread gives the attachment no cell, which only the main thread may make.
  nonisolated static let previewPicture = NSAttributedString.Key("WriteMDPreviewPicture")
  /// A formula's picture: its `MathDrawn`.
  nonisolated static let previewMath = NSAttributedString.Key("WriteMDPreviewMath")
  /// A formula KaTeX could not make, shown as written.
  nonisolated static let previewMathError = NSAttributedString.Key("WriteMDPreviewMathError")
  /// A diagram's picture (Mermaid.swift): drawn on the page as it is, with no frame.
  nonisolated static let previewDiagram = NSAttributedString.Key("WriteMDPreviewDiagram")
}

/// One box, shared by every character in it.
nonisolated final class PreviewBox: NSObject {
  /// The space above the box that is the block's margin, not the box.
  let marginTop: CGFloat
  let left: CGFloat
  init(marginTop: CGFloat, left: CGFloat) { self.marginTop = marginTop; self.left = left }
}

nonisolated struct PreviewRenderer {
  let palette: Palette
  /// Pictures that have been fetched, and the addresses that could not be.
  let images: PreviewImages
  /// The folder of the document's file, which the paths of its pictures are read from; nil for an untitled text,
  /// whose relative paths lead nowhere.
  var folder: URL? = nil
  /// What going over the reader's blocks finds: footnotes, callouts, headings (PreviewExtras.swift).
  let extras = PreviewExtras()
  /// When set, each piece's letters are marked with the block and the piece they were set from, which copying from the
  /// preview finds a selection's place in the blocks by (HTMLExport.swift). Nil for the preview itself.
  var origins: PreviewOrigins? = nil
  /// For a rendering away from the main thread: the pictures as they were when the work was handed over, asked in
  /// place of `images`, which only the main thread may ask.
  var frozen: PictureStates? = nil
  /// The preview's diagrams, asked on the main thread when nothing is `frozen` (Mermaid.swift). Without either, a
  /// diagram's text is shown as code.
  var diagrams: PreviewDiagrams? = nil

  private var theme: CustomTheme { palette.theme }
  private var size: CGFloat { theme.fontSize }
  private var factor: CGFloat { theme.lineHeight }

  private func font(_ size: CGFloat, weight: EditorTheme.Weight = .regular, italic: Bool = false, mono: Bool = false) -> NSFont {
    var look = EditorTheme()
    look.fontFamily = DocumentWindowController.editorFont(theme.fontFamily)
    return look.font(size: size, weight: weight, italic: italic, monospace: mono)
  }

  // MARK: reading

  struct Piece {
    var text: String
    var inline: InlinePresentationIntent = []
    var link: URL?
    var image: URL?
    var title: String?
    /// Where the piece starts and ends in the Markdown text: lines and columns in bytes, all counted from 1, the end's
    /// column the last byte of the piece's last character. Four bytes each, as a long document has hundreds of
    /// thousands of pieces.
    var line: Int32 = 0, column: Int32 = 0, endLine: Int32 = 0, endColumn: Int32 = 0
    /// What the extras make of it (PreviewExtras.swift); nil for nearly every piece, which keeps a piece as small as it
    /// was: a long document has hundreds of thousands.
    var extra: PieceExtra?
  }

  enum Kind: Equatable {
    case paragraph, heading(Int), code(String?), rule, cell(Int), html
    /// The front matter's lines, shown as a small muted block.
    case frontMatter
    /// `[toc]`: the document's headings.
    case toc
  }

  struct Block {
    var kind: Kind
    var identity: Int
    /// What the block is in, outermost first.
    var parents: [PresentationIntent.IntentType]
    var pieces: [Piece]
  }

  private func blocks(of markdown: String, source: PreviewSource) -> [Block] {
    var options = AttributedString.MarkdownParsingOptions(
      allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    options.appliesSourcePositionAttributes = true
    // the formulas out of the reader's reach, the same places kept (Math.swift)
    let math = MathScan.substitute(markdown)
    // a picture's relative path is read from the document's folder, as a browser reads it from the page's
    guard let parsed = try? AttributedString(markdown: math?.text ?? markdown, options: options, baseURL: folder) else {
      return [Block(kind: .paragraph, identity: -1, parents: [], pieces: [Piece(text: markdown)])]
    }
    var blocks: [Block] = []
    var html = -2
    for run in parsed.runs {
      let position = run.markdownSourcePosition
      let piece = Piece(text: String(parsed[run.range].characters), inline: run.inlinePresentationIntent ?? [],
                        link: run.link, image: run.imageURL.map(fileURL(for:)), title: run.alternateDescription,
                        line: Int32(clamping: position?.startLine ?? 0), column: Int32(clamping: position?.startColumn ?? 0),
                        endLine: Int32(clamping: position?.endLine ?? 0), endColumn: Int32(clamping: position?.endColumn ?? 0))
      guard let intent = run.presentationIntent, let leaf = intent.components.first else {
        // HTML written as a block is shown as its text
        if blocks.last?.kind == .html { blocks[blocks.count - 1].pieces.append(piece) } else {
          blocks.append(Block(kind: .html, identity: html, parents: [], pieces: [piece]))
          html -= 1
        }
        continue
      }
      // a code block is shown as it is written, pictures' syntax and all
      var pieces = [piece]
      if case .codeBlock = leaf.kind {} else { pieces = loosePictures(in: piece, source: source) }
      if let last = blocks.last, last.identity == leaf.identity, last.kind != .html {
        blocks[blocks.count - 1].pieces.append(contentsOf: pieces)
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
      blocks.append(Block(kind: kind, identity: leaf.identity, parents: intent.components.dropFirst().reversed().map { $0 }, pieces: pieces))
    }
    if let math { MathScan.place(math.spans, in: &blocks) }
    return blocks
  }

  /// A picture's address as the reader gave it, or, for a whole path on the disk written as it is, that file: the
  /// reader makes a file of it only when it has a folder to read paths from.
  private func fileURL(for url: URL) -> URL {
    guard url.scheme == nil, url.baseURL == nil else { return url }
    let path = url.path(percentEncoded: false)
    return path.hasPrefix("/") ? URL(fileURLWithPath: path) : url
  }

  /// `![words](my picture.png)`: a path with spaces in it, which Markdown does not take for a picture's path without
  /// `<` `>` around it, but which people write, and other Markdown editors show. Only a path to a file of a picture's
  /// kind is taken, so that the brackets of a sentence stay words.
  private static let loosePicture = try! NSRegularExpression(
    pattern: #"!\[([^\]\n]*)\]\(([^()<>"\n]* [^()<>"\n]*\.(?:png|jpe?g|gif|webp|heic|heif|tiff?|bmp|svg|avif))\)"#,
    options: [.caseInsensitive])

  /// A piece of plain text with such pictures in it, cut into its words and its pictures. The reader has taken the
  /// backslashes out of the piece's text, so a picture written `\![as text](my picture.png)` is told from one written to
  /// be shown by the text it was read from: the matches there and in the piece are the same ones, in the same order.
  private func loosePictures(in piece: Piece, source: PreviewSource) -> [Piece] {
    guard piece.inline.isDisjoint(with: [.code]), piece.link == nil, piece.image == nil, piece.text.contains("!["),
          let written = source.range(of: piece)
    else { return [piece] }
    let text = piece.text as NSString
    let matches = Self.loosePicture.matches(in: piece.text, range: NSRange(location: 0, length: text.length))
    let writtenMatches = Self.loosePicture.matches(in: source.text as String, range: written)
    // the matches cannot be paired when the reader took out more than backslashes: none is taken, the words stay
    guard matches.count == writtenMatches.count else { return [piece] }
    var pieces: [Piece] = [], from = 0
    for (match, writtenMatch) in zip(matches, writtenMatches) {
      guard !source.isEscaped(writtenMatch.range.location) else { continue }
      let path = text.substring(with: match.range(at: 2))
      guard !path.contains("://") else { continue }
      let url: URL
      if path.hasPrefix("/") { url = URL(fileURLWithPath: path) }
      else if let folder { url = URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL }
      else { continue }
      var before = piece
      before.text = text.substring(with: NSRange(location: from, length: match.range.location - from))
      if !before.text.isEmpty { pieces.append(before) }
      var picture = piece
      picture.text = text.substring(with: match.range(at: 1))
      picture.image = url
      pieces.append(picture)
      from = NSMaxRange(match.range)
    }
    guard !pieces.isEmpty else { return [piece] }
    var after = piece
    after.text = text.substring(from: from)
    if !after.text.isEmpty { pieces.append(after) }
    return pieces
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
    case .frontMatter: return Margins(top: 0, bottom: 0.8 * size)
    case .rule: return Margins(top: 1.8 * size, bottom: 1.8 * size)
    case .cell: return Margins(top: 0.8 * size, bottom: 0.8 * size)
    case .paragraph, .html, .toc:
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

  /// The editor's scale (MarkdownTextView.headingScale): four is a little larger than the body, five and six its size.
  private func headingSize(_ level: Int) -> CGFloat { size * MarkdownTextView.headingScale(level) }

  private func paragraphStyle(fontSize: CGFloat, lineFactor: CGFloat) -> (style: NSMutableParagraphStyle, baseline: CGFloat) {
    let style = NSMutableParagraphStyle()
    let height = (lineFactor * fontSize).rounded()
    style.minimumLineHeight = height
    style.maximumLineHeight = height
    let natural = NSLayoutManager().defaultLineHeight(for: font(fontSize))
    return (style, ((height - natural) / 2).rounded(.down))
  }

  /// The pictures a text shows, as its rendering asks for them, found by reading the text without setting it.
  func pictures(in markdown: String) -> [URL] {
    blocks(of: markdown, source: PreviewSource(markdown)).flatMap { $0.pieces.compactMap(\.image) }
  }

  /// A part of a parsed document: the document's own blocks, or the footnotes' notes under their rule.
  struct Part {
    var blocks: [Block]
    var source: PreviewSource
    /// The places the preview's own links scroll to, by the identity of their block.
    var anchors: [Int: String]
    /// The callouts, by the identity of their quote.
    var callouts: [Int: CalloutKind]
    var notes: Bool
  }

  /// A text read and gone over, ready to be set as a page (`render`) or written as HTML (HTMLExport.swift).
  struct Parsed {
    var parts: [Part]
    /// The headings `[toc]` lists, in their order.
    var headings: [(level: Int, text: String, anchor: String)]
  }

  func parse(_ markdown: String) -> Parsed {
    let source = PreviewSource(markdown)
    // the front matter and the footnotes' notes taken out for the reader, as blank lines
    let prepared = PreviewPrepared(markdown)
    extras.notes = prepared.notes
    var blocks = blocks(of: prepared.text, source: source)
    decorate(&blocks, source: source)
    if let front = prepared.frontMatter {
      blocks.insert(Block(kind: .frontMatter, identity: extras.identity(), parents: [], pieces: [Piece(text: front)]), at: 0)
    }
    var parts = [Part(blocks: blocks, source: source, anchors: extras.anchors, callouts: extras.callouts, notes: false)]
    // the notes of the footnotes referred to, at the end under a rule, in the order of their first reference
    if !extras.used.isEmpty {
      let notes = noteBlocks()
      parts.append(Part(blocks: [Block(kind: .rule, identity: extras.identity(), parents: [], pieces: [])] + notes.blocks,
                        source: notes.source, anchors: notes.anchors, callouts: extras.callouts, notes: true))
    }
    return Parsed(parts: parts, headings: extras.headings)
  }

  func render(_ markdown: String) -> NSAttributedString { render(parse(markdown)) }

  func render(_ parsed: Parsed) -> NSAttributedString {
    // away from the main thread (printing, an export, a copy), the formulas the window has not drawn in these colours
    // are drawn first, all at once: a first setting finds them
    if frozen != nil, !Thread.isMainThread, Self.hasMath(parsed) {
      extras.findingMath = true
      _ = setParts(parsed)
      extras.findingMath = false
      let wanted = extras.mathWanted
      extras.mathWanted = []
      for (key, image) in MathPictures.drawWaiting(Array(wanted), timeout: Self.mathTimeout) { extras.mathDrawn[key] = image }
    }
    return setParts(parsed)
  }

  /// How long a rendering away from the main thread waits for its formulas to be drawn.
  static let mathTimeout: TimeInterval = 10

  static func hasMath(_ parsed: Parsed) -> Bool {
    parsed.parts.contains { $0.blocks.contains { $0.pieces.contains { $0.math != nil } } }
  }

  private func setParts(_ parsed: Parsed) -> NSAttributedString {
    let out = NSMutableAttributedString()
    extras.mathCount = 0
    var first = 0
    for part in parsed.parts {
      extras.callouts = part.callouts
      set(part.blocks, into: out, source: part.source, anchors: part.anchors, notes: part.notes, first: first)
      first += part.blocks.count
    }
    // the emoji table is let go a while after the last rendering that asked it for one
    if extras.askedForEmoji { EmojiTable.shared.keep() }
    // the preview's pass with math is over: KaTeX keeps what it and the pass before asked for
    if frozen == nil, extras.mathCount > 0, !extras.findingMath { MathTeX.shared.passEnded() }
    // the last block's own space below it, which nothing follows to hold; but a box's room below its last line is the
    // box's, kept by that line's end, without which the box ends right under the letters
    if out.length > 0, out.string.hasSuffix("\n"), out.attribute(.previewCodeBlock, at: out.length - 1, effectiveRange: nil) == nil {
      out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
    }
    return out
  }

  /// The footnotes' notes as a numbered list, each ending with an arrow back to its first reference. A note can refer
  /// to one not referred to before: the notes are read again until no new one comes.
  private func noteBlocks() -> (blocks: [Block], source: PreviewSource, anchors: [Int: String]) {
    var made: [Block] = [], source = PreviewSource("")
    var count = 0, rounds = 0
    // the references in the text keep their places; one first made in a note is made again with the notes each round
    let anchoredInText = extras.anchoredReferences
    while count < extras.used.count, rounds < 5 {
      count = extras.used.count
      rounds += 1
      extras.anchoredReferences = anchoredInText
      var markdown = ""
      for (index, label) in extras.used.enumerated() {
        let marker = "\(index + 1). ", pad = String(repeating: " ", count: marker.count)
        var lines = (extras.notes[label] ?? "").components(separatedBy: "\n")
        let back = " [↩](\(PreviewAnchor.url("fnref-\(index + 1)").absoluteString))"
        if let last = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { lines[last] += back } else { lines = [back] }
        markdown += marker + lines[0] + "\n"
        for line in lines.dropFirst() { markdown += (line.isEmpty ? "" : pad + line) + "\n" }
      }
      source = PreviewSource(markdown)
      extras.callouts = [:]
      made = blocks(of: markdown, source: source)
      decorate(&made, source: source, notes: true)
    }
    // each note's first paragraph is where its references scroll to: an item of the notes' own list, the outermost,
    // not of a list in a note
    var items = Set<Int>(), anchors: [Int: String] = [:]
    for block in made {
      let item = block.parents.first { if case .listItem = $0.kind { return true } else { return false } }
      if let item, case .listItem(let ordinal) = item.kind, items.insert(item.identity).inserted { anchors[block.identity] = "fn-\(ordinal)" }
    }
    return (made, source, anchors)
  }

  /// Sets `blocks` after what `out` holds. `anchors` are the places the preview's own links scroll to, by the identity
  /// of their block; `notes` for the footnotes' notes, whose task boxes are not the document's. `first` is the number
  /// of the first block among all the parts' blocks, which `origins` marks.
  private func set(_ blocks: [Block], into out: NSMutableAttributedString, source: PreviewSource, anchors: [Int: String],
                   notes: Bool = false, first: Int = 0) {
    guard !blocks.isEmpty else { return }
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
        out.append(self.table(Array(blocks[index..<end]), spaceBefore: spaceBefore(index), first: first + index))
        index = max(end, index + 1)
        continue
      }
      origins?.block = first + index
      let made = set(block, spaceBefore: spaceBefore(index), seenItems: &seenItems, source: source, notes: notes)
      origins?.markWhole(made, kind: block.kind)
      if let anchor = anchors[block.identity], made.length > 0 {
        // not over an anchor of its own: a footnote's first reference in a heading keeps its place
        made.enumerateAttribute(.previewAnchor, in: NSRange(location: 0, length: made.length)) { value, run, _ in
          if value == nil { made.addAttribute(.previewAnchor, value: anchor, range: run) }
        }
      }
      out.append(made)
      index += 1
    }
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

  /// The colour of each quote bar a block is beside: the accent, or a callout's own.
  private func barColors(_ block: Block) -> [NSColor]? {
    guard !extras.callouts.isEmpty else { return nil }
    let quotes = block.parents.filter { if case .blockQuote = $0.kind { return true } else { return false } }
    guard quotes.contains(where: { extras.callouts[$0.identity] != nil }) else { return nil }
    return quotes.map { extras.callouts[$0.identity]?.color(palette) ?? palette.accent }
  }

  /// Sets the letters of `range` on `baseline`, and the raised and lowered ones that far above or below it.
  private func setBaseline(_ baseline: CGFloat, in out: NSMutableAttributedString, range: NSRange) {
    out.addAttribute(.baselineOffset, value: baseline, range: range)
    guard extras.shifted else { return }
    out.enumerateAttribute(.previewShift, in: range) { value, run, _ in
      guard let shift = value as? NSNumber else { return }
      out.addAttribute(.baselineOffset, value: baseline + CGFloat(shift.doubleValue), range: run)
    }
  }

  private func set(_ block: Block, spaceBefore: CGFloat, seenItems: inout Set<Int>, source: PreviewSource,
                   notes: Bool) -> NSMutableAttributedString {
    let (x, bars, listDepth, bulletDepth) = indent(block)
    let quoted = !bars.isEmpty
    let colors = barColors(block)
    // a callout's words are the text's, not a quote's fainter ones
    let inCallout = block.parents.last(where: { if case .blockQuote = $0.kind { return true } else { return false } })
      .map { extras.callouts[$0.identity] != nil } ?? false
    let textColor = quoted && !inCallout ? palette.textSecondary : palette.text
    let out = NSMutableAttributedString()

    func finish(_ style: NSMutableParagraphStyle, baseline: CGFloat) {
      out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
      setBaseline(baseline, in: out, range: NSRange(location: 0, length: out.length))
      if quoted { out.addAttribute(.previewQuoteBars, value: bars.map { NSNumber(value: Double($0)) }, range: NSRange(location: 0, length: out.length)) }
      if let colors { out.addAttribute(.previewQuoteColors, value: colors, range: NSRange(location: 0, length: out.length)) }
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

    case .toc:
      // the headings, each a link to it, set in by its level below the largest
      let top = extras.headings.map(\.level).min() ?? 1
      for entry in extras.headings where !entry.text.isEmpty {
        let (style, baseline) = paragraphStyle(fontSize: size, lineFactor: factor)
        let left = x + CGFloat(entry.level - top) * 1.2 * size
        style.firstLineHeadIndent = left; style.headIndent = left
        style.paragraphSpacingBefore = out.length == 0 ? spaceBefore : 0
        out.append(NSAttributedString(string: entry.text, attributes: [
          .font: font(size), .foregroundColor: palette.link, .link: PreviewAnchor.url(entry.anchor),
          .paragraphStyle: style, .baselineOffset: baseline,
        ]))
        out.append(NSAttributedString(string: "\n", attributes: [.font: font(size), .paragraphStyle: style]))
      }
      if quoted, out.length > 0 { out.addAttribute(.previewQuoteBars, value: bars.map { NSNumber(value: Double($0)) }, range: NSRange(location: 0, length: out.length)) }
      return out

    case .frontMatter:
      // small, muted, in the code font, in a box of its own
      let fontSize = 0.8 * size
      let colored = NSMutableAttributedString(string: block.pieces.map(\.text).joined() + "\n", attributes: [
        .font: font(fontSize, mono: true), .foregroundColor: palette.textMuted,
      ])
      return boxed(colored, fontSize: fontSize, pad: 10, side: 14, spaceBefore: spaceBefore, x: x, bars: bars, colors: colors)

    case .code(let language):
      var code = block.pieces.map(\.text).joined()
      if code.hasSuffix("\n") { code.removeLast() }
      var failure: String?
      if Mermaid.isDiagram(language) {
        switch diagram(code) {
        case .diagram(let drawn):
          // a picture on a line of its own, standing on the line, as a picture in a paragraph does
          out.append(diagramLine(drawn))
          let (style, baseline) = paragraphStyle(fontSize: size, lineFactor: factor)
          style.paragraphSpacingBefore = spaceBefore
          style.firstLineHeadIndent = x; style.headIndent = x
          style.maximumLineHeight = 0
          style.alignment = .center
          finish(style, baseline: baseline)
          out.addAttribute(.baselineOffset, value: 0, range: NSRange(location: 0, length: 1))
          return out
        case .failed(let message): failure = message
        case .code: break
        }
      }
      let fontSize = 0.85 * size
      let mono = font(fontSize, mono: true)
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
      if let failure {
        // what Mermaid said was wrong, muted, under the code it was said of
        colored.append(NSAttributedString(string: "Mermaid: \(failure)\n", attributes: [
          .font: font(fontSize, italic: true), .foregroundColor: palette.textMuted,
        ]))
      }
      return boxed(colored, fontSize: fontSize, pad: 16, side: 1.2 * 16, spaceBefore: spaceBefore, x: x, bars: bars, colors: colors)

    case .heading(let level):
      let fontSize = headingSize(level)
      let (style, baseline) = paragraphStyle(fontSize: fontSize, lineFactor: level == 1 ? 1.3 : factor)
      style.paragraphSpacingBefore = spaceBefore
      style.firstLineHeadIndent = x; style.headIndent = x
      // six is told from five by its colour, faded as in the editor
      var color = quoted ? textColor : palette.heading
      if level >= 6 { color = color.withAlphaComponent(color.alphaComponent * MarkdownTextView.headingSixAlpha) }
      appendInline(block.pieces, to: out, size: fontSize, weight: level == 1 ? .bold : .semibold, color: color,
                   kern: level == 1 ? -0.02 * fontSize : level == 2 ? -0.01 * fontSize : 0)
      out.append(NSAttributedString(string: "\n", attributes: [.font: font(fontSize)]))
      finish(style, baseline: baseline)
      // the document's own headings, which the outline follows; not the ones in the footnotes' notes
      if !notes, let line = block.pieces.first?.line, line > 0 {
        out.addAttribute(.previewHeading, value: NSNumber(value: line), range: NSRange(location: 0, length: out.length))
      }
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
            let made = NSMutableAttributedString(attachment: attachment)
            // a click on it ticks the box in the text, at the place the item's brackets are
            if !notes, let place = source.task(line: Int(first.line), column: Int(first.column)) {
              made.addAttributes([.previewTask: NSNumber(value: place), .cursor: NSCursor.pointingHand],
                                 range: NSRange(location: 0, length: made.length))
            }
            box = made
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
      // a line with a picture is as tall as the picture, which stands on the line and is not lifted as the letters
      // are; held to the letters' height, the picture would be drawn up over the lines above it
      var pictures: [NSRange] = []
      out.enumerateAttribute(.previewPicture, in: NSRange(location: 0, length: out.length)) { value, range, _ in
        if value != nil { pictures.append(range) }
      }
      if !pictures.isEmpty { style.maximumLineHeight = 0 }
      // a formula taller than the line makes it taller, and one alone in its paragraph stands in the middle
      if mathTallerThan(style.minimumLineHeight, in: out) { style.maximumLineHeight = 0 }
      let shown = pieces.filter { $0.math != nil || $0.image != nil || $0.symbol != nil || !$0.text.allSatisfy(\.isWhitespace) }
      if listDepth == 0, shown.count == 1, shown[0].math?.display == true { style.alignment = .center }
      finish(style, baseline: baseline)
      for picture in pictures { out.addAttribute(.baselineOffset, value: 0, range: picture) }
      return out
    }
  }

  /// What a diagram's block shows: as it was when the work was handed over, or as the preview has it now.
  private func diagram(_ code: String) -> PreviewDiagrams.Shown {
    if let frozen {
      switch frozen.diagrams.results[code] {
      case .drawn(let drawn)?: return .diagram(drawn)
      case .failed(let message)?: return .failed(Mermaid.firstLine(of: message))
      case nil: return .code
      }
    }
    guard let diagrams, Thread.isMainThread else { return .code }
    let look = Mermaid.look(for: palette)
    return MainActor.assumeIsolated { diagrams.shown(code: code, look: look) }
  }

  /// A diagram, drawn: its picture, as wide as it was drawn and never wider than the column, and the line's end.
  private func diagramLine(_ drawn: MermaidDiagram) -> NSMutableAttributedString {
    let image = drawn.image
    let attachment = NSTextAttachment()
    if Thread.isMainThread {
      let border = palette.border, zoom = palette.zoom
      nonisolated(unsafe) let made = attachment
      MainActor.assumeIsolated { made.attachmentCell = PreviewImageCell(image: image, border: border, zoom: zoom, framed: false) }
    }
    let out = NSMutableAttributedString(attachment: attachment)
    out.addAttribute(.previewPicture, value: image, range: NSRange(location: 0, length: out.length))
    out.addAttribute(.previewDiagram, value: true, range: NSRange(location: 0, length: out.length))
    out.append(NSAttributedString(string: "\n", attributes: [.font: font(size)]))
    return out
  }

  /// Lines in a box of their own, `pad` above and below them and `side` at either side: a code block, the front matter.
  private func boxed(_ colored: NSMutableAttributedString, fontSize: CGFloat, pad: CGFloat, side: CGFloat, spaceBefore: CGFloat,
                     x: CGFloat, bars: [CGFloat], colors: [NSColor]?) -> NSMutableAttributedString {
    let box = PreviewBox(marginTop: spaceBefore, left: x)
    let (base, baseline) = paragraphStyle(fontSize: fontSize, lineFactor: factor)
    base.firstLineHeadIndent = x + side; base.headIndent = x + side; base.tailIndent = -side
    base.lineBreakMode = .byCharWrapping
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
    let all = NSRange(location: 0, length: colored.length)
    colored.addAttribute(.baselineOffset, value: baseline, range: all)
    colored.addAttribute(.previewCodeBlock, value: box, range: all)
    if !bars.isEmpty { colored.addAttribute(.previewQuoteBars, value: bars.map { NSNumber(value: Double($0)) }, range: all) }
    if let colors { colored.addAttribute(.previewQuoteColors, value: colors, range: all) }
    return colored
  }

  private func appendInline(_ pieces: [Piece], to out: NSMutableAttributedString, size: CGFloat, weight: EditorTheme.Weight,
                            color: NSColor, kern: CGFloat, literal: Bool = false) {
    for (index, piece) in pieces.enumerated() {
      let start = out.length
      defer { origins?.mark(out, from: start, piece: index) }
      if let url = piece.image {
        appendImage(url, alt: piece.text, to: out, size: size, color: color, link: piece.link)
        continue
      }
      if let symbol = piece.symbol {
        appendSymbol(symbol, to: out, size: size, color: piece.color ?? color)
        continue
      }
      if let math = piece.math {
        appendMath(math, to: out, size: size, color: color, link: piece.link)
        continue
      }
      // a display formula stands on a line of its own: the line's end beside it is no space at either end of a line
      if Self.breakBesideDisplayMath(pieces, index) { continue }
      var text = piece.text
      if piece.inline.contains(.softBreak) { text = " " }
      if piece.inline.contains(.lineBreak) { text = "\u{2028}" }
      if literal, text.hasSuffix("\n") { text.removeLast() }
      let code = piece.inline.contains(.code)
      let decoration = piece.decoration
      let key = decoration.contains(.key)
      var letters = code ? 0.88 * size : key ? 0.85 * size : size
      if !decoration.isDisjoint(with: [.superscript, .subscript]) { letters *= 0.75 } else if decoration.contains(.small) { letters *= 0.85 }
      let bold = piece.inline.contains(.stronglyEmphasized) || decoration.contains(.bold)
      var attributes: [NSAttributedString.Key: Any] = [
        .font: font(letters, weight: bold ? .bold : weight, italic: piece.inline.contains(.emphasized), mono: code || key),
        .foregroundColor: piece.color ?? color,
      ]
      if kern != 0 { attributes[.kern] = kern }
      if code { attributes[.previewInlineCode] = true }
      if key { attributes[.previewKey] = true }
      if decoration.contains(.highlight) { attributes[.previewHighlight] = true }
      if decoration.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
      if decoration.contains(.superscript) { attributes[.previewShift] = 0.35 * size; extras.shifted = true }
      if decoration.contains(.subscript) { attributes[.previewShift] = -0.2 * size; extras.shifted = true }
      if let anchor = piece.anchor { attributes[.previewAnchor] = anchor }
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

  /// Whether the piece at `index` is the end of a written line right before or after a display formula, which is set
  /// on a line of its own and needs no space beside it.
  nonisolated static func breakBesideDisplayMath(_ pieces: [Piece], _ index: Int) -> Bool {
    guard pieces[index].inline.contains(.softBreak) else { return false }
    let before = index > 0 ? pieces[index - 1].math : nil, after = index + 1 < pieces.count ? pieces[index + 1].math : nil
    return before?.display == true || after?.display == true
  }

  /// A formula: its picture, set on the line the letters stand on, scaled to them; or, when KaTeX cannot make it, the
  /// TeX as written, muted, with what is wrong in its tool tip. While its picture is being drawn, the one drawn before
  /// in its place stands in for it, or its TeX.
  private func appendMath(_ span: MathSpan, to out: NSMutableAttributedString, size: CGFloat, color: NSColor, link: URL?) {
    extras.mathCount += 1
    let ordinal = extras.mathCount
    func source(_ tip: String, error: Bool) {
      var attributes: [NSAttributedString.Key: Any] = [
        .font: font(0.88 * size, mono: true), .foregroundColor: palette.textMuted, .toolTip: tip,
      ]
      if error {
        attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
        attributes[.underlineColor] = palette.error.withAlphaComponent(0.7)
        attributes[.previewMathError] = true
      }
      out.append(NSAttributedString(string: span.original, attributes: attributes))
    }
    if case .error(let message) = MathTeX.shared.render(span.tex, display: span.display) {
      source("Math error: \(message)", error: true)
      return
    }
    let key = MathKey(tex: span.tex, display: span.display, color: HTMLLook.css(color))
    if extras.findingMath {
      if extras.mathDrawn[key] == nil, case .loading = frozen?.state(of: key.url) ?? .loading { extras.mathWanted.insert(key) }
      out.append(NSAttributedString(string: "\u{FFFC}"))
      return
    }
    var image = extras.mathDrawn[key]
    let tex = span.tex, display = span.display
    if image == nil {
      let images = self.images, url = key.url
      let state = frozen?.state(of: url) ?? MainActor.assumeIsolated { images.state(of: url) }
      switch state {
      case .loaded(let drawn):
        image = drawn
        if frozen == nil { MainActor.assumeIsolated { images.mathShown[ordinal] = .init(image: drawn, tex: tex, display: display) } }
      case .loading:
        // the one before stays in its place until the new one is drawn, however many times the page is set meanwhile
        if frozen == nil {
          // only for the same formula being changed: one inserted before it is another, and shows its TeX
          image = MainActor.assumeIsolated { () -> NSImage? in
            guard let before = images.mathShownBefore[ordinal], before.display == display,
                  MathSpan.alike(before.tex, tex) else { return nil }
            images.mathShown[ordinal] = before
            return before.image
          }
        }
      case .failed:
        break
      }
    }
    guard let image, let rep = image.representations.first as? MathImageRep else {
      source(span.original, error: false)
      return
    }
    // own line for a block in the middle of a paragraph
    let own = span.display
    if own, out.length > 0, !out.string.hasSuffix("\u{2028}"), !out.string.hasSuffix("\t") {
      out.append(NSAttributedString(string: "\u{2028}", attributes: [.font: font(size)]))
    }
    var scale = size / MathPictures.referenceSize
    // never wider than the column
    let widest = PreviewImageCell.maxWidth
    if rep.box.width * scale > widest, widest > 0 { scale = widest / rep.box.width }
    let attachment = NSTextAttachment()
    attachment.image = image
    attachment.bounds = NSRect(x: 0, y: -(rep.depth * scale), width: rep.box.width * scale, height: rep.box.height * scale)
    let piece = NSMutableAttributedString(attachment: attachment)
    let whole = NSRange(location: 0, length: piece.length)
    piece.addAttributes([.previewMath: MathDrawn(image: image, source: span.original), .toolTip: span.original], range: whole)
    if let link { piece.addAttribute(.link, value: link, range: whole) }
    out.append(piece)
    if own { out.append(NSAttributedString(string: "\u{2028}", attributes: [.font: font(size)])) }
  }

  /// Whether a formula in `out` is taller than a line of `height`, or goes further below it than its letters do.
  private func mathTallerThan(_ height: CGFloat, in out: NSAttributedString) -> Bool {
    var taller = false
    out.enumerateAttribute(.attachment, in: NSRange(location: 0, length: out.length)) { value, range, stop in
      guard let attachment = value as? NSTextAttachment, out.attribute(.previewMath, at: range.location, effectiveRange: nil) != nil else { return }
      if attachment.bounds.height > height || -attachment.bounds.minY > 0.35 * height { taller = true; stop.pointee = true }
    }
    return taller
  }

  /// An SF Symbol as tall as the letters, in `color`.
  private func appendSymbol(_ name: String, to out: NSMutableAttributedString, size: CGFloat, color: NSColor) {
    let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color]))
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
    let attachment = NSTextAttachment()
    attachment.image = image
    let letters = font(size)
    attachment.bounds = NSRect(x: 0, y: ((letters.capHeight - image.size.height) / 2).rounded(), width: image.size.width, height: image.size.height)
    out.append(NSAttributedString(attachment: attachment))
  }

  private func appendImage(_ url: URL, alt: String, to out: NSMutableAttributedString, size: CGFloat, color: NSColor, link: URL?) {
    let images = self.images
    let state = frozen?.state(of: url) ?? MainActor.assumeIsolated { images.state(of: url) }
    switch state {
    case .loaded(let image):
      let attachment = NSTextAttachment()
      if Thread.isMainThread {
        let border = palette.border, zoom = palette.zoom
        nonisolated(unsafe) let made = attachment
        MainActor.assumeIsolated { made.attachmentCell = PreviewImageCell(image: image, border: border, zoom: zoom) }
      }
      // a picture with words for it stands on a line of its own
      let own = !alt.isEmpty
      if own, out.length > 0, !out.string.hasSuffix("\u{2028}"), !out.string.hasSuffix("\t") { out.append(NSAttributedString(string: "\u{2028}", attributes: [.font: font(size)])) }
      let piece = NSMutableAttributedString(attachment: attachment)
      if let link { piece.addAttribute(.link, value: link, range: NSRange(location: 0, length: piece.length)) }
      piece.addAttribute(.toolTip, value: alt, range: NSRange(location: 0, length: piece.length))
      piece.addAttribute(.previewPicture, value: image, range: NSRange(location: 0, length: piece.length))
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

  private func table(_ cells: [Block], spaceBefore: CGFloat, first: Int = 0) -> NSAttributedString {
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
    for (index, cell) in cells.enumerated() {
      guard case .cell(let column) = cell.kind else { continue }
      origins?.block = first + index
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
      setBaseline(baseline, in: text, range: NSRange(location: 0, length: text.length))
      out.append(text)
    }
    return out
  }

  /// A task's box: empty, or filled with the accent and ticked. A click on it ticks or unticks it in the text.
  static func checkbox(checked: Bool, palette: Palette, size: CGFloat) -> NSImage {
    let box = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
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
    // what it shows, in words: rich copy makes a ticked box of it, or an empty one
    box.accessibilityDescription = checked ? Self.tickedBox : Self.emptyBox
    return box
  }
  static let tickedBox = "Ticked box", emptyBox = "Empty box"
}

/// The Markdown text a preview was made of, for finding a place in it by the line and the column the reader gives.
nonisolated final class PreviewSource {
  let text: NSString
  init(_ markdown: String) { text = markdown as NSString }

  /// Where each line starts, in UTF-16 units; a line ends at a line feed, a carriage return, or both, as Markdown's do.
  private lazy var starts: [Int] = {
    var starts = [0], index = 0
    let length = text.length
    while index < length {
      let unit = text.character(at: index)
      index += 1
      if unit == 0x0D, index < length, text.character(at: index) == 0x0A { index += 1 }
      if unit == 0x0A || unit == 0x0D { starts.append(index) }
    }
    return starts
  }()

  /// The reader's line and column (in bytes of UTF-8), both counted from 1, made a place in UTF-16 units: where the
  /// character at the column starts, or with `after`, where it ends. Nil when the text has no such place.
  func place(line: Int, column: Int, after: Bool = false) -> Int? {
    guard line >= 1, line <= starts.count, column >= 1 else { return nil }
    let start = starts[line - 1], end = line < starts.count ? starts[line] : text.length
    let bytes = Array(text.substring(with: NSRange(location: start, length: end - start)).utf8)
    var count = column - 1
    guard count <= bytes.count else { return nil }
    if after {
      guard count < bytes.count else { return nil }
      count += 1
      while count < bytes.count, bytes[count] & 0xC0 == 0x80 { count += 1 }   // the rest of the character's bytes
    }
    return start + (String(decoding: bytes[..<count], as: UTF8.self) as NSString).length
  }

  /// Where a piece the reader gave is written in the text.
  func range(of piece: PreviewRenderer.Piece) -> NSRange? {
    range(fromLine: Int(piece.line), column: Int(piece.column), toLine: Int(piece.endLine), column: Int(piece.endColumn))
  }

  /// Where a piece the reader gave starts in the text.
  func start(of piece: PreviewRenderer.Piece) -> Int? { place(line: Int(piece.line), column: Int(piece.column)) }

  /// The text from one place the reader gives to another, the last character included.
  func range(fromLine: Int, column: Int, toLine: Int, column endColumn: Int) -> NSRange? {
    guard let from = place(line: fromLine, column: column), let to = place(line: toLine, column: endColumn, after: true), to >= from else { return nil }
    return NSRange(location: from, length: to - from)
  }

  /// Whether the character at `place` is written as itself: after an odd number of backslashes.
  func isEscaped(_ place: Int) -> Bool {
    var count = 0, index = place - 1
    while index >= 0, text.character(at: index) == 0x5C { count += 1; index -= 1 }
    return count % 2 == 1
  }

  /// Where a task's brackets, `[ ]` or `[x]`, are in the text, from the reader's line and column. Nil when they are
  /// not there.
  func task(line: Int, column: Int) -> Int? {
    guard let place = place(line: line, column: column) else { return nil }
    guard place + 3 <= text.length, ["[ ]", "[x]", "[X]"].contains(text.substring(with: NSRange(location: place, length: 3))) else { return nil }
    return place
  }
}

/// A picture in the text: never wider than the column, with rounded corners and a thin border.
final class PreviewImageCell: NSTextAttachmentCell {
  let picture: NSImage
  let border: NSColor
  /// The text's zoom: a picture is drawn as many times its own size as the words are, up to the column's width.
  let zoom: CGFloat
  /// The column's width, set by the view before it lays the text out.
  nonisolated(unsafe) static var maxWidth: CGFloat = 720
  /// Rounded and bordered, as a picture is; a diagram is drawn as it is.
  let framed: Bool

  init(image: NSImage, border: NSColor, zoom: CGFloat = 1, framed: Bool = true) {
    picture = image
    self.border = border
    self.zoom = zoom
    self.framed = framed
    super.init()
  }
  required init(coder: NSCoder) { fatalError() }

  override nonisolated func cellSize() -> NSSize {
    let natural = picture.size
    guard natural.width > 0, natural.height > 0 else { return .zero }
    let scale = min(zoom, Self.maxWidth / natural.width)
    return NSSize(width: (natural.width * scale).rounded(), height: (natural.height * scale).rounded())
  }

  override nonisolated func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
    guard framed else {
      picture.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      return
    }
    let path = NSBezierPath(roundedRect: cellFrame.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    picture.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    border.setStroke()
    path.stroke()
  }
}

/// The pictures a rendering away from the main thread is set with: what they were when they were taken, never read
/// again and never changed, so any thread may ask them.
nonisolated final class PictureStates: @unchecked Sendable {
  private let states: [URL: PreviewImages.State]
  private let unknown: @Sendable (URL) -> PreviewImages.State
  /// The diagrams, by their text, as they were drawn then (Mermaid.swift).
  let diagrams: MermaidDrawn

  init(_ states: [URL: PreviewImages.State], unknown: @escaping @Sendable (URL) -> PreviewImages.State,
       diagrams: MermaidDrawn = MermaidDrawn()) {
    self.states = states
    self.unknown = unknown
    self.diagrams = diagrams
  }

  /// The same pictures, with these diagrams.
  func with(_ diagrams: MermaidDrawn) -> PictureStates { PictureStates(states, unknown: unknown, diagrams: diagrams) }

  func state(of url: URL) -> PreviewImages.State { states[url] ?? unknown(url) }
}

/// The pictures of a preview. Each is read once, away from the main thread; a file's is read again when the file
/// changes, or when it was missing and is there now. What the text no longer shows is let go after the rendering that
/// left it out. A picture is decoded by the system at its own size when it is first drawn, into memory the system can
/// take back, as the app did before. Only one the camera turned is decoded here: turned upright, and no wider than the
/// column needs.
final class PreviewImages {
  nonisolated enum State: @unchecked Sendable { case loading, loaded(NSImage), failed }

  /// When a file was last changed and how long it is, to tell that it is another now; nil when it is not there.
  nonisolated struct Signature: Equatable, Sendable {
    var seconds: Int, nanoseconds: Int, size: Int64
  }

  private struct Entry {
    var state: State
    /// The file's, when it was read.
    var signature: Signature?
    /// How wide the picture is, in pixels, and how wide it was decoded.
    var sourceWidth: CGFloat = 0, decodedWidth: CGFloat = 0
    /// When the file was last asked whether it changed, on the clock of `ProcessInfo.systemUptime`, and whether it is
    /// being asked now.
    var checkedAt: TimeInterval = 0, checking = false
  }

  /// The least time between two questions to the disk about one file, while the text changes.
  static let checkGap: TimeInterval = 1

  private var entries: [URL: Entry] = [:]
  /// Being read now.
  private var reading = Set<URL>()
  /// Asked for since the rendering began.
  private var used = Set<URL>()
  var onChange: () -> Void = {}
  /// For the tests: how many times a picture was read, and how many are kept.
  private(set) var reads = 0
  var keptForTests: Int { entries.count }
  /// How many pictures are being read now, which printing waits for.
  var readingCount: Int { reading.count }

  /// The pictures `other` has read, shared as they are, decoded: printing starts from what the window shows.
  func adopt(from other: PreviewImages) {
    for (url, entry) in other.entries where entries[url] == nil {
      guard case .loaded = entry.state else { continue }
      var shared = entry
      shared.checking = false
      entries[url] = shared
    }
  }

  /// What the Electron app's page was let load a picture from: https, data in the text, or a file on this Mac by its
  /// whole path. A file's address naming another machine is not let through.
  nonisolated static func allowed(_ url: URL) -> Bool {
    switch url.scheme?.lowercased() {
    case "https", "data", MathKey.scheme: return true
    case "file":
      let host = url.host(percentEncoded: false)?.lowercased() ?? ""
      return url.path.hasPrefix("/") && (host.isEmpty || host == "localhost")
    default: return false
    }
  }

  /// The width, in pixels, a picture the camera turned is decoded to at most: the column's, two pixels to a point, or
  /// more on a sharper screen. A Retina screen plugged in later then needs no new decoding. Any other picture is
  /// decoded at its own size, by the system, when it is first drawn.
  static var neededWidth: CGFloat {
    (PreviewImageCell.maxWidth * max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)).rounded(.up)
  }

  /// What the last rendering was given for each picture it asked for: the page as it is drawn now, which may be
  /// behind a picture that has come in since. Set between `beginRendering` and `endRendering` only.
  private var drawn: [URL: State] = [:]
  private var rendering = false

  /// The formulas the last rendering showed, by their number in the text: while a changed one is drawn again, the
  /// one before stands in its place, so the line does not jump between the picture and the TeX at each key.
  struct ShownMath { var image: NSImage; var tex: String; var display: Bool }
  var mathShown: [Int: ShownMath] = [:]
  private(set) var mathShownBefore: [Int: ShownMath] = [:]

  /// Before a rendering: what it asks for is what is kept after it.
  func beginRendering() {
    mathShownBefore = mathShown
    mathShown.removeAll()
    used.removeAll(keepingCapacity: true)
    drawn.removeAll(keepingCapacity: true)
    rendering = true
  }

  /// After a rendering: the pictures it did not ask for are let go.
  func endRendering() {
    rendering = false
    mathShownBefore.removeAll()
    guard entries.count > used.count else { return }
    entries = entries.filter { used.contains($0.key) }
  }

  /// The pictures as the last rendering had them, which never read one: a text set with them is set as the page drawn
  /// now is, and asking them for a picture changes nothing here (copying from the preview finds its selection so).
  func asDrawn() -> PictureStates { PictureStates(drawn, unknown: { _ in .loading }) }

  /// The pictures as they are now, which never read one: each one read, or being read, as it is; any other is
  /// answered as `state(of:)` would answer it, loading, or failed when it may not be read. An export takes them away
  /// from the main thread once it has waited for its pictures.
  func snapshot() -> PictureStates {
    PictureStates(entries.mapValues(\.state), unknown: { Self.allowed($0) ? .loading : .failed })
  }

  func state(of url: URL) -> State {
    let state = lookUp(url)
    if rendering { drawn[url] = state }
    return state
  }

  private func lookUp(_ url: URL) -> State {
    used.insert(url)
    if let entry = entries[url] {
      if !reading.contains(url), url.isFileURL {
        // read again when the column has grown well past what a turned picture was decoded for, or, once the disk has
        // said so, when the file is another now
        let narrow = entry.decodedWidth < entry.sourceWidth && entry.decodedWidth < 0.9 * Self.neededWidth
        if narrow { read(url) } else { check(url) }
      }
      return entry.state
    }
    guard Self.allowed(url) else { entries[url] = Entry(state: .failed); return .failed }
    entries[url] = Entry(state: .loading)
    read(url)
    return .loading
  }

  /// Asks the disk, away from the main thread, whether the file is another now, and reads it again when it is. One
  /// question at a time for a file, and at most one each `checkGap`: a server far away, or a disk that is gone, never
  /// holds up the typing, and a picture saved after it was written still shows within a second or so.
  private func check(_ url: URL) {
    guard var entry = entries[url], !entry.checking else { return }
    entry.checking = true
    entries[url] = entry
    let wait = max(0, entry.checkedAt + Self.checkGap - ProcessInfo.processInfo.systemUptime)
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) { [weak self] in
      let signature = Self.signature(of: url)
      DispatchQueue.main.async {
        guard let self, var entry = self.entries[url] else { return }
        entry.checking = false
        entry.checkedAt = ProcessInfo.processInfo.systemUptime
        self.entries[url] = entry
        if signature != entry.signature, !self.reading.contains(url) { self.read(url) }
      }
    }
  }

  /// What is shown until the new reading is done is what was there before it. A file's signature is taken where it
  /// is read, away from the main thread.
  private func read(_ url: URL) {
    reads += 1
    reading.insert(url)
    if let key = MathKey(url) {
      // a formula, drawn by the math page (Math.swift)
      MathPictures.shared.draw(key) { [weak self] image in
        guard let self else { return }
        self.reading.remove(url)
        guard self.entries[url] != nil else { return }
        self.entries[url] = Entry(state: image.map { .loaded($0) } ?? .failed)
        self.onChange()
      }
      return
    }
    let width = Self.neededWidth
    let done: @Sendable (Decoded?, Signature?) -> Void = { [weak self] decoded, signature in
      DispatchQueue.main.async {
        guard let self else { return }
        self.reading.remove(url)
        guard let before = self.entries[url] else { return }   // let go while it was read
        let image = decoded.map { decoded -> NSImage in
          if let picture = decoded.picture { return NSImage(cgImage: picture, size: decoded.size) }
          return decoded.whole ?? NSImage()
        }
        self.entries[url] = Entry(state: image.map { .loaded($0) } ?? .failed, signature: signature,
                                  sourceWidth: decoded?.sourceWidth ?? 0, decodedWidth: decoded?.decodedWidth ?? 0,
                                  checkedAt: ProcessInfo.processInfo.systemUptime, checking: before.checking)
        self.onChange()
      }
    }
    if url.isFileURL {
      // read from the file when it is drawn, not held in memory as its bytes
      Self.decoding.async {
        let signature = Self.signature(of: url)
        done(Self.decode(CGImageSourceCreateWithURL(url as CFURL, nil), fallback: { NSImage(contentsOf: url) }, maxWidth: width), signature)
      }
      return
    }
    URLSession.shared.dataTask(with: url) { data, _, _ in
      guard let data else { done(nil, nil); return }
      Self.decoding.async { done(Self.decode(CGImageSourceCreateWithData(data as CFData, nil), fallback: { NSImage(data: data) }, maxWidth: width), nil) }
    }.resume()
  }

  /// One picture read at a time: one turned upright is held whole while it is made smaller, and five at once would
  /// hold five.
  private static let decoding = DispatchQueue(label: "app.writemd.preview-pictures", qos: .userInitiated)

  /// For the tests: a stand-in for asking the disk about a file, which can be made as slow as a server far away.
  nonisolated(unsafe) static var signatureForTests: ((URL) -> Signature?)?

  nonisolated static func signature(of url: URL) -> Signature? {
    if let stand = signatureForTests { return stand(url) }
    return fileSignature(of: url)
  }

  nonisolated static func fileSignature(of url: URL) -> Signature? {
    var info = stat()
    guard stat(url.path, &info) == 0 else { return nil }
    return Signature(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec, size: info.st_size)
  }

  /// A picture read: as the system's picture of it, decoded when it is drawn, or for a kind the system draws and does
  /// not decode (PDF, SVG), as its image of it.
  nonisolated struct Decoded: @unchecked Sendable {
    var picture: CGImage?
    var whole: NSImage?
    /// Its size in points, as the system's image of the file would have it.
    var size: NSSize
    var sourceWidth: CGFloat, decodedWidth: CGFloat
  }

  /// The picture as it is, or, when the camera says it was held turned, turned upright and no wider than `maxWidth`
  /// pixels: turning it decodes it, and a decoded picture is held whole, so it is held no larger than it is shown.
  nonisolated static func decode(_ source: CGImageSource?, fallback: () -> NSImage?, maxWidth: CGFloat) -> Decoded? {
    guard let source, CGImageSourceGetCount(source) > 0,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
          var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, width > 0, height > 0 else {
      guard let image = fallback(), image.size.width > 0 else { return nil }
      return Decoded(whole: image, size: image.size, sourceWidth: 0, decodedWidth: 0)
    }
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    if (5...8).contains(orientation) { swap(&width, &height) }   // the orientations that turn it on its side
    let dpiX = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
    let dpiY = (properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 72
    let size = NSSize(width: width * 72 / (dpiX > 0 ? dpiX : 72), height: height * 72 / (dpiY > 0 ? dpiY : 72))
    guard orientation != 1 else {
      guard let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
      return Decoded(picture: picture, size: size, sourceWidth: width, decodedWidth: width)
    }
    let scale = min(1, maxWidth / width)
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: max(1, (max(width, height) * scale).rounded(.up)),
    ]
    guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return Decoded(picture: picture, size: size, sourceWidth: width, decodedWidth: CGFloat(picture.width))
  }
}
