/* vim.js 1–1591 but the keymap: the options, the state, vimApi, the key-to-key mappings and the virtual prompt, keys
   from events, langmaps */
import Foundation

/// Kept on doKeyToKey's stack by identity, so that a mapping never runs itself.
protocol KeyToKeySource: AnyObject { var noremap: Bool? { get } }
extension KeyCommand: KeyToKeySource {}
extension ExCommandDefinition: KeyToKeySource {}
final class NoremapFlag: KeyToKeySource {
  let noremap: Bool?
  init(_ noremap: Bool? = nil) { self.noremap = noremap }
}

private enum KeyAnswer { case bool(Bool), command(KeyCommand), none }

extension Vim {
  func setUpOptions() {
    defineOption("filetype", nil, "string", ["ft"]) { name, cm in
      /* CodeMirror's mode */
      guard let cm else { return nil }
      if let name {
        cm.setOption("mode", .string(name.description == "" ? "null" : name.description))
        return nil
      }
      let mode = cm.getOption("mode")
      return mode?.description == "null" ? .string("") : mode
    }
    defineOption("textwidth", .number(80), "number", ["tw"]) { width, cm in
      guard let cm else { return nil }
      guard let width else { return cm.getOption("textwidth") }
      let column = ((width.number ?? .nan) + 0.5).rounded(.down)  /* Math.round: NaN for what is no number */
      if column > 1 { cm.setOption("textwidth", .number(column)) }
      return nil
    }
    defineOption("langmap", nil, "string", ["lmap"]) { [unowned self] name, _ in
      guard let name else { return .string(self.langmap.string) }
      self.updateLangmap(name.description)
      return nil
    }
  }

  @discardableResult
  func updateSelectionForSurrogateCharacters(_ cm: Editor, _ curStart: Pos, _ curEnd: Pos) -> (start: Pos, end: Pos) {
    if curStart.line == curEnd.line && curStart.ch >= curEnd.ch - 1 {
      let text = cm.getLine(curStart.line)
      if let charCode = text.charCodeAt(curStart.ch), 0xD800 <= charCode && charCode <= 0xD8FF { curEnd.ch += 1 }
    }
    return (curStart, curEnd)
  }

  func enterVimMode(_ cm: Editor) {
    cm.setOption("disableInput", .bool(true))
    cm.setOption("showCursorWhenSelecting", .bool(false))
    cm.signal("vim-mode-change", ModeChange(mode: "normal"))
    cm.on("cursorActivity", onCursorActivityListener)
    maybeInitVimState(cm)
    cm.getInputField().on("paste", getOnPasteFn(cm))
  }

  func leaveVimMode(_ cm: Editor) {
    cm.setOption("disableInput", .bool(false))
    cm.off("cursorActivity", onCursorActivityListener)
    cm.getInputField().off("paste", getOnPasteFn(cm))
    cm.state.vim = nil
    if highlightTimeout != 0 { clearTimeout(highlightTimeout) }
  }

  func getOnPasteFn(_ cm: Editor) -> Listener {
    let vim = cm.state.vim!
    if vim.onPasteFn == nil {
      vim.onPasteFn = Listener { [unowned self, weak cm, weak vim] _ in
        guard let cm, let vim else { return }
        if !vim.insertMode {
          cm.setCursor(self.offsetCursor(cm.getCursor(), 0, 1))
          self.actions["enterInsertMode"]!(cm, Args(), vim)
        }
      }
    }
    return vim.onPasteFn!
  }

  func isLine(_ cm: Editor, _ line: Int) -> Bool { line >= cm.firstLine() && line <= cm.lastLine() }
  func isLowerCase(_ k: String) -> Bool { RegExp(lit: "^[a-z]$").test(k) }
  func isMatchableSymbol(_ k: String) -> Bool { "()[]{}".indexOf(k) != -1 }
  func isNumber(_ k: String) -> Bool { RegExp(lit: "[\\d]").test(k) }
  func isUpperCase(_ k: String) -> Bool { RegExp(lit: "^[\\p{Lu}]$", "u").test(k) }
  func isWhiteSpaceString(_ k: String) -> Bool { RegExp(lit: "^\\s*$").test(k) }
  func isEndOfSentenceSymbol(_ k: String) -> Bool { ".?!".indexOf(k) != -1 }

