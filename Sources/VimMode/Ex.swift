/* the ex command line and its commands: vim.js 5603–6680 (ExCommandDispatcher, exCommands, doReplace) */
import Foundation

/// new Error(message), shown as JavaScript shows it.
struct ExError: Error, CustomStringConvertible {
  let message: String
  init(_ message: String) { self.message = message }
  var description: String { "Error: " + message }
}
/// e + "": an error as JavaScript turns it into a string.
func exErrorString(_ e: Error) -> String {
  if let e = e as? ExError { return e.description }
  if let e = e as? RegExpSyntaxError { return "SyntaxError: " + e.message }
  return "Error: \(e)"
}

final class ExCommandDispatcher {
  unowned let vim: Vim
  var commandMap_: [String: ExCommandDefinition] = [:]
  /// How many ex-to-ex mappings run inside each other (DEVIATIONS.md).
  var exToExDepth = 0
  init(_ vim: Vim) {
    self.vim = vim
    buildCommandMap_()
  }
  func processCommand(_ cm: Editor, _ input: String, _ opt_params: ExParams? = nil) {
    cm.operation {
      cm.curOp?.isVimOp = true
      _processCommand(cm, input, opt_params)
    }
  }
  func _processCommand(_ cm: Editor, _ input: String, _ opt_params: ExParams? = nil) {
    let cmVim = cm.state.vim!
    let commandHistoryRegister = vim.vimGlobalState.registerController.getRegister(":")
    let previousCommand = commandHistoryRegister.toString()
    let inputStream = StringStream(input)
    // update ": with the latest command whether valid or invalid
    commandHistoryRegister.setText(input)
    let params = opt_params ?? ExParams()
    params.input = input
    do {
      try parseInput_(cm, inputStream, params)
    } catch {
      vim.showConfirm(cm, .text(exErrorString(error)))
      return
    }

    if cmVim.visualMode {
      vim.exitVisualMode(cm)
    }

    var command: ExCommandDefinition?
    var commandName: String?
    if params.commandName == nil || params.commandName!.isEmpty {
      if params.line != nil {
        commandName = "move"
      }
    } else {
      command = matchCommand_(params.commandName!)
      if let command {
        commandName = command.name
        if command.excludeFromCommandHistory == true {
          commandHistoryRegister.setText(previousCommand)
        }
        parseCommandArgs_(inputStream, params, command)
        if command.type == "exToKey" {
          vim.doKeyToKey(cm, command.toKeys ?? "", command)
          return
        } else if command.type == "exToEx" {
          /* :map :foo :foo recurses in vim.js until JavaScript's stack overflows, the error shown; Swift's would crash */
          if exToExDepth >= Vim.maxKeyDepth {
            vim.showConfirm(cm, .text("RangeError: Maximum call stack size exceeded."))
            return
          }
          exToExDepth += 1
          defer { exToExDepth -= 1 }
          processCommand(cm, command.toInput ?? "")
          return
        }
      }
    }
    guard let commandName, !commandName.isEmpty else {
      vim.showConfirm(cm, .text("Not an editor command \":" + input + "\""))
      return
    }
    guard let fn = vim.exCommands[commandName] else {
      vim.showConfirm(cm, .text("TypeError: exCommands[commandName] is not a function"))
      return
    }
    fn(cm, params)
    // a possibly asynchronous command (substitute, which may confirm) calls the callback itself
    if command?.possiblyAsync != true, let callback = params.callback {
      callback()
    }
  }
  @discardableResult
  func parseInput_(_ cm: Editor, _ inputStream: StringStream, _ result: ExParams) throws -> ExParams {
    inputStream.eatWhile(":")
    if inputStream.eat("%") != nil {
      result.line = cm.firstLine()
      result.lineEnd = cm.lastLine()
    } else if inputStream.eat("*") != nil {
      let lastSelection = cm.state.vim!.lastSelection
      let anchor = lastSelection?.anchorMark.find()?.line ?? 0
      let head = lastSelection?.headMark.find()?.line ?? 0
      result.line = max(anchor, head)
      result.lineEnd = min(anchor, head)
    } else {
      result.line = try parseLineSpec_(cm, inputStream)
      if result.line != nil && inputStream.eat(",") != nil {
        result.lineEnd = try parseLineSpec_(cm, inputStream)
      }
    }

    if result.line == nil {
      if cm.state.vim!.visualMode {
        result.selectionLine = vim.getMarkPos(cm, cm.state.vim!, "<")?.line
        result.selectionLineEnd = vim.getMarkPos(cm, cm.state.vim!, ">")?.line
      } else {
        result.selectionLine = cm.getCursor().line
      }
    } else {
      result.selectionLine = result.line
      result.selectionLineEnd = result.lineEnd
    }

    inputStream.eatSpace()
    if let commandMatch = inputStream.match(RegExp(lit: #"^(\w+|!!|@@|[!#&*<=>@~])"#)) {
      result.commandName = commandMatch[1]
    } else {
      result.commandName = inputStream.match(RegExp(lit: ".*"))?[0] ?? ""
    }

    return result
  }
  func parseLineSpec_(_ cm: Editor, _ inputStream: StringStream) throws -> Int? {
    if let numberMatch = inputStream.match(RegExp(lit: #"^([\d]+)"#)) {
      return try parseLineSpecOffset_(cm, inputStream, parseInt(numberMatch[1]!)! - 1)
    }
    switch inputStream.next() {
    case ".":
      return try parseLineSpecOffset_(cm, inputStream, cm.getCursor().line)
    case "$":
      return try parseLineSpecOffset_(cm, inputStream, cm.lastLine())
    case "'":
      let markName = inputStream.next() ?? ""
      guard let markPos = vim.getMarkPos(cm, cm.state.vim!, markName) else { throw ExError("Mark not set") }
      return try parseLineSpecOffset_(cm, inputStream, markPos.line)
    case "-", "+", "/", "?":
      inputStream.backUp(1)
      return try parseLineSpecOffset_(cm, inputStream, cm.getCursor().line)
    default:
      inputStream.backUp(1)
      return nil
    }
  }
  func parseLineSpecOffset_(_ cm: Editor, _ inputStream: StringStream, _ line: Int) throws -> Int {
    var line = line
    while true {
      guard let offsetMatch = inputStream.match(RegExp(lit: #"^([\/\?]|\\[\?\/])|([+-]?)(\d*)"#)),
            let whole = offsetMatch[0], !whole.isEmpty else { break }

      if let first = offsetMatch[1], !first.isEmpty {
        var queryString = ""
        let forward = !first.endsWith("?")
        if first.length == 1 {
          let queryMatch = inputStream.match(forward ? RegExp(lit: #"^([^\/\\]|\\\/)*"#) : RegExp(lit: #"^([^\/\?]|\\\?)*"#))
          inputStream.match(forward ? RegExp(lit: #"^\/?"#) : RegExp(lit: #"^\??"#))
          queryString = queryMatch?[0] ?? ""
        }
        if queryString.isEmpty {
          queryString = vim.vimGlobalState.registerController.getRegister("/").toString()
        }
        let query = try RegExp(queryString)
        let cursor = cm.getSearchCursor(query, Pos(line + (forward ? 1 : 0), 0))
        if forward {
          cursor.findNext()
        } else {
          cursor.findPrevious()
        }
        guard let nextPos = cursor.from() else {
          throw ExError("Pattern not found" + vim.searchRegexString(query))
        }
        line = nextPos.line
      } else {
        let digits = offsetMatch[3] ?? ""
        let offset = parseInt((offsetMatch[2] ?? "") + (digits.isEmpty ? "1" : digits))!
        line = max(-jsMaxInteger, min(line + offset, jsMaxInteger))
      }
    }
    return line
  }
  func parseCommandArgs_(_ inputStream: StringStream, _ params: ExParams, _ command: ExCommandDefinition) {
    if inputStream.eol() {
      return
    }
    params.argString = inputStream.match(RegExp(lit: ".*"))?[0]
    let trimmed = vim.trim(params.argString ?? "")
    let args: [String]
    if let delim = command.argDelimiter, !delim.isEmpty {
      args = trimmed.split(delim)
    } else {
      args = trimmed.split(RegExp(lit: #"\s+"#))
    }
    if !args.isEmpty && !args[0].isEmpty {
      params.args = args
    }
  }
  func matchCommand_(_ commandName: String) -> ExCommandDefinition? {
    // unambiguous while defaultExCommandMap's shortNames are set up right
    var i = commandName.length
    while i > 0 {
      let prefix = commandName.substring(0, i)
      if let command = commandMap_[prefix] {
        if command.name.indexOf(commandName) == 0 {
          return command
        }
      }
      i -= 1
    }
    return nil
  }
  func buildCommandMap_() {
    commandMap_ = [:]
    for command in vim.defaultExCommandMap {
      let key = command.shortName ?? command.name
      commandMap_[key] = command
    }
  }
  func map(_ lhs: String, _ rhs: String, _ ctx: String?, _ noremap: Bool? = nil) {
    try? mapOrThrow(lhs, rhs, ctx, noremap)
  }
  /// As vim.js's map: throwing for a mode given to an ex mapping.
  func mapOrThrow(_ lhs: String, _ rhs: String, _ ctx: String?, _ noremap: Bool? = nil) throws {
    if lhs != ":" && lhs.charAt(0) == ":" {
      if let ctx, !ctx.isEmpty { throw ExError("Mode not supported for ex mappings") }
      let commandName = lhs.substring(1)
      if rhs != ":" && rhs.charAt(0) == ":" {
        commandMap_[commandName] = ExCommandDefinition(name: commandName, type: "exToEx", toInput: rhs.substring(1), user: true)
      } else {
        commandMap_[commandName] = ExCommandDefinition(name: commandName, type: "exToKey", toKeys: rhs, user: true)
      }
    } else {
      let mapping = KeyCommand(keys: lhs, type: "keyToKey", toKeys: rhs, noremap: noremap == true)
      if let ctx, !ctx.isEmpty { mapping.context = ctx }
      vim._mapCommand(mapping)
    }
  }
  @discardableResult
  func unmap(_ lhs: String, _ ctx: String?) -> Bool? {
    return (try? unmapOrThrow(lhs, ctx)) ?? nil
  }
  /// As vim.js's unmap: throwing for a mode given to an ex mapping.
  func unmapOrThrow(_ lhs: String, _ ctx: String?) throws -> Bool? {
    if lhs != ":" && lhs.charAt(0) == ":" {
      if let ctx, !ctx.isEmpty { throw ExError("Mode not supported for ex mappings") }
      let commandName = lhs.substring(1)
      if let command = commandMap_[commandName], command.user == true {
        commandMap_[commandName] = nil
        return true
      }
    } else {
      let keys = lhs
      for i in 0..<vim.defaultKeymap.count {
        if keys == vim.defaultKeymap[i].keys && vim.defaultKeymap[i].context == ctx {
          vim.defaultKeymap.remove(at: i)
          vim.removeUsedKeys(keys)
          return true
        }
      }
    }
    return nil
  }
}

extension Vim {
  func setUpExCommands() {
    exCommands["colorscheme"] = { [unowned self] in self.ex_colorscheme($0, $1) }
    exCommands["map"] = { [unowned self] in self.ex_map($0, $1, nil, nil) }
    exCommands["imap"] = { [unowned self] in self.ex_imap($0, $1) }
    exCommands["nmap"] = { [unowned self] in self.ex_nmap($0, $1) }
    exCommands["vmap"] = { [unowned self] in self.ex_vmap($0, $1) }
    exCommands["omap"] = { [unowned self] in self.ex_omap($0, $1) }
    exCommands["noremap"] = { [unowned self] in self.ex_noremap($0, $1) }
    exCommands["inoremap"] = { [unowned self] in self.ex_inoremap($0, $1) }
    exCommands["nnoremap"] = { [unowned self] in self.ex_nnoremap($0, $1) }
    exCommands["vnoremap"] = { [unowned self] in self.ex_vnoremap($0, $1) }
    exCommands["onoremap"] = { [unowned self] in self.ex_onoremap($0, $1) }
    exCommands["unmap"] = { [unowned self] in self.ex_unmap($0, $1, nil) }
    exCommands["mapclear"] = { [unowned self] in self.ex_mapclear($0, $1) }
    exCommands["imapclear"] = { [unowned self] in self.ex_imapclear($0, $1) }
    exCommands["nmapclear"] = { [unowned self] in self.ex_nmapclear($0, $1) }
    exCommands["vmapclear"] = { [unowned self] in self.ex_vmapclear($0, $1) }
    exCommands["omapclear"] = { [unowned self] in self.ex_omapclear($0, $1) }
    exCommands["move"] = { [unowned self] in self.ex_move($0, $1) }
    exCommands["set"] = { [unowned self] in self.ex_set($0, $1) }
    exCommands["setlocal"] = { [unowned self] in self.ex_setlocal($0, $1) }
    exCommands["setglobal"] = { [unowned self] in self.ex_setglobal($0, $1) }
    exCommands["registers"] = { [unowned self] in self.ex_registers($0, $1) }
    exCommands["marks"] = { [unowned self] in self.ex_marks($0, $1) }
    exCommands["sort"] = { [unowned self] in self.ex_sort($0, $1) }
    exCommands["vglobal"] = { [unowned self] in self.ex_vglobal($0, $1) }
    exCommands["normal"] = { [unowned self] in self.ex_normal($0, $1) }
    exCommands["global"] = { [unowned self] in self.ex_global($0, $1) }
    exCommands["substitute"] = { [unowned self] in self.ex_substitute($0, $1) }
    exCommands["startinsert"] = { [unowned self] in self.ex_startinsert($0, $1) }
    exCommands["redo"] = { cm, _ in Editor.commands["redo"]!(cm) }
    exCommands["undo"] = { cm, _ in Editor.commands["undo"]!(cm) }
    exCommands["write"] = { [unowned self] in self.ex_write($0, $1) }
    exCommands["nohlsearch"] = { [unowned self] in self.ex_nohlsearch($0, $1) }
    exCommands["yank"] = { [unowned self] in self.ex_yank($0, $1) }
    exCommands["put"] = { [unowned self] in self.ex_put($0, $1, nil) }
    exCommands["iput"] = { [unowned self] in self.ex_iput($0, $1) }
    exCommands["delete"] = { [unowned self] in self.ex_delete($0, $1) }
    exCommands["join"] = { [unowned self] in self.ex_join($0, $1) }
    exCommands["delmarks"] = { [unowned self] in self.ex_delmarks($0, $1) }

    defineEx("version", "ve") { [unowned self] cm, _ in
      self.showConfirm(cm, .text("Codemirror-vim version: <DEV>"))
    }
  }

  func ex_colorscheme(_ cm: Editor, _ params: ExParams) {
    guard let args = params.args, args.count >= 1 else {
      let theme = cm.getOption("theme")
      showConfirm(cm, theme.map { $0.truthy ? DomPart.text($0.description) : .none } ?? .none)
      return
    }
    cm.setOption("theme", .string(args[0]))
  }
  func ex_map(_ cm: Editor, _ params: ExParams, _ ctx: String?, _ defaultOnly: Bool?) {
    guard let mapArgs = params.args, mapArgs.count >= 2 else {
      showConfirm(cm, .text("Invalid mapping: " + (params.input ?? "undefined")))
      return
    }
    do {
      try exCommandDispatcher.mapOrThrow(mapArgs[0], mapArgs[1], ctx, defaultOnly)
    } catch {
      showConfirm(cm, .text(exErrorString(error)))
    }
  }
  func ex_imap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "insert", nil) }
  func ex_nmap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "normal", nil) }
  func ex_vmap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "visual", nil) }
  func ex_omap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "operatorPending", nil) }
  func ex_noremap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, nil, true) }
  func ex_inoremap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "insert", true) }
  func ex_nnoremap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "normal", true) }
  func ex_vnoremap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "visual", true) }
  func ex_onoremap(_ cm: Editor, _ params: ExParams) { ex_map(cm, params, "operatorPending", true) }
  func ex_unmap(_ cm: Editor, _ params: ExParams, _ ctx: String?) {
    let mapArgs = params.args
    var unmapped: Bool? = nil
    if let mapArgs, mapArgs.count >= 1 {
      do {
        unmapped = try exCommandDispatcher.unmapOrThrow(mapArgs[0], ctx)
      } catch {
        showConfirm(cm, .text(exErrorString(error)))
        return
      }
    }
    if unmapped != true {
      showConfirm(cm, .text("No such mapping: " + (params.input ?? "undefined")))
    }
  }
  func ex_mapclear(_ cm: Editor, _ params: ExParams) { mapclear() }
  func ex_imapclear(_ cm: Editor, _ params: ExParams) { mapclear("insert") }
  func ex_nmapclear(_ cm: Editor, _ params: ExParams) { mapclear("normal") }
  func ex_vmapclear(_ cm: Editor, _ params: ExParams) { mapclear("visual") }
  func ex_omapclear(_ cm: Editor, _ params: ExParams) { mapclear("operatorPending") }
  func ex_move(_ cm: Editor, _ params: ExParams) {
    processCommand(cm, cm.state.vim!, KeyCommand(
      keys: "",
      type: "motion",
      motion: "moveToLineOrEdgeOfDocument",
      motionArgs: Args(forward: false, linewise: true, explicitRepeat: true),
      repeatOverride: params.line.map { $0 + 1 }))
  }
  func ex_set(_ cm: Editor, _ params: ExParams) {
    let setCfg = params.setCfg ?? OptionScope()
    guard let setArgs = params.args, setArgs.count >= 1 else {
      showConfirm(cm, .text("Invalid mapping: " + (params.input ?? "undefined")))
      return
    }
    var expr = setArgs[0].split("=")
    var optionName = expr.isEmpty ? "" : expr.removeFirst()
    var value: OptionValue? = expr.count > 0 ? .string(expr.joined(separator: "=")) : nil
    var forceGet = false
    var forceToggle = false

    if optionName.charAt(optionName.length - 1) == "?" {
      if let value, value.truthy {
        showConfirm(cm, .text(ExError("Trailing characters: " + (params.argString ?? "undefined")).description))
        return
      }
      optionName = optionName.substring(0, optionName.length - 1)
      forceGet = true
    } else if optionName.charAt(optionName.length - 1) == "!" {
      optionName = optionName.substring(0, optionName.length - 1)
      forceToggle = true
    }
    if value == nil && optionName.substring(0, 2) == "no" {
      optionName = optionName.substring(2)
      value = .bool(false)
    }

    let optionIsBoolean = options[optionName]?.type == "boolean"
    if optionIsBoolean {
      if forceToggle {
        value = .bool(!(getOption(optionName, cm, setCfg)?.truthy ?? false))
      } else if value == nil {
        value = .bool(true)
      }
    }
    if !optionIsBoolean && value == nil || forceGet {
      let oldValue = getOption(optionName, cm, setCfg)
      if case .error(let message)? = oldValue {
        showConfirm(cm, .text(message))
      } else if case .bool(let b)? = oldValue {
        showConfirm(cm, .text(" " + (b ? "" : "no") + optionName))
      } else {
        showConfirm(cm, .text("  " + optionName + "=" + (oldValue?.description ?? "undefined")))
      }
    } else {
      let setOptionReturn = setOption(optionName, value, cm, setCfg)
      if case .error(let message)? = setOptionReturn {
        showConfirm(cm, .text(message))
      }
    }
  }
  func ex_setlocal(_ cm: Editor, _ params: ExParams) {
    params.setCfg = OptionScope(scope: "local")
    exCommands["set"]!(cm, params)
  }
  func ex_setglobal(_ cm: Editor, _ params: ExParams) {
    params.setCfg = OptionScope(scope: "global")
    exCommands["set"]!(cm, params)
  }
  func ex_registers(_ cm: Editor, _ params: ExParams) {
    let regArgs = params.args
    let registers = vimGlobalState.registerController.registers
    var regInfo = "----------Registers----------\n\n"
    if regArgs == nil {
      for registerName in registers.keys {
        let text = registers[registerName]!.toString()
        if text.length != 0 {
          regInfo += "\"" + registerName + "    " + text + "\n"
        }
      }
    } else {
      let registerNames = regArgs!.joined()
      for i in 0..<registerNames.length {
        let registerName = registerNames.charAt(i)
        if !vimGlobalState.registerController.isValidRegister(registerName) {
          continue
        }
        let register = registers[registerName] ?? Register()
        regInfo += "\"" + registerName + "    " + register.toString() + "\n"
      }
    }
    showConfirm(cm, .text(regInfo), true)
  }
  func ex_marks(_ cm: Editor, _ params: ExParams) {
    let filterArgs = params.args
    let marks = cm.state.vim!.marks
    var regInfo = "-----------Marks-----------\nmark\tline\tcol\n\n"
    if filterArgs == nil {
      for name in marks.keys {
        if let marker = marks[name]?.find() {
          regInfo += name + "\t" + String(marker.line) + "\t" + String(marker.ch) + "\n"
        }
      }
    } else {
      let registerNames = filterArgs!.joined()
      for i in 0..<registerNames.length {
        let name = registerNames.charAt(i)
        if let marker = marks[name]?.find() {
          regInfo += name + "\t" + String(marker.line) + "\t" + String(marker.ch) + "\n"
        }
      }
    }
    showConfirm(cm, .text(regInfo), true)
  }
  func ex_sort(_ cm: Editor, _ params: ExParams) {
    var reverse = false, ignoreCase = false, unique = false, includeMatch = false
    var number: String?
    var pattern: RegExp?
    func parseArgs() throws -> String? {
      if let argString = params.argString, !argString.isEmpty {
        let args = StringStream(argString)
        if args.eat("!") != nil { reverse = true }
        if args.eol() { return nil }
        if !args.eatSpace() { return "Invalid arguments" }
        let opts = args.match(RegExp(lit: #"([dinuoxr]+)?\s*(\/.+\/)?\s*"#))
        guard let opts, args.eol() else { return "Invalid arguments" }
        if let o = opts[1], !o.isEmpty {
          includeMatch = o.indexOf("r") != -1
          ignoreCase = o.indexOf("i") != -1
          unique = o.indexOf("u") != -1
          let decimal = o.indexOf("d") != -1 || o.indexOf("n") != -1
          let hex = o.indexOf("x") != -1
          let octal = o.indexOf("o") != -1
          if (decimal ? 1 : 0) + (hex ? 1 : 0) + (octal ? 1 : 0) > 1 { return "Invalid arguments" }
          number = decimal ? "decimal" : hex ? "hex" : octal ? "octal" : nil
        }
        if let p = opts[2], !p.isEmpty {
          pattern = try RegExp(p.substr(1, p.length - 2), ignoreCase ? "i" : "")
        }
      }
      return nil
    }
    let err: String?
    do {
      err = try parseArgs()
    } catch {
      showConfirm(cm, .text(exErrorString(error)))
      return
    }
    if let err {
      showConfirm(cm, .text(err + ": " + (params.argString ?? "undefined")))
      return
    }
    let lineStart = exTruthy(params.line) ?? cm.firstLine()
    let lineEnd = exTruthy(params.lineEnd) ?? exTruthy(params.line) ?? cm.lastLine()
    if lineStart == lineEnd { return }
    let curStart = Pos(lineStart, 0)
    let curEnd = Pos(lineEnd, lineLength(cm, lineEnd))
    let text = cm.getRange(curStart, curEnd).split("\n")
    let numberRegex: RegExp? =
      (number == "decimal") ? RegExp(lit: #"(-?)([\d]+)"#) :
      (number == "hex") ? RegExp(lit: #"(-?)(?:0x)?([0-9a-f]+)"#, "i") :
      (number == "octal") ? RegExp(lit: #"([0-7]+)"#) : nil
    let radix: Int? = (number == "decimal") ? 10 : (number == "hex") ? 16 : (number == "octal") ? 8 : nil
    enum Part { case line(String), match(RegExpMatch) }
    var numPart: [Part] = [], textPart: [String] = []
    if number != nil || pattern != nil {
      for i in 0..<text.count {
        var matchPart = pattern.flatMap { text[i].match($0) }
        if var m = matchPart, !includeMatch {
          m.groups[0] = text[i].slice(m.index + m[0]!.length)
          matchPart = m
        }
        if let m = matchPart, m[0] != "" {
          numPart.append(.match(m))
        } else if let numberRegex, numberRegex.exec(text[i]) != nil {
          numPart.append(.line(text[i]))
        } else {
          textPart.append(text[i])
        }
      }
    } else {
      textPart = text
    }
    func compareFn(_ a: String, _ b: String) -> Double {
      var a = a, b = b
      if reverse { swap(&a, &b) }
      if ignoreCase { a = a.toLowerCase(); b = b.toLowerCase() }
      let amatch = numberRegex?.exec(a)
      let bmatch = numberRegex?.exec(b)
      guard let amatch, let bmatch else { return exStringLess(a, b) ? -1 : 1 }
      let anum = exParseInt(((amatch[1] ?? "undefined") + (amatch[2] ?? "undefined")).toLowerCase(), radix)
      let bnum = exParseInt(((bmatch[1] ?? "undefined") + (bmatch[2] ?? "undefined")).toLowerCase(), radix)
      return anum - bnum
    }
    func comparePatternFn(_ a: Part, _ b: Part) -> Double {
      var a = a, b = b
      if reverse { swap(&a, &b) }
      func first(_ p: Part) -> String? {
        switch p {
        case .match(let m): return ignoreCase ? m[0]?.toLowerCase() : m[0]
        /* a string in vim.js, whose a[0] = a[0].toLowerCase() changes nothing */
        case .line(let s): return s.at(0)
        }
      }
      if let x = first(a), let y = first(b), exStringLess(x, y) { return -1 }
      return 1
    }
    var sortedText: [String?]
    let numLines: [String?]
    if pattern != nil {
      exJsSort(&numPart, comparePatternFn)
      numLines = numPart.map { if case .match(let m) = $0 { return m.input } else { return nil } }
    } else {
      exJsSort(&numPart) { a, b in
        guard case .line(let x) = a, case .line(let y) = b else { return 1 }
        return compareFn(x, y)
      }
      numLines = numPart.map { if case .line(let s) = $0 { return s } else { return nil } }
      if number == nil { exJsSort(&textPart, compareFn) }
    }
    let textLines: [String?] = textPart
    /* Swift 6.2 with -g or -enable-testing warns that `reverse` and `unique` are always false here; they are not
       (vim_test.js's ex_sort_reverse and ex_sort_unique pass on that build) */
    sortedText = !reverse ? textLines + numLines : numLines + textLines
    if unique {
      let textOld = sortedText
      var lastLine: String? = nil
      sortedText = []
      for i in 0..<textOld.count {
        if textOld[i] != lastLine {
          sortedText.append(textOld[i])
        }
        lastLine = textOld[i]
      }
    }
    cm.replaceRange(sortedText.map { $0 ?? "" }.joined(separator: "\n"), curStart, curEnd)
  }
  func ex_vglobal(_ cm: Editor, _ params: ExParams) {
    // global inspects params.commandName
    exCommands["global"]!(cm, params)
  }
  func ex_normal(_ cm: Editor, _ params: ExParams) {
    var noremap = false
    var argString = params.argString ?? ""
    if argString.at(0) == "!" {
      argString = argString.slice(1)
      noremap = true
    }
    argString = argString.trimStart()
    if argString.isEmpty {
      showConfirm(cm, .text("Argument is required."))
      return
    }
    if let line = params.line {
      let lineEnd = params.lineEnd ?? line
      var i = line
      while i <= lineEnd {
        cm.setCursor(i, 0)
        doKeyToKey(cm, params.argString!.trimStart(), NoremapFlag(noremap))
        if cm.state.vim!.insertMode {
          exitInsertMode(cm, true)
        }
        i += 1
      }
    } else {
      doKeyToKey(cm, params.argString!.trimStart(), NoremapFlag(noremap))
      if cm.state.vim!.insertMode {
        exitInsertMode(cm, true)
      }
    }
  }
  func ex_global(_ cm: Editor, _ params: ExParams) {
    // argString is /pattern/[cmd]
    guard var argString = params.argString, !argString.isEmpty else {
      showConfirm(cm, .text("Regular Expression missing from global"))
      return
    }
    let commandName = params.commandName ?? ""
    var inverted = commandName.at(0) == "v"
    if argString.at(0) == "!" && commandName.at(0) == "g" {
      inverted = true
      argString = argString.slice(1)
    }
    let lineStart = params.line ?? cm.firstLine()
    let lineEnd = exTruthy(params.lineEnd) ?? exTruthy(params.line) ?? cm.lastLine()
    let tokens = splitBySlash(argString)
    var regexPart = argString, cmd = ""
    if !tokens.isEmpty {
      regexPart = tokens[0]
      cmd = tokens[1...].joined(separator: "/")
    }
    if !regexPart.isEmpty {
      do {
        try updateSearchQueryOrThrow(cm, regexPart, true /* ignoreCase */, true /* smartCase */)
      } catch {
        showConfirm(cm, .text("Invalid regex: " + regexPart))
        return
      }
    }
    guard let query = getSearchState(cm).getQuery() else {
      showConfirm(cm, .text("TypeError: query is null"))
      return
    }
    var matchedLines: [String] = []
    var matchedHandles: [LineHandle] = []
    var i = lineStart
    while i <= lineEnd {
      let line = cm.getLine(i)
      let matched = query.test(line)
      if matched != inverted {
        if !cmd.isEmpty { matchedHandles.append(cm.getLineHandle(i)) } else { matchedLines.append(line) }
      }
      i += 1
    }
    if cmd.isEmpty {
      showConfirm(cm, .text(matchedLines.joined(separator: "\n")))
      return
    }
    /* vim.js calls nextCommand back from inside each line's command, a recursion as deep as the lines matched, which
       JavaScript's stack holds to a few thousand and Swift's crashed at two (:g/o/s/o/0/) */
    var index = 0, running = false, due = false
    func nextCommand() {
      if running { due = true; return }
      running = true
      defer { running = false }
      repeat {
        due = false
        if index < matchedHandles.count {
          let lineHandle = matchedHandles[index]
          index += 1
          guard let lineNum = cm.getLineNumber(lineHandle) else {
            due = true
            continue
          }
          let command = String(lineNum + 1) + cmd
          exCommandDispatcher.processCommand(cm, command, ExParams(callback: nextCommand))
        } else {
          cm.releaseLineHandles()
        }
      } while due
    }
    nextCommand()
  }
  func ex_substitute(_ cm: Editor, _ params: ExParams) {
    let argString = params.argString
    let tokens = (argString.map { !$0.isEmpty } ?? false) ? splitBySeparator(argString!, argString!.charAt(0)) : []
    var regexPart = "", replacePart: String? = "", trailing: [String]?
    var count: Double?
    var confirm = false
    var global = false // every match on a line, not the first only
    if !tokens.isEmpty {
      regexPart = tokens[0]
      if getOption("pcre")?.truthy == true && regexPart != "" {
        do {
          regexPart = searchRegexSource(try RegExp(regexPart))
        } catch {
          showConfirm(cm, .text(exErrorString(error)))
          return
        }
      }
      replacePart = tokens.count > 1 ? tokens[1] : nil
      if let r = replacePart {
        if getOption("pcre")?.truthy == true {
          replacePart = unescapeRegexReplace(r.replace(RegExp(lit: #"([^\\])&"#, "g"), "$1$$&"))
        } else {
          replacePart = translateRegexReplace(r)
        }
        vimGlobalState.lastSubstituteReplacePart = replacePart
      }
      trailing = tokens.count > 2 && !tokens[2].isEmpty ? tokens[2].split(" ") : []
    } else {
      if let argString, argString.length != 0 {
        showConfirm(cm, .text("Substitutions should be of the form :s/pattern/replace/"))
        return
      }
    }
    // after the third slash: flags, a space, a count
    if let trailing {
      let flagsPart = trailing.count > 0 ? trailing[0] : nil
      count = trailing.count > 1 ? exParseInt(trailing[1], nil) : nil
      if let flagsPart, !flagsPart.isEmpty {
        if flagsPart.indexOf("c") != -1 {
          confirm = true
        }
        if flagsPart.indexOf("g") != -1 {
          global = true
        }
        if getOption("pcre")?.truthy == true {
          regexPart = regexPart + "/" + flagsPart
        } else {
          regexPart = regexPart.replace(RegExp(lit: #"\/"#, "g"), "\\/") + "/" + flagsPart
        }
      }
    }
    if !regexPart.isEmpty {
      do {
        try updateSearchQueryOrThrow(cm, regexPart, true /* ignoreCase */, true /* smartCase */)
      } catch {
        showConfirm(cm, .text("Invalid regex: " + regexPart))
        return
      }
    }
    if replacePart == nil || replacePart!.isEmpty { replacePart = vimGlobalState.lastSubstituteReplacePart }
    guard let replaceWith = replacePart else {
      showConfirm(cm, .text("No previous substitute regular expression"))
      return
    }
    let state = getSearchState(cm)
    guard let query = state.getQuery() else {
      /* vim.js goes on with an undefined query, which a search cursor finds nowhere */
      cm.state.vim!.exMode = true
      showConfirm(cm, .text(!Vim.likeVimJS ? "No previous regular expression"
        : "No matches for undefined" + (getOption("pcre")?.truthy == true ? " (set nopcre to use vim regexps)" : "")))
      return
    }
    var lineStart = Double(params.line ?? cm.getCursor().line)
    var lineEnd = exTruthy(params.lineEnd).map(Double.init) ?? lineStart
    if lineStart == Double(cm.firstLine()) && lineEnd == Double(cm.lastLine()) {
      lineEnd = .infinity
    }
    if let count, count != 0, !count.isNaN {
      lineStart = lineEnd
      lineEnd = lineStart + count - 1
    }
    let startPos = clipCursorToContent(cm, Pos(jsInt(lineStart), 0))
    let cursor = cm.getSearchCursor(query, startPos)
    doReplace(cm, confirm, global, lineStart, lineEnd, cursor, query, replaceWith, params.callback)
  }
  func ex_startinsert(_ cm: Editor, _ params: ExParams) {
    doKeyToKey(cm, params.argString == "!" ? "A" : "i", NoremapFlag())
  }
  func ex_write(_ cm: Editor, _ params: ExParams) {
    if let save = Editor.commands["save"] {
      save(cm)
    } else {
      cm.host.save()
    }
  }
  func ex_nohlsearch(_ cm: Editor, _ params: ExParams) {
    clearSearchHighlight(cm)
  }
  func ex_yank(_ cm: Editor, _ params: ExParams) {
    var line = params.selectionLine ?? 0
    var lineEnd = params.selectionLineEnd ?? line
    if lineEnd < line {
      let tmp = lineEnd
      lineEnd = line
      line = tmp
    }
    let text = cm.getRange(Pos(line, 0), Pos(lineEnd + 1, 0))
    let registerName = params.args.flatMap { $0.first.flatMap { $0.isEmpty ? nil : $0 } } ?? "0"
    vimGlobalState.registerController.pushText(registerName, "yank", text, true, false)
    showConfirm(cm, .text(String(lineEnd + 1 - line) + " lines yanked" + (!registerName.isEmpty ? " into \"" + registerName : "")), false, 1500)
  }
  func ex_put(_ cm: Editor, _ params: ExParams, _ matchIndent: Bool?) {
    let actionArgs = Args(repeat: 1, registerName: "", after: true, matchIndent: matchIndent == true, isEdit: true)
    var args = params.args ?? []
    if args.first == "!" {
      actionArgs.after = false
      args.removeFirst()
      if params.args != nil { params.args = args }
    }
    if let a = args.first, !a.isEmpty {
      actionArgs.registerName = a
    }
    if let line = params.selectionLine {
      cm.setCursor(Pos(line, 0))
    }
    actions["paste"]!(cm, actionArgs, cm.state.vim!)
  }
  func ex_iput(_ cm: Editor, _ params: ExParams) {
    ex_put(cm, params, true)
  }
  func ex_delete(_ cm: Editor, _ params: ExParams) {
    let line = params.selectionLine ?? 0
    let lineEnd = params.selectionLineEnd ?? line
    let anchor = Pos(line, 0)
    _ = operators["delete"]!(cm, Args(linewise: true), [
      CMRange(anchor: anchor,
              head: Pos(lineEnd + 1, 0))
    ], anchor, nil)
  }
  func ex_join(_ cm: Editor, _ params: ExParams) {
    let line = params.selectionLine ?? 0
    let lineEnd = params.selectionLineEnd ?? line
    cm.setCursor(Pos(line, 0))
    actions["joinLines"]!(cm, Args(repeat: lineEnd - line), cm.state.vim!)
  }
  func ex_delmarks(_ cm: Editor, _ params: ExParams) {
    guard let argString = params.argString, !trim(argString).isEmpty else {
      showConfirm(cm, .text("Argument required"))
      return
    }

    let state = cm.state.vim!
    let stream = StringStream(trim(argString))
    while !stream.eol() {
      stream.eatSpace()

      let count = stream.pos

      if stream.match(RegExp(lit: "[a-zA-Z]"), false) == nil {
        showConfirm(cm, .text("Invalid argument: " + argString.substring(count)))
        return
      }

      let sym = stream.next()
      if stream.match("-", true) {
        if stream.match(RegExp(lit: "[a-zA-Z]"), false) == nil {
          showConfirm(cm, .text("Invalid argument: " + argString.substring(count)))
          return
        }

        let startMark = sym
        let finishMark = stream.next()
        if let startMark, let finishMark, !startMark.isEmpty, !finishMark.isEmpty,
           isLowerCase(startMark) == isLowerCase(finishMark) {
          let start = startMark.charCodeAt(0)!
          let finish = finishMark.charCodeAt(0)!
          if start >= finish {
            showConfirm(cm, .text("Invalid argument: " + argString.substring(count)))
            return
          }

          for j in 0...(finish - start) {
            let mark = String(utf16CodeUnits: [UInt16(start + j)], count: 1)
            state.marks[mark] = nil
          }
        } else {
          showConfirm(cm, .text("Invalid argument: " + (sym ?? "undefined") + "-"))
          return
        }
      } else if let sym, !sym.isEmpty {
        state.marks[sym] = nil
      }
    }
  }

  /// lineEnd is infinity for the last line; replaceWith may hold $1, $2… for groups, as JavaScript's replace.
  func doReplace(_ cm: Editor, _ confirm: Bool, _ global: Bool, _ lineStart: Double, _ lineEnd: Double,
                 _ searchCursor: SearchCursor, _ query: RegExp, _ replaceWith: String, _ callback: (() -> Void)?) {
    cm.state.vim!.exMode = true
    var done = false
    var matches = 0
    var lineEnd = lineEnd
    var callback = callback

    var lastPos: Pos?
    var modifiedLineNumber: Int?
    var joined = false
    func replace() {
      var newText = ""
      if let match = searchCursor.match {
        newText = replaceWith.replace(RegExp(lit: #"\$(\d{1,3}|[$&])"#, "g")) { m in
          let x = m[1]!
          if x == "$" { return "$" }
          if x == "&" { return match[0] ?? "undefined" }
          var x1 = x
          while let n = parseInt(x1), n >= match.count, x1.length > 0 {
            x1 = x1.slice(0, x1.length - 1)
          }
          if !x1.isEmpty {
            /* an array's element by its canonical index ("01" is no index) */
            let group: String? = Int(x1).flatMap { String($0) == x1 ? match[$0] : nil }
            return (group ?? "undefined") + x.slice(x1.length, x.length)
          }
          return m[0]!
        }
      } else {
        let text = cm.getRange(searchCursor.from()!, searchCursor.to()!)
        newText = text.replace(query, replaceWith)
      }
      let unmodifiedLineNumber = searchCursor.to()!.line
      searchCursor.replace(newText)
      modifiedLineNumber = searchCursor.to()!.line
      lineEnd += Double(modifiedLineNumber! - unmodifiedLineNumber)
      joined = modifiedLineNumber! < unmodifiedLineNumber
    }
    func findNextValidMatch() -> RegExpMatch? {
      let lastMatchTo = lastPos != nil ? copyCursor(searchCursor.to()!) : nil
      var match = searchCursor.findNext()
      if let m = match, (m[0] ?? "").isEmpty, let lastMatchTo, cursorEqual(searchCursor.from()!, lastMatchTo) {
        match = searchCursor.findNext()
      }
      if match != nil { matches += 1 }
      return match
    }
    func next() {
      while findNextValidMatch() != nil &&
            isInRange(searchCursor.from()!.line, jsInt(lineStart), jsInt(lineEnd)) {
        if !global && searchCursor.from()!.line == modifiedLineNumber && !joined {
          continue
        }
        cm.scrollIntoView(searchCursor.from()!, 30)
        cm.setSelection(searchCursor.from()!, searchCursor.to()!)
        lastPos = searchCursor.from()!
        done = false
        return
      }
      done = true
    }
    func replaceAll() {
      cm.operation {
        while !done {
          replace()
          next()
        }
        stop()
      }
    }
    func stop(_ close: ((String?) -> Void)? = nil) {
      if let close { close(nil) }
      cm.focus()
      if let lastPos {
        cm.setCursor(lastPos)
        let vim = cm.state.vim!
        vim.exMode = false
        vim.lastHPos = lastPos.ch
        vim.lastHSPos = Double(lastPos.ch)
      }
      if let callback { callback() }
      else if done {
        showConfirm(cm, .text(
          (matches != 0 ? "Found " + String(matches) + " matches" : "No matches found") +
          " for pattern: " + searchRegexString(query) +
          (getOption("pcre")?.truthy == true ? " (set nopcre to use Vim regexps)" : "")
        ))
      }
    }
    func onPromptKeyDown(_ e: KeyEvent, _ value: String, _ close: @escaping (String?) -> Void) -> Bool {
      e.stopPropagation(); e.preventDefault()
      let keyName = vimKeyFromEvent(e)
      switch keyName {
      case "y":
        replace(); next()
      case "n":
        next()
      case "a":
        // replaceAll calls stop of its own: the callback must not fire early or twice
        let savedCallback = callback
        callback = nil
        cm.operation(replaceAll)
        callback = savedCallback
      case "l":
        replace()
        stop(close)
      case "q", "<Esc>", "<C-c>", "<C-[>":
        stop(close)
      default:
        break
      }
      if done { stop(close) }
      return true
    }

    next()
    if done {
      showConfirm(cm, .text("No matches for " + searchRegexString(query) + (getOption("pcre")?.truthy == true ? " (set nopcre to use vim regexps)" : "")))
      return
    }
    if !confirm {
      replaceAll()
      if let callback { callback() }
      return
    }
    showPrompt(cm, PromptOptions(
      prefix: .node(dom("span", .text("replace with "), .node(dom("strong", .text(replaceWith))), .text(" (y/n/a/q/l)"))),
      onKeyDown: onPromptKeyDown
    ))
  }

  /* JavaScript's ways */

  /// An optional number as JavaScript's || reads it: 0 is no number.
  func exTruthy(_ n: Int?) -> Int? { n == 0 ? nil : n }
  /// a < b on strings: by UTF-16 code units.
  func exStringLess(_ a: String, _ b: String) -> Bool {
    a.utf16.lexicographicallyPrecedes(b.utf16)
  }
  /// parseInt(s, radix): NaN when no digit leads.
  func exParseInt(_ s: String, _ radix: Int?) -> Double {
    var u = Array(s.trimStart().utf16)[...]
    var sign = 1.0
    if u.first == 0x2D { sign = -1; u = u.dropFirst() } else if u.first == 0x2B { u = u.dropFirst() }
    var r = radix ?? 10
    if r == 0 { r = 10 }
    if (radix == nil || radix == 16) && u.count >= 2 && u.first == 0x30 && (u[u.startIndex + 1] == 0x78 || u[u.startIndex + 1] == 0x58) {
      u = u.dropFirst(2)
      r = 16
    }
    var value = 0.0, any = false
    for c in u {
      let d: Int
      switch c {
      case 0x30...0x39: d = Int(c) - 0x30
      case 0x61...0x7A: d = Int(c) - 0x61 + 10
      case 0x41...0x5A: d = Int(c) - 0x41 + 10
      default: d = 99
      }
      if d >= r { break }
      value = value * Double(r) + Double(d)
      any = true
    }
    return any ? sign * value : .nan
  }
  /// Array.prototype.sort: stable, a comparison's NaN read as 0 (the run at the head, then binary insertion, as V8
  /// sorts a short array).
  func exJsSort<T>(_ a: inout [T], _ cmp: (T, T) -> Double) {
    let n = a.count
    if n < 2 { return }
    var runLength = 2
    let isDescending = cmp(a[1], a[0]) < 0
    var previous = a[1]
    var idx = 2
    while idx < n {
      let order = cmp(a[idx], previous)
      if isDescending { if order >= 0 { break } } else { if order < 0 { break } }
      previous = a[idx]
      runLength += 1
      idx += 1
    }
    if isDescending { a[0..<runLength].reverse() }
    var start = runLength
    while start < n {
      var left = 0, right = start
      let pivot = a[start]
      while left < right {
        let mid = left + ((right - left) >> 1)
        let order = cmp(pivot, a[mid])
        if order < 0 { right = mid } else { left = mid + 1 }
      }
      var p = start
      while p > left { a[p] = a[p - 1]; p -= 1 }
      a[left] = pivot
      start += 1
    }
  }
}
