/* leaving insert mode, mappings, macros, the change and cursor listeners, repeating the last edit, several
   selections, vim.js 6681–7164 */
import Foundation

extension Vim {
  func setUpInsertMode() {
    // milliseconds, for a two-key Esc mapping
    defineOption("insertModeEscKeysTimeout", .number(200), "number")
  }

  func exitInsertMode(_ cm: Editor, _ keepCursor: Bool? = nil) {
    let vim = cm.state.vim!
    let macroModeState = vimGlobalState.macroModeState
    let insertModeChangeRegister = vimGlobalState.registerController.getRegister(".")
    let isPlaying = macroModeState.isPlaying
    let lastChange = macroModeState.lastInsertModeChanges
    if !isPlaying {
      cm.off("change", onChangeListener)
      vim.insertEnd?.clear()
      vim.insertEnd = nil
      cm.getInputField().off("keydown", onKeyEventTargetKeyDownListener)
    }
    if !isPlaying, let insertModeRepeat = vim.insertModeRepeat, insertModeRepeat > 1 {
      repeatLastEdit(cm, vim, insertModeRepeat - 1,
          true /* repeatForInsert */)
      /* vim.js reads it again, which the repeated edit has set anew (to 1 for 3o): . after 3ofoo<Esc> adds one line,
         Vim three */
      vim.lastEditInputState?.repeatOverride = Vim.likeVimJS ? vim.insertModeRepeat : insertModeRepeat
    }
    vim.insertModeRepeat = nil
    vim.insertMode = false
    if keepCursor != true {
      cm.setCursor(cm.getCursor().line, cm.getCursor().ch - 1)
    }
    cm.setOption("keyMap", .string("vim"))
    cm.setOption("disableInput", .bool(true))
    cm.toggleOverwrite(false)
    insertModeChangeRegister.setText(Vim.likeVimJS ? lastChange.changes.items.map(insertMode_joinPart).joined() : insertedText(lastChange.changes))
    cm.signal("vim-mode-change", ModeChange(mode: "normal"))
    if macroModeState.isRecording {
      logInsertModeChange(macroModeState)
    }
  }

  /* as Array.prototype.join writes a change: [text, offset] as "text,offset", a key as "[object Object]" */
  private func insertMode_joinPart(_ change: InsertChange) -> String {
    switch change {
    case .text(let s): return s
    case .textAt(let s, let offset): return offset.map { s + "," + String($0) } ?? s
    case .key: return "[object Object]"
    }
  }

  /* as Vim's ". register: the text the insert left, its changes played over an empty line, where vim.js writes
     "[object Object]" for a key. Write.md: a text put in with the cursor before its end (a typed pair) leaves the
     cursor there, a step over moves it on, Backspace and Delete take the letter before and after it. */
  private func insertedText(_ changes: InsertChanges) -> String {
    var text: [Character] = [], cursor = 0
    for change in changes.items {
      switch change {
      case .text(let s):
        text.insert(contentsOf: s, at: cursor)
        cursor += s.count
      case .textAt(let s, let offset):
        text.insert(contentsOf: s, at: cursor)
        cursor = min(text.count, max(0, cursor + s.count - (offset ?? 0)))
      case .key(let key):
        if key.keyName.contains("Backspace"), cursor > 0 {
          text.remove(at: cursor - 1)
          cursor -= 1
        } else if key.keyName.contains("Delete"), cursor < text.count {
          text.remove(at: cursor)
        }
      }
    }
    return String(text)
  }

  func _mapCommand(_ command: KeyCommand) {
    defaultKeymap.insert(command, at: 0)
    if !command.keys.isEmpty { addUsedKeys(command.keys) }
  }