  func isWordCharTest(_ ch: String) -> Bool { Editor.isWordChar(ch) }
  func isSymbolCharTest(_ ch: String) -> Bool { !ch.isEmpty && !Editor.isWordChar(ch) && !RegExp(lit: "\\s").test(ch) }
  func isBigWordCharTest(_ ch: String) -> Bool { RegExp(lit: "\\S").test(ch) }
  var wordCharTest: [(String) -> Bool] { [isWordCharTest, isSymbolCharTest] }
  var bigWordCharTest: [(String) -> Bool] { [isBigWordCharTest] }

  func defineOption(_ name: String, _ defaultValue: OptionValue?, _ type: String?, _ aliases: [String]? = nil,
                           _ callback: ((OptionValue?, Editor?) -> OptionValue?)? = nil) {
    precondition(defaultValue != nil || callback != nil, "defaultValue is required unless callback is provided")
    let option = VimOption(type: type ?? "string", defaultValue: defaultValue, callback: callback)
    options[name] = option
    for alias in aliases ?? [] { options[alias] = option }
    if let defaultValue, defaultValue.truthy { setOption(name, defaultValue) }
  }

  @discardableResult
  func setOption(_ name: String, _ valueIn: OptionValue?, _ cm: Editor? = nil, _ cfg: OptionScope? = nil) -> OptionValue? {
    guard let option = options[name] else { return .error("Unknown option: " + name) }
    let scope = cfg?.scope
    var value = valueIn
    if option.type == "boolean" {
      if let v = value, v.truthy, v != .bool(true) {
        return .error("Invalid argument: " + name + "=" + v.description)
      } else if value != .bool(false) {
        value = .bool(true)
      }
    }
    if let callback = option.callback {
      if scope != "local" { _ = callback(value, nil) }
      if scope != "global", let cm { _ = callback(value, cm) }
    } else {
      if scope != "local" { option.value = option.type == "boolean" ? .bool(value?.truthy ?? false) : value }
      if scope != "global", let cm { cm.state.vim!.options[name] = OptionBox(value) }
    }
    return nil
  }

  func getOption(_ name: String, _ cm: Editor? = nil, _ cfg: OptionScope? = nil) -> OptionValue? {
    guard let option = options[name] else { return .error("Unknown option: " + name) }
    let scope = cfg?.scope
    if let callback = option.callback {
      let local = cm.flatMap { callback(nil, $0) }
      if scope != "global", let local { return local }
      if scope != "local" { return callback(nil, nil) }
      return nil
    }
    if scope != "global", let cm, let local = cm.state.vim!.options[name] { return local.value }
    return scope != "local" ? option.value : nil
  }

  @discardableResult
  func maybeInitVimState(_ cm: Editor) -> VimState {
    if cm.state.vim == nil { cm.state.vim = VimState() }
    return cm.state.vim!
  }

  func resetVimGlobalState() {
    vimGlobalState = VimGlobalState(self)
    for (_, option) in options { option.value = option.defaultValue }
  }

  /* ---------- the API (vimApi) ---------- */

