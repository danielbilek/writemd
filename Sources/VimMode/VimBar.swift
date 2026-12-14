/* the line at the window's foot. The command line's keys go to the engine's prompt as a browser's input sends them:
   Return, Esc and the arrows as keydown, the typing as keyup, which the incremental search follows */
import AppKit

/// vim's mode, its pending keys, its messages and its : and / prompt, as a line to put under the text.
public final class VimBar: NSView, VimChrome, NSTextFieldDelegate {
  weak var textView: VimTextView?
  /// `:w`.
  public var onSave: (() -> Void)?
  /// A line along the bar's top edge.
  public var drawsSeparator = true { didSet { needsDisplay = true } }
  /// The mode's colour in insert and replace mode; nil keeps the label's colour.
  public var insertColor: NSColor? { didSet { colorMode() } }

  /// The bar of `textView`, which then shows its mode, messages and prompts here.
  public convenience init(for textView: VimTextView) {
    self.init(frame: .zero)
    self.textView = textView
    textView.chrome = self
  }

  private let modeLabel = VimBar.label()
  private let keysLabel = VimBar.label()
  private let messageLabel = VimBar.label()
  private let prefixLabel = VimBar.label()
  private let noteLabel = VimBar.label()
  let field = NSTextField()
  private var messageTimer: Timer?
  public private(set) var isPromptOpen = false
  /// For the self-test.
  private(set) var lastMessage = ""
  /// For a footer drawn elsewhere, read when `onChange` is called.
  public private(set) var keys = "", message = "", prefix = "", note = ""
  private(set) var noteColor: NSColor = .secondaryLabelColor
  /// Write.md: public, for an app that shows the bar only while it has something to show.
  public var onChange: (() -> Void)?

  // Write.md: the bar in the colours of the profile, not the system's, which are for the system's own backgrounds.
  private var textColor = NSColor.labelColor, secondaryColor = NSColor.secondaryLabelColor, separatorColor = NSColor.separatorColor
  public func useColors(text: NSColor, secondary: NSColor, separator: NSColor) {
    let hadDefaultNote = noteColor == secondaryColor
    textColor = text; secondaryColor = secondary; separatorColor = separator
    for label in [messageLabel, prefixLabel] { label.textColor = text }
    field.textColor = text
    keysLabel.textColor = secondary
    if hadDefaultNote { noteColor = secondary; noteLabel.textColor = secondary }
    colorMode()
    needsDisplay = true
  }

