/* The preview pane: the rendered text in a column of its own, read and selected but not edited; only its task boxes
   are clicked, which ticks them in the editor's text. */
import AppKit
import WriteMDEditor

/// Draws what text alone cannot: the tint behind inline code, the box of a code block, a quote's bar, a rule, a
/// highlight, a key cap.
nonisolated final class PreviewLayoutManager: NSLayoutManager {
  nonisolated(unsafe) var palette: Palette?
  /// The size of the body's letters: paddings are counted in it.
  nonisolated(unsafe) var fontSize: CGFloat = 16

  override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    defer { drawFindMarks(forGlyphRange: glyphsToShow, at: origin) }   // over the boxes and the selection
    guard let storage = textStorage, let container = textContainers.first, let palette, glyphsToShow.length > 0 else { return }
    let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    let width = container.size.width
    let whole = NSRange(location: 0, length: storage.length)

    // code blocks: one box around all the lines of each
    storage.enumerateAttribute(.previewCodeBlock, in: shown, options: [.longestEffectiveRangeNotRequired]) { value, range, _ in
      guard let box = value as? PreviewBox else { return }
      var full = NSRange()
      _ = storage.attribute(.previewCodeBlock, at: range.location, longestEffectiveRange: &full, in: whole)
      let glyphs = self.glyphRange(forCharacterRange: full, actualCharacterRange: nil)
      guard glyphs.length > 0 else { return }
      let first = self.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      let last = self.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
      let rect = NSRect(x: box.left + origin.x, y: first.minY + box.marginTop + origin.y, width: width - box.left,
                        height: last.maxY - first.minY - box.marginTop)
      let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
      palette.bgElevated.setFill()
      path.fill()
      palette.border.setStroke()
      path.stroke()
    }

    // inline code: padding 2px 6px, radius 4px; the 6px is not room in the line here, so the tint reaches 3px out
    palette.codeBg.setFill()
    storage.enumerateAttribute(.previewInlineCode, in: shown) { value, range, _ in
      guard value != nil else { return }
      let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      self.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let part = NSIntersectionRange(glyphs, lineGlyphs)
        guard part.length > 0 else { return }
        let bounds = self.boundingRect(forGlyphRange: part, in: container)
        let font = storage.attribute(.font, at: self.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
        let baseline = fragment.minY + self.location(forGlyphAt: part.location).y
        let rect = NSRect(x: bounds.minX - 3 + origin.x, y: baseline - font.ascender - 2 + origin.y,
                          width: bounds.width + 6, height: font.ascender - font.descender + 4)
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
      }
    }

    // highlighted text: a faint box of the accent, as tall as the letters
    palette.accent.withAlphaComponent(palette.accent.alphaComponent * (palette.darkBackground ? 0.3 : 0.22)).setFill()
    letterBoxes(.previewHighlight, in: shown, origin: origin, out: 1) { NSBezierPath(roundedRect: $0, xRadius: 3, yRadius: 3).fill() }
    // keys: a key cap, its edge a little thicker at the foot
    letterBoxes(.previewKey, in: shown, origin: origin, out: 4) { rect in
      let cap = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
      palette.codeBg.setFill()
      cap.fill()
      palette.borderStrong.setStroke()
      cap.lineWidth = 1
      cap.stroke()
      palette.borderStrong.setFill()
      NSRect(x: rect.minX + 3, y: rect.maxY - 1.5, width: rect.width - 6, height: 1).fill()
    }

    // quotes: a bar down the left of each, unbroken over the spaces between its paragraphs
    storage.enumerateAttribute(.previewQuoteBars, in: shown, options: [.longestEffectiveRangeNotRequired]) { value, range, _ in
      guard let bars = value as? [NSNumber], !bars.isEmpty else { return }
      var full = NSRange()
      _ = storage.attribute(.previewQuoteBars, at: range.location, longestEffectiveRange: &full, in: whole)
      let glyphs = self.glyphRange(forCharacterRange: full, actualCharacterRange: nil)
      guard glyphs.length > 0 else { return }
      let first = self.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      let last = self.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
      // a callout's bars are in its kind's colour: each run of one colour, or of none, has bars of its own
      var at = full.location
      while at < NSMaxRange(full) {
        var run = NSRange()
        let colors = storage.attribute(.previewQuoteColors, at: at, longestEffectiveRange: &run, in: full) as? [NSColor]
        at = NSMaxRange(run)
        let runGlyphs = run == full ? glyphs : self.glyphRange(forCharacterRange: run, actualCharacterRange: nil)
        guard runGlyphs.length > 0 else { continue }
        let top = run == full ? first : self.lineFragmentRect(forGlyphAt: runGlyphs.location, effectiveRange: nil)
        let bottom = run == full ? last : self.lineFragmentRect(forGlyphAt: NSMaxRange(runGlyphs) - 1, effectiveRange: nil)
        let style = storage.attribute(.paragraphStyle, at: run.location, effectiveRange: nil) as? NSParagraphStyle
        let y = top.minY + (style?.paragraphSpacingBefore ?? 0)
        for (index, bar) in bars.enumerated() {
          (colors.flatMap { index < $0.count ? $0[index] : nil } ?? palette.accent).setFill()
          NSRect(x: CGFloat(bar.doubleValue) + origin.x, y: y + origin.y, width: 3, height: bottom.maxY - y).fill()
        }
      }
    }

    // rules
    palette.borderStrong.setFill()
    storage.enumerateAttribute(.previewRule, in: shown) { value, range, _ in
      guard value != nil else { return }
      let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      guard glyphs.length > 0 else { return }
      let fragment = self.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      let style = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
      NSRect(x: (style?.headIndent ?? 0) + origin.x, y: fragment.maxY - 1 + origin.y, width: width - (style?.headIndent ?? 0), height: 1).fill()
    }
  }
}