  func getRegisterController() -> RegisterController { vimGlobalState.registerController }
  func map(_ lhs: String, _ rhs: String, _ ctx: String?) { exCommandDispatcher.map(lhs, rhs, ctx) }
  @discardableResult
  func unmap(_ lhs: String, _ ctx: String?) -> Bool? { exCommandDispatcher.unmap(lhs, ctx) }
  /// Will not map to key maps that are not in the default key map.
  func noremap(_ lhs: String, _ rhs: String, _ ctx: String?) { exCommandDispatcher.map(lhs, rhs, ctx, true) }
  /// nil clears every context.
  func mapclear(_ ctx: String? = nil) {
    /* fewer than the defaults once a default is unmapped: slice's negative index counts from the end, where a Swift
       range below 0 would trap */
    let actualLength = defaultKeymap.count, origLength = defaultKeymapLength
    let split = actualLength >= origLength ? actualLength - origLength : Swift.max(0, actualLength + (actualLength - origLength))
    let userKeymap = Array(defaultKeymap[0..<split])
    defaultKeymap = Array(defaultKeymap[split...])
    guard let ctx, !ctx.isEmpty else { return }
    for mapping in userKeymap.reversed() where ctx != mapping.context {
      if let context = mapping.context, !context.isEmpty {
        _mapCommand(mapping)
      } else {
        for context in ["normal", "insert", "visual"] where context != ctx {
          let newMapping = mapping.copy()
          newMapping.context = context
          _mapCommand(newMapping)
        }
      }
    }
  }
  func defineEx(_ name: String, _ prefixIn: String?, _ fn: @escaping ExFn) {
    var prefix = prefixIn ?? ""
    if prefix.isEmpty { prefix = name }
    else if name.indexOf(prefix) != 0 {
      if !suppressErrorLogging { print("(Vim.defineEx) \"\(prefix)\" is not a prefix of \"\(name)\", command not registered") }
      return
    }
    exCommands[name] = fn
    exCommandDispatcher.commandMap_[prefix] = ExCommandDefinition(name: name, shortName: prefix, type: "api")
  }
  @discardableResult
  func handleKey(_ cm: Editor, _ key: String, _ origin: String? = nil) -> Bool? {
    /* a macro replaying itself (qa@aq@a), mappings mapped to each other: vim.js goes on until JavaScript's stack
       overflows and the RangeError unwinds every level, where Swift would crash (Core/DEVIATIONS.md) */
    if unwindingKeys { return true }
    if keyDepth >= Vim.maxKeyDepth { unwindingKeys = true; return true }
    keyDepth += 1
    defer { keyDepth -= 1; if keyDepth == 0 { unwindingKeys = false } }
    return findKey(cm, key, origin)?()
  }

