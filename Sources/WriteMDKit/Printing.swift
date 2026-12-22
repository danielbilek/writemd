/* Printing and PDF: the document as the preview shows it, set by the preview's own renderer in a look made for paper
   (a white page, dark text, the profile's fonts and size), cut into the pages the Mac's page setup and print panel
   ask for. File > Print shows the system's print panel, File > Export as PDF writes the same pages to a file. */
import AppKit
import UniformTypeIdentifiers
import WriteMDEditor

/// The keys of the menu's printing items, in one place.
enum PrintKeys {
  /// File > Print: ⌘P, as in every Mac app. View > Toggle Preview is ⌥⌘P.
  static let print: (key: String, modifiers: NSEvent.ModifierFlags) = ("p", [.command])
  /// File > Page Setup: ⇧⌘P, the Mac's own.
  static let pageSetup: (key: String, modifiers: NSEvent.ModifierFlags) = ("p", [.command, .shift])
  /// View > Toggle Preview: ⌥⌘P, which keeps the P it had before ⌘P was Print's.
  static let togglePreview: (key: String, modifiers: NSEvent.ModifierFlags) = ("p", [.command, .option])
}

/// The colours of paper: whatever the profile's colours and background, the page is white and the text dark. The
/// profile's fonts, text size and line height are kept.
enum PrintLook {
  static let text = RGB(0x1C, 0x1C, 0x1E)
  static let link = RGB(0x1A, 0x4B, 0x9B)
  static let lines = RGB(0xD1, 0xD1, 0xD6)
  static let codeBackground = RGB(0xF5, 0xF5, 0xF7)

  static func palette(for profile: CustomTheme) -> Palette {
    var theme = CustomTheme.light
    theme.fontFamily = profile.fontFamily
    theme.fontSize = profile.fontSize
    theme.lineHeight = profile.lineHeight
    theme.textColor = text.hex
    theme.backgroundColor = "#ffffff"
    theme.backgroundOpacity = 1
    theme.linkColor = link.hex
    theme.codeBackgroundColor = codeBackground.hex
    // the light profile's code colours, worked out from its accent before the accent is made the quote bars' grey
    var palette = Palette(theme: theme, resolvedTheme: .light)
    palette.bgElevated = RGB(0xF7, 0xF7, 0xF9).color()
    palette.border = lines.color()
    palette.borderStrong = lines.color()
    // the quote bars are drawn in the accent, and a ticked box filled with it: a light grey, with a dark tick
    palette.accent = RGB(0xB8, 0xB8, 0xBF).color()
    palette.accentForeground = text.color()
    palette.textMuted = RGB(0x8E, 0x8E, 0x93).color()
    return palette
  }
}

/// A picture on paper: no wider than the column and no taller than a page, which the view sets for the paper it is
/// set on.
final class PrintPictureCell: NSTextAttachmentCell {
  /// Set on the main thread, read on whichever thread the system measures the picture on while it prints.
  nonisolated final class Limits: @unchecked Sendable {
    private let lock = NSLock()
    private var value = NSSize(width: 468, height: 648)
    var size: NSSize {
      get { lock.withLock { value } }
      set { lock.withLock { value = newValue } }
    }
  }
  let picture: NSImage
  let border: NSColor
  let limits: Limits

  /// Rounded and bordered, as a picture is; a diagram is printed as it is.
  let framed: Bool

  init(picture: NSImage, border: NSColor, limits: Limits, framed: Bool = true) {
    self.picture = picture
    self.border = border
    self.limits = limits
    self.framed = framed
    super.init()
  }
  required init(coder: NSCoder) { fatalError() }