  public override init(frame: NSRect) {
    super.init(frame: frame)
    let cell = PromptCell(textCell: "")
    cell.bar = self
    field.cell = cell
    field.isEditable = true
    field.isSelectable = true
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    for label in [modeLabel, keysLabel, messageLabel, prefixLabel, noteLabel] { label.font = font }
    noteLabel.isHidden = true
    noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    modeLabel.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
    keysLabel.textColor = .secondaryLabelColor
    messageLabel.maximumNumberOfLines = 0
    messageLabel.lineBreakMode = .byWordWrapping
    messageLabel.isHidden = true
    field.font = font
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.delegate = self
    field.cell?.isScrollable = true
    field.isHidden = true
    prefixLabel.isHidden = true
    keysLabel.setContentHuggingPriority(.required, for: .horizontal)
    modeLabel.setContentHuggingPriority(.required, for: .horizontal)
    prefixLabel.setContentHuggingPriority(.required, for: .horizontal)
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let row = NSStackView(views: [modeLabel, noteLabel, prefixLabel, field, spacer, keysLabel])
    row.orientation = .horizontal
    row.spacing = 0
    row.setCustomSpacing(12, after: modeLabel)
    row.setCustomSpacing(12, after: noteLabel)
    let column = NSStackView(views: [messageLabel, row])
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 4
    column.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
    column.translatesAutoresizingMaskIntoConstraints = false
    addSubview(column)
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
      column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
      row.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -20),
      row.heightAnchor.constraint(equalToConstant: 18),
    ])
  }

  public required init?(coder: NSCoder) { fatalError("VimBar is made in code") }

  private static func label() -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.lineBreakMode = .byTruncatingTail
    return label
  }

  /// The bar's font, and the bold one its mode is shown in.
  public func useFont(_ font: NSFont, bold: NSFont) {
    for label in [keysLabel, messageLabel, prefixLabel, noteLabel] { label.font = font }
    field.font = font
    modeLabel.font = bold
  }

  func setNote(_ text: String, color: NSColor = .secondaryLabelColor) {
    noteLabel.stringValue = text
    noteLabel.textColor = color
    noteLabel.isHidden = text.isEmpty || isPromptOpen
    note = text; noteColor = color; onChange?()
  }

  private func colorMode() {
    let typing = mode == "insert" || mode == "replace"
    modeLabel.textColor = typing ? (insertColor ?? textColor) : textColor
  }
  private(set) var mode = ""

  public override func draw(_ dirtyRect: NSRect) {
    guard drawsSeparator else { return }
    separatorColor.setFill()
    NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
  }
  public override var isFlipped: Bool { true }

  // MARK: VimChrome

  func vimStatus(mode: String, keys: String) {
    self.mode = mode
    modeLabel.stringValue = mode.isEmpty ? "" : "-- \(mode.uppercased()) --"
    keysLabel.stringValue = keys
    colorMode()
    self.keys = keys; onChange?()
  }

  func vimMessage(_ text: String, duration: Double) {
    messageTimer?.invalidate()
    messageTimer = nil
    if !text.isEmpty { lastMessage = text }
    messageLabel.stringValue = text
    messageLabel.isHidden = text.isEmpty
    message = text; onChange?()
    if duration > 0 {
      messageTimer = Timer.scheduledTimer(withTimeInterval: duration / 1000, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.messageLabel.stringValue = ""
          self?.messageLabel.isHidden = true
          self?.message = ""; self?.onChange?()
        }
      }
    }
  }

  func vimOpenPrompt(prefix: String, value: String, description: String) {
    isPromptOpen = true
    prefixLabel.stringValue = prefix
    field.stringValue = value
    field.placeholderString = description
    modeLabel.isHidden = true
    noteLabel.isHidden = true
    prefixLabel.isHidden = false
    field.isHidden = false
    self.prefix = prefix; onChange?()
    window?.makeFirstResponder(field)
    field.currentEditor()?.selectedRange = NSRange(location: (value as NSString).length, length: 0)
  }

  func vimSetPromptValue(_ value: String) {
    field.stringValue = value
    field.currentEditor()?.selectedRange = NSRange(location: (value as NSString).length, length: 0)
  }

  func vimClosePrompt() {
    isPromptOpen = false
    field.stringValue = ""
    field.isHidden = true
    prefixLabel.isHidden = true
    modeLabel.isHidden = false
    noteLabel.isHidden = noteLabel.stringValue.isEmpty
    onChange?()
    if let textView, let window, window.firstResponder !== textView { window.makeFirstResponder(textView) }
  }

  func vimSave() { onSave?() }

  // MARK: the command line's keys

  /// Gives vim every key's keydown before typing it, as a browser's input does, so that a prompt which takes keys
  /// itself (:s///c's y/n/a/q) can.
  lazy var fieldEditor: PromptEditor = {
    let editor = PromptEditor()
    editor.isFieldEditor = true
    editor.bar = self
    return editor
  }()
  fileprivate var typedKey: String?

  /// True when done with, its keyup sent at once, as a browser sends keyup for a stopped key too (the search's history
  /// moves on keyup); else the field types it and keyup follows from controlTextDidChange.
  fileprivate func keyDown(_ event: NSEvent) -> Bool {
    let e = VimTextView.keyboardEvent(event), key = e["key"] as? String ?? ""
    let stopped = textView?.promptKey("keydown", event: e, value: field.stringValue) ?? false
    if stopped || ["Enter", "Escape", "ArrowUp", "ArrowDown"].contains(key) {
      if isPromptOpen { _ = textView?.promptKey("keyup", event: e, value: field.stringValue) }
      return true
    }
    typedKey = key
    return false
  }

  /// For a field editor other than PromptEditor.
  public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)): send("Enter")
    case #selector(NSResponder.cancelOperation(_:)): send("Escape")
    case #selector(NSResponder.moveUp(_:)): send("ArrowUp")
    case #selector(NSResponder.moveDown(_:)): send("ArrowDown")
    case #selector(NSResponder.deleteBackward(_:)) where field.stringValue.isEmpty: send("Backspace")
    default: return false
    }
    return true
  }

  /// The keys gone elsewhere (a click in the text) while the prompt is open: it is left as Esc leaves it, as Vim leaves
  /// its command line and CodeMirror's dialog closes on blur.
  public func controlTextDidEndEditing(_ notification: Notification) {
    if isPromptOpen { send("Escape") }
  }

  public func controlTextDidChange(_ notification: Notification) {
    let value = field.stringValue
    let key = typedKey ?? value.last.map(String.init) ?? "Backspace"
    typedKey = nil
    _ = textView?.promptKey("keyup", event: ["key": key, "code": ""], value: value)
  }

  private func send(_ key: String) {
    _ = textView?.promptKey("keydown", event: ["key": key, "code": ""], value: field.stringValue)
    if isPromptOpen { _ = textView?.promptKey("keyup", event: ["key": key, "code": ""], value: field.stringValue) }
  }
}

/// So that the field has the bar's own field editor in any window, whatever the window's delegate.
final class PromptCell: NSTextFieldCell {
  weak var bar: VimBar?
  override func fieldEditor(for controlView: NSView) -> NSTextView? { bar?.fieldEditor ?? super.fieldEditor(for: controlView) }
}

final class PromptEditor: NSTextView {
  weak var bar: VimBar?

  override func keyDown(with event: NSEvent) {
    guard let bar, bar.isPromptOpen, !event.modifierFlags.contains(.command), !hasMarkedText() else {
      super.keyDown(with: event)
      return
    }
    if !bar.keyDown(event) { super.keyDown(with: event) }
  }
}