  /// nil when no key matched; else a function, a no-op for a partial match, which returns true.
  func findKey(_ cm: Editor, _ key: String, _ origin: String? = nil) -> (() -> Bool?)? {
    let vim = maybeInitVimState(cm)

    func handleMacroRecording() -> Bool {
      let macroModeState = vimGlobalState.macroModeState
      if macroModeState.isRecording {
        if key == "q" {
          macroModeState.exitMacroRecordMode()
          clearInputState(cm)
          return true
        }
        if origin != "mapping" { logKey(macroModeState, key) }
      }
      return false
    }
    func handleEsc() -> Bool {
      guard key == "<Esc>" else { return false }
      if vim.visualMode {
        exitVisualMode(cm)
      } else if vim.insertMode {
        exitInsertMode(cm)
      } else {
        return false
      }
      clearInputState(cm)
      return true
    }

    func handleKeyInsertMode() -> KeyAnswer {
      if handleEsc() { return .bool(true) }
      vim.inputState.keyBuffer.append(key)
      let keys = vim.inputState.keyBuffer.joined()
      let keysAreChars = key.length == 1
      let match = matchCommand(keys, defaultKeymap, vim.inputState, "insert")
      var changeQueue = vim.inputState.changeQueue

      if match.type == "none" { clearInputState(cm); return .bool(false) }
      else if match.type == "partial" {
        if match.expectLiteralNext { vim.expectLiteralNext = true }
        if let timer = lastInsertModeKeyTimer { clearTimeout(timer) }
        lastInsertModeKeyTimer = keysAreChars ? setTimeout(getOption("insertModeEscKeysTimeout")?.number ?? 0) { [unowned self, weak cm, weak vim] in
          guard let cm, let vim else { return }
          if vim.insertMode && !vim.inputState.keyBuffer.isEmpty { self.clearInputState(cm) }
        } : nil
        if keysAreChars {
          let selections = cm.listSelections()
          if changeQueue == nil || changeQueue!.removed.count != selections.count {
            changeQueue = ChangeQueue()
            vim.inputState.changeQueue = changeQueue
          }
          let queue = changeQueue!
          queue.inserted += key
          for (i, selection) in selections.enumerated() {
            let from = cursorMin(selection.anchor, selection.head)
            let to = cursorMax(selection.anchor, selection.head)
            let text = cm.getRange(from, cm.state.overwrite ? offsetCursor(to, 0, 1) : to)
            while queue.removed.count <= i { queue.removed.append("") }
            queue.removed[i] = queue.removed[i] + text
          }
        }
        return .bool(!keysAreChars)
      }
      else if match.type == "full" {
        vim.inputState.keyBuffer.removeAll()
      }
      vim.expectLiteralNext = false

      if let timer = lastInsertModeKeyTimer { clearTimeout(timer) }
      if match.command != nil, let changeQueue {
        let selections = cm.listSelections()
        for (i, selection) in selections.enumerated() {
          let here = selection.head
          cm.replaceRange(i < changeQueue.removed.count ? changeQueue.removed[i] : "",
                          offsetCursor(here, 0, -changeQueue.inserted.length), here, "+input")
        }
        vimGlobalState.macroModeState.lastInsertModeChanges.changes.popLast()
      }
      if match.command == nil { clearInputState(cm) }
      return match.command.map { .command($0) } ?? .none
    }

    func handleKeyNonInsertMode() -> KeyAnswer {
      if handleMacroRecording() || handleEsc() { return .bool(true) }

      vim.inputState.keyBuffer.append(key)
      let keys = vim.inputState.keyBuffer.joined()
      if RegExp(lit: "^[1-9]\\d*$").test(keys) { return .bool(true) }

      guard var keysMatcher = RegExp(lit: "^(\\d*)(.*)$").exec(keys) else { clearInputState(cm); return .bool(false) }
      let context = vim.visualMode ? "visual" : "normal"
      var mainKey = keysMatcher[2].flatMap { $0.isEmpty ? nil : $0 } ?? keysMatcher[1] ?? ""
      if let shortcut = vim.inputState.operatorShortcut, !shortcut.isEmpty, shortcut.slice(-1) == mainKey {
        /* operators of several keys act linewise by repeating only the last character */
        mainKey = shortcut
      }
      let match = matchCommand(mainKey, defaultKeymap, vim.inputState, context)
      if match.type == "none" { clearInputState(cm); return .bool(false) }
      else if match.type == "partial" {
        if match.expectLiteralNext { vim.expectLiteralNext = true }
        return .bool(true)
      }
      else if match.type == "clear" { clearInputState(cm); return .bool(true) }
      vim.expectLiteralNext = false

      vim.inputState.keyBuffer.removeAll()
      keysMatcher = RegExp(lit: "^(\\d*)(.*)$").exec(keys)!
      if let digits = keysMatcher[1], !digits.isEmpty, digits != "0" { vim.inputState.pushRepeatDigit(digits) }
      return match.command.map { .command($0) } ?? .none
    }

    let answer = vim.insertMode ? handleKeyInsertMode() : handleKeyNonInsertMode()
    switch answer {
    case .bool(false):
      return !vim.insertMode && (key.length == 1 || (Editor.isMac && RegExp(lit: "<A-.>").test(key))) ? { true } : nil
    case .bool(true):
      return { true }
    case .command(let command):
      return { [unowned self] in
        cm.operation { () -> Bool? in
          cm.curOp?.isVimOp = true
          if command.type == "keyToKey" {
            self.doKeyToKey(cm, command.toKeys ?? "", command)
          } else {
            self.processCommand(cm, vim, command)
          }
          return true
        }
      }
    case .none:
      return nil
    }
  }

  func handleEx(_ cm: Editor, _ input: String) { exCommandDispatcher.processCommand(cm, input) }

  func defineMotion(_ name: String, _ fn: @escaping MotionFn) { motions[name] = fn }
  func defineAction(_ name: String, _ fn: @escaping ActionFn) { actions[name] = fn }
  func defineOperator(_ name: String, _ fn: @escaping OperatorFn) { operators[name] = fn }