  override nonisolated func cellSize() -> NSSize {
    let natural = picture.size
    guard natural.width > 0, natural.height > 0 else { return .zero }
    let limit = limits.size
    let scale = min(1, limit.width / natural.width, limit.height / natural.height)
    return NSSize(width: (natural.width * scale).rounded(.down), height: (natural.height * scale).rounded(.down))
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

/// The document set for paper, without a view: its text, its layout in one column as wide as the page's printable
/// width, and its pages. Made and laid out away from the main thread, then given to a `PrintView`; one thread uses it at
/// a time.
nonisolated final class PrintLayout: @unchecked Sendable {
  let storage = NSTextStorage()
  let manager = PreviewLayoutManager()
  let container: NSTextContainer
  let limits: PrintPictureCell.Limits
  /// The size of the body's letters, which headings are told by.
  private let bodySize: CGFloat
  /// Each page's part of the text, from the top.
  private(set) var pages: [NSRect] = []
  /// How tall the text is, once it is laid out.
  private(set) var height: CGFloat = 0
  /// The printable size the text was last set for.
  private(set) var setFor: NSSize = .zero

  /// `paper`: the text as `paperText` made it, with its pictures set by `setPictures`.
  init(paper: NSAttributedString, palette: Palette, limits: PrintPictureCell.Limits) {
    self.limits = limits
    bodySize = palette.theme.fontSize
    manager.palette = palette
    manager.fontSize = palette.theme.fontSize
    storage.addLayoutManager(manager)
    container = NSTextContainer(size: NSSize(width: 468, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    manager.addTextContainer(container)
    storage.setAttributedString(paper)
  }

  /// A rendering made paper's text: nothing of the window's own (tool tips, the pointer over a box). Its pictures are
  /// still the rendering's, which `setPictures` makes the paper's on the main thread.
  static func paperText(from rendered: NSAttributedString) -> NSMutableAttributedString {
    let copy = NSMutableAttributedString(attributedString: rendered)
    copy.removeAttribute(.toolTip, range: NSRange(location: 0, length: copy.length))
    copy.removeAttribute(.cursor, range: NSRange(location: 0, length: copy.length))
    return copy
  }

  /// The preview's pictures made the paper's: held to the page as well as to the column. On the main thread, as their
  /// cells are made there; there are few.
  @MainActor static func setPictures(in text: NSMutableAttributedString, border: NSColor, limits: PrintPictureCell.Limits) {
    text.enumerateAttribute(.previewPicture, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      guard let picture = value as? NSImage else { return }
      let paper = NSTextAttachment()
      let diagram = text.attribute(.previewDiagram, at: range.location, effectiveRange: nil) != nil
      paper.attachmentCell = PrintPictureCell(picture: picture, border: border, limits: limits, framed: !diagram)
      text.addAttribute(.attachment, value: paper, range: range)
    }
  }

  /// Sets the text for pages of `size` and cuts it into them; nothing is done again for the size it is set for. True
  /// when it was set again.
  @discardableResult
  func paginate(for size: NSSize) -> Bool {
    guard size != setFor else { return false }
    setFor = size
    // a picture leaves room on its page for a line or two around it
    limits.size = NSSize(width: size.width, height: max(36, size.height - 3 * bodySize))
    container.size = NSSize(width: size.width, height: .greatestFiniteMagnitude)
    manager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
    manager.ensureLayout(for: container)
    height = max(size.height, ceil(manager.usedRect(for: container).height))
    pages = Self.pages(of: fragments(), height: height, pageHeight: size.height)
    return true
  }

  /// A table's row, by its table and its number: the rows of a table are set cell by cell, so a page could end in
  /// the middle of one, between the lines of its longest cell.
  private struct Row: Hashable { var table: ObjectIdentifier; var row: Int }

  /// The bounds of each row of each table, from the bounds of its cells, padding and borders included.
  private func rows() -> [Row: NSRect] {
    var rows: [Row: NSRect] = [:]
    storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
      guard let block = (value as? NSParagraphStyle)?.textBlocks.last as? NSTextTableBlock else { return }
      let bounds = manager.boundsRect(for: block, glyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil))
      let row = Row(table: ObjectIdentifier(block.table), row: block.startingRow)
      rows[row] = rows[row].map { $0.union(bounds) } ?? bounds
    }
    return rows
  }

  private func fragments() -> [PrintView.Line] {
    var lines: [PrintView.Line] = []
    let text = storage.string as NSString
    let glyphs = manager.glyphRange(for: container)
    let rows = rows()
    var headingTop: CGFloat?, headingEnd = -1
    manager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
      let characters = self.manager.characterRange(forGlyphRange: range, actualGlyphRange: nil)
      // a line in a table's cell stands for its whole row: the page's foot goes above the row, not into it
      if !rows.isEmpty, characters.location < text.length,
         let block = (self.storage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.last as? NSTextTableBlock,
         let row = rows[Row(table: ObjectIdentifier(block.table), row: block.startingRow)] {
        lines.append(PrintView.Line(top: row.minY, bottom: row.maxY, endsHeading: false, headingTop: row.minY))
        return
      }
      let top = rect.minY
      var endsHeading = false, startOfHeading = top
      if characters.location < text.length {
        let paragraph = text.paragraphRange(for: NSRange(location: characters.location, length: 0))
        if paragraph.location == characters.location {
          headingTop = self.isHeading(paragraph) ? top : nil
          headingEnd = NSMaxRange(paragraph)
        }
        if let start = headingTop, NSMaxRange(characters) >= headingEnd {
          endsHeading = true
          startOfHeading = start
        }
      }
      lines.append(PrintView.Line(top: top, bottom: rect.maxY, endsHeading: endsHeading, headingTop: startOfHeading))
    }
    return lines
  }

  /// A heading: a paragraph of a single weight heavier than the body's, outside a table, in letters at least the
  /// body's size. A line that is all bold alone is kept with what follows it too, which is as good on paper.
  private func isHeading(_ paragraph: NSRange) -> Bool {
    guard paragraph.length > 1 else { return false }
    let words = NSRange(location: paragraph.location, length: paragraph.length - 1)
    if let style = storage.attribute(.paragraphStyle, at: words.location, effectiveRange: nil) as? NSParagraphStyle, !style.textBlocks.isEmpty { return false }
    if storage.attribute(.previewCodeBlock, at: words.location, effectiveRange: nil) != nil { return false }
    var heading = true
    storage.enumerateAttribute(.font, in: words) { value, _, stop in
      guard let font = value as? NSFont else { heading = false; stop.pointee = true; return }
      let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
      let weight = (traits?[.weight] as? NSNumber)?.doubleValue ?? 0
      if weight < 0.2 || font.pointSize < bodySize - 0.5 { heading = false; stop.pointee = true }
    }
    return heading
  }

  /// Where each page starts and ends: never in the middle of a line, and not just after a heading when the heading
  /// can go to the next page with the text it heads at the cost of less than half a page.
  static func pages(of lines: [PrintView.Line], height: CGFloat, pageHeight: CGFloat) -> [NSRect] {
    var pages: [NSRect] = []
    var top: CGFloat = 0
    var first = 0   // the first line that ends below `top`
    while top < height - 0.5 {
      var bottom = min(height, top + pageHeight)
      if bottom < height {
        // the first line that the page's foot crosses moves the foot up to its top
        while first < lines.count, lines[first].bottom <= top { first += 1 }
        var index = first
        while index < lines.count, lines[index].top < bottom {
          if lines[index].bottom > bottom, lines[index].top > top { bottom = lines[index].top; break }
          index += 1
        }
        while index < lines.count, lines[index].top < bottom { index += 1 }
        // a heading last on a page goes over with what follows it
        var last = index - 1
        while last >= first, lines[last].bottom > bottom { last -= 1 }
        if last >= first, lines[last].endsHeading, last + 1 < lines.count, lines[last].headingTop > top + pageHeight / 2 {
          bottom = lines[last].headingTop
        }
        if bottom <= top + 1 { bottom = min(height, top + pageHeight) }   // a line taller than a page is cut
      }
      pages.append(NSRect(x: 0, y: top, width: 0, height: bottom - top))
      top = bottom
    }
    if pages.isEmpty { pages.append(NSRect(x: 0, y: 0, width: 0, height: pageHeight)) }
    return pages
  }
}

/// The document set for paper: one column as wide as the page's printable width, cut into pages between lines.
/// Not editable and not selectable, so nothing of the window (the caret, a selection, spelling or find marks) is drawn.
final class PrintView: NSTextView {
  /// The file's name, as the window shows it: the header's words and the PDF's title.
  let title: String
  private let paper: PrintLayout
  /// Each page's part of the view, from the top.
  var pages: [NSRect] { paper.pages }

  /// The view of a text set for paper, laid out already when it was paginated.
  init(layout: PrintLayout, palette: Palette, title: String) {
    self.title = title
    paper = layout
    super.init(frame: NSRect(x: 0, y: 0, width: 468, height: 648), textContainer: layout.container)
    isEditable = false
    isSelectable = false
    isRichText = true
    drawsBackground = true
    backgroundColor = .white
    isVerticallyResizable = true
    isHorizontallyResizable = false
    textContainerInset = .zero
    isAutomaticLinkDetectionEnabled = false
    // a link in dark blue, as the renderer colours it; it stays a link in a PDF
    linkTextAttributes = [.foregroundColor: palette.link]
    if layout.setFor != .zero { setFrameSize(NSSize(width: layout.setFor.width, height: layout.height)) }
  }

  /// The view of a rendering, made here on the main thread.
  convenience init(text: NSAttributedString, palette: Palette, title: String) {
    let paper = PrintLayout.paperText(from: text)
    let limits = PrintPictureCell.Limits()
    PrintLayout.setPictures(in: paper, border: palette.border, limits: limits)
    self.init(layout: PrintLayout(paper: paper, palette: palette, limits: limits), palette: palette, title: title)
  }
  required init?(coder: NSCoder) { fatalError() }
  override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) { fatalError() }

  /// The size of the printable part of a page, in the view's points: the paper less its margins, at the scale chosen.
  nonisolated static func printableSize(_ info: NSPrintInfo) -> NSSize {
    let scale = max(0.01, info.scalingFactor)
    return NSSize(width: max(72, (info.paperSize.width - info.leftMargin - info.rightMargin) / scale),
                  height: max(72, (info.paperSize.height - info.topMargin - info.bottomMargin) / scale))
  }

  /// Sets the text for pages of `info`'s size and cuts it into them; nothing is done again for the size it is set for.
  func paginate(for info: NSPrintInfo) {
    let size = Self.printableSize(info)
    guard paper.paginate(for: size) else { return }
    setFrameSize(NSSize(width: size.width, height: paper.height))
  }

  /// Each line's top and bottom, from the top, and whether it is the last line of a heading.
  nonisolated struct Line { var top: CGFloat; var bottom: CGFloat; var endsHeading: Bool; var headingTop: CGFloat }

  static func pages(of lines: [Line], height: CGFloat, pageHeight: CGFloat) -> [NSRect] {
    PrintLayout.pages(of: lines, height: height, pageHeight: pageHeight)
  }

  // MARK: the system's printing

  override func knowsPageRange(_ range: NSRangePointer) -> Bool {
    // the print panel's paper, scale and margins, which may have changed since the last time
    paginate(for: NSPrintOperation.current?.printInfo ?? NSPrintInfo.shared)
    range.pointee = NSRange(location: 1, length: pages.count)
    return true
  }

  override func rectForPage(_ page: Int) -> NSRect {
    guard page >= 1, page <= pages.count else { return .zero }
    var rect = pages[page - 1]
    rect.size.width = bounds.width
    return rect
  }

  override var printJobTitle: String { title }

  override var pageHeader: NSAttributedString {
    NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.darkGray])
  }

  override var pageFooter: NSAttributedString {
    let page = NSPrintOperation.current?.currentPage ?? 1
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    return NSAttributedString(string: "\(page) of \(pages.count)", attributes: [
      .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.darkGray, .paragraphStyle: style,
    ])
  }
}

