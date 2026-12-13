/* searching, its queries, prompts and highlight, vim.js 5060–5602 */
import Foundation

extension Vim {
  func setUpSearch() {
    defineOption("pcre", .bool(true), "boolean")
  }
  func getSearchState(_ cm: Editor) -> SearchState {
    let vim = cm.state.vim!
    if let s = vim.searchState_ { return s }
    let s = SearchState(self)
    vim.searchState_ = s
    return s
  }
  func splitBySlash(_ argString: String) -> [String] {
    return splitBySeparator(argString, "/")
  }

  func findUnescapedSlashes(_ argString: String) -> [Int] {
    return findUnescapedSeparators(argString, "/")
  }

  /// [] stands for vim.js's undefined too, which every caller reads alike.
  func splitBySeparator(_ argString: String, _ separator: String) -> [String] {
    let slashes = findUnescapedSeparators(argString, separator)
    if slashes.isEmpty { return [] }
    var tokens: [String] = []
    if slashes[0] != 0 { return [] }
    for i in 0..<slashes.count {
      tokens.append(argString.substring(slashes[i] + 1, i + 1 < slashes.count ? slashes[i + 1] : nil))
    }
    return tokens
  }

  func findUnescapedSeparators(_ str: String, _ separator: String) -> [Int] {
    let separator = separator.isEmpty ? "/" : separator
    var escapeNextChar = false
    var slashes: [Int] = []
    for i in 0..<str.length {
      let c = str.charAt(i)
      if !escapeNextChar && c == separator {
        slashes.append(i)
      }
      escapeNextChar = !escapeNextChar && (c == "\\")
    }
    return slashes
  }

