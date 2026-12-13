/* matching keys to commands and running them, vim.js 1592–2213 (commandDispatcher) */
import Foundation

private struct DispatcherParseError: Error { let message: String }

extension Vim {
  func matchCommand(_ keys: String, _ keyMap: [KeyCommand], _ inputState: InputState, _ context: String) -> CommandMatch {
    let matches = commandMatches(keys, keyMap, context, inputState)
    guard let bestMatch = matches.full.first else {
      if !matches.partial.isEmpty {
        return CommandMatch(
          type: "partial",
          expectLiteralNext: matches.partial.count == 1 && matches.partial[0].keys.slice(-11) == "<character>" // langmap literal logic
        )
      }
      return CommandMatch(type: "none")
    }
    if bestMatch.keys.slice(-11) == "<character>" || bestMatch.keys.slice(-10) == "<register>" {
      let character = lastChar(keys)
      if character.isEmpty || character.length > 1 { return CommandMatch(type: "clear") }
      inputState.selectedCharacter = character
    }
    return CommandMatch(type: "full", command: bestMatch)
  }

  func processCommand(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    vim.inputState.repeatOverride = command.repeatOverride
    switch command.type {
    case "motion":
      processMotion(cm, vim, command)
    case "operator":
      processOperator(cm, vim, command)
    case "operatorMotion":
      processOperatorMotion(cm, vim, command)
    case "action":
      processAction(cm, vim, command)
    case "search":
      processSearch(cm, vim, command)
    case "ex", "keyToEx":
      processEx(cm, vim, command)
    default:
      break
    }
  }

  func processMotion(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    vim.inputState.motion = command.motion
    vim.inputState.motionArgs = command.motionArgs.map(copyArgs) ?? Args()
    evalInput(cm, vim)
  }

  func processOperator(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    let inputState = vim.inputState
    if inputState.operator != nil {
      if inputState.operator == command.operator {
        inputState.motion = "expandToLine"
        inputState.motionArgs = Args(repeat: 1, linewise: true)
        evalInput(cm, vim)
        return
      } else {
        clearInputState(cm)
      }
    }
    inputState.operator = command.operator
    inputState.operatorArgs = command.operatorArgs.map(copyArgs) ?? Args()
    if command.keys.length > 1 {
      inputState.operatorShortcut = command.keys
    }
    if command.exitVisualBlock == true {
      vim.visualBlock = false
      updateCmSelection(cm)
    }
    if vim.visualMode {
      evalInput(cm, vim)
    }
  }

  func processOperatorMotion(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    let visualMode = vim.visualMode
    let operatorMotionArgs = command.operatorMotionArgs.map(copyArgs) ?? Args()
    if visualMode && operatorMotionArgs.visualLine == true {
      vim.visualLine = true
    }
    processOperator(cm, vim, command)
    if !visualMode {
      processMotion(cm, vim, command)
    }
  }

  func processAction(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    let inputState = vim.inputState
    let `repeat` = inputState.getRepeat()
    let repeatIsExplicit = `repeat` != 0
    let actionArgs = command.actionArgs.map(copyArgs) ?? Args()
    if let c = inputState.selectedCharacter, !c.isEmpty {
      actionArgs.selectedCharacter = c
    }
    if command.operator != nil {
      processOperator(cm, vim, command)
    }
    if command.motion != nil {
      processMotion(cm, vim, command)
    }
    if command.motion != nil || command.operator != nil {
      evalInput(cm, vim)
    }
    actionArgs.repeat = `repeat` != 0 ? `repeat` : 1
    actionArgs.repeatIsExplicit = repeatIsExplicit
    actionArgs.registerName = inputState.registerName
    clearInputState(cm)
    vim.lastMotion = nil
    vim.lastMotionName = nil
    if command.isEdit == true {
      recordLastEdit(vim, inputState, command)
    }
    actions[command.action!]!(cm, actionArgs, vim)
  }