  func defineRegister(_ name: String, _ register: Register) throws {
    var registers = vimGlobalState.registerController.registers
    if name.length != 1 { throw RegExpSyntaxError(message: "Register name must be 1 character") }
    if registers[name] != nil { throw RegExpSyntaxError(message: "Register already defined " + name) }
    registers[name] = register
    vimGlobalState.registerController.registers = registers
    validRegisters.append(name)
  }

  /* ---------- keys run for a mapping, and the prompt they type into ---------- */

  func sendKeyToPrompt(_ keyIn: String) {
    guard let prompt = virtualPrompt else { preconditionFailure("No prompt to send key to") }
    var key = keyIn
    func close(_ value: String?) {
      guard let p = virtualPrompt else { return }
      if let value { p.value = value } else { virtualPrompt = nil }
    }
    if key.charAt(0) == "<" {
      var parts = key.toLowerCase().slice(1, -1).split("-")
      let lowerKey = parts.popLast() ?? ""
      if lowerKey == "lt" { key = "<" }
      else if lowerKey == "space" { key = " " }
      else if lowerKey == "cr" { key = "\n" }
      else if let cmKey = vimToCmKeyMap[lowerKey] {
        let value = prompt.value ?? ""
        let target = Elt("input")
        target.value = value
        target.selectionEnd = value.length
        target.selectionStart = value.length
        let event = KeyEvent(key: cmKey)
        event.target = target
        _ = prompt.onKeyDown?(event, prompt.value ?? "", close)
        if let p = virtualPrompt, let onKeyUp = p.onKeyUp { onKeyUp(event, p.value ?? "", close) }
        return
      }
    }
    if key == "\n" {
      virtualPrompt = nil
      prompt.onClose?(prompt.value ?? "")
    } else {
      prompt.value = (prompt.value ?? "") + key
    }
  }

  func doKeyToKey(_ cm: Editor, _ keys: String, _ fromKey: KeyToKeySource? = nil) {
    let noremapBefore = noremap
    if let fromKey {
      if keyToKeyStack.contains(where: { $0 === fromKey }) { return }
      keyToKeyStack.append(fromKey)
      noremap = fromKey.noremap != false
    }
    defer {
      _ = keyToKeyStack.popLast()
      noremap = !keyToKeyStack.isEmpty ? noremapBefore : false
      if keyToKeyStack.isEmpty, let promptOptions = virtualPrompt {
        virtualPrompt = nil
        showPrompt(cm, promptOptions)
      }
    }
    let vim = maybeInitVimState(cm)
    let keyRe = RegExp(lit: "<(?:[CSMA]-)*\\w+>|.", "gi")
    while let match = keyRe.exec(keys) {
      var key = match[0] ?? ""
      let wasInsert = vim.insertMode
      if virtualPrompt != nil {
        sendKeyToPrompt(key)
        continue
      }
      let result = handleKey(cm, key, "mapping")
      if result != true && wasInsert && vim.insertMode {
        if key.charAt(0) == "<" {
          var parts = key.toLowerCase().slice(1, -1).split("-")
          let lowerKey = parts.popLast() ?? ""
          if lowerKey == "lt" { key = "<" }
          else if lowerKey == "space" { key = " " }
          else if lowerKey == "cr" { key = "\n" }
          else if let cmKey = vimToCmKeyMap[lowerKey] {
            sendCmKey(cm, cmKey)
            continue
          } else {
            key = key.charAt(0)
            keyRe.lastIndex = match.index + 1
          }
        }
        cm.replaceSelection(key)
      }
    }
  }

  /* ---------- keys from events ---------- */

