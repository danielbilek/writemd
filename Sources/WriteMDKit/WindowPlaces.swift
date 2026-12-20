/* Where a window was and what it showed, so that it can be put back: the windows open when the app quit come back at
   the next launch (kept under "openWindows" in the settings file), and a file window closed can be opened again with
   File > Reopen Closed File. An untitled text is named by its draft (Drafts.swift), which holds its words. Windows that
   were tabs together say so beside the rest, so that they come back as tabs; a list kept before has no such keys, and
   each of its windows comes back on its own. */
import AppKit

struct WindowPlace: Equatable {
  /// The file shown; nil for an untitled text.
  var path: String?
  /// The untitled text's draft, by its id; nil for a file.
  var draft: String?
  var frame: NSRect
  /// The caret, or what was selected.
  var selection: NSRange
  /// The first character of the line at the top of the window, where it was scrolled to.
  var top: Int
  /// The window was a tab, with others: of which group, in the list it is kept in, where among its tabs, and whether
  /// it was the tab selected. Nil for a window of its own, and in lists kept before there were tabs.
  var tab: Tab?
  /// The folder opened in the window with File > Open Folder…, by its whole path; nil while its Files view shows the
  /// folder of the document in it.
  var folder: String?

  struct Tab: Equatable {
    var group: Int
    var index: Int
    var selected: Bool
  }

  init(path: String?, draft: String?, frame: NSRect, selection: NSRange, top: Int, tab: Tab? = nil, folder: String? = nil) {
    self.path = path; self.draft = draft; self.frame = frame; self.selection = selection; self.top = top; self.tab = tab; self.folder = folder
  }

  init?(json value: Any?) {
    guard let source = value as? [String: Any] else { return nil }
    path = source["path"] as? String
    draft = source["draft"] as? String
    guard (path == nil) != (draft == nil) else { return nil }
    func number(_ key: String) -> Double? { (source[key] as? NSNumber)?.doubleValue }
    guard let x = number("x"), let y = number("y"), let width = number("width"), let height = number("height"),
          width > 0, height > 0, [x, y, width, height].allSatisfy(\.isFinite) else { return nil }
    frame = NSRect(x: x, y: y, width: width, height: height)
    selection = NSRange(location: max(0, Int(number("selectionStart") ?? 0)), length: max(0, Int(number("selectionLength") ?? 0)))
    top = max(0, Int(number("top") ?? 0))
    // a group and a place among its tabs that a list could hold: a number past them is not one the app wrote
    let index = number("tabIndex") ?? 0
    if let group = number("tabGroup"), (0..<10_000).contains(group), (0..<10_000).contains(index) {
      tab = Tab(group: Int(group), index: Int(index), selected: source["tabSelected"] as? Bool ?? false)
    }
    folder = source["folder"] as? String
  }

  var json: [String: Any] {
    var json: [String: Any] = [
      "x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height,
      "selectionStart": selection.location, "selectionLength": selection.length, "top": top,
    ]
    if let path { json["path"] = path }
    if let draft { json["draft"] = draft }
    if let folder { json["folder"] = folder }
    if let tab {
      json["tabGroup"] = tab.group
      json["tabIndex"] = tab.index
      json["tabSelected"] = tab.selected
    }
    return json
  }
}
