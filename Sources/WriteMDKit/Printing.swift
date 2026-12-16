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
  final class Limits { var size = NSSize(width: 468, height: 648) }
  let picture: NSImage
  let border: NSColor
  let limits: Limits

  init(picture: NSImage, border: NSColor, limits: Limits) {
    self.picture = picture
    self.border = border
    self.limits = limits
    super.init()
  }
  required init(coder: NSCoder) { fatalError() }

  override nonisolated func cellSize() -> NSSize {
    let natural = picture.size
    guard natural.width > 0, natural.height > 0 else { return .zero }
    let limit = MainActor.assumeIsolated { limits.size }
    let scale = min(1, limit.width / natural.width, limit.height / natural.height)
    return NSSize(width: (natural.width * scale).rounded(.down), height: (natural.height * scale).rounded(.down))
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

/// The document set for paper: one column as wide as the page's printable width, cut into pages between lines.
/// Not editable and not selectable, so nothing of the window (the caret, a selection, spelling or find marks) is drawn.
final class PrintView: NSTextView {
  /// The file's name, as the window shows it: the header's words and the PDF's title.
  let title: String
  private let limits: PrintPictureCell.Limits
  /// The size of the body's letters, which headings are told by.
  private let bodySize: CGFloat
  /// Each page's part of the view, from the top.
  private(set) var pages: [NSRect] = []
  /// The printable size the text was last set for.
  private var setFor: NSSize = .zero

  init(text: NSAttributedString, palette: Palette, title: String) {
    self.title = title
    bodySize = palette.theme.fontSize
    limits = PrintPictureCell.Limits()
    let storage = NSTextStorage()
    let layout = PreviewLayoutManager()
    layout.palette = palette
    layout.fontSize = palette.theme.fontSize
    storage.addLayoutManager(layout)
    let container = NSTextContainer(size: NSSize(width: 468, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    super.init(frame: NSRect(x: 0, y: 0, width: 468, height: 648), textContainer: container)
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
    // the preview's pictures, made the paper's: held to the page as well as to the column
    let copy = NSMutableAttributedString(attributedString: text)
    copy.enumerateAttribute(.attachment, in: NSRange(location: 0, length: copy.length)) { value, range, _ in
      guard let attachment = value as? NSTextAttachment, let cell = attachment.attachmentCell as? PreviewImageCell else { return }
      let paper = NSTextAttachment()
      paper.attachmentCell = PrintPictureCell(picture: cell.picture, border: palette.border, limits: limits)
      copy.addAttribute(.attachment, value: paper, range: range)
    }
    copy.removeAttribute(.toolTip, range: NSRange(location: 0, length: copy.length))
    copy.removeAttribute(.cursor, range: NSRange(location: 0, length: copy.length))
    storage.setAttributedString(copy)
  }
  required init?(coder: NSCoder) { fatalError() }
  override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) { fatalError() }

  /// The size of the printable part of a page, in the view's points: the paper less its margins, at the scale chosen.
  static func printableSize(_ info: NSPrintInfo) -> NSSize {
    let scale = max(0.01, info.scalingFactor)
    return NSSize(width: max(72, (info.paperSize.width - info.leftMargin - info.rightMargin) / scale),
                  height: max(72, (info.paperSize.height - info.topMargin - info.bottomMargin) / scale))
  }

  /// Sets the text for pages of `info`'s size and cuts it into them; nothing is done again for the size it is set for.
  func paginate(for info: NSPrintInfo) {
    let size = Self.printableSize(info)
    guard size != setFor, let layout = layoutManager, let container = textContainer, let storage = textStorage else { return }
    setFor = size
    // a picture leaves room on its page for a line or two around it
    limits.size = NSSize(width: size.width, height: max(36, size.height - 3 * bodySize))
    container.size = NSSize(width: size.width, height: .greatestFiniteMagnitude)
    layout.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
    layout.ensureLayout(for: container)
    let height = max(size.height, ceil(layout.usedRect(for: container).height))
    setFrameSize(NSSize(width: size.width, height: height))
    pages = Self.pages(of: fragments(), height: height, pageHeight: size.height)
  }

  /// Each line's top and bottom, from the top, and whether it is the last line of a heading.
  struct Line { var top: CGFloat; var bottom: CGFloat; var endsHeading: Bool; var headingTop: CGFloat }

  private func fragments() -> [Line] {
    guard let layout = layoutManager, let storage = textStorage, let container = textContainer else { return [] }
    var lines: [Line] = []
    let text = storage.string as NSString
    let glyphs = layout.glyphRange(for: container)
    var headingTop: CGFloat?, headingEnd = -1
    layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, used, _, range, _ in
      let characters = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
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
      lines.append(Line(top: top, bottom: rect.maxY, endsHeading: endsHeading, headingTop: startOfHeading))
    }
    return lines
  }

  /// A heading: a paragraph of a single weight heavier than the body's, outside a table, in letters at least the
  /// body's size. A line that is all bold alone is kept with what follows it too, which is as good on paper.
  private func isHeading(_ paragraph: NSRange) -> Bool {
    guard let storage = textStorage, paragraph.length > 1 else { return false }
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
  static func pages(of lines: [Line], height: CGFloat, pageHeight: CGFloat) -> [NSRect] {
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
  /// Waits, at most `timeout` seconds, until no picture on this Mac is being read; a picture from the web is not waited
  /// for. `done` is called on the main thread, at once when nothing is being read. While it waits, the pictures hold
  /// the wait and the wait holds them; the timer holds neither, so that once it is over they are let go at once, not
  /// when the timer fires.
  func whenFilesRead(timeout: TimeInterval, _ done: @escaping @MainActor () -> Void) {
    guard readingFiles > 0 else { done(); return }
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
    onChange = { [weak self] in if (self?.readingFiles ?? 0) == 0 { wait.finish() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak wait] in MainActor.assumeIsolated { wait?.finish() } }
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

  /// How long a picture on this Mac is waited for before the pages are set without it.
  static let printPictureTimeout: TimeInterval = 5

  /// The document set for paper, handed to `done` once its pictures are read (or `timeout` has passed). Its text is
  /// what the editor holds now; its fonts and size are the profile's, without the window's zoom.
  func makePrintView(timeout: TimeInterval = DocumentWindowController.printPictureTimeout, _ done: @escaping @MainActor (PrintView) -> Void) {
    let markdown = textView.string
    let folder = path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
    let palette = PrintLook.palette(for: Palette.resolvedCustomTheme(store.settings, palette.resolvedTheme))
    let title = name
    let images = PreviewImages()
    // what the reading of a long text leaves to be let go later is let go at once
    func render() -> PrintView {
      autoreleasepool {
        images.beginRendering()
        defer { images.endRendering() }
        return PrintView(text: PreviewRenderer(palette: palette, images: images, folder: folder).render(markdown), palette: palette, title: title)
      }
    }
    let first = render()
    guard images.readingFiles > 0 else { done(first); return }
    // the pictures are read now; the text is set again once they are, and what is still not read is left out
    images.whenFilesRead(timeout: timeout) {
      let view = render()
      images.onChange = {}
      done(view)
    }
  }

  /// File > Print: the system's print panel on the window, with its preview, its PDF menu, and the paper, scale and
  /// margins of the Mac's page setup.
  func printDocument(printInfo: NSPrintInfo = .shared) {
    makePrintView { [weak self] view in
      guard let self else { return }
      let operation = NSPrintOperation(view: view, printInfo: printInfo)
      operation.jobTitle = view.title
      operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
      operation.printPanel.addAccessoryController(PrintOptionsAccessory())
      operation.runModal(for: self.window, delegate: nil, didRun: nil, contextInfo: nil)
    }
  }

  /// File > Export as PDF: asks where, then writes the pages Print would print, without the print panel.
  func exportAsPDF(printInfo: NSPrintInfo = .shared, done: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard let url = choosePDFLocation(pdfName, path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }) else { done(false); return }
    writePDF(to: url, printInfo: printInfo, done: done)
  }

  /// The pages written to `url` as a PDF titled with the document's name. `done` is told whether it was written.
  func writePDF(to url: URL, printInfo: NSPrintInfo = .shared, timeout: TimeInterval = DocumentWindowController.printPictureTimeout,
                done: @escaping @MainActor (Bool) -> Void) {
    makePrintView(timeout: timeout) { view in
      done(Self.writePDF(of: view, to: url, printInfo: printInfo))
    }
  }

  /// Writes the view's pages to a PDF file through the system's printing, as Print's PDF menu would.
  static func writePDF(of view: PrintView, to url: URL, printInfo: NSPrintInfo) -> Bool {
    let info = printInfo.copy() as! NSPrintInfo
    info.jobDisposition = .save
    info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
    try? FileManager.default.removeItem(at: url)
    let written = autoreleasepool {
      let operation = NSPrintOperation(view: view, printInfo: info)
      operation.jobTitle = view.title
      operation.showsPrintPanel = false
      operation.showsProgressPanel = false
      return operation.run()
    }
    return written && FileManager.default.fileExists(atPath: url.path)
  }
}
