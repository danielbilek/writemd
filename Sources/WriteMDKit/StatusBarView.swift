/* The line at the window's foot: whether the text is saved, its name, its length, and on the right the spelling
   language, what the corrections found and vim's mode. The language takes a click, and so does the count of an agent's
   suggestions, which opens the Review view. */
import AppKit
import WriteMDEditor

public enum VimBadge: String { case normal = "NORMAL", insert = "INSERT", visual = "VISUAL" }

public enum CorrectionsStatus: Equatable {
  case checking
  case issues(Int)
  case clean
}

final class BadgeView: NSView {
  let label = NSTextField(labelWithString: "")

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 4
    layer?.borderWidth = 1
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    // padding 1px 6px, and the border's own pixel
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
      label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
}

public final class StatusBarView: NSView {
  public static let height: CGFloat = 36

  private let words = NSTextField(labelWithString: "")
  private let separator2 = NSTextField(labelWithString: "·")
  private let reading = NSTextField(labelWithString: "")
  private let corrections = NSTextField(labelWithString: "")
  private let language = NSTextField(labelWithString: "")
  private let separator3 = NSTextField(labelWithString: "·")
  private let agent = NSTextField(labelWithString: "agent")
  private let suggestionsLabel = NSTextField(labelWithString: "")
  private let zoom = NSTextField(labelWithString: "")
  private var zoomTimer: Timer?
  private let badge = BadgeView()
  private var palette: Palette?

  public var wordCount = 0 {
    didSet {
      words.stringValue = "\(wordCount) words"
      reading.stringValue = "\(max(1, Int((Double(wordCount) / 200).rounded(.up)))) min read"
      restyle()
    }
  }
  /// nil while corrections are off: nothing is shown.
  public var correctionsStatus: CorrectionsStatus? { didSet { showCorrections() } }
  /// The spelling language's name, "Auto" when each paragraph's own is used. Shown while corrections are on.
  public var languageName = "Auto" { didSet { language.stringValue = languageName; restyle() } }
  /// A click on the language: given the place of its name in the window, to put the menu of languages there.
  public var onLanguageClick: ((NSRect) -> Void)?
  /// The name, for the tests.
  var shownLanguage: String? { language.isHidden ? nil : language.stringValue }
  /// While an agent is connected to the app: a word says so.
  public var agentConnected = false { didSet { agent.isHidden = !agentConnected; restyle() } }
  /// How many of an agent's suggestions are to be decided: "● 3 suggestions", none while there are none.
  public var suggestionCount = 0 {
    didSet {
      guard suggestionCount != oldValue else { return }
      suggestionsLabel.stringValue = suggestionCount == 1 ? "● 1 suggestion" : "● \(suggestionCount) suggestions"
      suggestionsLabel.isHidden = suggestionCount == 0
      window?.invalidateCursorRects(for: self)
      restyle()
    }
  }
  /// A click on the count of suggestions.
  public var onSuggestionsClick: (() -> Void)?
  /// What the count says while it is shown, for the tests.
  var shownSuggestions: String? { suggestionsLabel.isHidden ? nil : suggestionsLabel.stringValue }
  /// nil while vim is off: no badge.
  public var vim: VimBadge? { didSet { showBadge() } }
  /// The zoom while it is shown, for the tests.
  var shownZoom: String? { zoom.isHidden ? nil : zoom.stringValue }