  func processSearch(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    let searchArgs = command.searchArgs ?? Args()
    let forward = searchArgs.forward
    let wholeWordOnly = searchArgs.wholeWordOnly
    getSearchState(cm).setReversed(forward != true)
    let promptPrefix = forward == true ? "/" : "?"
    let originalQuery = getSearchState(cm).getQuery()
    let originalScrollPos = cm.getScrollInfo()
    var lastQuery = ""
    func handleQuery(_ query: String, _ ignoreCase: Bool, _ smartCase: Bool) {
      vimGlobalState.searchHistoryController.pushInput(query)
      vimGlobalState.searchHistoryController.reset()
      do {
        try updateSearchQueryOrThrow(cm, query, ignoreCase, smartCase)
      } catch {
        showConfirm(cm, .text("Invalid regex: " + query))
        clearInputState(cm)
        return
      }
      processMotion(cm, vim, KeyCommand(
        keys: "",
        type: "motion",
        motion: "findNext",
        motionArgs: Args(forward: true, toJumplist: searchArgs.toJumplist)
      ))
    }
    func onPromptClose(_ query: String) {
      cm.scrollTo(originalScrollPos.left, originalScrollPos.top)
      handleQuery(query, true /* ignoreCase */, true /* smartCase */)
      let macroModeState = vimGlobalState.macroModeState
      if macroModeState.isRecording {
        logSearchQuery(macroModeState, query)
      }
    }
    func pcreLabel() -> String {
      return getOption("pcre")?.truthy == true ? "(JavaScript regexp: set pcre)" : "(Vim regexp: set nopcre)"
    }
    func onPromptKeyUp(_ e: KeyEvent, _ queryIn: String, _ close: @escaping (String?) -> Void) {
      var query = queryIn
      let keyName = vimKeyFromEvent(e)
      if keyName == "<Up>" || keyName == "<Down>" {
        let up = keyName == "<Up>"
        let offset = e.target?.selectionEnd ?? 0
        query = vimGlobalState.searchHistoryController.nextMatch(query, up) ?? ""
        close(query)
        if offset != 0, let target = e.target {
          target.selectionStart = min(offset, target.value.length)
          target.selectionEnd = target.selectionStart
        }
      } else if let keyName, !keyName.isEmpty, keyName != "<Left>", keyName != "<Right>" {
        vimGlobalState.searchHistoryController.reset()
      }
      lastQuery = query
      onChange()
    }
    func onChange() {
      // Bad regexes are swallowed for incremental search.
      let parsedQuery = updateSearchQuery(cm, lastQuery, true /* ignoreCase */, true /* smartCase */)
      if let parsedQuery {
        cm.scrollIntoView(findNext(cm, forward != true, parsedQuery), 30)
      } else {
        clearSearchHighlight(cm)
        cm.scrollTo(originalScrollPos.left, originalScrollPos.top)
      }
    }
    func onPromptKeyDown(_ e: KeyEvent, _ query: String, _ close: @escaping (String?) -> Void) -> Bool {
      let keyName = vimKeyFromEvent(e)
      if keyName == "<Esc>" || keyName == "<C-c>" || keyName == "<C-[>" ||
          (keyName == "<BS>" && query == "") {
        vimGlobalState.searchHistoryController.pushInput(query)
        vimGlobalState.searchHistoryController.reset()
        updateSearchQuery(cm, originalQuery.map(searchRegexSource) ?? "")
        clearSearchHighlight(cm)
        cm.scrollTo(originalScrollPos.left, originalScrollPos.top)
        e.stopPropagation(); e.preventDefault()
        clearInputState(cm)
        close(nil)
        cm.focus()
      } else if keyName == "<Up>" || keyName == "<Down>" {
        e.stopPropagation(); e.preventDefault()
      } else if keyName == "<C-u>" {
        e.stopPropagation(); e.preventDefault()
        close("")
      }
      return false
    }
    switch searchArgs.querySrc {
    case "prompt":
      let macroModeState = vimGlobalState.macroModeState
      if macroModeState.isPlaying {
        let query = macroModeState.replaySearchQueries.isEmpty ? nil : macroModeState.replaySearchQueries.removeFirst()
        handleQuery(query ?? "", true /* ignoreCase */, false /* smartCase */)
      } else {
        showPrompt(cm, PromptOptions(
          onClose: onPromptClose,
          prefix: .text(promptPrefix),
          desc: .node(dom(
            "span",
            .attrs(["$cursor": "pointer"]),
            .handler("onmousedown", { [unowned self] elt in
              self.setOption("pcre", .bool(!(self.getOption("pcre")?.truthy ?? false)))
              elt.textContent = pcreLabel()
              onChange()
            }),
            .text(pcreLabel())
          )),
          onKeyUp: onPromptKeyUp,
          onKeyDown: onPromptKeyDown
        ))
      }
    case "wordUnderCursor":
      var word = expandWordUnderCursor(cm, noSymbol: true)
      var isKeyword = true
      if word == nil {
        word = expandWordUnderCursor(cm, noSymbol: false)
        isKeyword = false
      }
      guard let word else {
        showConfirm(cm, .text("No word under cursor"))
        clearInputState(cm)
        return
      }
      var query = cm.getLine(word.start.line).substring(word.start.ch, word.end.ch)
      if isKeyword && wholeWordOnly == true {
        query = "\\b" + query + "\\b"
      } else {
        query = escapeRegex(query)
      }

      // * and # move the cursor to the word before the motion
      vimGlobalState.jumpList.cachedCursor = cm.getCursor()
      cm.setCursor(word.start)

      handleQuery(query, true /* ignoreCase */, false /* smartCase */)
    default:
      break
    }
  }

