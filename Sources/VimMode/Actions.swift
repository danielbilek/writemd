/* the actions, vim.js 2951–3570 */
import Foundation

extension Vim {
  func setUpActions() {
    actions["jumpListWalk"] = { [unowned self] in self.action_jumpListWalk($0, $1, $2) }
    actions["scroll"] = { [unowned self] in self.action_scroll($0, $1, $2) }
    actions["scrollToCursor"] = { [unowned self] in self.action_scrollToCursor($0, $1, $2) }
    actions["replayMacro"] = { [unowned self] in self.action_replayMacro($0, $1, $2) }
    actions["enterMacroRecordMode"] = { [unowned self] in self.action_enterMacroRecordMode($0, $1, $2) }
    actions["toggleOverwrite"] = { [unowned self] in self.action_toggleOverwrite($0, $1, $2) }
    actions["enterInsertMode"] = { [unowned self] in self.action_enterInsertMode($0, $1, $2) }
    actions["toggleVisualMode"] = { [unowned self] in self.action_toggleVisualMode($0, $1, $2) }
    actions["reselectLastSelection"] = { [unowned self] in self.action_reselectLastSelection($0, $1, $2) }
    actions["joinLines"] = { [unowned self] in self.action_joinLines($0, $1, $2) }
    actions["newLineAndEnterInsertMode"] = { [unowned self] in self.action_newLineAndEnterInsertMode($0, $1, $2) }
    actions["paste"] = { [unowned self] in self.action_paste($0, $1, $2) }
    actions["undo"] = { [unowned self] in self.action_undo($0, $1, $2) }
    actions["redo"] = { [unowned self] in self.action_redo($0, $1, $2) }
    actions["setRegister"] = { [unowned self] in self.action_setRegister($0, $1, $2) }
    actions["insertRegister"] = { [unowned self] in self.action_insertRegister($0, $1, $2) }
    actions["oneNormalCommand"] = { [unowned self] in self.action_oneNormalCommand($0, $1, $2) }
    actions["setMark"] = { [unowned self] in self.action_setMark($0, $1, $2) }
    actions["replace"] = { [unowned self] in self.action_replace($0, $1, $2) }
    actions["incrementNumberToken"] = { [unowned self] in self.action_incrementNumberToken($0, $1, $2) }
    actions["repeatLastEdit"] = { [unowned self] in self.action_repeatLastEdit($0, $1, $2) }
    actions["indent"] = { [unowned self] in self.action_indent($0, $1, $2) }
    actions["exitInsertMode"] = { [unowned self] in self.action_exitInsertMode($0, $1, $2) }
  }

  /* each surrogate pair replaced, as /[\uD800-\uDBFF][\uDC00-\uDFFF]/g does (ICU reads a pair as one character) */
  private func actions_replaceSurrogatePairs(_ s: String, _ with: String) -> String {
    let units = Array(s.utf16)
    var out: [UInt16] = []
    var i = 0
    while i < units.count {
      if i + 1 < units.count && (0xD800...0xDBFF).contains(units[i]) && (0xDC00...0xDFFF).contains(units[i + 1]) {
        out.append(contentsOf: with.utf16)
        i += 2
      } else {
        out.append(units[i])
        i += 1
      }
    }
    return String(utf16CodeUnits: out, count: out.count)
  }

