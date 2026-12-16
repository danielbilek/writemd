/* the Swift engine in a text view: VimDriver as the view calls an engine, VimHost as the engine calls the view, each
   the same primitive the JavaScript engine is lent (VimTextView's makeHost) */
import AppKit

final class SwiftVimDriver: VimDriver, VimHost {
  unowned let view: VimTextView
  private(set) var editor: Editor!

  init(view: VimTextView, options: [String: Any]) {
    self.view = view
    var opts: [String: OptionValue] = [:]
    for (k, v) in options {
      if let b = v as? Bool { opts[k] = .bool(b) }
      else if let n = v as? NSNumber { opts[k] = .number(n.doubleValue) }
      else if let s = v as? String { opts[k] = .string(s) }
    }
    _ = SwiftVimDriver.clipboard
    editor = Editor.make(host: self, options: opts)
  }

  private static let clipboard: Void = {
    VimClipboard.write = { text in
      VimTextView.pasteboard.clearContents()
      VimTextView.pasteboard.setString(text, forType: .string)
    }
    VimClipboard.read = { VimTextView.pasteboard.string(forType: .string) ?? "" }
  }()

  // MARK: the view calls the engine

  static func keyEvent(_ e: [String: Any]) -> KeyEvent {
    KeyEvent(key: e["key"] as? String ?? "", code: e["code"] as? String ?? "", ctrlKey: e["ctrlKey"] as? Bool ?? false,
             altKey: e["altKey"] as? Bool ?? false, metaKey: e["metaKey"] as? Bool ?? false, shiftKey: e["shiftKey"] as? Bool ?? false)
  }
  func handleKey(_ event: [String: Any]) -> Bool { editor.handleKey(SwiftVimDriver.keyEvent(event)) }
  func promptKey(_ type: String, _ event: [String: Any], _ value: String) -> Bool {
    editor.promptKey(type, SwiftVimDriver.keyEvent(event), value)
  }
  func applyChange(_ from: Int, _ removed: Int, _ text: String, _ origin: String) {
    editor.applyChange(from, removed, text, origin.isEmpty ? nil : origin)
  }
  func commit(_ text: String) { editor.commit(text) }
  func nativeSelection(_ flat: [Int]) { editor.nativeSelection(flat) }
  func flush() { editor.flush() }
  func setCursor(_ line: Int, _ ch: Int) { editor.setCursor(line, ch) }
  var cursor: (line: Int, ch: Int) { let p = editor.getCursor(); return (p.line, p.ch) }
  var engineEditor: AnyObject { editor }
  var uncaughtError: String? { nil }
  func clearError() {}
  var followsVim: Bool { true }
  func ex(_ command: String) { Vim.shared.handleEx(editor, command) }

  // Write.md: an editor's typing, recorded for `.` and macros as typed (Vim.recordTyped)
  enum Typed { case pair(String), stepOver, partnerRemoved }
  func recordTyped(_ typed: Typed) {
    switch typed {
    case .pair(let pair):
      Vim.shared.recordTyped([.textAt(pair, (pair as NSString).length - 1)], replacingNextChange: true)
    case .stepOver:
      // nothing put in, the cursor moved on by one
      Vim.shared.recordTyped([.textAt("", -1)], replacingNextChange: false)
    case .partnerRemoved:
      let delete = KeyEvent(key: "Delete", code: "Delete", ctrlKey: false, altKey: false, metaKey: false, shiftKey: false)
      Vim.shared.recordTyped([.key(InsertModeKey("Delete", delete))], replacingNextChange: false)
    }
  }
  func endTypedKey() { Vim.shared.endTypedKey() }

  // MARK: the engine calls the view

  func text() -> String { view.string }
  func replace(_ from: Int, _ to: Int, _ text: String) { view.engineReplace(from, to, text) }
  func setSelections(_ flat: [Int], _ primary: Int) { view.engineSelect(flat, primary) }
  func coords(_ offset: Int) -> (left: Double, top: Double, bottom: Double) {
    let r = view.caretRect(offset)
    return (Double(r.minX), Double(r.minY), Double(r.maxY))
  }
  func offsetAt(_ x: Double, _ y: Double) -> Int { view.offset(at: NSPoint(x: x, y: y)) }
  func defaultLineHeight() -> Double { Double(view.textLineHeight) }
  func scrollInfo() -> [Double] { view.scrollInfo() }
  func scrollTo(_ x: Double?, _ y: Double?) { view.engineScroll(x ?? .nan, y ?? .nan) }
  func scrollToOffset(_ offset: Int, _ margin: Double) {
    view.engine { view.reveal(range: NSRange(location: offset, length: 0), margin: CGFloat(margin)) }
  }
  func undoChange() { view.engine { view.vimUndo.undo() } }
  func redoChange() { view.engine { view.vimUndo.redo() } }
  func highlight(_ flat: [Int]) { view.highlightMatches(flat) }
  func openPrompt(prefix: String, value: String, description: String) {
    view.chrome?.vimOpenPrompt(prefix: prefix, value: value, description: description)
  }
  func setPromptValue(_ value: String) { view.chrome?.vimSetPromptValue(value) }
  func closePrompt() { view.chrome?.vimClosePrompt() }
  func message(_ text: String, _ duration: Double) { view.chrome?.vimMessage(text, duration: duration) }
  func status(mode: String, keys: String, cursor: Int, style: String) {
    view.engineStatus(mode: mode, keys: keys, cursor: cursor, style: style)
  }
  func setSize(_ width: Double?, _ height: Double?) { view.engineSetSize(width ?? .nan, height ?? .nan) }
  func save() { view.chrome?.vimSave() }
  func focus() { view.engineFocus() }
}