nonisolated extension PreviewLayoutManager {
  /// Each line's part of each run of text with `key`, as a box as tall as its letters and `out` wider on each side,
  /// given to `draw` in the view's coordinates.
  func letterBoxes(_ key: NSAttributedString.Key, in shown: NSRange, origin: NSPoint, out: CGFloat, draw: (NSRect) -> Void) {
    guard let storage = textStorage, let container = textContainers.first else { return }
    var rects: [NSRect] = []
    storage.enumerateAttribute(key, in: shown) { value, range, _ in
      guard value != nil else { return }
      let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      self.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let part = NSIntersectionRange(glyphs, lineGlyphs)
        guard part.length > 0 else { return }
        let bounds = self.boundingRect(forGlyphRange: part, in: container)
        let font = storage.attribute(.font, at: self.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
        let baseline = fragment.minY + self.location(forGlyphAt: part.location).y
        rects.append(NSRect(x: bounds.minX - out + origin.x, y: baseline - font.ascender - 2 + origin.y,
                            width: bounds.width + 2 * out, height: font.ascender - font.descender + 4))
      }
    }
    rects.forEach(draw)
  }
}

public final class PreviewTextView: NSTextView {
  static let topPadding = MarkdownTextView.topPadding, bottomPadding: CGFloat = 200
  var contentWidth: CGFloat = 720 { didSet { layOutColumn() } }

  public override var textContainerOrigin: NSPoint { NSPoint(x: super.textContainerOrigin.x, y: Self.topPadding) }

  func layOutColumn() {
    guard let container = textContainer else { return }
    let width = enclosingScrollView?.contentSize.width ?? bounds.width
    // the editor's own column, so that the text is in the same place and breaks at the same width in both
    let (column, side) = MarkdownTextView.column(contentWidth: contentWidth, available: width)
    let inset = NSSize(width: side, height: (Self.topPadding + Self.bottomPadding) / 2)
    PreviewImageCell.maxWidth = column
    if container.size.width != column { container.size = NSSize(width: column, height: .greatestFiniteMagnitude) }
    if textContainerInset != inset { textContainerInset = inset }
  }