  /// The text's zoom, as "120%", for a moment after it changed.
  public func showZoom(_ percent: Int) {
    zoom.stringValue = "\(percent)%"
    zoom.isHidden = false
    restyle()
    zoomTimer?.invalidate()
    zoomTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.zoom.isHidden = true }
    }
  }

  /// As the Electron app counted: pieces between white space, and none in a text that is only white space.
  /// Read in pieces of 64K characters at a time, not one by one: a 5 MB text is counted in a few milliseconds, not 30,
  /// after each key. The front matter at the top is not the document's words, and is not counted: it ends at `from`
  /// when that is given, as the editor's lines found it, and is looked for in the text when it is not.
  public static func wordCount(of text: String, from: Int? = nil) -> Int {
    let string = text as NSString
    let length = string.length
    var count = 0, inWord = false
    var buffer = [unichar](repeating: 0, count: 65536)
    var at = from ?? MarkdownHighlighter.frontMatterRange(string).map(NSMaxRange) ?? 0
    while at < length {
      let piece = min(buffer.count, length - at)
      buffer.withUnsafeMutableBufferPointer { units in
        string.getCharacters(units.baseAddress!, range: NSRange(location: at, length: piece))
        for index in 0..<piece {
          let unit = units[index]
          // most of a text is letters below 0xA0: two comparisons tell them, and only the rest are looked at closely
          let space = unit <= 0x20 ? unit == 0x20 || (unit >= 0x09 && unit <= 0x0D)
            : unit < 0xA0 ? false
            : unit == 0xA0 || unit == 0x1680 || (unit >= 0x2000 && unit <= 0x200A) || unit == 0x2028 || unit == 0x2029
              || unit == 0x202F || unit == 0x205F || unit == 0x3000 || unit == 0xFEFF
          if space { inWord = false } else if !inWord { inWord = true; count += 1 }
        }
      }
      at += piece
    }
    return count
  }

  public init() {
    super.init(frame: .zero)
    wantsLayer = true
    wordCount = 0
    let left = NSStackView(views: [words, separator2, reading, suggestionsLabel])
    left.setCustomSpacing(16, after: reading)
    suggestionsLabel.isHidden = true
    suggestionsLabel.setAccessibilityRole(.button)
    agent.isHidden = true
    zoom.isHidden = true
    language.stringValue = languageName
    language.toolTip = "Spelling language"
    let right = NSStackView(views: [zoom, agent, language, separator3, corrections, badge])
    for stack in [left, right] {
      stack.orientation = .horizontal
      stack.spacing = 8
      stack.alignment = .centerY
      stack.translatesAutoresizingMaskIntoConstraints = false
      addSubview(stack)
    }
    NSLayoutConstraint.activate([
      left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      left.centerYAnchor.constraint(equalTo: centerYAnchor),
      right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      right.centerYAnchor.constraint(equalTo: centerYAnchor),
      left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8),
      heightAnchor.constraint(equalToConstant: Self.height),
    ])
    showCorrections()
    showBadge()
  }
  public required init?(coder: NSCoder) { fatalError() }

  /// Only the language and the count of suggestions take a click; anywhere else it goes to what is under the bar.
  public override func hitTest(_ point: NSPoint) -> NSView? {
    guard let superview else { return nil }
    let local = convert(point, from: superview)
    if !language.isHidden, languageFrame.insetBy(dx: -4, dy: -6).contains(local) { return self }
    if !suggestionsLabel.isHidden, suggestionsFrame.insetBy(dx: -4, dy: -6).contains(local) { return self }
    return nil
  }

  private var languageFrame: NSRect { language.convert(language.bounds, to: self) }
  private var suggestionsFrame: NSRect { suggestionsLabel.convert(suggestionsLabel.bounds, to: self) }

  public override func mouseDown(with event: NSEvent) {
    let local = convert(event.locationInWindow, from: nil)
    if !suggestionsLabel.isHidden, suggestionsFrame.insetBy(dx: -4, dy: -6).contains(local) {
      onSuggestionsClick?()
      return
    }
    onLanguageClick?(convert(languageFrame, to: nil))
  }

  public override func resetCursorRects() {
    if !language.isHidden { addCursorRect(languageFrame.insetBy(dx: -4, dy: -6), cursor: .pointingHand) }
    if !suggestionsLabel.isHidden { addCursorRect(suggestionsFrame.insetBy(dx: -4, dy: -6), cursor: .pointingHand) }
  }

  private func font(_ weight: NSFont.Weight) -> NSFont { .monospacedSystemFont(ofSize: 11, weight: weight) }

  private func set(_ field: NSTextField, _ color: NSColor, weight: NSFont.Weight = .regular, kern: CGFloat = 0.2, alpha: CGFloat = 1) {
    field.attributedStringValue = NSAttributedString(string: field.stringValue, attributes: [
      .font: font(weight), .foregroundColor: color.withAlphaComponent(color.alphaComponent * alpha), .kern: kern,
    ])
  }

  public func apply(_ palette: Palette) {
    self.palette = palette
    restyle()
  }

  private func restyle() {
    guard let p = palette else { return }
    set(separator2, p.footerTextMuted, alpha: 0.5)
    set(words, p.footerTextSecondary)
    set(agent, p.onFooter(p.accent))
    set(suggestionsLabel, p.onFooter(p.accent))
    set(zoom, p.onFooter(p.accent))
    set(reading, p.footerTextSecondary)
    set(language, p.footerTextSecondary)
    set(separator3, p.footerTextMuted, alpha: 0.5)
    switch correctionsStatus {
    case .checking: set(corrections, p.onFooter(p.accent))
    case .issues: set(corrections, p.onFooter(p.warning))
    case .clean: set(corrections, p.onFooter(p.success))
    case nil: break
    }
    switch vim {
    case .normal:
      set(badge.label, p.footerTextSecondary, weight: .semibold, kern: 0.8)
      badge.layer?.backgroundColor = p.vimNormalBg.cgColor
      badge.layer?.borderColor = p.borderStrong.cgColor
    case .insert:
      set(badge.label, p.onFooter(p.info), weight: .semibold, kern: 0.8)
      badge.layer?.backgroundColor = p.vimInsertBg.cgColor
      badge.layer?.borderColor = p.vimInsertBorder.cgColor
    case .visual:
      set(badge.label, p.onFooter(p.warning), weight: .semibold, kern: 0.8)
      badge.layer?.backgroundColor = p.vimVisualBg.cgColor
      badge.layer?.borderColor = p.vimVisualBorder.cgColor
    case nil: break
    }
    layer?.backgroundColor = p.theme.backgroundMode == .regions ? p.footerBg.cgColor : nil
  }

  private func showCorrections() {
    corrections.isHidden = correctionsStatus == nil
    language.isHidden = correctionsStatus == nil
    separator3.isHidden = correctionsStatus == nil
    window?.invalidateCursorRects(for: self)
    switch correctionsStatus {
    case .checking: corrections.stringValue = "checking..."
    case .issues(let n): corrections.stringValue = n == 1 ? "1 issue" : "\(n) issues"
    case .clean: corrections.stringValue = "clean"
    case nil: corrections.stringValue = ""
    }
    restyle()
  }

  private func showBadge() {
    badge.isHidden = vim == nil
    badge.label.stringValue = vim?.rawValue ?? ""
    restyle()
  }

  public override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    restyle()
  }
}