  func processEx(_ cm: Editor, _ vim: VimState, _ command: KeyCommand) {
    func onPromptClose(_ input: String) {
      vimGlobalState.exCommandHistoryController.pushInput(input)
      vimGlobalState.exCommandHistoryController.reset()
      exCommandDispatcher.processCommand(cm, input)
      if cm.state.vim != nil { clearInputState(cm) }
      clearSearchHighlight(cm)
    }
    func onPromptKeyDown(_ e: KeyEvent, _ inputIn: String, _ close: @escaping (String?) -> Void) -> Bool {
      var input = inputIn
      let keyName = vimKeyFromEvent(e)
      if keyName == "<Esc>" || keyName == "<C-c>" || keyName == "<C-[>" ||
          (keyName == "<BS>" && input == "") {
        vimGlobalState.exCommandHistoryController.pushInput(input)
        vimGlobalState.exCommandHistoryController.reset()
        e.stopPropagation(); e.preventDefault()
        clearInputState(cm)
        clearSearchHighlight(cm)
        close(nil)
        cm.focus()
      }
      if keyName == "<Up>" || keyName == "<Down>" {
        e.stopPropagation(); e.preventDefault()
        let up = keyName == "<Up>"
        let offset = e.target?.selectionEnd ?? 0
        input = vimGlobalState.exCommandHistoryController.nextMatch(input, up) ?? ""
        close(input)
        if offset != 0, let target = e.target {
          target.selectionStart = min(offset, target.value.length)
          target.selectionEnd = target.selectionStart
        }
      } else if keyName == "<C-u>" {
        e.stopPropagation(); e.preventDefault()
        close("")
      } else if let keyName, !keyName.isEmpty, keyName != "<Left>", keyName != "<Right>" {
        vimGlobalState.exCommandHistoryController.reset()
      }
      return false
    }
    func onPromptKeyUp(_ e: KeyEvent, _ query: String, _ close: @escaping (String?) -> Void) {
      let inputStream = StringStream(query)
      let params = ExParams()
      do {
        try exCommandDispatcher.parseInput_(cm, inputStream, params)
        if params.commandName != "s" {
          clearSearchHighlight(cm)
          return
        }
        guard let command = exCommandDispatcher.matchCommand_(params.commandName ?? "") else { return }
        exCommandDispatcher.parseCommandArgs_(inputStream, params, command)
        guard let argString = params.argString, !argString.isEmpty else { return }
        let regex = parseQuery(argString.slice(1), true, true)
        if let regex { highlightSearchMatches(cm, regex) }
      } catch {
      }
    }
    if command.type == "keyToEx" {
      exCommandDispatcher.processCommand(cm, command.exArgs?.input ?? "")
    } else {
      let promptOptions = PromptOptions(
        onClose: onPromptClose,
        prefix: .text(":"),
        onKeyUp: onPromptKeyUp,
        onKeyDown: onPromptKeyDown
      )
      if vim.visualMode {
        promptOptions.value = "'<,'>"
        promptOptions.selectValueOnOpen = false
      } else {
        let `repeat` = vim.inputState.getRepeat()
        if `repeat` > 1 {
          promptOptions.value = ".,.+" + String(`repeat` - 1)
          promptOptions.selectValueOnOpen = false
        }
      }
      showPrompt(cm, promptOptions)
    }
  }

