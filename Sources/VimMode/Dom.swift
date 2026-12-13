/* the little of a browser the engine builds with: vim.js makes its prompts and messages as DOM elements, which the
   editor reads back for their words, as adapter.js does; nothing is drawn from them */
import Foundation

class Node {
  init() {}
  weak var parentNode: Elt?
  var textContent: String { get { "" } set {} }
  func remove() { parentNode?.removeChild(self) }
}

final class TextNode: Node {
  var data: String
  init(_ data: String) { self.data = data }
  override var textContent: String { get { data } set { data = newValue } }
}

final class Elt: Node {
  let tagName: String
  var childNodes: [Node] = []
  var attributes: [String: String] = [:]
  var style: [String: String] = [:]
  var className = ""
  var value = ""
  var selectionStart = 0, selectionEnd = 0
  /// Kept and never called: nothing is clicked here.
  var handlers: [String: (Elt) -> Void] = [:]
  var listeners: [String: [Listener]] = [:]
  func on(_ type: String, _ l: Listener) { addListener(&listeners, type, l) }
  func off(_ type: String, _ l: Listener) { removeListener(&listeners, type, l) }
  func signal(_ type: String, _ args: Any?...) { listeners[type]?.forEach { $0.fn(args) } }

  init(_ tagName: String) { self.tagName = tagName.uppercased() }

  var children: [Elt] { childNodes.compactMap { $0 as? Elt } }
  override var textContent: String {
    get { childNodes.map(\.textContent).joined() }
    set {
      childNodes.forEach { $0.parentNode = nil }
      childNodes = []
      if !newValue.isEmpty { appendChild(TextNode(newValue)) }
    }
  }
  var innerText: String { get { textContent } set { textContent = newValue } }

  @discardableResult
  func appendChild(_ n: Node) -> Node {
    n.parentNode?.removeChild(n)
    n.parentNode = self
    childNodes.append(n)
    return n
  }
  @discardableResult
  func removeChild(_ n: Node) -> Node {
    if let i = childNodes.firstIndex(where: { $0 === n }) { childNodes.remove(at: i); n.parentNode = nil }
    return n
  }
  func setAttribute(_ k: String, _ v: String) { if k == "class" { className = v } else { attributes[k] = v } }
  func getAttribute(_ k: String) -> String? { k == "class" ? className : attributes[k] }
  func contains(_ n: Node?) -> Bool {
    var x = n
    while let y = x { if y === self { return true }; x = y.parentNode }
    return false
  }
  func getElementsByTagName(_ tag: String) -> [Elt] {
    let want = tag.uppercased()
    var found: [Elt] = []
    func walk(_ e: Elt) { for c in e.children { if c.tagName == want { found.append(c) }; walk(c) } }
    walk(self)
    return found
  }
  /// A tag name, or .class.
  func querySelector(_ sel: String) -> Elt? {
    let byClass = sel.hasPrefix("."), name = byClass ? String(sel.dropFirst()) : sel.uppercased()
    func walk(_ e: Elt) -> Elt? {
      for c in e.children {
        if byClass ? (" " + c.className + " ").contains(" " + name + " ") : c.tagName == name { return c }
        if let f = walk(c) { return f }
      }
      return nil
    }
    return walk(self)
  }
}

/// attrs: "class", a "$" key a style, any other an attribute.
enum DomPart {
  case none
  case text(String)
  case node(Node)
  case attrs([String: String])
  case handler(String, (Elt) -> Void)
}

/// As vim.js's dom().
@discardableResult
func dom(_ n: Elt, _ parts: DomPart...) -> Elt { domParts(n, parts) }
@discardableResult
func dom(_ tag: String, _ parts: DomPart...) -> Elt { domParts(Elt(tag), parts) }
func domParts(_ n: Elt, _ parts: [DomPart]) -> Elt {
  for a in parts {
    switch a {
    case .none: break
    case .text(let t): if !t.isEmpty { n.appendChild(TextNode(t)) }
    case .node(let c): n.appendChild(c)
    case .attrs(let attrs):
      for (k, v) in attrs {
        if k.hasPrefix("$") { n.style[String(k.dropFirst())] = v } else { n.setAttribute(k, v) }
      }
    case .handler(let k, let f): n.handlers[k] = f
    }
  }
  return n
}

/// The KeyboardEvent the engine reads; keyCode (13 Enter, 27 Escape) and target are where a prompt's handlers look.
final class KeyEvent {
  var key: String
  var code: String
  var ctrlKey: Bool, altKey: Bool, metaKey: Bool, shiftKey: Bool
  var keyCode = 0
  var target: Elt?
  var defaultPrevented = false
  var propagationStopped = false
  init(key: String, code: String = "", ctrlKey: Bool = false, altKey: Bool = false, metaKey: Bool = false, shiftKey: Bool = false) {
    self.key = key; self.code = code
    self.ctrlKey = ctrlKey; self.altKey = altKey; self.metaKey = metaKey; self.shiftKey = shiftKey
  }
  func preventDefault() { defaultPrevented = true }
  func stopPropagation() { propagationStopped = true }
}

/// One object, so that off can take it off again, as JavaScript takes off the very function it put on.
final class Listener {
  let fn: ([Any?]) -> Void
  init(_ fn: @escaping ([Any?]) -> Void) { self.fn = fn }
  func call(_ args: Any?...) { fn(args) }
}

/// CodeMirror.on and off.
func addListener(_ map: inout [String: [Listener]], _ type: String, _ l: Listener) { map[type, default: []].append(l) }
func removeListener(_ map: inout [String: [Listener]], _ type: String, _ l: Listener) {
  if let i = map[type]?.firstIndex(where: { $0 === l }) { map[type]!.remove(at: i) }
}