/// The file's name in the strip at the top of the window, where a Mac window has its title, and a dot before it while
/// there is something unsaved. In the profile's colours, as the status bar is. It takes no click: the strip under it
/// still moves the window.
public final class HeaderTitleView: NSView {
  /// What is kept free on each side of the strip: the three buttons on the left, and as much on the right to stay centred.
  static let sideClearance: CGFloat = 90

  private let title = NSTextField(labelWithString: "")
  private let edited = NSTextField(labelWithString: "●")
  private var palette: Palette?

  public var name = "" { didSet { if name != oldValue { restyle() } } }
  public var isEdited = false {
    didSet {
      guard isEdited != oldValue else { return }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.15
        edited.animator().alphaValue = isEdited ? 1 : 0
      }
    }
  }
  /// What is shown, for the tests.
  var shownName: String { title.stringValue }

  public init() {
    super.init(frame: .zero)
    edited.alphaValue = 0
    title.lineBreakMode = .byTruncatingMiddle
    title.maximumNumberOfLines = 1
    title.cell?.usesSingleLineMode = true
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for field in [title, edited] {
      field.translatesAutoresizingMaskIntoConstraints = false
      addSubview(field)
    }
    // the name alone is what is centred: the dot hangs before it, so that the name does not move when it comes and goes
    NSLayoutConstraint.activate([
      title.leadingAnchor.constraint(equalTo: leadingAnchor),
      title.trailingAnchor.constraint(equalTo: trailingAnchor),
      title.topAnchor.constraint(equalTo: topAnchor),
      title.bottomAnchor.constraint(equalTo: bottomAnchor),
      edited.trailingAnchor.constraint(equalTo: title.leadingAnchor, constant: -6),
      edited.centerYAnchor.constraint(equalTo: title.centerYAnchor),
    ])
  }
  public required init?(coder: NSCoder) { fatalError() }

  public override func hitTest(_ point: NSPoint) -> NSView? { nil }

  public func apply(_ palette: Palette) {
    self.palette = palette
    restyle()
  }

  private func restyle() {
    guard let p = palette else { return }
    let nameColor = p.headerTextSecondary, mutedColor = p.headerTextMuted
    // one line whatever its length: a name too long for the strip loses its middle
    let oneLine = NSMutableParagraphStyle()
    oneLine.lineBreakMode = .byTruncatingMiddle
    title.attributedStringValue = NSAttributedString(string: name, attributes: [
      .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: nameColor, .paragraphStyle: oneLine,
    ])
    edited.attributedStringValue = NSAttributedString(string: "●", attributes: [
      .font: NSFont.systemFont(ofSize: 8, weight: .regular), .foregroundColor: mutedColor,
    ])
  }
}