  func addUsedKeys(_ keys: String) {
    keys.split(RegExp(lit: #"(<(?:[CSMA]-)*\w+>|.)"#, "i")).forEach { part in
      if !part.isEmpty {
        if usedKeys[part] == nil || usedKeys[part] == 0 { usedKeys[part] = 0 }
        usedKeys[part]! += 1
      }
    }
  }

  func removeUsedKeys(_ keys: String) {
    keys.split(RegExp(lit: #"(<(?:[CSMA]-)*\w+>|.)"#, "i")).forEach { part in
      if let n = usedKeys[part], n != 0 {
        usedKeys[part] = n - 1
      }
    }
  }

  func mapCommand(_ keys: String, _ type: String, _ name: String, _ args: Args?, _ extra: ((KeyCommand) -> Void)? = nil) {
    let command = KeyCommand(keys: keys, type: type)
    switch type {
    case "motion": command.motion = name; command.motionArgs = args
    case "operator": command.operator = name; command.operatorArgs = args
    case "action": command.action = name; command.actionArgs = args
    case "operatorMotion": command.operatorMotionArgs = args
    case "search": command.searchArgs = args
    default: break
    }
    extra?(command)
    _mapCommand(command)
  }

  func executeMacroRegister(_ cm: Editor, _ vim: VimState, _ macroModeState: MacroModeState, _ registerName: String) {
    let register = vimGlobalState.registerController.getRegister(registerName)
    if registerName == ":" {
      // the last Ex command
      if let first = register.keyBuffer.first, !first.isEmpty {
        exCommandDispatcher.processCommand(cm, first)
      }
      macroModeState.isPlaying = false
      return
    }
    let keyBuffer = register.keyBuffer
    var imc = 0
    macroModeState.isPlaying = true
    macroModeState.playedEdit = nil
    macroModeState.replaySearchQueries = register.searchQueries
    for i in 0..<keyBuffer.count {
      let text = keyBuffer[i]
      let keyRe = RegExp(lit: #"<(?:[CSMA]-)*\w+>|."#, "gi")
      while let match = keyRe.exec(text) {
        let key = match[0]!
        handleKey(cm, key, "macro")
        if unwindingKeys { macroModeState.isPlaying = false; return }
        if vim.insertMode {
          guard imc < register.insertModeChanges.count else {
            macroModeState.isPlaying = false
            return
          }
          let changes = register.insertModeChanges[imc].changes
          imc += 1
          vimGlobalState.macroModeState.lastInsertModeChanges.changes = changes
          repeatInsertModeChanges(cm, changes, 1)
          /* Vim does a counted insert in a macro (3Ax) as many times; vim.js once, as its exitInsertMode skips the
             count while a macro plays */
          if !Vim.likeVimJS, let n = vim.insertModeRepeat, n > 1, let (input, action) = macroModeState.playedEdit {
            let (lastInput, lastAction) = (vim.lastEditInputState, vim.lastEditActionCommand)
            vim.lastEditInputState = input
            vim.lastEditActionCommand = action
            repeatLastEdit(cm, vim, n - 1, true /* repeatForInsert */)
            vim.lastEditInputState = lastInput
            vim.lastEditActionCommand = lastAction
            macroModeState.isPlaying = true   /* repeatLastEdit ends it */
          }
          exitInsertMode(cm)
        }
      }
    }
    macroModeState.isPlaying = false
  }

  func logKey(_ macroModeState: MacroModeState, _ key: String) {
    if macroModeState.isPlaying { return }
    let registerName = macroModeState.latestRegister
    let register = vimGlobalState.registerController.getRegister(registerName)
    register.pushText(key)
  }

  func logInsertModeChange(_ macroModeState: MacroModeState) {
    if macroModeState.isPlaying { return }
    let registerName = macroModeState.latestRegister
    let register = vimGlobalState.registerController.getRegister(registerName)
    register.pushInsertModeChanges(macroModeState.lastInsertModeChanges)
  }

  func logSearchQuery(_ macroModeState: MacroModeState, _ query: String) {
    if macroModeState.isPlaying { return }
    let registerName = macroModeState.latestRegister
    let register = vimGlobalState.registerController.getRegister(registerName)
    register.pushSearchQuery(query)
  }

  func onChange(_ cm: Editor, _ changeObj: Change) {
    let macroModeState = vimGlobalState.macroModeState
    let lastChange = macroModeState.lastInsertModeChanges
    if !macroModeState.isPlaying {
      let vim = cm.state.vim
      var changeObj: Change? = changeObj
      while let change = changeObj {
        lastChange.expectCursorActivityForChange = true
        if (lastChange.ignoreCount ?? 0) > 1 {
          lastChange.ignoreCount! -= 1
        } else if change.origin == "+input" || change.origin == "paste"
            || change.origin == nil /* only in testing */ {
          let selectionCount = cm.listSelections().count
          if selectionCount > 1 {
            lastChange.ignoreCount = selectionCount
          }
          var text = change.text.joined(separator: "\n")
          if lastChange.maybeReset == true {
            lastChange.changes = InsertChanges()
            lastChange.maybeReset = false
          }
          // Write.md: a change the editor made for a typed key, recorded as what the key did
          if let recorded = lastChange.nextChangeRecordedAs, change.origin == "+input" {
            lastChange.nextChangeRecordedAs = nil
            recorded.forEach(lastChange.changes.append)
            text = ""
          }
          if !text.isEmpty {
            if cm.state.overwrite && !text.includes("\n") {
              lastChange.changes.append(.textAt(text, nil))
            } else {
              if text.length > 1 {
                let insertEnd = vim?.insertEnd?.find()
                let cursor = cm.getCursor()
                if let insertEnd, insertEnd.line == cursor.line {
                  let offset = insertEnd.ch - cursor.ch
                  if offset > 0 && offset < text.length {
                    lastChange.changes.append(.textAt(text, offset))
                    text = ""
                  }
                }
              }
              if !text.isEmpty { lastChange.changes.append(.text(text)) }
            }
          }
        }
        changeObj = change.next
      }
    }
  }

  func onCursorActivity(_ cm: Editor) {
    let vim = cm.state.vim!
    if vim.insertMode {
      let macroModeState = vimGlobalState.macroModeState
      if macroModeState.isPlaying { return }
      let lastChange = macroModeState.lastInsertModeChanges
      if lastChange.expectCursorActivityForChange {
        lastChange.expectCursorActivityForChange = false
      } else if lastChange.keepThroughMove {
        lastChange.keepThroughMove = false
      } else {
        lastChange.maybeReset = true
        vim.insertEnd?.clear()
        vim.insertEnd = cm.setBookmark(cm.getCursor(), insertLeft: true)
      }
    } else if cm.curOp?.isVimOp != true {
      handleExternalSelection(cm, vim)
    }
  }

  func handleExternalSelection(_ cm: Editor, _ vim: VimState) {
    var anchor = cm.getCursor("anchor")
    var head = cm.getCursor("head")
    if vim.visualMode && !cm.somethingSelected() {
      exitVisualMode(cm, false)
    } else if !vim.visualMode && !vim.insertMode && cm.somethingSelected() {
      vim.visualMode = true
      vim.visualLine = false
      cm.signal("vim-mode-change", ModeChange(mode: "visual"))
    }
    if vim.visualMode {
      let headOffset = !cursorIsBefore(head, anchor) ? -1 : 0
      let anchorOffset = cursorIsBefore(head, anchor) ? -1 : 0
      head = offsetCursor(head, 0, headOffset)
      anchor = offsetCursor(anchor, 0, anchorOffset)
      vim.sel = Sel(
        anchor: anchor,
        head: head
      )
      updateMark(cm, vim, "<", cursorMin(head, anchor))
      updateMark(cm, vim, ">", cursorMax(head, anchor))
    } else if !vim.insertMode {
      vim.lastHPos = cm.getCursor().ch
    }
  }

  func onKeyEventTargetKeyDown(_ e: KeyEvent) {
    let macroModeState = vimGlobalState.macroModeState
    let lastChange = macroModeState.lastInsertModeChanges
    let keyName = e.key
    if keyName.isEmpty { return }

    if keyName.indexOf("Delete") != -1 || keyName.indexOf("Backspace") != -1 {
      if lastChange.maybeReset == true {
        lastChange.changes = InsertChanges()
        lastChange.maybeReset = false
      }
      lastChange.changes.append(.key(InsertModeKey(keyName, e)))
    }
  }

  /// Write.md: what an editor did for a key typed in insert mode beyond the text and the cursor AppKit reports, recorded
  /// for `.` and macros as the key's own doing. `replacingNextChange` puts `changes` in place of the next typed change
  /// (a pair put in with the caret between); otherwise they are added now (a closing character stepped over, the
  /// partner of a pair taken with its opener).
  func recordTyped(_ changes: [InsertChange], replacingNextChange: Bool) {
    let macroModeState = vimGlobalState.macroModeState
    guard !macroModeState.isPlaying else { return }
    let lastChange = macroModeState.lastInsertModeChanges
    lastChange.keepThroughMove = true
    if replacingNextChange { lastChange.nextChangeRecordedAs = changes; return }
    if lastChange.maybeReset == true {
      lastChange.changes = InsertChanges()
      lastChange.maybeReset = false
    }
    changes.forEach(lastChange.changes.append)
  }

  /// Write.md: a typed key is over; what `recordTyped` set up for it is not carried to the next.
  func endTypedKey() {
    let lastChange = vimGlobalState.macroModeState.lastInsertModeChanges
    lastChange.keepThroughMove = false
    lastChange.nextChangeRecordedAs = nil
  }

  /// repeatForInsert: called by exitInsertMode, to repeat an insert made with a count.
  func repeatLastEdit(_ cm: Editor, _ vim: VimState, _ repeat: Int, _ repeatForInsert: Bool) {
    let macroModeState = vimGlobalState.macroModeState
    macroModeState.isPlaying = true
    let lastAction = vim.lastEditActionCommand
    let cachedInputState = vim.inputState
    func repeatCommand() {
      if let lastAction {
        processAction(cm, vim, lastAction)
      } else {
        evalInput(cm, vim)
      }
    }
    func repeatInsert(_ repeatIn: Int) {
      if macroModeState.lastInsertModeChanges.changes.count > 0 {
        // as Vim: a repeated cw does not repeat its insert
        let `repeat` = vim.lastEditActionCommand == nil ? 1 : repeatIn
        let changeObject = macroModeState.lastInsertModeChanges
        repeatInsertModeChanges(cm, changeObject.changes, `repeat`)
      }
    }
    vim.inputState = vim.lastEditInputState ?? InputState()
    if let lastAction, lastAction.interlaceInsertRepeat == true {
      // so that each insertion of o and O has a line of its own
      for _ in 0..<max(0, `repeat`) {
        repeatCommand()
        repeatInsert(1)
      }
    } else {
      if !repeatForInsert {
        // else a repeated I leaves the cursor one insert to the left
        repeatCommand()
      }
      repeatInsert(`repeat`)
    }
    vim.inputState = cachedInputState
    if vim.insertMode && !repeatForInsert {
      // with repeatForInsert, an exitInsertMode lower on the stack exits it
      exitInsertMode(cm)
    }
    macroModeState.isPlaying = false
  }

  func sendCmKey(_ cm: Editor, _ key: String) {
    Editor.lookupKey(key) { binding in
      binding(cm)
    }
  }

  func repeatInsertModeChanges(_ cm: Editor, _ changes: InsertChanges, _ repeat: Int) {
    var `repeat` = `repeat`
    let head = cm.getCursor("head")
    let visualBlock = vimGlobalState.macroModeState.lastInsertModeChanges.visualBlock ?? 0
    if visualBlock != 0 {
      selectForInsert(cm, head, visualBlock + 1)
      `repeat` = cm.listSelections().count
      cm.setCursor(head)
    }
    for i in 0..<max(0, `repeat`) {
      if visualBlock != 0 {
        cm.setCursor(offsetCursor(head, i, 0))
      }
      var j = 0
      while j < changes.count { /* the length read at each step, as vim.js's loop reads it */
        let change = changes.items[j]
        j += 1
        switch change {
        case .key(let k):
          sendCmKey(cm, k.keyName)
        case .text(let s):
          cm.replaceSelection(s)
        case .textAt(let s, let offset):
          let start = cm.getCursor()
          let end = offsetCursor(start, 0, s.length - (offset ?? 0))
          cm.replaceRange(s, start, (offset ?? 0) != 0 ? start : end)
          cm.setCursor(end)
        }
      }
    }
    if visualBlock != 0 {
      cm.setCursor(offsetCursor(head, 0, 1))
    }
  }

  // multiselect support
  func cloneVimState(_ state: VimState) -> VimState {
    let n = VimState()
    n.onPasteFn = state.onPasteFn
    n.insertModeReturn = state.insertModeReturn
    n.visualBlock = state.visualBlock
    n.marks = state.marks
    n.visualMode = state.visualMode
    n.insertMode = state.insertMode
    n.lastSelection = state.lastSelection
    n.searchState_ = state.searchState_.map(insertMode_cloneSearchState)
    n.lastEditActionCommand = state.lastEditActionCommand
    n.lastPastedText = state.lastPastedText
    n.lastMotion = state.lastMotion
    n.lastMotionName = state.lastMotionName
    n.options = state.options
    n.lastEditInputState = state.lastEditInputState.map(insertMode_cloneInputState)
    n.inputState = insertMode_cloneInputState(state.inputState)
    n.visualLine = state.visualLine
    n.insertModeRepeat = state.insertModeRepeat
    n.lastHSPos = state.lastHSPos
    n.lastHPos = state.lastHPos
    n.wasInVisualBlock = state.wasInVisualBlock
    n.status = state.status
    n.exMode = state.exMode
    n.mode = state.mode
    n.expectLiteralNext = state.expectLiteralNext
    n.sel = Sel(
      anchor: copyCursor(state.sel.anchor),
      head: copyCursor(state.sel.head)
    )
    return n
  }
  /* as vim.js's cloneVimState copies an object: a new one with the same fields */
  private func insertMode_cloneInputState(_ s: InputState) -> InputState {
    let n = InputState()
    n.prefixRepeat = s.prefixRepeat
    n.motionRepeat = s.motionRepeat
    n.operator = s.operator
    n.operatorArgs = s.operatorArgs
    n.motion = s.motion
    n.motionArgs = s.motionArgs
    n.keyBuffer = s.keyBuffer
    n.registerName = s.registerName
    n.changeQueue = s.changeQueue.map { q in
      let c = ChangeQueue()
      c.removed = q.removed
      c.inserted = q.inserted
      return c
    }
    n.operatorShortcut = s.operatorShortcut
    n.selectedCharacter = s.selectedCharacter
    n.repeatOverride = s.repeatOverride
    n.changeQueueList = s.changeQueueList
    return n
  }
  private func insertMode_cloneSearchState(_ s: SearchState) -> SearchState {
    let n = SearchState(self)
    n.highlightTimeout = s.highlightTimeout
    n.searchOverlay = s.searchOverlay
    n.annotate = s.annotate
    return n
  }

  func multiSelectHandleKey(_ cm: Editor, _ key: String, _ origin: String? = nil) -> Bool? {
    var isHandled: Bool? = false
    let vim = maybeInitVimState(cm)
    let visualBlock = vim.visualBlock || vim.wasInVisualBlock == true

    if let close = cm.state.closeVimNotification {
      cm.state.closeVimNotification = nil
      close()
      if key == "<CR>" {
        clearInputState(cm)
        return true
      }
    }

    let wasMultiselect = cm.isInMultiSelectMode()
    if vim.wasInVisualBlock == true && !wasMultiselect {
      vim.wasInVisualBlock = false
    } else if wasMultiselect && vim.visualBlock {
      vim.wasInVisualBlock = true
    }

    if key == "<Esc>" && !vim.insertMode && !vim.visualMode && wasMultiselect && vim.status == "<Esc>" {
      clearInputState(cm)
    } else if visualBlock || !wasMultiselect {
      isHandled = handleKey(cm, key, origin)
    } else {
      let old = cloneVimState(vim)
      var changeQueueList = vim.inputState.changeQueueList ?? []

      cm.operation {
        cm.curOp?.isVimOp = true
        var index = 0
        cm.forEachSelection {
          cm.state.vim!.inputState.changeQueue = index < changeQueueList.count ? changeQueueList[index] : nil
          var head = cm.getCursor("head")
          var anchor = cm.getCursor("anchor")
          let headOffset = !cursorIsBefore(head, anchor) ? -1 : 0
          let anchorOffset = cursorIsBefore(head, anchor) ? -1 : 0
          head = offsetCursor(head, 0, headOffset)
          anchor = offsetCursor(anchor, 0, anchorOffset)
          cm.state.vim!.sel.head = head
          cm.state.vim!.sel.anchor = anchor

          isHandled = handleKey(cm, key, origin)
          if cm.virtualSelection != nil {
            while changeQueueList.count <= index { changeQueueList.append(nil) }
            changeQueueList[index] = cm.state.vim!.inputState.changeQueue
            /* the marks and the options are one object every clone shares */
            let cur = cm.state.vim!
            vim.marks = cur.marks; old.marks = cur.marks
            vim.options = cur.options; old.options = cur.options
            cm.state.vim = cloneVimState(old)
          }
          index += 1
        }
        if cm.curOp?.cursorActivity == true && isHandled != true {
          cm.curOp!.cursorActivity = false
        }
        cm.state.vim = vim
        vim.inputState.changeQueueList = changeQueueList
        vim.inputState.changeQueue = nil
      }
    }
    // some commands may bring visualMode and selection out of sync
    if isHandled == true && !vim.visualMode && !vim.insertMode && vim.visualMode != cm.somethingSelected() {
      handleExternalSelection(cm, vim)
    }
    return isHandled
  }
}