/// The print panel's "Print headers and footers": the file's name at the top of each page, its number at the foot.
final class PrintOptionsAccessory: NSViewController, NSPrintPanelAccessorizing {
  private let box = NSButton(checkboxWithTitle: "Print headers and footers", target: nil, action: nil)

  @objc dynamic var headersAndFooters = false {
    didSet { (representedObject as? NSPrintInfo)?.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = headersAndFooters }
  }

  override var representedObject: Any? {
    didSet {
      let on = ((representedObject as? NSPrintInfo)?.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] as? NSNumber)?.boolValue ?? false
      if on != headersAndFooters { headersAndFooters = on }
      box.state = on ? .on : .off
    }
  }

  override func loadView() {
    box.target = self
    box.action = #selector(toggled(_:))
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 36))
    box.frame = NSRect(x: 20, y: 8, width: 260, height: 20)
    view.addSubview(box)
    self.view = view
    title = "Write.md"
  }

  @objc private func toggled(_ sender: NSButton) { headersAndFooters = sender.state == .on }

  func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
    [[.itemName: "Headers and Footers", .itemDescription: headersAndFooters ? "On" : "Off"]]
  }

  func keyPathsForValuesAffectingPreview() -> Set<String> { ["headersAndFooters"] }
}

extension PreviewImages {
  /// Waits, at most `timeout` seconds, until no picture is being read, from this Mac or the web. `done` is called on
  /// the main thread, at once when nothing is being read. While it waits, the pictures hold the wait and the wait
  /// holds them; the timer holds neither, so that once it is over they are let go at once, not when the timer fires.
  func whenRead(timeout: TimeInterval, _ done: @escaping @MainActor () -> Void) {
    guard readingCount > 0 else { done(); return }
    final class Wait {
      var done: (@MainActor () -> Void)?
      weak var images: PreviewImages?
      @MainActor func finish() {
        guard let done else { return }
        self.done = nil
        images?.onChange = {}
        done()
      }
    }
    let wait = Wait()
    wait.done = done
    wait.images = self
    onChange = { [weak self] in if (self?.readingCount ?? 0) == 0 { wait.finish() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak wait] in MainActor.assumeIsolated { wait?.finish() } }
  }
}