  /// vim's regular expression syntax to JavaScript's.
  func translateRegex(_ str: String) -> String {
    let modes: [String: String] = [
      "V": "|(){+?*.[$^", // verynomagic
      "M": "|(){+?*.[", // nomagic
      "m": "|(){+?", // magic
      "v": "<>", // verymagic
    ]
    let escapes: [String: String] = [
      ">": #"(?<=[\w])(?=[^\w]|$)"#,
      "<": #"(?<=[^\w]|^)(?=[\w])"#,
    ]
    var specials = modes["m"]!
    var regex = str.replace(RegExp(lit: #"\\.|[\[|(){+*?.$^<>]"#, "g")) { m in
      let match = m[0]!
      if match.at(0) == "\\" {
        let nextChar = match.charAt(1)
        if nextChar == "}" || specials.indexOf(nextChar) != -1 {
          return nextChar
        }
        if let mode = modes[nextChar] {
          specials = mode
          return ""
        }
        if let e = escapes[nextChar] {
          return e
        }
        return match
      } else {
        if specials.indexOf(match) != -1 {
          return escapes[match] ?? "\\" + match
        }
        return match
      }
    }

    var i = regex.indexOf("\\zs")
    if i != -1 {
      regex = "(?<=" + regex.slice(0, i) + ")" + regex.slice(i + 3)
    }
    i = regex.indexOf("\\ze")
    if i != -1 {
      regex = regex.slice(0, i) + "(?=" + regex.slice(i + 3) + ")"
    }

    return regex
  }

  /// As translateRegex, with \0–\9 as $0–$9 and other rules for escaping $.
  func translateRegexReplace(_ str: String) -> String {
    let charUnescapes: [String: String] = ["\\n": "\n", "\\r": "\r", "\\t": "\t"]
    var escapeNextChar = false
    var out: [String] = []
    var i = -1
    while i < str.length {
      let c = str.charAt(i)
      let n = str.charAt(i + 1)
      if let u = charUnescapes[c + n] {
        out.append(u)
        i += 1
      } else if escapeNextChar {
        out.append(c)
        escapeNextChar = false
      } else {
        if c == "\\" {
          escapeNextChar = true
          if isNumber(n) || n == "$" {
            out.append("$")
          } else if n != "/" && n != "\\" {
            out.append("\\")
          }
        } else {
          if c == "$" {
            out.append("$")
          }
          out.append(c)
          if n == "/" {
            out.append("\\")
          }
        }
      }
      i += 1
    }
    return out.joined()
  }

  /// For pcre mode.
  func unescapeRegexReplace(_ str: String) -> String {
    let unescapes: [(String, String)] = [("\\/", "/"), ("\\\\", "\\"), ("\\n", "\n"), ("\\r", "\r"), ("\\t", "\t"), ("\\&", "&")]
    let stream = StringStream(str)
    var output: [String] = []
    while !stream.eol() {
      while let p = stream.peek(), !p.isEmpty, p != "\\" {
        output.append(stream.next() ?? "")
      }
      var matched = false
      for (matcher, replacement) in unescapes {
        if stream.match(matcher, true) {
          matched = true
          output.append(replacement)
          break
        }
      }
      if !matched {
        output.append(stream.next() ?? "")
      }
    }
    return output.joined()
  }

  /// nil for a blank query, or for one that does not parse, where vim.js throws.
  func parseQuery(_ query: String, _ ignoreCase: Bool, _ smartCase: Bool) -> RegExp? {
    return try? parseQueryOrThrow(query, ignoreCase, smartCase)
  }
  func parseQueryOrThrow(_ query: String, _ ignoreCase: Bool, _ smartCase: Bool) throws -> RegExp? {
    var ignoreCase = ignoreCase
    let lastSearchRegister = vimGlobalState.registerController.getRegister("/")
    lastSearchRegister.setText(query)
    let slashes = findUnescapedSlashes(query)
    var regexPart: String
    var forceIgnoreCase = false
    if slashes.isEmpty {
      regexPart = query
    } else {
      regexPart = query.substring(0, slashes[0])
      let flagsPart = query.substring(slashes[0])
      forceIgnoreCase = flagsPart.indexOf("i") != -1
    }
    if regexPart.isEmpty {
      return nil
    }
    if getOption("pcre")?.truthy != true {
      regexPart = translateRegex(regexPart)
    }
    if smartCase {
      ignoreCase = RegExp(lit: "^[^A-Z]*$").test(regexPart)
    }
    let regexp = try RegExp(regexPart, (ignoreCase || forceIgnoreCase) ? "im" : "m")
    return regexp
  }

  func showConfirm(_ cm: Editor, _ template: DomPart, _ long: Bool? = nil, _ duration: Double? = nil) {
    var pre = dom("div", .attrs(["$color": "red", "$whiteSpace": "pre", "class": "cm-vim-message"]), template)
    if long == true {
      pre = dom("div", .attrs([:]), .node(pre), .node(dom("div", .attrs([:]), .text("Press ENTER or type command to continue"))))
      if let close = cm.state.closeVimNotification {
        close()
      }
      cm.state.closeVimNotification = cm.openNotification(pre, bottom: true, duration: 0)
    } else {
      _ = cm.openNotification(pre, bottom: true, duration: (duration ?? 0) != 0 ? duration! : 15000)
    }
  }
  func makePrompt(_ prefix: DomPart, _ desc: DomPart? = nil) -> Elt {
    var descPart = DomPart.none
    switch desc {
    case nil, .none?: break
    case .text(let t)? where t.isEmpty: break
    case let d?: descPart = .node(dom("span", .attrs(["$color": "#888"]), d))
    }
    return dom("div", .attrs(["$display": "flex", "$flex": "1"]),
               .node(dom("span", .attrs(["$fontFamily": "monospace", "$whiteSpace": "pre", "$flex": "1", "$display": "flex"]),
                         prefix,
                         .node(dom("input", .attrs(["type": "text", "autocorrect": "off",
                                                    "autocapitalize": "off", "spellcheck": "false", "$flex": "1"]))))),
               descPart)
  }
  func showPrompt(_ cm: Editor, _ options: PromptOptions) {
    if !keyToKeyStack.isEmpty {
      if options.value == nil || options.value!.isEmpty { options.value = "" }
      virtualPrompt = options
      return
    }
    let template = makePrompt(options.prefix, options.desc)
    _ = cm.openDialog(template, options.onClose, DialogOptions(
      onKeyDown: options.onKeyDown, onKeyUp: options.onKeyUp,
      bottom: true, selectValueOnOpen: false, value: options.value))
  }

  func regexEqual(_ r1: RegExp?, _ r2: RegExp?) -> Bool {
    if let r1, let r2 {
      return r1.flags == r2.flags && searchRegexSource(r1) == searchRegexSource(r2)
    }
    return false
  }
  @discardableResult
  func updateSearchQuery(_ cm: Editor, _ rawQuery: String, _ ignoreCase: Bool? = nil, _ smartCase: Bool? = nil) -> RegExp? {
    return try? updateSearchQueryOrThrow(cm, rawQuery, ignoreCase, smartCase)
  }
  @discardableResult
  func updateSearchQueryOrThrow(_ cm: Editor, _ rawQuery: String, _ ignoreCase: Bool? = nil, _ smartCase: Bool? = nil) throws -> RegExp? {
    if rawQuery.isEmpty {
      return nil
    }
    let state = getSearchState(cm)
    guard let query = try parseQueryOrThrow(rawQuery, ignoreCase == true, smartCase == true) else {
      return nil
    }
    highlightSearchMatches(cm, query)
    if regexEqual(query, state.getQuery()) {
      return query
    }
    state.setQuery(query)
    return query
  }
  func searchOverlay(_ query: RegExp) -> SearchOverlay {
    return SearchOverlay(query)
  }
  func highlightSearchMatches(_ cm: Editor, _ query: RegExp) {
    clearTimeout(highlightTimeout)
    let searchState = getSearchState(cm)
    searchState.highlightTimeout = highlightTimeout
    highlightTimeout = setTimeout(50) {
      if cm.state.vim == nil { return }
      let searchState = self.getSearchState(cm)
      searchState.highlightTimeout = nil
      var overlay = searchState.getOverlay()
      if overlay == nil || query !== overlay!.query {
        if let overlay {
          cm.removeOverlay(overlay)
        }
        overlay = self.searchOverlay(query)
        cm.addOverlay(overlay!)
        searchState.setOverlay(overlay)
      }
    }
  }
  /// `step(i)` for i in 0..<count; false from a step stops it all. A search wraps round the text, so its steps come back
  /// to where the first left `at()`: the whole turns of that cycle are skipped, which lands where taking them would, where
  /// vim.js and Vim take each one (a count of 2^53 never ends).
  func searchSteps(_ count: Int, _ at: () -> (Pos, Pos)?, _ step: (Int) -> Bool) -> Bool {
    var first: (Pos, Pos)?
    var i = 0
    while i < count {
      if !step(i) { return false }
      if let now = at() {
        if i == 0 { first = now }
        else if let first, cursorEqual(first.0, now.0), cursorEqual(first.1, now.1) { i = count - 1 - (count - 1 - i) % i }
      }
      i += 1
    }
    return true
  }
  func findNext(_ cm: Editor, _ prev: Bool, _ query: RegExp, _ repeat: Int? = nil) -> Pos? {
    return cm.operation { () -> Pos? in
      let `repeat` = `repeat` ?? 1
      let pos = cm.getCursor()
      var cursor = cm.getSearchCursor(query, pos)
      let done = searchSteps(max(0, `repeat`), { cursor.from().flatMap { f in cursor.to().map { (f, $0) } } }) { i in
        var found = cursor.find(prev)
        if i == 0 && found != nil && cursorEqual(cursor.from()!, pos) {
          let lastEndPos = prev ? cursor.from()! : cursor.to()!
          found = cursor.find(prev)
          if let f = found, (f[0] ?? "").isEmpty, cursorEqual(cursor.from()!, lastEndPos) {
            if cm.getLine(lastEndPos.line).length == lastEndPos.ch {
              found = cursor.find(prev)
            }
          }
        }
        if found == nil {
          cursor = prev ? cm.getSearchCursor(query, line: cm.lastLine()) : cm.getSearchCursor(query, Pos(cm.firstLine(), 0))
          if cursor.find(prev) == nil {
            return false
          }
        }
        return true
      }
      return done ? cursor.from() : nil
    }
  }
  /// As findNext, but from the match before, so that a match under the cursor is kept, and a range.
  func findNextFromAndToInclusive(_ cm: Editor, _ prev: Bool, _ query: RegExp, _ repeat: Int?, _ vim: VimState) -> (Pos, Pos)? {
    return cm.operation { () -> (Pos, Pos)? in
      let `repeat` = `repeat` ?? 1
      let pos = cm.getCursor()
      var cursor = cm.getSearchCursor(query, pos)

      var found = cursor.find(!prev)

      if !vim.visualMode && found != nil && cursorEqual(cursor.from()!, pos) {
        cursor.find(!prev)
      }

      let done = searchSteps(max(0, `repeat`), { cursor.from().flatMap { f in cursor.to().map { (f, $0) } } }) { _ in
        found = cursor.find(prev)
        if found == nil {
          cursor = prev ? cm.getSearchCursor(query, line: cm.lastLine()) : cm.getSearchCursor(query, Pos(cm.firstLine(), 0))
          if cursor.find(prev) == nil {
            return false
          }
        }
        return true
      }
      guard done, let from = cursor.from(), let to = cursor.to() else { return nil }
      return (from, to)
    }
  }
  func clearSearchHighlight(_ cm: Editor) {
    let state = getSearchState(cm)
    if let t = state.highlightTimeout, t != 0 {
      clearTimeout(t)
      state.highlightTimeout = nil
    }
    cm.removeOverlay(getSearchState(cm).getOverlay())
    state.setOverlay(nil)
  }
  /// Inclusive.
  func isInRange(_ pos: Int, _ start: Int, _ end: Int?) -> Bool {
    if let end {
      return pos >= start && pos <= end
    } else {
      return pos == start
    }
  }
  func isInRange(_ pos: Int, _ start: [Int]) -> Bool {
    return start.contains(pos)
  }
  func getUserVisibleLines(_ cm: Editor) -> (top: Int, bottom: Int) {
    let scrollInfo = cm.getScrollInfo()
    let occludeToleranceTop = 6.0
    let occludeToleranceBottom = 10.0
    let from = cm.coordsChar(left: 0, top: occludeToleranceTop + scrollInfo.top, "local")
    let bottomY = scrollInfo.clientHeight - occludeToleranceBottom + scrollInfo.top
    let to = cm.coordsChar(left: 0, top: bottomY, "local")
    return (top: from.line, bottom: to.line)
  }

  func getMarkPos(_ cm: Editor, _ vim: VimState, _ markName: String) -> Pos? {
    if markName == "'" || markName == "`" {
      return vimGlobalState.jumpList.find(cm, -1) ?? Pos(0, 0)
    } else if markName == "." {
      return getLastEditPos(cm)
    }

    let mark = vim.marks[markName]
    return mark?.find()
  }

  func getLastEditPos(_ cm: Editor) -> Pos? {
    return cm.getLastEditEnd()
  }

  /// RegExp.prototype.source, as JavaScript gives it.
  func searchRegexSource(_ r: RegExp) -> String {
    let src = Array(r.source.utf16)
    if src.isEmpty { return "(?:)" }
    var out: [UInt16] = []
    var inClass = false
    var i = 0
    while i < src.count {
      let c = src[i]
      if c == 0x5C {   // \
        if i + 1 < src.count, [0x0A, 0x0D, 0x2028, 0x2029].contains(src[i + 1]) {
          i += 1
          continue
        }
        out.append(c)
        if i + 1 < src.count { out.append(src[i + 1]) }
        i += 2
        continue
      }
      switch c {
      case 0x2F where !inClass: out += Array("\\/".utf16)
      case 0x5B: inClass = true; out.append(c)
      case 0x5D: inClass = false; out.append(c)
      case 0x0A: out += Array("\\n".utf16)
      case 0x0D: out += Array("\\r".utf16)
      case 0x2028: out += Array("\\u2028".utf16)
      case 0x2029: out += Array("\\u2029".utf16)
      default: out.append(c)
      }
      i += 1
    }
    return String(utf16CodeUnits: out, count: out.count)
  }
  func searchRegexString(_ r: RegExp) -> String {
    return "/" + searchRegexSource(r) + "/" + r.flags
  }
}
