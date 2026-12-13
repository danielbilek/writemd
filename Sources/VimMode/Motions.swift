/* the motions, vim.js 2214–2713 */
import Foundation

extension Vim {
  func setUpMotions() {
    motions_add("moveToTopLine") { $0.motion_moveToTopLine($1, $2, $3, $4, $5) }
    motions_add("moveToMiddleLine") { $0.motion_moveToMiddleLine($1, $2, $3, $4, $5) }
    motions_add("moveToBottomLine") { $0.motion_moveToBottomLine($1, $2, $3, $4, $5) }
    motions_add("expandToLine") { $0.motion_expandToLine($1, $2, $3, $4, $5) }
    motions_add("findNext") { $0.motion_findNext($1, $2, $3, $4, $5) }
    motions_add("findAndSelectNextInclusive") { $0.motion_findAndSelectNextInclusive($1, $2, $3, $4, $5) }
    motions_add("goToMark") { $0.motion_goToMark($1, $2, $3, $4, $5) }
    motions_add("moveToOtherHighlightedEnd") { $0.motion_moveToOtherHighlightedEnd($1, $2, $3, $4, $5) }
    motions_add("jumpToMark") { $0.motion_jumpToMark($1, $2, $3, $4, $5) }
    motions_add("moveByCharacters") { $0.motion_moveByCharacters($1, $2, $3, $4, $5) }
    motions_add("moveByLines") { $0.motion_moveByLines($1, $2, $3, $4, $5) }
    motions_add("moveByDisplayLines") { $0.motion_moveByDisplayLines($1, $2, $3, $4, $5) }
    motions_add("moveByPage") { $0.motion_moveByPage($1, $2, $3, $4, $5) }
    motions_add("moveByParagraph") { $0.motion_moveByParagraph($1, $2, $3, $4, $5) }
    motions_add("moveBySentence") { $0.motion_moveBySentence($1, $2, $3, $4, $5) }
    motions_add("moveByScroll") { $0.motion_moveByScroll($1, $2, $3, $4, $5) }
    motions_add("moveByWords") { $0.motion_moveByWords($1, $2, $3, $4, $5) }
    motions_add("moveTillCharacter") { $0.motion_moveTillCharacter($1, $2, $3, $4, $5) }
    motions_add("moveToCharacter") { $0.motion_moveToCharacter($1, $2, $3, $4, $5) }
    motions_add("moveToSymbol") { $0.motion_moveToSymbol($1, $2, $3, $4, $5) }
    motions_add("moveToColumn") { $0.motion_moveToColumn($1, $2, $3, $4, $5) }
    motions_add("moveToEol") { $0.motion_moveToEol($1, $2, $3, $4, $5) }
    motions_add("moveToFirstNonWhiteSpaceCharacter") { $0.motion_moveToFirstNonWhiteSpaceCharacter($1, $2, $3, $4, $5) }
    motions_add("moveToMatchedSymbol") { $0.motion_moveToMatchedSymbol($1, $2, $3, $4, $5) }
    motions_add("moveToStartOfLine") { $0.motion_moveToStartOfLine($1, $2, $3, $4, $5) }
    motions_add("moveToLineOrEdgeOfDocument") { $0.motion_moveToLineOrEdgeOfDocument($1, $2, $3, $4, $5) }
    motions_add("moveToStartOfDisplayLine") { $0.motion_moveToStartOfDisplayLine($1, $2, $3, $4, $5) }
    motions_add("moveToEndOfDisplayLine") { $0.motion_moveToEndOfDisplayLine($1, $2, $3, $4, $5) }
    motions_add("textObjectManipulation") { $0.motion_textObjectManipulation($1, $2, $3, $4, $5) }
    motions_add("repeatLastCharacterSearch") { $0.motion_repeatLastCharacterSearch($1, $2, $3, $4, $5) }
  }