/// A window's printing: one print or export at a time, and the panels it shows, which the tests answer themselves.
final class PrintSession {
  /// A print or an export is being prepared or run: Print, Export as PDF and Page Setup are off until it is over.
  var busy = false
  /// Where Export as PDF writes, given the name and folder it suggests: what the save panel chose, nil when it was
  /// cancelled.
  var chooseLocation: @MainActor (_ name: String, _ folder: URL?) -> URL? = DocumentWindowController.askWhereToSavePDF
  /// Runs a print operation as a sheet on the window: the print panel and then the progress panel, or for an export
  /// the progress panel alone, each with its Cancel. `done` is told whether it ran to its end.
  var run: @MainActor (NSPrintOperation, NSWindow, @escaping @MainActor (Bool) -> Void) -> Void = PrintSession.runAsSheet
  /// Tells the person, in a sheet on the window, what went wrong.
  var showError: @MainActor (_ message: String, _ detail: String, NSWindow) -> Void = PrintSession.alert

  static func runAsSheet(_ operation: NSPrintOperation, on window: NSWindow, done: @escaping @MainActor (Bool) -> Void) {
    let handler = Finished(done)
    // held until the system calls it back, which it does once
    operation.runModal(for: window, delegate: handler, didRun: #selector(Finished.printOperationDidRun(_:success:contextInfo:)),
                       contextInfo: Unmanaged.passRetained(handler).toOpaque())
  }