  public override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layOutColumn()
  }

  /// Answers the Find menu's items here too, as in the editor: Find works, Replace does not, the text not being editable.
  public weak var findHandler: FindActionHandler?

  public override func performTextFinderAction(_ sender: Any?) {
    guard let findHandler, let action = FindActions.action(of: sender) else { super.performTextFinderAction(sender); return }
    findHandler.performFind(action, for: self)
  }

  public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(performTextFinderAction(_:)), let findHandler {
      guard let action = FindActions.action(of: item) else { return false }
      return findHandler.canPerformFind(action, for: self)
    }
    if item.action == Self.undoAction || item.action == Self.redoAction { return editor?.validateUserInterfaceItem(item) ?? false }
    return super.validateUserInterfaceItem(item)
  }

  // MARK: task boxes

  /// Told where the brackets of the task whose box was clicked are in the Markdown text.
  public var onTaskClick: ((Int) -> Void)?

  /// The editor whose text this shows. A ticked box is a change of its text, so ⌘Z and ⇧⌘Z here are its own, which
  /// the keys reach after a click on a box, and in the preview alone.
  public weak var editor: NSTextView?
  static let undoAction = Selector(("undo:")), redoAction = Selector(("redo:"))
  @objc func undo(_ sender: Any?) { _ = editor?.tryToPerform(Self.undoAction, with: sender) }
  @objc func redo(_ sender: Any?) { _ = editor?.tryToPerform(Self.redoAction, with: sender) }

  // MARK: drops

  /// Pictures and Markdown files dropped on the preview are the editor's: the pictures go in at its caret.
  private var dropTarget: MarkdownTextView? { editor as? MarkdownTextView }

  public override var acceptableDragTypes: [NSPasteboard.PasteboardType] { PastedContent.draggedTypes }

  /// Registered whether or not the text is editable, which it never is here.
  public override func updateDragTypeRegistration() { registerForDraggedTypes(PastedContent.draggedTypes) }

  public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    dropTarget?.takesDrop(sender.draggingPasteboard) == true ? .copy : super.draggingEntered(sender)
  }

  public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    dropTarget?.takesDrop(sender.draggingPasteboard) == true ? .copy : super.draggingUpdated(sender)
  }

  public override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    dropTarget?.takesDrop(sender.draggingPasteboard) == true || super.prepareForDragOperation(sender)
  }

  public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    if dropTarget?.takeDrop(sender.draggingPasteboard, at: nil) == true { return true }
    return super.performDragOperation(sender)
  }

  /// The task box at a point in the view, as the place of its brackets in the Markdown text; nil where there is none.
  func task(at point: NSPoint) -> Int? {
    guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
    let origin = textContainerOrigin
    let inside = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
    let glyph = layout.glyphIndex(for: inside, in: container)
    let index = layout.characterIndexForGlyph(at: glyph)
    guard index < storage.length, let place = storage.attribute(.previewTask, at: index, effectiveRange: nil) as? NSNumber else { return nil }
    // a little room around the box, which is small
    let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -2, dy: -2)
    return box.contains(inside) ? place.intValue : nil
  }

  /// The pointer is a hand over a box, as over a link: set after the text view has set its own.
  public override func mouseMoved(with event: NSEvent) {
    if isCovered(at: event) { return }   // the find panel over the text picks its own pointer
    super.mouseMoved(with: event)
    if task(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() }
  }

  public override func cursorUpdate(with event: NSEvent) {
    if isCovered(at: event) { return }
    super.cursorUpdate(with: event)
    if task(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() }
  }

  /// A plain click on a box ticks it; anything else is the text's own, selecting.
  public override func mouseDown(with event: NSEvent) {
    let plain = event.clickCount == 1 && event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty
    if plain, let onTaskClick, let place = task(at: convert(event.locationInWindow, from: nil)) {
      onTaskClick(place)
      return
    }
    super.mouseDown(with: event)
  }
}

public final class PreviewView: NSView, NSTextViewDelegate {
  public let scrollView = NSScrollView()
  public let textView: PreviewTextView
  private let storage = NSTextStorage()
  private let layout = PreviewLayoutManager()
  private let images = PreviewImages()
  private let diagrams = PreviewDiagrams()
  private var markdown = ""
  private var palette: Palette?
  private var folder: URL?
  private var pending = false
  /// The text the preview shows now: the places of its task boxes are places in it.
  public private(set) var renderedMarkdown = ""
  /// After each rendering, once its place is put back.
  public var onRender: (() -> Void)?