  private func motions_add(_ name: String, _ fn: @escaping (Vim, Editor, Pos, Args, VimState, InputState?) -> MotionResult?) {
    motions[name] = { [unowned self] cm, head, motionArgs, vim, inputState in fn(self, cm, head, motionArgs, vim, inputState) }
  }
  /* vim.js's switch (vim.lastMotion), by the motion's name */
  private func motions_lastMotionIs(_ vim: VimState, _ names: [String]) -> Bool {
    guard vim.lastMotion != nil, let name = vim.lastMotionName else { return false }
    return names.contains(name)
  }
  /* the place JavaScript takes a motion's result for */
  func motions_pos(_ result: MotionResult?) -> Pos? {
    switch result {
    case .pos(let p)?: return p
    case .range(let a, _)?: return a
    case nil: return nil
    }
  }
  func motions_firstNonWhiteSpace(_ cm: Editor, _ head: Pos) -> Pos {
    motions_pos(motions["moveToFirstNonWhiteSpaceCharacter"]!(cm, head, Args(), cm.state.vim!, nil)) ?? head
  }

  func motion_moveToTopLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let line = getUserVisibleLines(cm).top + (motionArgs.repeat ?? 1) - 1
    return .pos(Pos(line, findFirstNonWhiteSpaceCharacter(cm.getLine(line))))
  }
  func motion_moveToMiddleLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let range = getUserVisibleLines(cm)
    let line = Int((Double(range.top + range.bottom) * 0.5).rounded(.down))
    return .pos(Pos(line, findFirstNonWhiteSpaceCharacter(cm.getLine(line))))
  }
  func motion_moveToBottomLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let line = getUserVisibleLines(cm).bottom - (motionArgs.repeat ?? 1) + 1
    return .pos(Pos(line, findFirstNonWhiteSpaceCharacter(cm.getLine(line))))
  }
  func motion_expandToLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    // forward only
    let cur = head
    return .pos(Pos(cur.line + (motionArgs.repeat ?? 1) - 1, Int.max / 2))
  }
  func motion_findNext(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let state = getSearchState(cm)
    guard let query = state.getQuery() else { return nil }
    var prev = motionArgs.forward != true
    prev = state.isReversed() == true ? !prev : prev
    highlightSearchMatches(cm, query)
    let result = findNext(cm, prev, query, motionArgs.repeat)
    if result == nil {
      showConfirm(cm, .text("No match found " + searchRegexString(query) +
        (getOption("pcre")?.truthy == true ? " (set nopcre to use Vim regexps)" : "")))
    }
    return result.map { .pos($0) }
  }
  /// As findNext, but a range, the match under the cursor if there is one, and visual mode on when there is no operator.
  func motion_findAndSelectNextInclusive(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let prevInputState = inputState
    let state = getSearchState(cm)
    guard let query = state.getQuery() else { return nil }

    var prev = motionArgs.forward != true
    prev = state.isReversed() == true ? !prev : prev

    guard let next = findNextFromAndToInclusive(cm, prev, query, motionArgs.repeat, vim) else { return nil }

    if let op = prevInputState?.operator, !op.isEmpty {
      return .range(next.0, next.1)
    }

    let from = next.0
    // the search cursor's "to", used directly, extends the selection by one character
    let to = Pos(next.1.line, next.1.ch - 1)

    if vim.visualMode {
      if vim.visualLine || vim.visualBlock {
        vim.visualLine = false
        vim.visualBlock = false
        cm.signal("vim-mode-change", ModeChange(mode: "visual", subMode: ""))
      }

      let anchor = vim.sel.anchor
      if state.isReversed() == true {
        if motionArgs.forward == true {
          return .range(anchor, from)
        }
        return .range(anchor, to)
      } else {
        if motionArgs.forward == true {
          return .range(anchor, to)
        }
        return .range(anchor, from)
      }
    } else {
      vim.visualMode = true
      vim.visualLine = false
      vim.visualBlock = false
      cm.signal("vim-mode-change", ModeChange(mode: "visual", subMode: ""))
    }

    return prev ? .range(to, from) : .range(from, to)
  }
  func motion_goToMark(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    if let pos = getMarkPos(cm, vim, motionArgs.selectedCharacter ?? "") {
      return .pos(motionArgs.linewise == true ? Pos(pos.line, findFirstNonWhiteSpaceCharacter(cm.getLine(pos.line))) : pos)
    }
    return nil
  }
  func motion_moveToOtherHighlightedEnd(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let sel = vim.sel
    if vim.visualBlock && motionArgs.sameLine == true {
      return .range(
        clipCursorToContent(cm, Pos(sel.anchor.line, sel.head.ch)),
        clipCursorToContent(cm, Pos(sel.head.line, sel.anchor.ch))
      )
    } else {
      return .range(sel.head, sel.anchor)
    }
  }
  func motion_jumpToMark(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    var best = head
    let keys = vim.marks.keys
    for _ in 0..<max(0, motionArgs.repeat ?? 0) {
      let cursor = best
      for key in keys {
        if !isLowerCase(key) {
          continue
        }
        guard let mark = vim.marks[key]!.find() else { continue }
        let isWrongDirection = motionArgs.forward == true ?
          cursorIsBefore(mark, cursor) : cursorIsBefore(cursor, mark)

        if isWrongDirection {
          continue
        }
        if motionArgs.linewise == true && (mark.line == cursor.line) {
          continue
        }

        let equal = cursorEqual(cursor, best)
        let between = motionArgs.forward == true ?
          cursorIsBetween(cursor, mark, best) :
          cursorIsBetween(best, mark, cursor)

        if equal || between {
          best = mark
        }
      }
      if cursorEqual(best, cursor) { break }   /* no further mark: Vim stops, vim.js goes on */
    }

    if motionArgs.linewise == true {
      // as Vim, whether a mark was found or not
      best = Pos(best.line, findFirstNonWhiteSpaceCharacter(cm.getLine(best.line)))
    }
    return .pos(best)
  }
  func motion_moveByCharacters(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let cur = head
    let `repeat` = motionArgs.repeat ?? 1
    let ch = motionArgs.forward == true ? cur.ch + `repeat` : cur.ch - `repeat`
    return .pos(Pos(cur.line, ch))
  }
  func motion_moveByLines(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let cur = head
    var endCh = cur.ch
    if motions_lastMotionIs(vim, ["moveByLines", "moveByDisplayLines", "moveByScroll", "moveToColumn", "moveToEol"]) {
      endCh = vim.lastHPos
    } else {
      vim.lastHPos = endCh
    }
    let `repeat` = (motionArgs.repeat ?? 1) + (motionArgs.repeatOffset ?? 0)
    var line = motionArgs.forward == true ? cur.line + `repeat` : cur.line - `repeat`
    let first = cm.firstLine()
    let last = cm.lastLine()
    let posV = cm.findPosV(cur, motionArgs.forward == true ? `repeat` : -`repeat`, "line", vim.lastHSPos)
    let hasMarkedText = motionArgs.forward == true ? posV.line > line : posV.line < line
    if hasMarkedText {
      line = posV.line
      endCh = posV.ch
    }
    // as Vim, past the first or last line: to the line's start or end
    if line < first && cur.line == first {
      return motions["moveToStartOfLine"]!(cm, head, motionArgs, vim, inputState)
    } else if line > last && cur.line == last {
      return .pos(moveToEol(cm, head, motionArgs, vim, true))
    }
    if motionArgs.toFirstChar == true {
      endCh = findFirstNonWhiteSpaceCharacter(cm.getLine(line))
      vim.lastHPos = endCh
    }
    vim.lastHSPos = cm.charCoords(Pos(line, endCh), "div").left
    return .pos(Pos(line, endCh))
  }
  func motion_moveByDisplayLines(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    var cur = head
    if !motions_lastMotionIs(vim, ["moveByDisplayLines", "moveByScroll", "moveByLines", "moveToColumn", "moveToEol"]) {
      vim.lastHSPos = cm.charCoords(cur, "div").left
    }
    let `repeat` = motionArgs.repeat ?? 0
    for _ in 0..<max(0, `repeat`) {
      let res = cm.findPosV(cur, motionArgs.forward == true ? 1 : -1, "line", vim.lastHSPos)
      if res.hitSide { break }
      if cursorEqual(res, cur) { break }   /* at the text's edge: Vim stops, vim.js goes on */
      cur = res
    }
    if cur !== head {
      vim.lastHPos = cur.ch
    }
    return .pos(cur)
  }
  func motion_moveByPage(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let curStart = head
    let `repeat` = motionArgs.repeat ?? 1
    return .pos(cm.findPosV(curStart, motionArgs.forward == true ? `repeat` : -`repeat`, "page"))
  }
  func motion_moveByParagraph(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let dir = motionArgs.forward == true ? 1 : -1
    return .pos(findParagraph(cm, head, motionArgs.repeat ?? 1, dir).start)
  }
  func motion_moveBySentence(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let dir = motionArgs.forward == true ? 1 : -1
    return .pos(findSentence(cm, head, motionArgs.repeat ?? 1, dir))
  }
  func motion_moveByScroll(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let scrollbox = cm.getScrollInfo()
    var `repeat` = Double(motionArgs.repeat ?? 0)
    if `repeat` == 0 {
      `repeat` = scrollbox.clientHeight / (2 * cm.defaultTextHeight())
    }
    let orig = cm.charCoords(head, "local")
    /* Math.round, as moveByDisplayLines reads it */
    motionArgs.repeat = `repeat`.isFinite ? Int((`repeat` + 0.5).rounded(.down)) : 0
    guard let curEnd = motions["moveByDisplayLines"]!(cm, head, motionArgs, vim, inputState) else {
      return nil
    }
    let dest = cm.charCoords(motions_pos(curEnd)!, "local")
    cm.scrollTo(nil, scrollbox.top + dest.top - orig.top)
    return curEnd
  }
  func motion_moveByWords(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    moveToWord(cm, head, motionArgs.repeat ?? 1, motionArgs.forward == true,
               motionArgs.wordEnd == true, motionArgs.bigWord == true).map { .pos($0) }
  }
  func motion_moveTillCharacter(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let `repeat` = motionArgs.repeat ?? 1
    let curEnd = moveToCharacter(cm, `repeat`, motionArgs.forward,
                                 motionArgs.selectedCharacter, head)
    let increment = motionArgs.forward == true ? -1 : 1
    recordLastCharacterSearch(increment, motionArgs)
    guard let curEnd else { return nil }
    curEnd.ch += increment
    return .pos(curEnd)
  }
  func motion_moveToCharacter(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let `repeat` = motionArgs.repeat ?? 1
    recordLastCharacterSearch(0, motionArgs)
    return .pos(moveToCharacter(cm, `repeat`, motionArgs.forward,
                                motionArgs.selectedCharacter, head) ?? head)
  }
  func motion_moveToSymbol(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let `repeat` = motionArgs.repeat ?? 1
    if let selectedCharacter = motionArgs.selectedCharacter, !selectedCharacter.isEmpty {
      return .pos(findSymbol(cm, `repeat`, motionArgs.forward, selectedCharacter))
    }
    return .pos(head)
  }
  func motion_moveToColumn(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let `repeat` = motionArgs.repeat ?? 1
    vim.lastHPos = `repeat` - 1
    vim.lastHSPos = cm.charCoords(head, "div").left
    return .pos(moveToColumn(cm, `repeat`))
  }
  func motion_moveToEol(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    .pos(moveToEol(cm, head, motionArgs, vim, false))
  }
  func motion_moveToFirstNonWhiteSpaceCharacter(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let cursor = head
    return .pos(Pos(cursor.line,
                    findFirstNonWhiteSpaceCharacter(cm.getLine(cursor.line))))
  }
  func motion_moveToMatchedSymbol(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let cursor = head
    let line = cursor.line
    var ch = cursor.ch
    let lineText = cm.getLine(line)
    var symbol: String?
    while ch < lineText.length {
      symbol = lineText.charAt(ch)
      if let s = symbol, !s.isEmpty, isMatchableSymbol(s) {
        let style = cm.getTokenTypeAt(Pos(line, ch + 1))
        if style != "string" && style != "comment" {
          break
        }
      }
      ch += 1
    }
    if ch < lineText.length {
      let re = (symbol == "<" || symbol == ">") ? RegExp(lit: "[(){}[\\]<>]") : RegExp(lit: "[(){}[\\]]")
      let matched = cm.findMatchingBracket(Pos(line, ch), bracketRegex: re)
      return matched.map { .pos($0) }
    } else {
      return .pos(cursor)
    }
  }
  func motion_moveToStartOfLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    .pos(Pos(head.line, 0))
  }
  func motion_moveToLineOrEdgeOfDocument(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    var lineNum = motionArgs.forward == true ? cm.lastLine() : cm.firstLine()
    if motionArgs.repeatIsExplicit == true {
      lineNum = (motionArgs.repeat ?? 1) - (cm.getOption("firstLineNumber")?.int ?? 1)
    }
    return .pos(Pos(lineNum,
                    findFirstNonWhiteSpaceCharacter(cm.getLine(lineNum))))
  }
  func motion_moveToStartOfDisplayLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    cm.execCommand("goLineLeft")
    return .pos(cm.getCursor())
  }
  func motion_moveToEndOfDisplayLine(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    cm.execCommand("goLineRight")
    let head = cm.getCursor()
    if head.sticky == "before" { head.ch -= 1 }
    return .pos(head)
  }
  func motion_textObjectManipulation(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let mirroredPairs: [String: String] = ["(": ")", ")": "(",
                                           "{": "}", "}": "{",
                                           "[": "]", "]": "[",
                                           "<": ">", ">": "<"]
    let selfPaired: [String: Bool] = ["'": true, "\"": true, "`": true]

    var character = motionArgs.selectedCharacter ?? ""
    if character == "b" {
      character = "("
    } else if character == "B" {
      character = "{"
    }

    let inclusive = motionArgs.textObjectInner != true

    var tmp: (start: Pos, end: Pos)?
    var move: Bool?
    if mirroredPairs[character] != nil {
      move = true
      tmp = selectCompanionObject(cm, head, character, inclusive)
      if tmp == nil {
        let sc = cm.getSearchCursor(RegExp(lit: "\\" + character, "g"), head)
        if sc.findNext() != nil {
          tmp = selectCompanionObject(cm, sc.from()!, character, inclusive)
        }
      }
    } else if selfPaired[character] == true {
      move = true
      tmp = findBeginningAndEnd(cm, head, character, inclusive)
    } else if character == "W" || character == "w" {
      var `repeat` = motionArgs.repeat ?? 0
      if `repeat` == 0 { `repeat` = 1 }
      while `repeat` > 0 {
        `repeat` -= 1
        let repeated = expandWordUnderCursor(cm,
          inclusive: inclusive,
          innerWord: !inclusive,
          bigWord: character == "W",
          noSymbol: character == "W",
          multiline: true,
          tmp?.end)
        /* at the text's end: Vim stops, vim.js goes on */
        guard let repeated, tmp == nil || cursorEqual(repeated.end, tmp!.end) == false else { break }
        if tmp == nil { tmp = repeated }
        tmp!.end = repeated.end
      }
    } else if character == "p" {
      tmp = findParagraph(cm, head, motionArgs.repeat ?? 1, 0, inclusive)
      motionArgs.linewise = true
      if vim.visualMode {
        if !vim.visualLine { vim.visualLine = true }
      } else {
        if let operatorArgs = vim.inputState.operatorArgs { operatorArgs.linewise = true }
        tmp!.end.line -= 1
      }
    } else if character == "t" {
      tmp = expandTagUnderCursor(cm, head, inclusive)
    } else if character == "s" {
      let content = cm.getLine(head.line)
      if head.ch > 0 && (content.at(head.ch).map(isEndOfSentenceSymbol) ?? false) {
        head.ch -= 1
      }
      let end = getSentence(cm, head, motionArgs.repeat ?? 1, 1, inclusive)
      var start = getSentence(cm, head, motionArgs.repeat ?? 1, -1, inclusive)
      // as vim: 'a' takes the space after the sentence only if there is one before and after
      if (cm.getLine(start.line).at(start.ch).map(isWhiteSpaceString) ?? false)
          && (cm.getLine(end.line).at(end.ch - 1).map(isWhiteSpaceString) ?? false) {
        start = Pos(start.line, start.ch + 1)
      }
      tmp = (start: start, end: end)
    }

    guard let tmp else {
      return nil
    }

    if !cm.state.vim!.visualMode {
      return .range(tmp.start, tmp.end)
    } else {
      let r = expandSelection(cm, tmp.start, tmp.end, move)
      return .range(r.0, r.1)
    }
  }
  func motion_repeatLastCharacterSearch(_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult? {
    let lastSearch = vimGlobalState.lastCharacterSearch
    let `repeat` = motionArgs.repeat ?? 1
    let forward = motionArgs.forward == lastSearch.forward
    let increment = (lastSearch.increment != 0 ? 1 : 0) * (forward ? -1 : 1)
    motionArgs.inclusive = forward ? true : false
    guard let curEnd = moveToCharacter(cm, `repeat`, forward, lastSearch.selectedCharacter, offsetCursor(head, 0, -increment)) else {
      return .pos(head)
    }
    curEnd.ch += increment
    return .pos(curEnd)
  }
  func fillArray(_ val: String, _ times: Int) -> [String] {
    var arr: [String] = []
    var i = 0
    while i < times {
      arr.append(val)
      i += 1
    }
    return arr
  }
}