  final class Finished: NSObject {
    let done: @MainActor (Bool) -> Void
    init(_ done: @escaping @MainActor (Bool) -> Void) { self.done = done }
    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
      if let contextInfo { Unmanaged<Finished>.fromOpaque(contextInfo).release() }
      done(success)
    }
  }

  static func alert(_ message: String, _ detail: String, on window: NSWindow) {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = detail
    alert.beginSheetModal(for: window)
  }
}

extension DocumentWindowController {
  /// The PDF's name, beside the document: its own name with .pdf, "Untitled.pdf" for a text with no file.
  var pdfName: String {
    let base = (name as NSString).deletingPathExtension
    return (base.isEmpty ? "Untitled" : base) + ".pdf"
  }

  /// Where Export as PDF writes: what the save panel chose, nil when it was cancelled.
  static func askWhereToSavePDF(name: String, folder: URL?) -> URL? {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    if let folder { panel.directoryURL = folder }
    panel.allowedContentTypes = [.pdf]
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url : nil
  }

  /// How long a picture, from this Mac or the web, is waited for before the pages are set without it.
  static let printPictureTimeout: TimeInterval = 5

  /// The document set for paper, handed to `done` once its pictures are in (or `timeout` has passed). Its text is
  /// what the editor holds now; its fonts and size are the profile's, without the window's zoom. The pictures the
  /// window has read are printed as they are in memory; the others are read first, and the text is set once. The text
  /// is read, set and laid out away from the main thread, for the pages of `info` when it is given. `job` is the
  /// command's, which shows the panel and is cancelled with its window; without one the work has a job of its own.
  func makePrintView(timeout: TimeInterval = DocumentWindowController.printPictureTimeout, for info: NSPrintInfo? = nil,
                     job given: LongJob? = nil, _ done: @escaping @MainActor (PrintView) -> Void) {
    let job = given ?? startJob("Preparing “\(name)”…", onCancel: nil)
    let markdown = textView.string
    let palette = printLook
    let title = name
    let images = PreviewImages()
    let shown = preview.readPictures
    images.adopt(from: shown)
    let renderer = PreviewRenderer(palette: palette, images: images, folder: documentFolder)
    // the pictures the preview has not read for this very text are looked for, and asked for, before the rendering
    let covered = preview.renderedMarkdown == markdown && shown.readingCount == 0
    let size = info.map(PrintView.printableSize)
    away(job, renderer, { renderer -> (PreviewRenderer.Parsed, [URL]) in
      let parsed = autoreleasepool { renderer.parse(markdown) }
      var wanted: [URL] = []
      if !covered, markdown.contains("![") {
        for part in parsed.parts where !part.notes { for block in part.blocks { wanted += block.pieces.compactMap(\.image) } }
      }
      return (parsed, wanted)
    }, then: { [weak self] made in
      autoreleasepool { for url in made.1 { _ = images.state(of: url) } }
      images.whenRead(timeout: timeout) {
        images.onChange = {}
        guard job.isLive else { return }
        // the diagrams in the paper's look, waited for as the pictures are
        MermaidEngine.shared.drawn(in: made.0, palette: palette, timeout: timeout) { [weak self] diagrams in
          guard let self, job.isLive else { return }
          var ready = renderer
          ready.frozen = images.snapshot().with(diagrams)
          // what the reading of a long text leaves to be let go later is let go at once
          self.away(job, (ready, made.0), { input in
            Handed(autoreleasepool { PrintLayout.paperText(from: input.0.render(input.1)) })
          }, then: { [weak self] paper in
            let limits = PrintPictureCell.Limits()
            PrintLayout.setPictures(in: paper.value, border: palette.border, limits: limits)
            self?.away(job, paper, { paper -> PrintLayout in
              let layout = PrintLayout(paper: paper.value, palette: palette, limits: limits)
              if let size { autoreleasepool { _ = layout.paginate(for: size) } }
              return layout
            }, then: { [weak self] layout in
              if given == nil { self?.finishJob(job) }
              done(PrintView(layout: layout, palette: palette, title: title))
            })
          })
        }
      }
    })
  }

