/* the helpers of the key handler, the motions, the operators and the actions: vim.js 3571–5059 */
import Foundation

private final class FindSymbolState {
  var lineText: String
  var nextCh: String
  var lastCh: String?
  var index: Int
  var symb: String
  var reverseSymb: String?
  var forward: Bool?
  var depth: Int
  var curMoveThrough: Bool
  init(lineText: String, nextCh: String, lastCh: String?, index: Int, symb: String, reverseSymb: String?,
       forward: Bool?, depth: Int, curMoveThrough: Bool) {
    self.lineText = lineText; self.nextCh = nextCh; self.lastCh = lastCh; self.index = index; self.symb = symb
    self.reverseSymb = reverseSymb; self.forward = forward; self.depth = depth; self.curMoveThrough = curMoveThrough
  }
}

private struct FindSymbolMode {
  var isComplete: (FindSymbolState) -> Bool
  var initState: ((FindSymbolState) -> Void)?
}

private let symbolToMode: [String: String] = [
  "(": "bracket", ")": "bracket", "{": "bracket", "}": "bracket",
  "[": "section", "]": "section",
  "*": "comment", "/": "comment",
  "m": "method", "M": "method",
  "#": "preprocess"
]

private let findSymbolModes: [String: FindSymbolMode] = [
  "bracket": FindSymbolMode(isComplete: { state in
    if state.nextCh == state.symb {
      state.depth += 1
      if state.depth >= 1 { return true }
    } else if state.nextCh == state.reverseSymb {
      state.depth -= 1
    }
    return false
  }),
  "section": FindSymbolMode(isComplete: { state in
    state.index == 0 && state.nextCh == state.symb
  }, initState: { state in
    state.curMoveThrough = true
    state.symb = (state.forward == true ? "]" : "[") == state.symb ? "{" : "}"
  }),
  "comment": FindSymbolMode(isComplete: { state in
    let found = state.lastCh == "*" && state.nextCh == "/"
    state.lastCh = state.nextCh
    return found
  }),
  // TODO: vim's works only on levels 1 and 2; this one on any level.
  "method": FindSymbolMode(isComplete: { state in
    if state.nextCh == state.symb { return true }
    return false
  }, initState: { state in
    state.symb = (state.symb == "m" ? "{" : "}")
    state.reverseSymb = state.symb == "{" ? "}" : "{"
  }),
  "preprocess": FindSymbolMode(isComplete: { state in
    if state.nextCh == "#" {
      let token = state.lineText.match(RegExp(lit: #"^#(\w+)"#))?[1]
      if token == "endif" {
        if state.forward == true && state.depth == 0 {
          return true
        }
        state.depth += 1
      } else if token == "if" {
        if state.forward != true && state.depth == 0 {
          return true
        }
        state.depth -= 1
      }
      if token == "else" && state.depth == 0 { return true }
    }
    return false
  }, initState: { state in
    state.index = 0
  })
]

private struct SentenceIndex {
  var line: String?
  var ln: Int
  var pos: Int
  var dir: Int
}

extension Vim {
  func clipCursorToContent(_ cm: Editor, _ cur: Pos, _ oldCur: Pos? = nil) -> Pos {
    let vim = cm.state.vim!
    let includeLineBreak = vim.insertMode || vim.visualMode
    let line = min(max(cm.firstLine(), cur.line), cm.lastLine())
    let text = cm.getLine(line)
    let maxCh = text.length - 1 + (includeLineBreak ? 1 : 0)
    var ch = min(max(0, cur.ch), maxCh)
    // prevent cursor from entering surrogate pair
    if let charCode = text.charCodeAt(ch), 0xDC00 <= charCode && charCode <= 0xDFFF {
      var direction = 1
      if let oldCur, oldCur.line == line && oldCur.ch > ch {
        direction = -1
      }
      ch += direction
      if ch > maxCh { ch -= 2 }
    }
    return Pos(line, ch)
  }
  func copyArgs(_ args: Args) -> Args {
    args.copy()
  }
  func offsetCursor(_ cur: Pos, _ offsetLine: Int, _ offsetCh: Int) -> Pos {
    Pos(cur.line + offsetLine, cur.ch + offsetCh)
  }
  func offsetCursor(_ cur: Pos, _ offset: Pos) -> Pos {
    Pos(cur.line + offset.line, cur.ch + offset.ch)
  }
  func commandMatches(_ keys: String, _ keyMap: [KeyCommand], _ context: String, _ inputState: InputState) -> (partial: [KeyCommand], full: [KeyCommand]) {
    // a partial match is not applied: it keeps the key buffer, the keys so far beginning a valid sequence
    var context = context
    if let op = inputState.operator, !op.isEmpty { context = "operatorPending" }
    var partial: [KeyCommand] = [], full: [KeyCommand] = []
    // if currently expanded key comes from a noremap, search only in default keys
    let startIndex = noremap ? keyMap.count - defaultKeymapLength : 0
    var i = startIndex
    while i < keyMap.count {
      defer { i += 1 }
      let command = keyMap[i]
      let commandContext = command.context.flatMap { $0.isEmpty ? nil : $0 }
      if context == "insert" && command.context != "insert" ||
          (commandContext != nil && commandContext != context) ||
          (inputState.operator.map { !$0.isEmpty } ?? false) && command.type == "action" { continue }
      guard let match = commandMatch(keys, command.keys) else { continue }
      if match == "partial" { partial.append(command) }
      if match == "full" { full.append(command) }
    }
    return (partial: partial, full: full)
  }
  /// "full", "partial", or nil (JavaScript's false).
  func commandMatch(_ pressed: String, _ mapped: String) -> String? {
    let isLastCharacter = mapped.slice(-11) == "<character>"
    let isLastRegister = mapped.slice(-10) == "<register>"
    if isLastCharacter || isLastRegister {
      let prefixLen = mapped.length - (isLastCharacter ? 11 : 10)
      let pressedPrefix = pressed.slice(0, prefixLen)
      let mappedPrefix = mapped.slice(0, prefixLen)
      return pressedPrefix == mappedPrefix && pressed.length > prefixLen ? "full" :
        mappedPrefix.indexOf(pressedPrefix) == 0 ? "partial" : nil
    } else {
      return pressed == mapped ? "full" :
        mapped.indexOf(pressed) == 0 ? "partial" : nil
    }
  }
  func lastChar(_ keys: String) -> String {
    let match = RegExp(lit: #"^.*(<[^>]+>)$"#).exec(keys)
    var selectedCharacter = match != nil ? (match![1] ?? "") : keys.slice(-1)
    if selectedCharacter.length > 1 {
      switch selectedCharacter {
      case "<CR>", "<S-CR>":
        selectedCharacter = "\n"
      case "<Space>", "<S-Space>":
        selectedCharacter = " "
      default:
        selectedCharacter = ""
      }
    }
    return selectedCharacter
  }
  func repeatFn(_ cm: Editor, _ fn: @escaping (Editor) -> Void, _ repeat: Int) -> () -> Void {
    return {
      var i = 0
      while i < `repeat` {
        let before = cm.getValue()
        fn(cm)
        if cm.getValue() == before { break }   /* nothing left to undo or redo: Vim stops, vim.js goes on */
        i += 1
      }
    }
  }
  func copyCursor(_ cur: Pos) -> Pos {
    Pos(cur.line, cur.ch)
  }
  func cursorEqual(_ cur1: Pos, _ cur2: Pos) -> Bool {
    cur1.ch == cur2.ch && cur1.line == cur2.line
  }
  func cursorIsBefore(_ cur1: Pos, _ cur2: Pos) -> Bool {
    if cur1.line < cur2.line {
      return true
    }
    if cur1.line == cur2.line && cur1.ch < cur2.ch {
      return true
    }
    return false
  }
  func cursorMin(_ cur1: Pos, _ cur2: Pos) -> Pos {
    cursorIsBefore(cur1, cur2) ? cur1 : cur2
  }
  func cursorMax(_ cur1: Pos, _ cur2: Pos) -> Pos {
    cursorIsBefore(cur1, cur2) ? cur2 : cur1
  }
  func cursorIsBetween(_ cur1: Pos, _ cur2: Pos, _ cur3: Pos) -> Bool {
    let cur1before2 = cursorIsBefore(cur1, cur2)
    let cur2before3 = cursorIsBefore(cur2, cur3)
    return cur1before2 && cur2before3
  }
  func lineLength(_ cm: Editor, _ lineNum: Int) -> Int {
    cm.getLine(lineNum).length
  }
  func trim(_ s: String) -> String {
    s.trim()
  }
  func escapeRegex(_ s: String) -> String {
    s.replace(RegExp(lit: #"([.?*+$\[\]\/\\(){}|\-])"#, "g"), "\\$1")
  }
  func extendLineToColumn(_ cm: Editor, _ lineNum: Int, _ column: Int) {
    let endCh = lineLength(cm, lineNum)
    let spaces = String(repeating: " ", count: max(0, column - endCh))
    cm.setCursor(Pos(lineNum, endCh))
    cm.replaceRange(spaces, cm.getCursor())
  }
  func selectBlock(_ cm: Editor, _ selectionEnd: Pos) -> Pos {
    var selections: [CMRange] = []
    let ranges = cm.listSelections()
    let head = copyCursor(cm.clipPos(selectionEnd))
    let isClipped = !cursorEqual(selectionEnd, head)
    let curHead = cm.getCursor("head")
    let primIndex = getIndex(ranges, curHead)
    let wasClipped = cursorEqual(ranges[primIndex].head, ranges[primIndex].anchor)
    let max = ranges.count - 1
    let index = max - primIndex > primIndex ? max : 0
    let base = ranges[index].anchor

    let firstLine = min(base.line, head.line)
    let lastLine = Swift.max(base.line, head.line)
    var baseCh = base.ch, headCh = head.ch

    let dir = ranges[index].head.ch - baseCh
    let newDir = headCh - baseCh
    if dir > 0 && newDir <= 0 {
      baseCh += 1
      if !isClipped { headCh -= 1 }
    } else if dir < 0 && newDir >= 0 {
      baseCh -= 1
      if !wasClipped { headCh += 1 }
    } else if dir < 0 && newDir == -1 {
      baseCh -= 1
      headCh += 1
    }
    var line = firstLine
    while line <= lastLine {
      let range = CMRange(anchor: Pos(line, baseCh), head: Pos(line, headCh))
      selections.append(range)
      line += 1
    }
    cm.setSelections(selections)
    selectionEnd.ch = headCh
    base.ch = baseCh
    return base
  }
  func selectForInsert(_ cm: Editor, _ head: Pos, _ height: Int) {
    var sel: [CMRange] = []
    var i = 0
    while i < height {
      let lineHead = offsetCursor(head, i, 0)
      sel.append(CMRange(anchor: lineHead, head: lineHead))
      i += 1
    }
    cm.setSelections(sel, 0)
  }
  func getIndex(_ ranges: [CMRange], _ cursor: Pos, _ end: String? = nil) -> Int {
    for i in 0..<ranges.count {
      let atAnchor = end != "head" && cursorEqual(ranges[i].anchor, cursor)
      let atHead = end != "anchor" && cursorEqual(ranges[i].head, cursor)
      if atAnchor || atHead {
        return i
      }
    }
    return -1
  }
  func getSelectedAreaRange(_ cm: Editor, _ vim: VimState) -> (Pos, Pos) {
    let selections = cm.listSelections()
    let start = selections[0]
    let end = selections[selections.count - 1]
    let selectionStart = cursorIsBefore(start.anchor, start.head) ? start.anchor : start.head
    let selectionEnd = cursorIsBefore(end.anchor, end.head) ? end.head : end.anchor
    return (selectionStart, selectionEnd)
  }
  // only in visual mode
  func updateLastSelection(_ cm: Editor, _ vim: VimState) {
    let anchor = vim.sel.anchor
    var head = vim.sel.head
    if let lastPastedText = vim.lastPastedText, !lastPastedText.isEmpty {
      head = cm.posFromIndex(cm.indexFromPos(anchor) + lastPastedText.length)
      vim.lastPastedText = nil
    }
    vim.lastSelection = LastSelection(anchorMark: cm.setBookmark(anchor),
                                      headMark: cm.setBookmark(head),
                                      visualLine: vim.visualLine,
                                      visualBlock: vim.visualBlock,
                                      visualMode: vim.visualMode,
                                      anchor: copyCursor(anchor),
                                      head: copyCursor(head))
  }
  func expandSelection(_ cm: Editor, _ start: Pos, _ end: Pos, _ move: Bool? = nil) -> (Pos, Pos) {
    var start = start, end = end
    let sel = cm.state.vim!.sel
    var head = move == true ? start : sel.head
    var anchor = move == true ? start : sel.anchor
    if cursorIsBefore(end, start) {
      let tmp = end
      end = start
      start = tmp
    }
    if cursorIsBefore(head, anchor) {
      head = cursorMin(start, head)
      anchor = cursorMax(anchor, end)
    } else {
      anchor = cursorMin(start, anchor)
      head = cursorMax(head, end)
      head = offsetCursor(head, 0, -1)
      if head.ch == -1 && head.line != cm.firstLine() {
        head = Pos(head.line - 1, lineLength(cm, head.line - 1))
      }
    }
    return (anchor, head)
  }
  func updateCmSelection(_ cm: Editor, _ sel: Sel? = nil, _ mode: String? = nil) {
    let vim = cm.state.vim!
    let sel = sel ?? vim.sel
    var mode = mode ?? ""
    if mode.isEmpty {
      mode = vim.visualLine ? "line" : vim.visualBlock ? "block" : "char"
    }
    let cmSel = makeCmSelection(cm, sel, mode)
    cm.setSelections(cmSel.ranges, cmSel.primary)
  }
  func makeCmSelection(_ cm: Editor, _ sel: Sel, _ mode: String, _ exclusive: Bool? = nil) -> (ranges: [CMRange], primary: Int) {
    var head = copyCursor(sel.head)
    var anchor = copyCursor(sel.anchor)
    if mode == "char" {
      let headOffset = exclusive != true && !cursorIsBefore(sel.head, sel.anchor) ? 1 : 0
      let anchorOffset = cursorIsBefore(sel.head, sel.anchor) ? 1 : 0
      head = offsetCursor(sel.head, 0, headOffset)
      anchor = offsetCursor(sel.anchor, 0, anchorOffset)
      return (ranges: [CMRange(anchor: anchor, head: head)], primary: 0)
    } else if mode == "line" {
      if !cursorIsBefore(sel.head, sel.anchor) {
        anchor.ch = 0

        let lastLine = cm.lastLine()
        if head.line > lastLine {
          head.line = lastLine
        }
        head.ch = lineLength(cm, head.line)
      } else {
        head.ch = 0
        anchor.ch = lineLength(cm, anchor.line)
      }
      return (ranges: [CMRange(anchor: anchor, head: head)], primary: 0)
    } else if mode == "block" {
      let top = min(anchor.line, head.line)
      var fromCh = anchor.ch
      let bottom = max(anchor.line, head.line)
      var toCh = head.ch
      if fromCh < toCh { toCh += 1 }
      else { fromCh += 1 }
      let height = bottom - top + 1
      let primary = head.line == top ? 0 : height - 1
      var ranges: [CMRange] = []
      var i = 0
      while i < height {
        ranges.append(CMRange(anchor: Pos(top + i, fromCh), head: Pos(top + i, toCh)))
        i += 1
      }
      return (ranges: ranges, primary: primary)
    }
    fatalError("never happens")
  }
  func getHead(_ cm: Editor) -> Pos {
    var cur = cm.getCursor("head")
    if cm.getSelection().length == 1 {
      // one character selected: the real head is the left of head and anchor
      cur = cursorMin(cur, cm.getCursor("anchor"))
    }
    return cur
  }

  /// moveHead false leaves the selection, and the cursor, to the caller.
  func exitVisualMode(_ cm: Editor, _ moveHead: Bool? = nil) {
    let vim = cm.state.vim!
    if moveHead != false {
      cm.setCursor(clipCursorToContent(cm, vim.sel.head))
    }
    updateLastSelection(cm, vim)
    vim.visualMode = false
    vim.visualLine = false
    vim.visualBlock = false
    if !vim.insertMode { cm.signal("vim-mode-change", ModeChange(mode: "normal")) }
  }

  /// From the line's last word, dw deletes the word but not the newline that w moves past.
  func clipToLine(_ cm: Editor, _ curStart: Pos, _ curEnd: Pos) {
    let selection = cm.getRange(curStart, curEnd)
    if RegExp(lit: #"\n\s*$"#).test(selection) {
      var lines = selection.split("\n")
      _ = lines.popLast()

      var line = lines.popLast()
      while lines.count > 0, let l = line, !l.isEmpty, isWhiteSpaceString(l) {
        curEnd.line -= 1
        curEnd.ch = 0
        line = lines.popLast()
      }
      if let l = line, !l.isEmpty {
        curEnd.line -= 1
        curEnd.ch = lineLength(cm, curEnd.line)
      } else {
        curEnd.ch = 0
      }
    }
  }

  func expandSelectionToLine(_ cm: Editor, _ curStart: Pos, _ curEnd: Pos) {
    curStart.ch = 0
    curEnd.ch = 0
    curEnd.line += 1
  }

  func findFirstNonWhiteSpaceCharacter(_ text: String?) -> Int {
    guard let text, !text.isEmpty else {
      return 0
    }
    let firstNonWS = text.search(RegExp(lit: #"\S"#))
    return firstNonWS == -1 ? text.length : firstNonWS
  }

  func expandWordUnderCursor(_ cm: Editor, inclusive: Bool? = nil, innerWord: Bool? = nil, bigWord: Bool? = nil, noSymbol: Bool? = nil,
                             multiline: Bool? = nil, _ cursor: Pos? = nil) -> (start: Pos, end: Pos)? {
    let cur = cursor ?? getHead(cm)
    let line = cm.getLine(cur.line)
    var endLine = line
    let startLineNumber = cur.line
    var endLineNumber = startLineNumber
    var idx = cur.ch
    let space = RegExp(lit: #"\s"#)

    var wordOnNextLine: (from: Int, to: Int, line: Int)?
    var test = noSymbol == true ? wordCharTest[0] : bigWordCharTest[0]
    if innerWord == true && space.test(line.charAt(idx)) {
      test = { ch in space.test(ch) }
    } else {
      while !test(line.charAt(idx)) {
        idx += 1
        if idx >= line.length {
          if multiline != true { return nil }
          idx -= 1
          wordOnNextLine = findWord(cm, cur, true, bigWord, true)
          break
        }
      }

      if bigWord == true {
        test = bigWordCharTest[0]
      } else {
        test = wordCharTest[0]
        if !test(line.charAt(idx)) {
          test = wordCharTest[1]
        }
      }
    }

    var end = idx, start = idx
    while test(line.charAt(start)) && start >= 0 { start -= 1 }
    start += 1
    if let wordOnNextLine {
      end = wordOnNextLine.to
      endLineNumber = wordOnNextLine.line
      endLine = cm.getLine(endLineNumber)
      if endLine.isEmpty && end == 0 { end += 1 }
    } else {
      while test(line.charAt(end)) && end < line.length { end += 1 }
    }

    if inclusive == true {
      // the whitespace after the word if any, else before it, the indentation excepted
      let wordEnd = end
      let startsWithSpace = cur.ch <= start && space.test(line.charAt(cur.ch))
      if !startsWithSpace {
        while space.test(endLine.charAt(end)) && end < endLine.length { end += 1 }
      }
      if wordEnd == end || startsWithSpace {
        let wordStart = start
        while space.test(line.charAt(start - 1)) && start > 0 { start -= 1 }
        if start == 0 && !startsWithSpace { start = wordStart }
      }
    }

    return (start: Pos(startLineNumber, start), end: Pos(endLineNumber, end))
  }

  /// A no-op: it needs CodeMirror's xml folding (findMatchingTag, findEnclosingTag), which this editor lacks.
  func expandTagUnderCursor(_ cm: Editor, _ head: Pos, _ inclusive: Bool? = nil) -> (start: Pos, end: Pos) {
    let cur = head
    return (start: cur, end: cur)
  }

  func recordJumpPosition(_ cm: Editor, _ oldCur: Pos, _ newCur: Pos) {
    if !cursorEqual(oldCur, newCur) {
      vimGlobalState.jumpList.add(cm, oldCur, newCur)
    }
  }

  func recordLastCharacterSearch(_ increment: Int, _ args: Args) {
    vimGlobalState.lastCharacterSearch.increment = increment
    vimGlobalState.lastCharacterSearch.forward = args.forward ?? false
    vimGlobalState.lastCharacterSearch.selectedCharacter = args.selectedCharacter ?? ""
  }

  func findSymbol(_ cm: Editor, _ repeat: Int, _ forward: Bool?, _ symb: String) -> Pos {
    var `repeat` = `repeat`
    let cur = copyCursor(cm.getCursor())
    let increment = forward == true ? 1 : -1
    let endLine = forward == true ? cm.lineCount() : -1
    let curCh = cur.ch
    var line = cur.line
    let lineText = cm.getLine(line)
    let state = FindSymbolState(
      lineText: lineText,
      nextCh: lineText.charAt(curCh),
      lastCh: nil,
      index: curCh,
      symb: symb,
      reverseSymb: (forward == true ? [")": "(", "}": "{"] : ["(": ")", "{": "}"])[symb],
      forward: forward,
      depth: 0,
      curMoveThrough: false)
    guard let mode = symbolToMode[symb] else { return cur }
    let initState = findSymbolModes[mode]!.initState
    let isComplete = findSymbolModes[mode]!.isComplete
    if let initState { initState(state) }
    while line != endLine && `repeat` != 0 {
      state.index += increment
      state.nextCh = state.lineText.charAt(state.index)
      if state.nextCh.isEmpty {
        line += increment
        state.lineText = cm.getLine(line)
        if increment > 0 {
          state.index = 0
        } else {
          let lineLen = state.lineText.length
          state.index = (lineLen > 0) ? (lineLen - 1) : 0
        }
        state.nextCh = state.lineText.charAt(state.index)
      }
      if isComplete(state) {
        cur.line = line
        cur.ch = state.index
        `repeat` -= 1
      }
    }
    if !state.nextCh.isEmpty || state.curMoveThrough {
      return Pos(line, state.index)
    }
    return cur
  }

  /// From the middle of a word, the rest of it; nil when there are no more words. bigWord counts punctuation in a word.
  func findWord(_ cm: Editor, _ cur: Pos, _ forward: Bool, _ bigWord: Bool?, _ emptyLineIsWord: Bool?) -> (from: Int, to: Int, line: Int)? {
    var lineNum = cur.line
    var pos = cur.ch
    var line = cm.getLine(lineNum)
    let dir = forward ? 1 : -1
    let charTests = bigWord == true ? bigWordCharTest : wordCharTest

    if emptyLineIsWord == true && line == "" {
      lineNum += dir
      line = cm.getLine(lineNum)
      if !isLine(cm, lineNum) {
        return nil
      }
      pos = forward ? 0 : line.length
    }

    while true {
      if emptyLineIsWord == true && line == "" {
        return (from: 0, to: 0, line: lineNum)
      }
      let stop = (dir > 0) ? line.length : -1
      var wordStart = stop, wordEnd = stop
      while pos != stop {
        var foundWord = false
        var i = 0
        while i < charTests.count && !foundWord {
          if charTests[i](line.charAt(pos)) {
            wordStart = pos
            while pos != stop && charTests[i](line.charAt(pos)) {
              pos += dir
            }
            wordEnd = pos
            foundWord = wordStart != wordEnd
            if wordStart == cur.ch && lineNum == cur.line &&
                wordEnd == wordStart + dir {
              // We started at the end of a word. Find the next one.
              i += 1
              continue
            } else {
              return (from: min(wordStart, wordEnd + 1),
                      to: max(wordStart, wordEnd),
                      line: lineNum)
            }
          }
          i += 1
        }
        if !foundWord {
          pos += dir
        }
      }
      lineNum += dir
      if !isLine(cm, lineNum) {
        return nil
      }
      line = cm.getLine(lineNum)
      pos = (dir > 0) ? 0 : line.length
    }
  }

  func moveToWord(_ cm: Editor, _ cur: Pos, _ repeat: Int, _ forward: Bool, _ wordEnd: Bool, _ bigWord: Bool) -> Pos? {
    var cur = cur, `repeat` = `repeat`
    let curStart = copyCursor(cur)
    var words: [(from: Int, to: Int, line: Int)] = []
    if forward && !wordEnd || !forward && wordEnd {
      `repeat` += 1
    }
    // for e, empty lines are not words
    let emptyLineIsWord = !(forward && wordEnd)
    var i = 0
    while i < `repeat` {
      defer { i += 1 }
      guard let word = findWord(cm, cur, forward, bigWord, emptyLineIsWord) else {
        let eodCh = lineLength(cm, cm.lastLine())
        words.append(forward
            ? (from: eodCh, to: eodCh, line: cm.lastLine())
            : (from: 0, to: 0, line: 0))
        break
      }
      words.append(word)
      cur = Pos(word.line, forward ? (word.to - 1) : word.from)
    }
    let shortCircuit = words.count != `repeat`
    let firstWord = words.first
    var lastWord = words.popLast()
    if forward && !wordEnd {
      if !shortCircuit && (firstWord.map { $0.from != curStart.ch || $0.line != curStart.line } ?? false) {
        lastWord = words.popLast()
      }
      return lastWord.map { Pos($0.line, $0.from) }
    } else if forward && wordEnd {
      return lastWord.map { Pos($0.line, $0.to - 1) }
    } else if !forward && wordEnd {
      if !shortCircuit && (firstWord.map { $0.to != curStart.ch || $0.line != curStart.line } ?? false) {
        lastWord = words.popLast()
      }
      return lastWord.map { Pos($0.line, $0.to) }
    } else {
      return lastWord.map { Pos($0.line, $0.from) }
    }
  }

  func moveToEol(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ keepHPos: Bool) -> Pos {
    let cur = head
    let retval = Pos(cur.line + (motionArgs.repeat ?? 1) - 1, Int.max / 2)
    let end = cm.clipPos(retval)
    end.ch -= 1
    if !keepHPos {
      vim.lastHPos = Int.max / 2
      vim.lastHSPos = cm.charCoords(end, "div").left
    }
    return retval
  }

  func moveToCharacter(_ cm: Editor, _ repeat: Int, _ forward: Bool?, _ character: String?, _ head: Pos?) -> Pos? {
    guard let character, !character.isEmpty else { return nil }
    let cur = head ?? cm.getCursor()
    var start = cur.ch
    var idx: Int?
    var i = 0
    while i < `repeat` {
      let line = cm.getLine(cur.line)
      idx = charIdxInLine(start, line, character, forward, true)
      if idx == -1 {
        return nil
      }
      start = idx!
      i += 1
    }
    if let idx {
      return Pos(cm.getCursor().line, idx)
    }
    return nil
  }

  func moveToColumn(_ cm: Editor, _ repeat: Int) -> Pos {
    // repeat is at least 1
    let line = cm.getCursor().line
    return clipCursorToContent(cm, Pos(line, `repeat` - 1))
  }

  func updateMark(_ cm: Editor, _ vim: VimState, _ markName: String, _ pos: Pos) {
    let validMarks = ["<", ">"]
    let latinCharRegex = RegExp(lit: #"^\w$"#)
    if !validMarks.contains(markName) && !latinCharRegex.test(markName) {
      return
    }
    if let mark = vim.marks[markName] {
      mark.clear()
    }
    vim.marks[markName] = cm.setBookmark(pos)
  }

  func charIdxInLine(_ start: Int, _ line: String, _ character: String?, _ forward: Bool?, _ includeChar: Bool?) -> Int? {
    let character = character ?? "undefined"
    var idx: Int
    if forward == true {
      idx = line.indexOf(character, start + 1)
      if idx != -1 && includeChar != true {
        idx -= 1
      }
    } else {
      idx = line.lastIndexOf(character, start - 1)
      if idx != -1 && includeChar != true {
        idx += 1
      }
    }
    return idx
  }

  func findParagraph(_ cm: Editor, _ head: Pos, _ repeat: Int, _ dir: Int, _ inclusive: Bool? = nil) -> (start: Pos, end: Pos) {
    var `repeat` = `repeat`, inclusive = inclusive
    var line = head.line
    let min = cm.firstLine()
    let max = cm.lastLine()
    var i = line
    func isEmpty(_ i: Int) -> Bool { cm.getLine(i).isEmpty }
    func isBoundary(_ i: Int, _ dir: Int, _ any: Bool? = nil) -> Bool {
      if any == true { return isEmpty(i) != isEmpty(i + dir) }
      return !isEmpty(i) && isEmpty(i + dir)
    }
    if dir != 0 {
      while min <= i && i <= max && `repeat` > 0 {
        if isBoundary(i, dir) { `repeat` -= 1 }
        i += dir
      }
      return (start: Pos(i, 0), end: head)
    }

    let vim = cm.state.vim!
    if vim.visualLine && isBoundary(line, 1, true) {
      let anchor = vim.sel.anchor
      if isBoundary(anchor.line, -1, true) {
        if inclusive != true || anchor.line != line {
          line += 1
        }
      }
    }
    var startState = isEmpty(line)
    i = line
    while i <= max && `repeat` != 0 {
      if isBoundary(i, 1, true) {
        if inclusive != true || isEmpty(i) != startState {
          `repeat` -= 1
        }
      }
      i += 1
    }
    let end = Pos(i, 0)
    if i > max && !startState { startState = true }
    else { inclusive = false }
    i = line
    while i > min {
      if inclusive != true || isEmpty(i) == startState || i == line {
        if isBoundary(i, -1, true) { break }
      }
      i -= 1
    }
    let start = Pos(i, 0)
    return (start: start, end: end)
  }

  /// The sentence under the cursor, with (a) or without (i) its whitespace; findSentence, whose inner functions share
  /// these names, crosses lines to jump between sentences.
  func getSentence(_ cm: Editor, _ cur: Pos, _ repeat: Int, _ dir: Int, _ inclusive: Bool) -> Pos {
    var `repeat` = `repeat`
    func isWhiteSpace(_ k: String?) -> Bool { k.map { isWhiteSpaceString($0) } ?? false }
    func isEndOfSentence(_ k: String?) -> Bool { k.map { isEndOfSentenceSymbol($0) } ?? false }

    func nextChar(_ curr: inout SentenceIndex) {
      guard let line = curr.line else { return }
      if curr.pos + curr.dir < 0 || curr.pos + curr.dir >= line.length {
        curr.line = nil
      } else {
        curr.pos += curr.dir
      }
    }
    func forward(_ cm: Editor, _ ln: Int, _ pos: Int, _ dir: Int) -> (ln: Int, pos: Int) {
      let line = cm.getLine(ln)

      var curr = SentenceIndex(line: line, ln: ln, pos: pos, dir: dir)

      if curr.line == "" {
        return (ln: curr.ln, pos: curr.pos)
      }

      var lastSentencePos = curr.pos

      nextChar(&curr)

      while let currLine = curr.line {
        lastSentencePos = curr.pos
        if isEndOfSentence(currLine.at(curr.pos)) {
          if !inclusive {
            return (ln: curr.ln, pos: curr.pos + 1)
          } else {
            nextChar(&curr)
            while let l = curr.line {
              if isWhiteSpace(l.at(curr.pos)) {
                lastSentencePos = curr.pos
                nextChar(&curr)
              } else {
                break
              }
            }
            return (ln: curr.ln, pos: lastSentencePos + 1)
          }
        }
        nextChar(&curr)
      }
      return (ln: curr.ln, pos: lastSentencePos + 1)
    }

    func reverse(_ cm: Editor, _ ln: Int, _ pos: Int, _ dir: Int) -> (ln: Int, pos: Int) {
      let line = cm.getLine(ln)

      var curr = SentenceIndex(line: line, ln: ln, pos: pos, dir: dir)

      if curr.line == "" {
        return (ln: curr.ln, pos: curr.pos)
      }

      var lastSentencePos = curr.pos

      nextChar(&curr)

      while let currLine = curr.line {
        if !isWhiteSpace(currLine.at(curr.pos)) && !isEndOfSentence(currLine.at(curr.pos)) {
          lastSentencePos = curr.pos
        } else if isEndOfSentence(currLine.at(curr.pos)) {
          if !inclusive {
            return (ln: curr.ln, pos: lastSentencePos)
          } else {
            if isWhiteSpace(currLine.at(curr.pos + 1)) {
              return (ln: curr.ln, pos: curr.pos + 1)
            } else {
              return (ln: curr.ln, pos: lastSentencePos)
            }
          }
        }

        nextChar(&curr)
      }
      curr.line = line
      if inclusive && isWhiteSpace(line.at(curr.pos)) {
        return (ln: curr.ln, pos: curr.pos)
      } else {
        return (ln: curr.ln, pos: lastSentencePos)
      }
    }

    var curr_index = (ln: cur.line, pos: cur.ch)

    while `repeat` > 0 {
      let was = curr_index
      if dir < 0 {
        curr_index = reverse(cm, curr_index.ln, curr_index.pos, dir)
      } else {
        curr_index = forward(cm, curr_index.ln, curr_index.pos, dir)
      }
      if curr_index == was { break }   /* at the text's end: vim.js and Vim go on */
      `repeat` -= 1
      /* past the line's end each step forward only adds a column: the steps left are added at once */
      if dir > 0, curr_index.pos >= cm.getLine(curr_index.ln).length { curr_index.pos += `repeat`; break }
    }

    return Pos(curr_index.ln, curr_index.pos)
  }

  func findSentence(_ cm: Editor, _ cur: Pos, _ repeat: Int, _ dir: Int) -> Pos {
    var `repeat` = `repeat`
    func isWhiteSpace(_ k: String?) -> Bool { k.map { isWhiteSpaceString($0) } ?? false }
    func isEndOfSentence(_ k: String?) -> Bool { k.map { isEndOfSentenceSymbol($0) } ?? false }

    func nextChar(_ cm: Editor, _ idx: inout SentenceIndex) {
      guard let line = idx.line else { return }
      if idx.pos + idx.dir < 0 || idx.pos + idx.dir >= line.length {
        idx.ln += idx.dir
        if !isLine(cm, idx.ln) {
          idx.line = nil
          return
        }
        let next = cm.getLine(idx.ln)
        idx.line = next
        idx.pos = (idx.dir > 0) ? 0 : next.length - 1
      } else {
        idx.pos += idx.dir
      }
    }

    func forward(_ cm: Editor, _ ln: Int, _ pos: Int, _ dir: Int) -> (ln: Int, pos: Int) {
      let line = cm.getLine(ln)
      var stop = (line == "")

      var curr = SentenceIndex(line: line, ln: ln, pos: pos, dir: dir)

      var last_valid = (ln: curr.ln, pos: curr.pos)

      let skip_empty_lines = (curr.line == "")

      nextChar(cm, &curr)

      while let currLine = curr.line {
        last_valid.ln = curr.ln
        last_valid.pos = curr.pos

        if currLine == "" && !skip_empty_lines {
          return (ln: curr.ln, pos: curr.pos)
        } else if stop && currLine != "" && !isWhiteSpace(currLine.at(curr.pos)) {
          return (ln: curr.ln, pos: curr.pos)
        } else if isEndOfSentence(currLine.at(curr.pos))
          && !stop
          && (curr.pos == currLine.length - 1
            || isWhiteSpace(currLine.at(curr.pos + 1))) {
          stop = true
        }

        nextChar(cm, &curr)
      }

      let lastLine = cm.getLine(last_valid.ln)
      last_valid.pos = 0
      var i = lastLine.length - 1
      while i >= 0 {
        if !isWhiteSpace(lastLine.at(i)) {
          last_valid.pos = i
          break
        }
        i -= 1
      }

      return last_valid
    }

    func reverse(_ cm: Editor, _ ln: Int, _ pos: Int, _ dir: Int) -> (ln: Int, pos: Int) {
      let line = cm.getLine(ln)

      var curr = SentenceIndex(line: line, ln: ln, pos: pos, dir: dir)

      var last_valid_ln = curr.ln
      var last_valid_pos: Int? = nil

      var skip_empty_lines = (curr.line == "")

      nextChar(cm, &curr)

      while let currLine = curr.line {

        if currLine == "" && !skip_empty_lines {
          if let last_valid_pos {
            return (ln: last_valid_ln, pos: last_valid_pos)
          } else {
            return (ln: curr.ln, pos: curr.pos)
          }
        } else if isEndOfSentence(currLine.at(curr.pos))
            && last_valid_pos != nil
            && !(curr.ln == last_valid_ln && curr.pos + 1 == last_valid_pos) {
          return (ln: last_valid_ln, pos: last_valid_pos!)
        } else if currLine != "" && !isWhiteSpace(currLine.at(curr.pos)) {
          skip_empty_lines = false
          last_valid_ln = curr.ln
          last_valid_pos = curr.pos
        }

        nextChar(cm, &curr)
      }

      let firstLine = cm.getLine(last_valid_ln)
      var first_pos = 0
      var i = 0
      while i < firstLine.length {
        if !isWhiteSpace(firstLine.at(i)) {
          first_pos = i
          break
        }
        i += 1
      }
      return (ln: last_valid_ln, pos: first_pos)
    }

    var curr_index = (ln: cur.line, pos: cur.ch)

    while `repeat` > 0 {
      let was = curr_index
      if dir < 0 {
        curr_index = reverse(cm, curr_index.ln, curr_index.pos, dir)
      } else {
        curr_index = forward(cm, curr_index.ln, curr_index.pos, dir)
      }
      if curr_index == was { break }   /* at the text's end: Vim stops, vim.js goes on */
      `repeat` -= 1
    }

    return Pos(curr_index.ln, curr_index.pos)
  }

  func selectCompanionObject(_ cm: Editor, _ head: Pos, _ symb: String, _ inclusive: Bool) -> (start: Pos, end: Pos)? {
    let cur = head

    let bracketRegexp: RegExp? = [
      "(": RegExp(lit: #"[()]"#), ")": RegExp(lit: #"[()]"#),
      "[": RegExp(lit: #"[[\]]"#), "]": RegExp(lit: #"[[\]]"#),
      "{": RegExp(lit: #"[{}]"#), "}": RegExp(lit: #"[{}]"#),
      "<": RegExp(lit: #"[<>]"#), ">": RegExp(lit: #"[<>]"#)][symb]
    let openSym: String? = [
      "(": "(", ")": "(",
      "[": "[", "]": "[",
      "{": "{", "}": "{",
      "<": "<", ">": "<"][symb]
    let curChar = cm.getLine(cur.line).charAt(cur.ch)
    // as scanForBracket behaves, an offset when the cursor is on an open bracket
    let offset = curChar == openSym ? 1 : 0

    let startBracket = cm.scanForBracket(Pos(cur.line, cur.ch + offset), -1, bracketRegex: bracketRegexp)
    let endBracket = cm.scanForBracket(Pos(cur.line, cur.ch + offset), 1, bracketRegex: bracketRegexp)

    guard case .found(var start, _)? = startBracket, case .found(var end, _)? = endBracket else { return nil }

    if (start.line == end.line && start.ch > end.ch)
        || (start.line > end.line) {
      let tmp = start
      start = end
      end = tmp
    }

    if inclusive {
      end.ch += 1
    } else {
      start.ch += 1
    }

    return (start: start, end: end)
  }

  // text objects whose opening and closing symbols are the same, on one line only
  func findBeginningAndEnd(_ cm: Editor, _ head: Pos, _ symb: String, _ inclusive: Bool) -> (start: Pos, end: Pos) {
    let cur = copyCursor(head)
    let line = cm.getLine(cur.line)
    let chars = line.split("")
    var start: Int?, end: Int?
    var i: Int
    let firstIndex = chars.firstIndex(of: symb) ?? -1
    func truthy(_ n: Int?) -> Bool { n != nil && n != 0 }
    func charAt(_ k: Int) -> String? { k >= 0 && k < chars.count ? chars[k] : nil }

    if cur.ch < firstIndex {
      cur.ch = firstIndex
    }
    else if firstIndex < cur.ch && charAt(cur.ch) == symb {
      let stringAfter = RegExp(lit: "string").test(cm.getTokenTypeAt(offsetCursor(head, 0, 1)))
      let stringBefore = RegExp(lit: "string").test(cm.getTokenTypeAt(head))
      let isStringStart = stringAfter && !stringBefore
      if !isStringStart {
        end = cur.ch
        cur.ch -= 1
      }
    }

    if charAt(cur.ch) == symb && !truthy(end) {
      start = cur.ch + 1
    } else {
      i = cur.ch
      while i > -1 && !truthy(start) {
        if charAt(i) == symb {
          start = i + 1
        }
        i -= 1
      }
    }

    if truthy(start) && !truthy(end) {
      i = start!
      let len = chars.count
      while i < len && !truthy(end) {
        if charAt(i) == symb {
          end = i
        }
        i += 1
      }
    }

    guard var s = start, var e = end, s != 0, e != 0 else {
      return (start: cur, end: cur)
    }

    if inclusive {
      s -= 1; e += 1
    }

    return (start: Pos(cur.line, s), end: Pos(cur.line, e))
  }
}