  func evalInput(_ cm: Editor, _ vim: VimState) {
    let inputState = vim.inputState
    let motion = inputState.motion
    let motionArgs = inputState.motionArgs ?? Args(repeat: 1)
    let `operator` = inputState.operator
    let operatorArgs = inputState.operatorArgs ?? Args()
    let registerName = inputState.registerName
    var sel = vim.sel
    let origHead = copyCursor(vim.visualMode ? clipCursorToContent(cm, sel.head) : cm.getCursor("head"))
    let origAnchor = copyCursor(vim.visualMode ? clipCursorToContent(cm, sel.anchor) : cm.getCursor("anchor"))
    let oldHead = copyCursor(origHead)
    let oldAnchor = copyCursor(origAnchor)
    var newHead: Pos?, newAnchor: Pos?
    var `repeat`: Int
    if `operator` != nil {
      recordLastEdit(vim, inputState)
    }
    if let repeatOverride = inputState.repeatOverride {
      `repeat` = repeatOverride
    } else {
      `repeat` = inputState.getRepeat()
    }
    if `repeat` > 0 && motionArgs.explicitRepeat == true {
      motionArgs.repeatIsExplicit = true
    } else if motionArgs.noRepeat == true ||
        (motionArgs.explicitRepeat != true && `repeat` == 0) {
      `repeat` = 1
      motionArgs.repeatIsExplicit = false
    }
    if let c = inputState.selectedCharacter, !c.isEmpty {
      motionArgs.selectedCharacter = c
      operatorArgs.selectedCharacter = c
    }
    motionArgs.repeat = `repeat`
    clearInputState(cm)
    if let motion {
      let motionResult = motions[motion]!(cm, origHead, motionArgs, vim, inputState)
      vim.lastMotion = motions[motion]
      vim.lastMotionName = motion
      guard let motionResult else {
        return
      }
      if motionArgs.toJumplist == true {
        let jumpList = vimGlobalState.jumpList
        let resultPos: Pos
        switch motionResult {
        case .pos(let p): resultPos = p
        case .range(_, let h): resultPos = h
        }
        if let cachedCursor = jumpList.cachedCursor {
          recordJumpPosition(cm, cachedCursor, resultPos)
          jumpList.cachedCursor = nil
        } else {
          recordJumpPosition(cm, origHead, resultPos)
        }
      }
      var head: Pos
      switch motionResult {
      case .range(let a, let h):
        newAnchor = a
        head = h
      case .pos(let p):
        head = p
      }
      if vim.visualMode {
        /* JavaScript's Infinity stays Infinity when a column is taken from it (expandSelection's -1 after $, as in
           <C-v>G$as); its stand-in, Int.max / 2, does not */
        if !(vim.visualBlock && head.ch >= Int.max / 4) {
          head = clipCursorToContent(cm, head, oldHead)
        }
        if let a = newAnchor {
          newAnchor = clipCursorToContent(cm, a)
        }
        let anchor = newAnchor ?? oldAnchor
        newAnchor = anchor
        sel.anchor = anchor
        sel.head = head
        updateCmSelection(cm)
        updateMark(cm, vim, "<",
            cursorIsBefore(anchor, head) ? anchor
                : head)
        updateMark(cm, vim, ">",
            cursorIsBefore(anchor, head) ? head
                : anchor)
      } else if `operator` == nil {
        head = clipCursorToContent(cm, head, oldHead)
        cm.setCursor(head.line, head.ch)
      }
      newHead = head
    }
    if let `operator` {
      if let lastSel = operatorArgs.lastSel {
        newAnchor = oldAnchor
        let lineOffset = abs(lastSel.head.line - lastSel.anchor.line)
        let chOffset = abs(lastSel.head.ch - lastSel.anchor.ch)
        if lastSel.visualLine {
          newHead = Pos(oldAnchor.line + lineOffset, oldAnchor.ch)
        } else if lastSel.visualBlock {
          newHead = Pos(oldAnchor.line + lineOffset, oldAnchor.ch + chOffset)
        } else if lastSel.head.line == lastSel.anchor.line {
          newHead = Pos(oldAnchor.line, oldAnchor.ch + chOffset)
        } else {
          newHead = Pos(oldAnchor.line + lineOffset, oldAnchor.ch)
        }
        vim.visualMode = true
        vim.visualLine = lastSel.visualLine
        vim.visualBlock = lastSel.visualBlock
        vim.sel = Sel(
          anchor: newAnchor!,
          head: newHead!
        )
        sel = vim.sel
        updateCmSelection(cm)
      } else if vim.visualMode {
        operatorArgs.lastSel = LastSel(
          head: copyCursor(sel.head),
          anchor: copyCursor(sel.anchor),
          visualLine: vim.visualLine,
          visualBlock: vim.visualBlock
        )
      }
      let linewise: Bool?
      var mode: String
      let cmSel: (ranges: [CMRange], primary: Int)
      if vim.visualMode {
        let curStart = cursorMin(sel.head, sel.anchor)
        let curEnd = cursorMax(sel.head, sel.anchor)
        linewise = vim.visualLine ? true : operatorArgs.linewise
        mode = vim.visualBlock ? "block" :
                linewise == true ? "line" :
                "char"
        let newPositions = updateSelectionForSurrogateCharacters(cm, curStart, curEnd)
        cmSel = makeCmSelection(cm, Sel(
          anchor: newPositions.start,
          head: newPositions.end
        ), mode)
        if linewise == true {
          let ranges = cmSel.ranges
          if mode == "block" {
            for i in 0..<ranges.count {
              ranges[i].head.ch = lineLength(cm, ranges[i].head.line)
            }
          } else if mode == "line" {
            ranges[0].head = Pos(ranges[0].head.line + 1, 0)
          }
        }
      } else {
        var curStart = copyCursor(newAnchor ?? oldAnchor)
        var curEnd = copyCursor(newHead ?? oldHead)
        if cursorIsBefore(curEnd, curStart) {
          let tmp = curStart
          curStart = curEnd
          curEnd = tmp
        }
        linewise = motionArgs.linewise == true ? motionArgs.linewise : operatorArgs.linewise
        if linewise == true {
          expandSelectionToLine(cm, curStart, curEnd)
        } else if motionArgs.forward == true {
          clipToLine(cm, curStart, curEnd)
        }
        mode = "char"
        let exclusive = motionArgs.inclusive != true || linewise == true
        let newPositions = updateSelectionForSurrogateCharacters(cm, curStart, curEnd)
        cmSel = makeCmSelection(cm, Sel(
          anchor: newPositions.start,
          head: newPositions.end
        ), mode, exclusive)
      }
      cm.setSelections(cmSel.ranges, cmSel.primary)
      vim.lastMotion = nil
      vim.lastMotionName = nil
      operatorArgs.repeat = `repeat` // For indent in visual mode.
      operatorArgs.registerName = registerName
      operatorArgs.linewise = linewise
      let operatorMoveTo = operators[`operator`]!(
        cm, operatorArgs, cmSel.ranges, oldAnchor, newHead)
      if vim.visualMode {
        exitVisualMode(cm, operatorMoveTo != nil)
      }
      if let operatorMoveTo {
        cm.setCursor(operatorMoveTo)
      }
    }
  }

  func recordLastEdit(_ vim: VimState, _ inputState: InputState, _ actionCommand: KeyCommand? = nil) {
    let macroModeState = vimGlobalState.macroModeState
    if macroModeState.isPlaying {
      macroModeState.playedEdit = (inputState, actionCommand)
      return
    }
    vim.lastEditInputState = inputState
    vim.lastEditActionCommand = actionCommand
    macroModeState.lastInsertModeChanges.changes = InsertChanges()
    macroModeState.lastInsertModeChanges.expectCursorActivityForChange = false
    macroModeState.lastInsertModeChanges.visualBlock = vim.visualBlock ? vim.sel.head.line - vim.sel.anchor.line : 0
  }
}