  /// File > Print: the system's print panel on the window, with its preview, its PDF menu, and the paper, scale and
  /// margins of the Mac's page setup. The panel's choices are this print's: only the paper, its orientation and the
  /// margins are kept for the next, as Page Setup keeps them. The pages are set away from the main thread first.
  func printDocument(printInfo base: NSPrintInfo = .shared) {
    guard !printing.busy else { return }
    printing.busy = true
    let job = startJob("Preparing “\(name)” for printing…") { [weak self] in self?.printing.busy = false }
    makePrintView(for: base, job: job) { [weak self] view in
      guard let self else { return }
      self.finishJob(job)
      let info = base.copy() as! NSPrintInfo
      let operation = NSPrintOperation(view: view, printInfo: info)
      operation.jobTitle = view.title
      operation.showsPrintPanel = true
      operation.showsProgressPanel = true
      operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
      operation.printPanel.addAccessoryController(PrintOptionsAccessory())
      self.printing.run(operation, self.window) { [weak self] ran in
        self?.printing.busy = false
        if ran { Self.keepPageSetup(of: operation.printInfo, in: base) }
      }
    }
  }

  /// What Page Setup sets, from a print's settings back into the settings the next print and export start from.
  static func keepPageSetup(of info: NSPrintInfo, in base: NSPrintInfo) {
    base.paperName = info.paperName
    base.paperSize = info.paperSize
    base.orientation = info.orientation
    base.topMargin = info.topMargin; base.bottomMargin = info.bottomMargin
    base.leftMargin = info.leftMargin; base.rightMargin = info.rightMargin
  }