  func action_jumpListWalk(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    if vim.visualMode {
      return
    }
    let `repeat` = (actionArgs.repeat ?? 0) != 0 ? actionArgs.repeat! : 1
    let forward = actionArgs.forward == true
    let jumpList = vimGlobalState.jumpList

    let mark = jumpList.move(cm, forward ? `repeat` : -`repeat`)
    let markPos = mark?.find() ?? cm.getCursor()
    cm.setCursor(markPos)
  }
  func action_scroll(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    if vim.visualMode {
      return
    }
    let `repeat` = (actionArgs.repeat ?? 0) != 0 ? actionArgs.repeat! : 1
    let lineHeight = cm.defaultTextHeight()
    let top = cm.getScrollInfo().top
    let delta = lineHeight * Double(`repeat`)
    let newPos = actionArgs.forward == true ? top + delta : top - delta
    let cursor = copyCursor(cm.getCursor())
    var cursorCoords = cm.charCoords(cursor, "local")
    if actionArgs.forward == true {
      if newPos > cursorCoords.top {
        cursor.line = jsInt((Double(cursor.line) + (newPos - cursorCoords.top) / lineHeight).rounded(.up))
        cm.setCursor(cursor)
        cursorCoords = cm.charCoords(cursor, "local")
        cm.scrollTo(nil, cursorCoords.top)
      } else {
        cm.scrollTo(nil, newPos)
      }
    } else {
      let newBottom = newPos + cm.getScrollInfo().clientHeight
      if newBottom < cursorCoords.bottom {
        cursor.line = jsInt((Double(cursor.line) - (cursorCoords.bottom - newBottom) / lineHeight).rounded(.down))
        cm.setCursor(cursor)
        cursorCoords = cm.charCoords(cursor, "local")
        cm.scrollTo(
          nil, cursorCoords.bottom - cm.getScrollInfo().clientHeight)
      } else {
        cm.scrollTo(nil, newPos)
      }
    }
  }
  func action_scrollToCursor(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let lineNum = cm.getCursor().line
    let charCoords = cm.charCoords(Pos(lineNum, 0), "local")
    let height = cm.getScrollInfo().clientHeight
    var y = charCoords.top
    switch actionArgs.position {
    case "center": y = charCoords.bottom - height / 2
    case "bottom":
      let lineLastCharPos = Pos(lineNum, cm.getLine(lineNum).length - 1)
      let lineLastCharCoords = cm.charCoords(lineLastCharPos, "local")
      let lineHeight = lineLastCharCoords.bottom - y
      y = y - height + lineHeight
    default: break
    }
    cm.scrollTo(nil, y)
  }
  func action_replayMacro(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    var registerName = actionArgs.selectedCharacter ?? ""
    var `repeat` = (actionArgs.repeat ?? 0) != 0 ? actionArgs.repeat! : 1
    let macroModeState = vimGlobalState.macroModeState
    if registerName == "@" {
      registerName = macroModeState.latestRegister ?? ""
    } else {
      macroModeState.latestRegister = registerName
    }
    /* nothing to play (no ex command yet for @:): Vim stops at once, vim.js plays nothing as many times as counted */
    if vimGlobalState.registerController.getRegister(registerName).keyBuffer.allSatisfy({ $0.isEmpty }) { return }
    while `repeat` != 0 {
      `repeat` -= 1
      executeMacroRegister(cm, vim, macroModeState, registerName)
    }
  }
  func action_enterMacroRecordMode(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let macroModeState = vimGlobalState.macroModeState
    let registerName = actionArgs.selectedCharacter
    if vimGlobalState.registerController.isValidRegister(registerName) {
      macroModeState.enterMacroRecordMode(cm, registerName!)
    }
  }
  func action_toggleOverwrite(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    if !cm.state.overwrite {
      cm.toggleOverwrite(true)
      cm.setOption("keyMap", .string("vim-replace"))
      cm.signal("vim-mode-change", ModeChange(mode: "replace"))
    } else {
      cm.toggleOverwrite(false)
      cm.setOption("keyMap", .string("vim-insert"))
      cm.signal("vim-mode-change", ModeChange(mode: "insert"))
    }
  }
  func action_enterInsertMode(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    if cm.getOption("readOnly")?.truthy == true { return }
    vim.insertMode = true
    vim.insertModeRepeat = (actionArgs.repeat ?? 0) != 0 ? actionArgs.repeat! : 1
    let insertAt = actionArgs.insertAt
    let sel = vim.sel
    var head = actionArgs.head ?? cm.getCursor("head")
    var height = cm.listSelections().count
    if insertAt == "eol" {
      head = Pos(head.line, lineLength(cm, head.line))
    } else if insertAt == "bol" {
      head = Pos(head.line, 0)
    } else if insertAt == "charAfter" {
      let newPosition = updateSelectionForSurrogateCharacters(cm, head, offsetCursor(head, 0, 1))
      head = newPosition.end
    } else if insertAt == "firstNonBlank" {
      let newPosition = updateSelectionForSurrogateCharacters(cm, head, motions_firstNonWhiteSpace(cm, head))
      head = newPosition.end
    } else if insertAt == "startOfSelectedArea" {
      if !vim.visualMode {
        return
      }
      if !vim.visualBlock {
        if sel.head.line < sel.anchor.line {
          head = sel.head
        } else {
          head = Pos(sel.anchor.line, 0)
        }
      } else {
        head = Pos(
          min(sel.head.line, sel.anchor.line),
          min(sel.head.ch, sel.anchor.ch))
        height = abs(sel.head.line - sel.anchor.line) + 1
      }
    } else if insertAt == "endOfSelectedArea" {
      if !vim.visualMode {
        return
      }
      if !vim.visualBlock {
        if sel.head.line >= sel.anchor.line {
          head = offsetCursor(sel.head, 0, 1)
        } else {
          head = Pos(sel.anchor.line, 0)
        }
      } else {
        head = Pos(
          min(sel.head.line, sel.anchor.line),
          max(sel.head.ch, sel.anchor.ch) + 1)
        height = abs(sel.head.line - sel.anchor.line) + 1
      }
    } else if insertAt == "inplace" {
      if vim.visualMode {
        return
      }
    } else if insertAt == "lastEdit" {
      head = getLastEditPos(cm) ?? head
    }
    cm.setOption("disableInput", .bool(false))
    if actionArgs.replace == true {
      cm.toggleOverwrite(true)
      cm.setOption("keyMap", .string("vim-replace"))
      cm.signal("vim-mode-change", ModeChange(mode: "replace"))
    } else {
      cm.toggleOverwrite(false)
      cm.setOption("keyMap", .string("vim-insert"))
      cm.signal("vim-mode-change", ModeChange(mode: "insert"))
    }
    if !vimGlobalState.macroModeState.isPlaying {
      cm.on("change", onChangeListener)
      vim.insertEnd?.clear()
      vim.insertEnd = cm.setBookmark(head, insertLeft: true)
      cm.getInputField().on("keydown", onKeyEventTargetKeyDownListener)
    }
    if vim.visualMode {
      exitVisualMode(cm)
    }
    selectForInsert(cm, head, height)
  }
  func action_toggleVisualMode(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let `repeat` = actionArgs.repeat ?? 1
    let anchor = cm.getCursor()
    let head: Pos
    if !vim.visualMode {
      vim.visualMode = true
      vim.visualLine = actionArgs.linewise == true
      vim.visualBlock = actionArgs.blockwise == true
      head = clipCursorToContent(
        cm, Pos(anchor.line, anchor.ch + `repeat` - 1))
      let newPosition = updateSelectionForSurrogateCharacters(cm, anchor, head)
      vim.sel = Sel(
        anchor: newPosition.start,
        head: newPosition.end
      )
      cm.signal("vim-mode-change", ModeChange(mode: "visual", subMode: vim.visualLine ? "linewise" : vim.visualBlock ? "blockwise" : ""))
      updateCmSelection(cm)
      updateMark(cm, vim, "<", cursorMin(anchor, head))
      updateMark(cm, vim, ">", cursorMax(anchor, head))
    } else if vim.visualLine != (actionArgs.linewise == true) ||
        vim.visualBlock != (actionArgs.blockwise == true) {
      vim.visualLine = actionArgs.linewise == true
      vim.visualBlock = actionArgs.blockwise == true
      cm.signal("vim-mode-change", ModeChange(mode: "visual", subMode: vim.visualLine ? "linewise" : vim.visualBlock ? "blockwise" : ""))
      updateCmSelection(cm)
    } else {
      exitVisualMode(cm)
    }
  }
  func action_reselectLastSelection(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let lastSelection = vim.lastSelection
    if vim.visualMode {
      updateLastSelection(cm, vim)
    }
    if let lastSelection {
      guard let anchor = lastSelection.anchorMark.find(),
            let head = lastSelection.headMark.find() else { return }
      vim.sel = Sel(
        anchor: anchor,
        head: head
      )
      vim.visualMode = true
      vim.visualLine = lastSelection.visualLine
      vim.visualBlock = lastSelection.visualBlock
      updateCmSelection(cm)
      updateMark(cm, vim, "<", cursorMin(anchor, head))
      updateMark(cm, vim, ">", cursorMax(anchor, head))
      cm.signal("vim-mode-change", ModeChange(
        mode: "visual",
        subMode: vim.visualLine ? "linewise" :
                 vim.visualBlock ? "blockwise" : ""))
    }
  }
  func action_joinLines(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    var curStart: Pos, curEnd: Pos
    if vim.visualMode {
      curStart = cm.getCursor("anchor")
      curEnd = cm.getCursor("head")
      if cursorIsBefore(curEnd, curStart) {
        let tmp = curEnd
        curEnd = curStart
        curStart = tmp
      }
      curEnd.ch = lineLength(cm, curEnd.line) - 1
    } else {
      let `repeat` = max(actionArgs.repeat ?? 0, 2)
      curStart = cm.getCursor()
      curEnd = clipCursorToContent(cm, Pos(curStart.line + `repeat` - 1,
                                           Int.max / 2))
    }
    var finalCh = 0
    var i = curStart.line
    while i < curEnd.line {
      finalCh = lineLength(cm, curStart.line)
      var text = ""
      var nextStartCh = 0
      if actionArgs.keepSpaces != true {
        let nextLine = cm.getLine(curStart.line + 1)
        nextStartCh = nextLine.search(RegExp(lit: #"\S"#))
        if nextStartCh == -1 {
          nextStartCh = nextLine.length
        } else {
          text = " "
        }
      }
      cm.replaceRange(text,
        Pos(curStart.line, finalCh),
        Pos(curStart.line + 1, nextStartCh))
      i += 1
    }
    let curFinalPos = clipCursorToContent(cm, Pos(curStart.line, finalCh))
    if vim.visualMode {
      exitVisualMode(cm, false)
    }
    cm.setCursor(curFinalPos)
  }
  func action_newLineAndEnterInsertMode(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    vim.insertMode = true
    let insertAt = copyCursor(cm.getCursor())
    if insertAt.line == cm.firstLine() && actionArgs.after != true {
      cm.replaceRange("\n", Pos(cm.firstLine(), 0))
      cm.setCursor(cm.firstLine(), 0)
    } else {
      insertAt.line = actionArgs.after == true ? insertAt.line :
        insertAt.line - 1
      insertAt.ch = lineLength(cm, insertAt.line)
      cm.setCursor(insertAt)
      let newlineFn = Editor.commands["newlineAndIndentContinueComment"] ??
        Editor.commands["newlineAndIndent"]!
      newlineFn(cm)
    }
    actions["enterInsertMode"]!(cm, Args(repeat: actionArgs.repeat), vim)
  }
  func action_paste(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let register = vimGlobalState.registerController.getRegister(
      actionArgs.registerName)
    if actionArgs.registerName == "+" {
      let value = VimClipboard.read()
      action_continuePaste(cm, actionArgs, vim, value, register)
    } else {
      let text = register.toString()
      action_continuePaste(cm, actionArgs, vim, text, register)
    }
  }
  /// Not in the table's shape, so called directly.
  func action_continuePaste(_ cm: Editor, _ actionArgs: Args, _ vim: VimState, _ text: String, _ register: Register) {
    var text = text
    let cur = copyCursor(cm.getCursor())
    if text.isEmpty {
      return
    }
    if actionArgs.matchIndent == true {
      let tabSize = cm.getOption("tabSize")?.int ?? 0
      let whitespaceLength = { (str: String) -> Int in
        let tabs = (str.split("\t").count - 1)
        let spaces = (str.split(" ").count - 1)
        return tabs * tabSize + spaces * 1
      }
      let currentLine = cm.getLine(cm.getCursor().line)
      let indent = whitespaceLength(currentLine.match(RegExp(lit: #"^\s*"#))![0]!)
      // else /^\s*/gm matches after the last newline
      let chompedText = text.replace(RegExp(lit: #"\n$"#), "")
      let wasChomped = text != chompedText
      let firstIndent = whitespaceLength(text.match(RegExp(lit: #"^\s*"#))![0]!)
      text = chompedText.replace(RegExp(lit: #"^\s*"#, "gm")) { m in
        let wspace = m[0] ?? ""
        let newIndent = indent + (whitespaceLength(wspace) - firstIndent)
        if newIndent < 0 {
          return ""
        } else if cm.getOption("indentWithTabs")?.truthy == true {
          let quotient = jsInt((Double(newIndent) / Double(tabSize)).rounded(.down))
          return String(repeating: "\t", count: max(0, quotient))
        } else {
          return String(repeating: " ", count: newIndent)
        }
      }
      text += wasChomped ? "\n" : ""
    }
    if (actionArgs.repeat ?? 0) > 1 {
      let (length, over) = text.length.multipliedReportingOverflow(by: actionArgs.repeat!)
      /* JavaScriptCore's longest string, past which vim.js's join throws a RangeError */
      if over || length > Int(Int32.max) { return }
      text = String(repeating: text, count: actionArgs.repeat!)
    }
    let linewise = actionArgs.linewise ?? register.linewise
    let blockwise = register.blockwise
    var textLines: [String]? = blockwise ? text.split("\n") : nil
    if textLines != nil {
      if linewise {
        _ = textLines!.popLast()
      }
      for i in 0..<textLines!.count {
        textLines![i] = (textLines![i] == "") ? " " : textLines![i]
      }
      cur.ch += actionArgs.after == true ? 1 : 0
      cur.ch = min(lineLength(cm, cur.line), cur.ch)
    } else if linewise {
      if vim.visualMode {
        text = vim.visualLine ? text.slice(0, -1) : "\n" + text.slice(0, text.length - 1) + "\n"
      } else if actionArgs.after == true {
        text = "\n" + text.slice(0, text.length - 1)
        cur.ch = lineLength(cm, cur.line)
      } else {
        cur.ch = 0
      }
    } else {
      cur.ch += actionArgs.after == true ? 1 : 0
    }
    var curPosFinal: Pos
    if vim.visualMode {
      vim.lastPastedText = text
      var lastSelectionCurEnd: Pos?
      let selectedArea = getSelectedAreaRange(cm, vim)
      let selectionStart = selectedArea.0
      var selectionEnd = selectedArea.1
      let selectedText = cm.getSelection()
      let selections = cm.listSelections()
      let emptyStrings = Array(repeating: "", count: max(1, selections.count))
      if let lastSelection = vim.lastSelection {
        lastSelectionCurEnd = lastSelection.headMark.find()
      }
      vimGlobalState.registerController.unnamedRegister.setText(selectedText)
      if blockwise {
        cm.replaceSelections(emptyStrings)
        selectionEnd = Pos(selectionStart.line + text.length - 1, selectionStart.ch)
        cm.setCursor(selectionStart)
        _ = selectBlock(cm, selectionEnd)
        cm.replaceSelections(text.split(""))
        curPosFinal = selectionStart
      } else if vim.visualBlock {
        cm.replaceSelections(emptyStrings)
        cm.setCursor(selectionStart)
        cm.replaceRange(text, selectionStart, selectionStart)
        curPosFinal = selectionStart
      } else {
        cm.replaceRange(text, selectionStart, selectionEnd)
        curPosFinal = cm.posFromIndex(cm.indexFromPos(selectionStart) + text.length - 1)
      }
      if let lastSelectionCurEnd {
        vim.lastSelection?.headMark = cm.setBookmark(lastSelectionCurEnd)
      }
      if linewise {
        curPosFinal.ch = 0
      }
    } else {
      if blockwise, let textLines {
        cm.setCursor(cur)
        for i in 0..<textLines.count {
          let line = cur.line + i
          if line > cm.lastLine() {
            cm.replaceRange("\n", Pos(line, 0))
          }
          let lastCh = lineLength(cm, line)
          if lastCh < cur.ch {
            extendLineToColumn(cm, line, cur.ch)
          }
        }
        cm.setCursor(cur)
        _ = selectBlock(cm, Pos(cur.line + textLines.count - 1, cur.ch))
        cm.replaceSelections(textLines)
        curPosFinal = cur
      } else {
        cm.replaceRange(text, cur)
        if linewise {
          let line = actionArgs.after == true ? cur.line + 1 : cur.line
          curPosFinal = Pos(line, findFirstNonWhiteSpaceCharacter(cm.getLine(line)))
        } else {
          curPosFinal = copyCursor(cur)
          if !RegExp(lit: #"\n"#).test(text) {
            curPosFinal.ch += text.length - (actionArgs.after == true ? 1 : 0)
          }
        }
      }
    }
    if vim.visualMode {
      exitVisualMode(cm, false)
    }
    cm.setCursor(curPosFinal)
  }
  func action_undo(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    cm.operation {
      repeatFn(cm, Editor.commands["undo"]!, actionArgs.repeat ?? 0)()
      cm.setCursor(clipCursorToContent(cm, cm.getCursor("start")))
    }
  }
  func action_redo(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    repeatFn(cm, Editor.commands["redo"]!, actionArgs.repeat ?? 0)()
  }
  func action_setRegister(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    vim.inputState.registerName = actionArgs.selectedCharacter
  }
  func action_insertRegister(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let registerName = actionArgs.selectedCharacter
    let register = vimGlobalState.registerController.getRegister(registerName)
    let text = register.toString()
    if !text.isEmpty {
      cm.replaceSelection(text)
    }
  }
  func action_oneNormalCommand(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    exitInsertMode(cm, true)
    vim.insertModeReturn = true
    var handler: Listener?
    handler = Listener { [unowned self, weak cm] _ in
      guard let cm else { return }
      if vim.visualMode { return }
      if vim.insertModeReturn {
        vim.insertModeReturn = false
        if !vim.insertMode {
          /* as Vim: . repeats what is typed after the command, where vim.js goes on with the insert's record */
          let macroModeState = self.vimGlobalState.macroModeState
          if !Vim.likeVimJS && !macroModeState.isPlaying { macroModeState.lastInsertModeChanges.changes = InsertChanges() }
          self.actions["enterInsertMode"]!(cm, Args(), vim)
        }
      }
      if let h = handler { cm.off("vim-command-done", h) }
      handler = nil
    }
    cm.on("vim-command-done", handler!)
  }
  func action_setMark(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let markName = actionArgs.selectedCharacter
    if let markName, !markName.isEmpty { updateMark(cm, vim, markName, cm.getCursor()) }
  }
  func action_replace(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let replaceWith = actionArgs.selectedCharacter ?? ""
    var curStart = cm.getCursor()
    var replaceTo: Int
    var curEnd: Pos
    let selections = cm.listSelections()
    if vim.visualMode {
      curStart = cm.getCursor("start")
      curEnd = cm.getCursor("end")
    } else {
      let line = cm.getLine(curStart.line)
      replaceTo = curStart.ch + (actionArgs.repeat ?? 1)
      if replaceTo > line.length {
        replaceTo = line.length
      }
      curEnd = Pos(curStart.line, replaceTo)
    }

    let newPositions = updateSelectionForSurrogateCharacters(cm, curStart, curEnd)
    curStart = newPositions.start
    curEnd = newPositions.end
    if replaceWith == "\n" {
      if !vim.visualMode { cm.replaceRange("", curStart, curEnd) }
      // one line break, as vim's help says
      (Editor.commands["newlineAndIndentContinueComment"] ?? Editor.commands["newlineAndIndent"]!)(cm)
    } else {
      var replaceWithStr = cm.getRange(curStart, curEnd)
      replaceWithStr = actions_replaceSurrogatePairs(replaceWithStr, replaceWith)
      replaceWithStr = replaceWithStr.replace(RegExp(lit: #"[^\n]"#, "g"), replaceWith)
      if vim.visualBlock {
        let spaces = String(repeating: " ", count: max(0, cm.getOption("tabSize")?.int ?? 0))
        replaceWithStr = cm.getSelection()
        replaceWithStr = actions_replaceSurrogatePairs(replaceWithStr, replaceWith)
        let replaceWithStrings = replaceWithStr.replace(RegExp(lit: #"\t"#, "g"), spaces)
          .replace(RegExp(lit: #"[^\n]"#, "g"), replaceWith).split("\n")
        cm.replaceSelections(replaceWithStrings)
      } else {
        cm.replaceRange(replaceWithStr, curStart, curEnd)
      }
      if vim.visualMode {
        curStart = cursorIsBefore(selections[0].anchor, selections[0].head) ?
          selections[0].anchor : selections[0].head
        cm.setCursor(curStart)
        exitVisualMode(cm, false)
      } else {
        cm.setCursor(offsetCursor(curEnd, 0, -1))
      }
    }
  }
  func action_incrementNumberToken(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    let cur = cm.getCursor()
    let lineStr = cm.getLine(cur.line)
    let re = RegExp(lit: #"(-?)(?:(0x)([\da-f]+)|(0b|0|)(\d+))"#, "gi")
    var match: RegExpMatch?
    var start: Int?
    var end: Int?
    var numberStr: String
    while true {
      match = re.exec(lineStr)
      guard let m = match else { break }
      start = m.index
      end = m.index + m[0]!.length
      if cur.ch < end! { break }
    }
    if actionArgs.backtrack != true, let end, end <= cur.ch { return }
    if let match, let start, let end {
      let baseStr = match[2] ?? match[4] ?? ""
      let digits = match[3] ?? match[5] ?? ""
      let increment = actionArgs.increase == true ? 1 : -1
      let base = ["0b": 2, "0": 8, "": 10, "0x": 16][baseStr.toLowerCase()]!
      /* NaN (digits not of the base) throws below in JavaScript, at new Array of a negative length */
      guard let parsed = parseInt(match[1]! + digits, base) else { return }
      let number = parsed + (increment * (actionArgs.repeat ?? 0))
      numberStr = String(number, radix: base)
      var zeroPadding = ""
      if !baseStr.isEmpty {
        let count = digits.length - numberStr.length + 1 + match[1]!.length
        /* new Array(count) throws a RangeError when count is negative */
        if count < 0 { return }
        zeroPadding = String(repeating: "0", count: max(0, count - 1))
      }
      if numberStr.charAt(0) == "-" {
        numberStr = "-" + baseStr + zeroPadding + numberStr.substr(1)
      } else {
        numberStr = baseStr + zeroPadding + numberStr
      }
      let from = Pos(cur.line, start)
      let to = Pos(cur.line, end)
      cm.replaceRange(numberStr, from, to)
      cm.setCursor(Pos(cur.line, start + numberStr.length - 1))
    } else {
      return
    }
  }
  func action_repeatLastEdit(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    guard let lastEditInputState = vim.lastEditInputState else { return }
    var `repeat` = actionArgs.repeat
    if let r = `repeat`, r != 0, actionArgs.repeatIsExplicit == true {
      lastEditInputState.repeatOverride = r
    } else {
      `repeat` = (lastEditInputState.repeatOverride ?? 0) != 0 ? lastEditInputState.repeatOverride : `repeat`
    }
    repeatLastEdit(cm, vim, `repeat` ?? 0, false /** repeatForInsert */)
  }
  func action_indent(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    cm.indentLine(cm.getCursor().line, actionArgs.indentRight == true)
  }
  func action_exitInsertMode(_ cm: Editor, _ actionArgs: Args, _ vim: VimState) {
    exitInsertMode(cm)
  }
}