  private static let specialKeyOrder: [(String, String)] = [
    ("Return", "CR"), ("Backspace", "BS"), ("Delete", "Del"), ("Escape", "Esc"), ("Insert", "Ins"),
    ("ArrowLeft", "Left"), ("ArrowRight", "Right"), ("ArrowUp", "Up"), ("ArrowDown", "Down"), ("Enter", "CR"), (" ", "Space"),
  ]
  private static let specialKey: [String: String] = Dictionary(uniqueKeysWithValues: specialKeyOrder)
  private static let ignoredKeys: Set<String> = ["Shift", "Alt", "Command", "Control", "CapsLock", "AltGraph", "Dead", "Unidentified"]
  private static let vimToCmKeyMapStatic: [String: String] = {
    var map: [String: String] = [:]
    for x in "Left|Right|Up|Down|End|Home".split("|") + specialKeyOrder.map(\.0) {
      map[x.toLowerCase()] = x
      map[(specialKey[x] ?? "").toLowerCase()] = x
    }
    return map
  }()
  var vimToCmKeyMap: [String: String] { Vim.vimToCmKeyMapStatic }

  func vimKeyFromEvent(_ e: KeyEvent, _ vim: VimState? = nil) -> String? {
    var key = e.key
    if Vim.ignoredKeys.contains(key) { return nil }
    if key.length > 1 && key.charAt(0) == "n" { key = key.replace("Numpad", "") }
    key = Vim.specialKey[key] ?? key

    var name = ""
    if e.ctrlKey { name += "C-" }
    if e.altKey { name += "A-" }
    if e.metaKey { name += "M-" }
    /* on a Mac many characters are typed with Option (on a Swiss keyboard { is Option-8) */
    if Editor.isMac && name == "A-" && key.length == 1 { name = name.slice(2) }
    if (!name.isEmpty || key.length > 1) && e.shiftKey { name += "S-" }

    if let vim, !vim.expectLiteralNext, key.length == 1 {
      if let mapped = langmap.keymap[key] {
        if langmap.remapCtrl != false || name.isEmpty { key = mapped }
      } else if (key.charCodeAt(0) ?? 0) > 128 {
        if (usedKeys[key] ?? 0) == 0 {
          var code = e.code.slice(-1)
          if !e.shiftKey { code = code.toLowerCase() }
          if !code.isEmpty {
            key = code
            if name.isEmpty && e.altKey { name = "A-" }
          }
        }
      }
    }

    name += key
    if name.length > 1 { name = "<" + name + ">" }
    return name
  }

  /* ---------- langmaps ---------- */

  func updateLangmap(_ langmapString: String, _ remapCtrl: Bool? = nil) {
    if langmap.string != langmapString { langmap = parseLangmap(langmapString) }
    langmap.remapCtrl = remapCtrl
  }

  /// :help langmap's format: parts separated with commas, each pairs ("aAbB") or "abc;ABC".
  func parseLangmap(_ langmapString: String) -> Langmap {
    var keymap: [String: String] = [:]
    if langmapString.isEmpty { return Langmap(string: "", keymap: keymap, remapCtrl: nil) }
    func getEscaped(_ list: String) -> [String] { list.split(RegExp(lit: #"\\?(.)"#)).filter { !$0.isEmpty } }
    for part in langmapString.split(RegExp(lit: #"((?:[^\\,]|\\.)+),"#)) where !part.isEmpty {
      let semicolon = part.split(RegExp(lit: #"((?:[^\\;]|\\.)+);"#))
      if semicolon.count == 3 {
        let from = getEscaped(semicolon[1]), to = getEscaped(semicolon[2])
        if from.count != to.count { continue }
        for i in from.indices { keymap[from[i]] = to[i] }
      } else if semicolon.count == 1 {
        let pairs = getEscaped(part)
        if pairs.count % 2 != 0 { continue }
        for i in stride(from: 0, to: pairs.count, by: 2) { keymap[pairs[i]] = pairs[i + 1] }
      }
    }
    return Langmap(string: langmapString, keymap: keymap, remapCtrl: nil)
  }

  func clearInputState(_ cm: Editor, _ reason: String? = nil) {
    cm.state.vim!.inputState = InputState()
    cm.state.vim!.expectLiteralNext = false
    cm.signal("vim-command-done", reason)
  }
}