  /// The settings an export prints with: the paper, orientation, margins and scale of Page Setup, never the headers
  /// and footers, written to `url`.
  static func exportInfo(_ base: NSPrintInfo, to url: URL) -> NSPrintInfo {
    let info = base.copy() as! NSPrintInfo
    info.jobDisposition = .save
    info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
    info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = false
    return info
  }

  /// File > Export as PDF: asks where, then writes the pages Print would print, without the print panel, with the
  /// system's progress panel and its Cancel. The PDF is written beside the one it replaces and takes its place only
  /// once it is whole: a PDF that could not be written leaves the old one as it was, and says so. `done` is told
  /// whether it was written. The pages are set away from the main thread first; Cancel there writes nothing.
  func exportAsPDF(printInfo base: NSPrintInfo = .shared, done: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard !printing.busy else { done(false); return }
    printing.busy = true
    guard let url = printing.chooseLocation(pdfName, path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }) else {
      printing.busy = false
      done(false)
      return
    }
    let job = startJob("Exporting “\(url.lastPathComponent)”…") { [weak self] in
      self?.printing.busy = false
      done(false)
    }
    makePrintView(for: base, job: job) { [weak self] view in
      guard let self else { return }
      self.finishJob(job)
      let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString.prefix(8)).pdf")
      let operation = NSPrintOperation(view: view, printInfo: Self.exportInfo(base, to: temporary))
      operation.jobTitle = view.title
      operation.showsPrintPanel = false
      operation.showsProgressPanel = true
      self.printing.run(operation, self.window) { [weak self] ran in
        guard let self else { return }
        self.printing.busy = false
        // not run to its end: cancelled, or the system has said what went wrong itself
        guard ran else { try? FileManager.default.removeItem(at: temporary); done(false); return }
        do {
          try Self.place(temporary, at: url)
          done(true)
        } catch {
          try? FileManager.default.removeItem(at: temporary)
          self.printing.showError("The PDF could not be written.",
                                  "\(url.lastPathComponent) was left as it was. \(error.localizedDescription)", self.window)
          done(false)
        }
      }
    }
  }

  /// The PDF written beside its place, put there: in place of the file that is there, or where there is none.
  static func place(_ temporary: URL, at url: URL) throws {
    guard FileManager.default.fileExists(atPath: temporary.path) else {
      throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The printing system did not write it."])
    }
    if FileManager.default.fileExists(atPath: url.path) {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    } else {
      try FileManager.default.moveItem(at: temporary, to: url)
    }
  }
}