  public override init(frame: NSRect) {
    let container = NSTextContainer(size: NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    storage.addLayoutManager(layout)
    layout.addTextContainer(container)
    textView = PreviewTextView(frame: NSRect(x: 0, y: 0, width: 720, height: 480), textContainer: container)
    super.init(frame: frame)

    textView.isEditable = false
    textView.isSelectable = true
    textView.isRichText = true
    textView.drawsBackground = false
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.delegate = self
    textView.isAutomaticLinkDetectionEnabled = false
    textView.displaysLinkToolTips = false

    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.drawsBackground = false
    scrollView.scrollerStyle = .overlay
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.documentView = textView
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scrollView)
    NSLayoutConstraint.activate([
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    images.onChange = { [weak self] in self?.setNeedsRender() }
    diagrams.onChange = { [weak self] in self?.setNeedsRender() }
  }
  public required init?(coder: NSCoder) { fatalError() }

  /// `folder` is the one the document's file is in, which the paths of its pictures are read from; nil while it has none.
  public func show(_ markdown: String, palette: Palette, folder: URL? = nil) {
    guard markdown != self.markdown || palette != self.palette || folder != self.folder else { return }
    self.markdown = markdown
    self.palette = palette
    self.folder = folder
    setNeedsRender()
  }

  /// Many changes in one turn of the app are one rendering.
  private func setNeedsRender() {
    guard !pending else { return }
    pending = true
    DispatchQueue.main.async { [weak self] in self?.renderNow() }
  }

  public func renderNow() {
    pending = false
    guard let palette else { return }
    layout.palette = palette
    layout.fontSize = palette.theme.fontSize
    textView.contentWidth = palette.theme.contentWidth
    textView.linkTextAttributes = [.foregroundColor: palette.link, .cursor: NSCursor.pointingHand]
    textView.selectedTextAttributes = [.backgroundColor: palette.selection]
    let offset = scrollView.contentView.bounds.origin
    images.beginRendering()
    diagrams.beginRendering()
    var renderer = PreviewRenderer(palette: palette, images: images, folder: folder)
    renderer.diagrams = diagrams
    storage.setAttributedString(renderer.render(markdown))
    images.endRendering()
    diagrams.endRendering()
    renderedMarkdown = markdown
    scrollView.contentView.scroll(to: offset)
    scrollView.reflectScrolledClipView(scrollView.contentView)
    onRender?()
  }

  /// A link opens in the browser when it is a web or mail address; one of the preview's own, from `[toc]` or a
  /// footnote, scrolls to its place; anything else does nothing.
  public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    let url = link as? URL ?? (link as? String).flatMap(URL.init(string:))
    if let url, let anchor = PreviewAnchor.name(of: url) { scroll(toAnchor: anchor); return true }
    if let url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
    return true
  }

  /// Scrolls the preview so that the line of an anchor is near its top, or as near as the page lets it be.
  func scroll(toAnchor anchor: String) {
    var found: Int?
    storage.enumerateAttribute(.previewAnchor, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
      if value as? String == anchor { found = range.location; stop.pointee = true }
    }
    guard let found, let container = textView.textContainer else { return }
    layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(storage.length, found + 1)))
    let glyph = layout.glyphIndexForCharacter(at: found)
    var line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    // the space above a paragraph is in its first line's rect; the letters are what is to be at the top
    if let style = storage.attribute(.paragraphStyle, at: found, effectiveRange: nil) as? NSParagraphStyle {
      line.origin.y += style.paragraphSpacingBefore
    }
    layout.ensureLayout(for: container)
    let clip = scrollView.contentView
    let highest = max(0, textView.frame.height - clip.bounds.height)
    let y = min(highest, max(0, line.minY + textView.textContainerOrigin.y - 16))
    clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
    scrollView.reflectScrolledClipView(clip)
  }

  /// The pictures it has read, which printing starts from.
  var readPictures: PreviewImages { images }
  /// The diagrams as the last rendering showed them, by their text.
  var drawnDiagrams: MermaidDrawn { diagrams.drawnLast }

  /// For tests: the page as it is set, and its pictures.
  var rendered: NSAttributedString { storage }
  var imagesForTests: PreviewImages { images }
}
