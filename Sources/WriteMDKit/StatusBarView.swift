/* The line at the window's foot: whether the text is saved, its name, its length, and on the right what the
   corrections found and vim's mode. Nothing in it can be clicked, as in the Electron app. */
import AppKit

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

  private let dirty = NSTextField(labelWithString: "•")
  private let fileName = NSTextField(labelWithString: "")
  private let separator1 = NSTextField(labelWithString: "·")
  private let words = NSTextField(labelWithString: "")
  private let separator2 = NSTextField(labelWithString: "·")
  private let reading = NSTextField(labelWithString: "")
  private let corrections = NSTextField(labelWithString: "")
  private let badge = BadgeView()
  private var palette: Palette?

  public var isDirty = false {
    didSet {
      guard isDirty != oldValue else { return }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.15
        dirty.animator().alphaValue = isDirty ? 1 : 0
      }
    }
  }
  public var name = "" { didSet { fileName.stringValue = name; restyle() } }
  public var wordCount = 0 {
    didSet {
      words.stringValue = "\(wordCount) words"
      reading.stringValue = "\(max(1, Int((Double(wordCount) / 200).rounded(.up)))) min read"
      restyle()
    }
  }
  /// nil while corrections are off: nothing is shown.
  public var correctionsStatus: CorrectionsStatus? { didSet { showCorrections() } }
  /// nil while vim is off: no badge.
  public var vim: VimBadge? { didSet { showBadge() } }

  /// As the Electron app counted: pieces between white space, and none in a text that is only white space.
  public static func wordCount(of text: String) -> Int {
    var count = 0, inWord = false
    for unit in text.utf16 {
      let space = unit == 0x20 || (unit >= 0x09 && unit <= 0x0D) || unit == 0xA0 || unit == 0x1680
        || (unit >= 0x2000 && unit <= 0x200A) || unit == 0x2028 || unit == 0x2029 || unit == 0x202F || unit == 0x205F
        || unit == 0x3000 || unit == 0xFEFF
      if space { inWord = false } else if !inWord { inWord = true; count += 1 }
    }
    return count
  }

  public init() {
    super.init(frame: .zero)
    wantsLayer = true
    dirty.alphaValue = 0
    wordCount = 0
    let left = NSStackView(views: [fileName, separator1, words, separator2, reading])
    let right = NSStackView(views: [corrections, badge])
    for stack in [left, right] {
      stack.orientation = .horizontal
      stack.spacing = 8
      stack.alignment = .centerY
      stack.translatesAutoresizingMaskIntoConstraints = false
      addSubview(stack)
    }
    dirty.translatesAutoresizingMaskIntoConstraints = false
    addSubview(dirty)
    NSLayoutConstraint.activate([
      dirty.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      dirty.centerYAnchor.constraint(equalTo: centerYAnchor),
      // the dot's own width and its margin of 5
      left.leadingAnchor.constraint(equalTo: dirty.trailingAnchor, constant: 5),
      left.centerYAnchor.constraint(equalTo: centerYAnchor),
      right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      right.centerYAnchor.constraint(equalTo: centerYAnchor),
      left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8),
      heightAnchor.constraint(equalToConstant: Self.height),
    ])
    fileName.lineBreakMode = .byTruncatingMiddle
    fileName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    showCorrections()
    showBadge()
  }
  public required init?(coder: NSCoder) { fatalError() }

  /// Nothing here takes a click: it goes to what is under it.
  public override func hitTest(_ point: NSPoint) -> NSView? { nil }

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
    set(dirty, p.footerTextSecondary)
    set(fileName, p.footerTextSecondary, weight: .medium)
    set(separator1, p.footerTextMuted, alpha: 0.5)
    set(separator2, p.footerTextMuted, alpha: 0.5)
    set(words, p.footerTextSecondary)
    set(reading, p.footerTextSecondary)
    switch correctionsStatus {
    case .checking: set(corrections, p.accent)
    case .issues: set(corrections, p.warning)
    case .clean: set(corrections, p.success)
    case nil: break
    }
    switch vim {
    case .normal:
      set(badge.label, p.footerTextSecondary, weight: .semibold, kern: 0.8)
      badge.layer?.backgroundColor = p.vimNormalBg.cgColor
      badge.layer?.borderColor = p.borderStrong.cgColor
    case .insert:
      set(badge.label, p.info, weight: .semibold, kern: 0.8)
      badge.layer?.backgroundColor = p.vimInsertBg.cgColor
      badge.layer?.borderColor = p.vimInsertBorder.cgColor
    case .visual:
      set(badge.label, p.warning, weight: .semibold, kern: 0.8)
      badge.layer?.backgroundColor = p.vimVisualBg.cgColor
      badge.layer?.borderColor = p.vimVisualBorder.cgColor
    case nil: break
    }
    layer?.backgroundColor = p.theme.backgroundMode == .regions ? p.footerBg.cgColor : nil
  }

  private func showCorrections() {
    corrections.isHidden = correctionsStatus == nil
    switch correctionsStatus {
    case .checking: corrections.stringValue = "checking..."
    case .issues(let n): corrections.stringValue = "\(n) issues"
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
