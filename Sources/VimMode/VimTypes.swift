/* after vim-core's types.d.ts and the classes at the head of vim.js. Classes where JavaScript has objects, as the
   engine shares them and changes them in place; one Args for every command's arguments, as a JavaScript object takes
   any field. */
import Foundation

/// types.d.ts's MotionArgs, OperatorArgs, ActionArgs, SearchArgs and operatorMotionArgs: undefined is nil, and a Bool's
/// truthiness `== true`.
final class Args {
  var `repeat`: Int?
  var forward: Bool?
  var selectedCharacter: String?
  var linewise: Bool?
  var textObjectInner: Bool?
  var sameLine: Bool?
  var repeatOffset: Int?
  var toJumplist: Bool?
  var inclusive: Bool?
  var wordEnd: Bool?
  var toFirstChar: Bool?
  var explicitRepeat: Bool?
  var bigWord: Bool?
  var repeatIsExplicit: Bool?
  var noRepeat: Bool?
  var fullLine: Bool?
  var registerName: String?
  var indentRight: Bool?
  var toLower: Bool?
  var shouldMoveCursor: Bool?
  var lastSel: LastSel?
  var keepCursor: Bool?
  var head: Pos?
  var position: String?
  var backtrack: Bool?
  var increase: Bool?
  var after: Bool?
  var matchIndent: Bool?
  var isEdit: Bool?
  var insertAt: String?
  var blockwise: Bool?
  var keepSpaces: Bool?
  var replace: Bool?
  var wholeWordOnly: Bool?
  var querySrc: String?
  var visualLine: Bool?

  init(`repeat`: Int? = nil, forward: Bool? = nil, selectedCharacter: String? = nil, linewise: Bool? = nil,
              textObjectInner: Bool? = nil, sameLine: Bool? = nil, repeatOffset: Int? = nil, toJumplist: Bool? = nil,
              inclusive: Bool? = nil, wordEnd: Bool? = nil, toFirstChar: Bool? = nil, explicitRepeat: Bool? = nil,
              bigWord: Bool? = nil, repeatIsExplicit: Bool? = nil, noRepeat: Bool? = nil, fullLine: Bool? = nil,
              registerName: String? = nil, indentRight: Bool? = nil, toLower: Bool? = nil, shouldMoveCursor: Bool? = nil,
              lastSel: LastSel? = nil, keepCursor: Bool? = nil, head: Pos? = nil, position: String? = nil,
              backtrack: Bool? = nil, increase: Bool? = nil, after: Bool? = nil, matchIndent: Bool? = nil,
              isEdit: Bool? = nil, insertAt: String? = nil, blockwise: Bool? = nil, keepSpaces: Bool? = nil,
              replace: Bool? = nil, wholeWordOnly: Bool? = nil, querySrc: String? = nil, visualLine: Bool? = nil) {
    self.repeat = `repeat`; self.forward = forward; self.selectedCharacter = selectedCharacter; self.linewise = linewise
    self.textObjectInner = textObjectInner; self.sameLine = sameLine; self.repeatOffset = repeatOffset
    self.toJumplist = toJumplist; self.inclusive = inclusive; self.wordEnd = wordEnd; self.toFirstChar = toFirstChar
    self.explicitRepeat = explicitRepeat; self.bigWord = bigWord; self.repeatIsExplicit = repeatIsExplicit
    self.noRepeat = noRepeat; self.fullLine = fullLine; self.registerName = registerName; self.indentRight = indentRight
    self.toLower = toLower; self.shouldMoveCursor = shouldMoveCursor; self.lastSel = lastSel; self.keepCursor = keepCursor
    self.head = head; self.position = position; self.backtrack = backtrack; self.increase = increase; self.after = after
    self.matchIndent = matchIndent; self.isEdit = isEdit; self.insertAt = insertAt; self.blockwise = blockwise
    self.keepSpaces = keepSpaces; self.replace = replace; self.wholeWordOnly = wholeWordOnly; self.querySrc = querySrc
    self.visualLine = visualLine
  }
  /// Object.assign({}, args), as copyArgs.
  func copy() -> Args {
    let a = Args()
    a.repeat = self.repeat; a.forward = forward; a.selectedCharacter = selectedCharacter; a.linewise = linewise
    a.textObjectInner = textObjectInner; a.sameLine = sameLine; a.repeatOffset = repeatOffset; a.toJumplist = toJumplist
    a.inclusive = inclusive; a.wordEnd = wordEnd; a.toFirstChar = toFirstChar; a.explicitRepeat = explicitRepeat
    a.bigWord = bigWord; a.repeatIsExplicit = repeatIsExplicit; a.noRepeat = noRepeat; a.fullLine = fullLine
    a.registerName = registerName; a.indentRight = indentRight; a.toLower = toLower; a.shouldMoveCursor = shouldMoveCursor
    a.lastSel = lastSel; a.keepCursor = keepCursor; a.head = head; a.position = position; a.backtrack = backtrack
    a.increase = increase; a.after = after; a.matchIndent = matchIndent; a.isEdit = isEdit; a.insertAt = insertAt
    a.blockwise = blockwise; a.keepSpaces = keepSpaces; a.replace = replace; a.wholeWordOnly = wholeWordOnly
    a.querySrc = querySrc; a.visualLine = visualLine
    return a
  }
}

/// OperatorArgs.lastSel, for an operator's repeat.
final class LastSel {
  var head: Pos, anchor: Pos
  var visualLine: Bool, visualBlock: Bool
  init(head: Pos, anchor: Pos, visualLine: Bool, visualBlock: Bool) {
    self.head = head; self.anchor = anchor; self.visualLine = visualLine; self.visualBlock = visualBlock
  }
}

/// vimKey; type is motion, operator, operatorMotion, action, search, ex, keyToKey, keyToEx or idle.
final class KeyCommand {
  var keys: String
  var type: String
  var context: String?
  var motion: String?
  var motionArgs: Args?
  var `operator`: String?
  var operatorArgs: Args?
  var operatorMotionArgs: Args?
  var action: String?
  var actionArgs: Args?
  var searchArgs: Args?
  var toKeys: String?
  var exArgs: ExParams?
  var isEdit: Bool?
  var interlaceInsertRepeat: Bool?
  var exitVisualBlock: Bool?
  var repeatOverride: Int?
  var noremap: Bool?
  var user: Bool?

  init(keys: String, type: String, context: String? = nil, motion: String? = nil, motionArgs: Args? = nil,
              operator op: String? = nil, operatorArgs: Args? = nil, operatorMotionArgs: Args? = nil, action: String? = nil,
              actionArgs: Args? = nil, searchArgs: Args? = nil, toKeys: String? = nil, exArgs: ExParams? = nil,
              isEdit: Bool? = nil, interlaceInsertRepeat: Bool? = nil, exitVisualBlock: Bool? = nil,
              repeatOverride: Int? = nil, noremap: Bool? = nil, user: Bool? = nil) {
    self.keys = keys; self.type = type; self.context = context; self.motion = motion; self.motionArgs = motionArgs
    self.operator = op; self.operatorArgs = operatorArgs; self.operatorMotionArgs = operatorMotionArgs
    self.action = action; self.actionArgs = actionArgs; self.searchArgs = searchArgs; self.toKeys = toKeys
    self.exArgs = exArgs; self.isEdit = isEdit; self.interlaceInsertRepeat = interlaceInsertRepeat
    self.exitVisualBlock = exitVisualBlock; self.repeatOverride = repeatOverride; self.noremap = noremap; self.user = user
  }
  /// Object.assign({}, mapping).
  func copy() -> KeyCommand {
    KeyCommand(keys: keys, type: type, context: context, motion: motion, motionArgs: motionArgs, operator: self.operator,
               operatorArgs: operatorArgs, operatorMotionArgs: operatorMotionArgs, action: action, actionArgs: actionArgs,
               searchArgs: searchArgs, toKeys: toKeys, exArgs: exArgs, isEdit: isEdit,
               interlaceInsertRepeat: interlaceInsertRepeat, exitVisualBlock: exitVisualBlock,
               repeatOverride: repeatOverride, noremap: noremap, user: user)
  }
}

final class ExParams {
  var commandName: String?
  var argString: String?
  var input: String?
  var args: [String]?
  var line: Int?
  var lineEnd: Int?
  var selectionLine: Int?
  var selectionLineEnd: Int?
  var setCfg: OptionScope?
  var callback: (() -> Void)?
  init(commandName: String? = nil, argString: String? = nil, input: String? = nil, args: [String]? = nil,
              line: Int? = nil, lineEnd: Int? = nil, selectionLine: Int? = nil, selectionLineEnd: Int? = nil,
              setCfg: OptionScope? = nil, callback: (() -> Void)? = nil) {
    self.commandName = commandName; self.argString = argString; self.input = input; self.args = args
    self.line = line; self.lineEnd = lineEnd; self.selectionLine = selectionLine; self.selectionLineEnd = selectionLineEnd
    self.setCfg = setCfg; self.callback = callback
  }
}

final class ExCommandDefinition {
  var name: String
  var shortName: String?
  var possiblyAsync: Bool?
  var excludeFromCommandHistory: Bool?
  var argDelimiter: String?
  var type: String?
  var toKeys: String?
  var toInput: String?
  var user: Bool?
  var noremap: Bool?
  init(name: String, shortName: String? = nil, possiblyAsync: Bool? = nil, excludeFromCommandHistory: Bool? = nil,
              argDelimiter: String? = nil, type: String? = nil, toKeys: String? = nil, toInput: String? = nil,
              user: Bool? = nil, noremap: Bool? = nil) {
    self.name = name; self.shortName = shortName; self.possiblyAsync = possiblyAsync
    self.excludeFromCommandHistory = excludeFromCommandHistory; self.argDelimiter = argDelimiter; self.type = type
    self.toKeys = toKeys; self.toInput = toInput; self.user = user; self.noremap = noremap
  }
}

/// :set's scope: local or global.
struct OptionScope { var scope: String?; init(scope: String? = nil) { self.scope = scope } }

/// type: boolean, number or string. callback stands for the option: called with a value it sets it, without one it reads
/// it; with no editor, the global value.
final class VimOption {
  var type: String
  var defaultValue: OptionValue?
  var callback: ((OptionValue?, Editor?) -> OptionValue?)?
  var value: OptionValue?
  init(type: String, defaultValue: OptionValue?, callback: ((OptionValue?, Editor?) -> OptionValue?)?) {
    self.type = type; self.defaultValue = defaultValue; self.callback = callback
  }
}
/// A buffer-local option's value ({value}).
final class OptionBox { var value: OptionValue?; init(_ value: OptionValue?) { self.value = value } }

/// The vim-mode-change event's {mode, subMode}.
struct ModeChange { let mode: String; let subMode: String?
  init(mode: String, subMode: String? = nil) { self.mode = mode; self.subMode = subMode } }

/// vim's selection in visual mode.
final class Sel {
  var anchor: Pos, head: Pos
  init(anchor: Pos, head: Pos) { self.anchor = anchor; self.head = head }
}

/// For gv and '< '>.
final class LastSelection {
  var anchorMark: Marker, headMark: Marker
  var visualLine: Bool, visualBlock: Bool, visualMode: Bool
  var anchor: Pos, head: Pos
  init(anchorMark: Marker, headMark: Marker, visualLine: Bool, visualBlock: Bool, visualMode: Bool, anchor: Pos, head: Pos) {
    self.anchorMark = anchorMark; self.headMark = headMark; self.visualLine = visualLine; self.visualBlock = visualBlock
    self.visualMode = visualMode; self.anchor = anchor; self.head = head
  }
}

/// A range for a text object, gn, or o in visual mode.
enum MotionResult {
  case pos(Pos)
  case range(Pos, Pos)
}

typealias MotionFn = (_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult?
typealias OperatorFn = (_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos?
typealias ActionFn = (_ cm: Editor, _ actionArgs: Args, _ vim: VimState) -> Void
typealias ExFn = (_ cm: Editor, _ params: ExParams) -> Void

final class InsertModeKey {
  let keyName: String
  let key: String
  let ctrlKey: Bool, altKey: Bool, metaKey: Bool, shiftKey: Bool
  init(_ keyName: String, _ e: KeyEvent) {
    self.keyName = keyName; key = e.key
    ctrlKey = e.ctrlKey; altKey = e.altKey; metaKey = e.metaKey; shiftKey = e.shiftKey
  }
}

/// textAt: a text and how far before the cursor it begins, vim.js's [string, number?].
enum InsertChange {
  case key(InsertModeKey)
  case text(String)
  case textAt(String, Int?)
}

/// A reference, as a JavaScript array is: a record copied (createInsertModeChanges) shares its list, as in vim.js (the x
/// of `:normal Ax` recorded in a macro lands after the macro has taken its copy).
final class InsertChanges {
  var items: [InsertChange]
  init(_ items: [InsertChange] = []) { self.items = items }
  var count: Int { items.count }
  func append(_ change: InsertChange) { items.append(change) }
  @discardableResult func popLast() -> InsertChange? { items.popLast() }
}

final class InsertModeChanges {
  var changes: InsertChanges
  var expectCursorActivityForChange: Bool
  var visualBlock: Int?
  var maybeReset: Bool?
  var ignoreCount: Int?
  var repeatOverride: Int?
  /// Write.md: what the next typed change is recorded as, in place of its text (a pair put in with the caret between).
  var nextChangeRecordedAs: [InsertChange]?
  /// Write.md: the cursor moved as part of a key typed (a closing character stepped over): not a jump that starts
  /// the recording again.
  var keepThroughMove = false
  /// createInsertModeChanges(c): the same list as `c`'s.
  init(_ c: InsertModeChanges? = nil) {
    changes = c?.changes ?? InsertChanges()
    expectCursorActivityForChange = c?.expectCursorActivityForChange ?? false
  }
}

/// For restoring what insert-mode key bindings typed over (ChangeQueue).
final class ChangeQueue {
  var removed: [String] = []
  var inserted = ""
  init() {}
}

final class InputState {
  var prefixRepeat: [String] = []
  var motionRepeat: [String] = []
  var `operator`: String?
  var operatorArgs: Args?
  var motion: String?
  var motionArgs: Args?
  var keyBuffer: [String] = []
  var registerName: String?
  var changeQueue: ChangeQueue?
  var operatorShortcut: String?
  var selectedCharacter: String?
  var repeatOverride: Int?
  var changeQueueList: [ChangeQueue?]?
  init() {}
  func pushRepeatDigit(_ n: String) {
    if self.operator == nil { prefixRepeat = prefixRepeat + [n] } else { motionRepeat = motionRepeat + [n] }
  }
  func getRepeat() -> Int {
    var count = 0
    if !prefixRepeat.isEmpty || !motionRepeat.isEmpty {
      count = 1
      if !prefixRepeat.isEmpty { count *= parseInt(prefixRepeat.joined()) ?? 0 }
      if !motionRepeat.isEmpty {
        let (product, overflow) = count.multipliedReportingOverflow(by: parseInt(motionRepeat.joined()) ?? 0)
        count = overflow ? jsMaxInteger : min(product, jsMaxInteger)
      }
    }
    return count
  }
}

class Register {
  var keyBuffer: [String] = []
  var insertModeChanges: [InsertModeChanges] = []
  var searchQueries: [String] = []
  var linewise = false
  var blockwise = false
  init(_ text: String? = nil, _ linewise: Bool? = nil, _ blockwise: Bool? = nil) {
    clear()
    keyBuffer = [text ?? ""]
    self.linewise = linewise ?? false
    self.blockwise = blockwise ?? false
  }
  func setText(_ text: String? = nil, _ linewise: Bool? = nil, _ blockwise: Bool? = nil) {
    keyBuffer = [text ?? ""]
    self.linewise = linewise ?? false
    self.blockwise = blockwise ?? false
  }
  func pushText(_ text: String, _ linewise: Bool? = nil) {
    if linewise == true {
      if !self.linewise { keyBuffer.append("\n") }
      self.linewise = true
    }
    keyBuffer.append(text)
  }
  func pushInsertModeChanges(_ changes: InsertModeChanges) { insertModeChanges.append(InsertModeChanges(changes)) }
  func pushSearchQuery(_ query: String) { searchQueries.append(query) }
  func clear() {
    keyBuffer = []
    insertModeChanges = []
    searchQueries = []
    linewise = false
  }
  func toString() -> String { keyBuffer.joined() }
}

/// The unnamed register always holds what the last used register holds.
final class RegisterController {
  var registers: JSObject<Register>
  var unnamedRegister: Register
  unowned let vim: Vim
  init(_ registers: JSObject<Register>, _ vim: Vim) {
    self.vim = vim
    var r = registers
    unnamedRegister = Register()
    r["\""] = unnamedRegister
    r["."] = Register()
    r[":"] = Register()
    r["/"] = Register()
    r["+"] = Register()
    self.registers = r
  }
  func pushText(_ registerName: String?, _ op: String, _ textIn: String, _ linewise: Bool? = nil, _ blockwise: Bool? = nil) {
    /* the black hole register */
    if registerName == "_" { return }
    var text = textIn
    if linewise == true && text.charAt(text.length - 1) != "\n" { text += "\n" }
    /* an uppercase name is its lowercase register, appended to */
    let register = isValidRegister(registerName) ? getRegister(registerName) : nil
    guard let register, let registerName, !registerName.isEmpty else {
      switch op {
      case "yank":
        registers["0"] = Register(text, linewise, blockwise)
      case "delete", "change":
        if text.indexOf("\n") == -1 {
          registers["-"] = Register(text, linewise)
        } else {
          shiftNumericRegisters_()
          registers["1"] = Register(text, linewise)
        }
      default: break
      }
      unnamedRegister.setText(text, linewise, blockwise)
      return
    }
    if vim.isUpperCase(registerName) { register.pushText(text, linewise) } else { register.setText(text, linewise, blockwise) }
    if registerName == "+" { VimClipboard.write(text) }
    unnamedRegister.setText(register.toString(), linewise)
  }
  /// Made if new; the unnamed register for a name not valid.
  func getRegister(_ name: String? = nil) -> Register {
    guard isValidRegister(name), let lower = name?.lowercased() else { return unnamedRegister }
    if registers[lower] == nil { registers[lower] = Register() }
    return registers[lower]!
  }
  func isValidRegister(_ name: String?) -> Bool {
    guard let name, !name.isEmpty else { return false }
    return vim.validRegisters.contains(name) || RegExp(lit: "^\\w$").test(name)
  }
  func shiftNumericRegisters_() {
    for i in stride(from: 9, through: 2, by: -1) { registers[String(i)] = getRegister(String(i - 1)) }
  }
}

final class HistoryController {
  var historyBuffer: [String] = []
  var iterator = 0
  var initialPrefix: String?
  init() {}
  /// The input acts as the prefix typed until completion starts, then as what was completed.
  func nextMatch(_ input: String, _ up: Bool) -> String? {
    let dir = up ? -1 : 1
    if initialPrefix == nil { initialPrefix = input }
    var i = iterator + dir
    while up ? i >= 0 : i < historyBuffer.count {
      let element = historyBuffer[i]
      for j in 0...element.length where initialPrefix == element.substring(0, j) {
        iterator = i
        return element
      }
      i += dir
    }
    if i >= historyBuffer.count {
      iterator = historyBuffer.count
      return initialPrefix
    }
    if i < 0 { return input }
    return nil
  }
  func pushInput(_ input: String) {
    if let index = historyBuffer.firstIndex(of: input) { historyBuffer.remove(at: index) }
    if !input.isEmpty { historyBuffer.append(input) }
  }
  func reset() {
    initialPrefix = nil
    iterator = historyBuffer.count
  }
}

/// createCircularJumpList.
final class CircularJumpList {
  let size = 100
  var pointer = -1, head = 0, tail = 0
  var buffer: [Marker?]
  /// Used for # and * jumps.
  var cachedCursor: Pos?
  init() { buffer = Array(repeating: nil, count: size) }

  func add(_ cm: Editor, _ oldCur: Pos, _ newCur: Pos) {
    let current = ((pointer % size) + size) % size
    let curMark = buffer[current]
    func useNextSlot(_ cursor: Pos) {
      pointer += 1
      let next = ((pointer % size) + size) % size
      buffer[next]?.clear()
      buffer[next] = cm.setBookmark(cursor)
    }
    if let curMark {
      if let markPos = curMark.find(), !(markPos.line == oldCur.line && markPos.ch == oldCur.ch) { useNextSlot(oldCur) }
    } else {
      useNextSlot(oldCur)
    }
    useNextSlot(newCur)
    head = pointer
    tail = pointer - size + 1
    if tail < 0 { tail = 0 }
  }
  func move(_ cm: Editor, _ offset: Int) -> Marker? {
    pointer += offset
    if pointer > head { pointer = head } else if pointer < tail { pointer = tail }
    var mark = buffer[((size + pointer) % size + size) % size]
    if let m = mark, m.find() == nil {
      let inc = offset > 0 ? 1 : -1
      let oldCur = cm.getCursor()
      repeat {
        pointer += inc
        mark = buffer[((size + pointer) % size + size) % size]
        if let m = mark, let newCur = m.find(), !(oldCur.line == newCur.line && oldCur.ch == newCur.ch) { break }
      } while pointer < head && pointer > tail
    }
    return mark
  }
  func find(_ cm: Editor, _ offset: Int) -> Pos? {
    let oldPointer = pointer
    let mark = move(cm, offset)
    pointer = oldPointer
    return mark?.find()
  }
}

final class MacroModeState {
  var latestRegister: String?
  var isPlaying = false
  var isRecording = false
  var replaySearchQueries: [String] = []
  var onRecordingDone: ((String?) -> Void)?
  var lastInsertModeChanges = InsertModeChanges()
  /// The last edit a macro played, which recordLastEdit does not record while one plays.
  var playedEdit: (InputState, KeyCommand?)?
  unowned let vim: Vim
  init(_ vim: Vim) { self.vim = vim }
  func exitMacroRecordMode() {
    let state = vim.vimGlobalState.macroModeState
    state.onRecordingDone?(nil)
    state.onRecordingDone = nil
    state.isRecording = false
  }
  func enterMacroRecordMode(_ cm: Editor, _ registerName: String) {
    let register = vim.vimGlobalState.registerController.getRegister(registerName)
    register.clear()
    latestRegister = registerName
    let template = dom("span", .attrs(["class": "cm-vim-message"]), .text("recording @" + registerName))
    onRecordingDone = cm.openDialog(template, { _ in }, DialogOptions(bottom: true))
    isRecording = true
  }
}

final class SearchOverlay {
  let query: RegExp
  init(_ query: RegExp) { self.query = query }
}

/// The query and its direction are the engine's, shared by every editor.
final class SearchState {
  var highlightTimeout: Int?
  var searchOverlay: SearchOverlay?
  var annotate: AnyObject?
  unowned let vim: Vim
  init(_ vim: Vim) { self.vim = vim }
  func getQuery() -> RegExp? { vim.vimGlobalState.query }
  func setQuery(_ query: RegExp?) { vim.vimGlobalState.query = query }
  func getOverlay() -> SearchOverlay? { searchOverlay }
  func setOverlay(_ overlay: SearchOverlay?) { searchOverlay = overlay }
  func isReversed() -> Bool? { vim.vimGlobalState.isReversed }
  func setReversed(_ reversed: Bool) { vim.vimGlobalState.isReversed = reversed }
}

/// A class: a prompt typed into by a mapping (the virtual prompt) gathers its value here.
final class PromptOptions {
  var onClose: ((String) -> Void)?
  var prefix: DomPart
  var desc: DomPart?
  var onKeyUp: ((KeyEvent, String, @escaping (String?) -> Void) -> Void)?
  var onKeyDown: ((KeyEvent, String, @escaping (String?) -> Void) -> Bool)?
  var value: String?
  var selectValueOnOpen: Bool?
  init(onClose: ((String) -> Void)? = nil, prefix: DomPart, desc: DomPart? = nil,
              onKeyUp: ((KeyEvent, String, @escaping (String?) -> Void) -> Void)? = nil,
              onKeyDown: ((KeyEvent, String, @escaping (String?) -> Void) -> Bool)? = nil,
              value: String? = nil, selectValueOnOpen: Bool? = nil) {
    self.onClose = onClose; self.prefix = prefix; self.desc = desc; self.onKeyUp = onKeyUp; self.onKeyDown = onKeyDown
    self.value = value; self.selectValueOnOpen = selectValueOnOpen
  }
}

/// A JavaScript object's key order: integer names first, in order, then the rest as first set (one deleted and set again
/// goes last), which `:marks`, `:registers`, ]` and [` follow.
struct JSObject<Value> {
  private var table: [String: Value] = [:]
  private var order: [String] = []
  init() {}
  subscript(name: String) -> Value? {
    get { table[name] }
    set {
      if let newValue {
        if table.updateValue(newValue, forKey: name) == nil { order.append(name) }
      } else if table.removeValue(forKey: name) != nil {
        order.removeAll { $0 == name }
      }
    }
  }
  var keys: [String] {
    func index(_ k: String) -> Int? { Int(k).flatMap { $0 >= 0 && String($0) == k ? $0 : nil } }
    return order.filter { index($0) != nil }.sorted { index($0)! < index($1)! } + order.filter { index($0) == nil }
  }
}

final class VimState {
  var onPasteFn: Listener?
  var sel = Sel(anchor: Pos(0, 0), head: Pos(0, 0))
  var insertModeReturn = false
  var visualBlock = false
  var marks = JSObject<Marker>()
  var visualMode = false
  var insertMode = false
  var lastSelection: LastSelection?
  var searchState_: SearchState?
  var lastEditActionCommand: KeyCommand?
  var lastPastedText: String?
  /// Cleared when a command that is not a motion runs.
  var lastMotion: MotionFn?
  /// Its name in the table: vim.js asks which motion it was by comparing functions (moveByLines, moveByDisplayLines),
  /// which Swift cannot.
  var lastMotionName: String?
  var options: [String: OptionBox] = [:]
  var lastEditInputState: InputState?
  var inputState = InputState()
  var visualLine = false
  /// The count of an insert (3i), only while in insert mode.
  var insertModeRepeat: Int?
  /// The column j and k keep to across shorter lines, and gj and gk's on screen.
  var lastHSPos: Double = -1
  var lastHPos: Int = -1
  var wasInVisualBlock: Bool?
  var insertEnd: Marker?
  var status = ""
  var exMode: Bool?
  var mode: String?
  /// Whether the next character is to be read literally (f<character>, r<character>, under a langmap).
  var expectLiteralNext = false
  init() {}
}

final class VimGlobalState {
  var searchQuery: String?
  var searchIsReversed = false
  var lastSubstituteReplacePart: String?
  var jumpList = CircularJumpList()
  var macroModeState: MacroModeState
  /// The latest f, t, F or T.
  var lastCharacterSearch = (increment: 0, forward: true, selectedCharacter: "")
  var registerController: RegisterController
  var searchHistoryController = HistoryController()
  var exCommandHistoryController = HistoryController()
  var query: RegExp?
  var isReversed: Bool?
  init(_ vim: Vim) {
    macroModeState = MacroModeState(vim)
    registerController = RegisterController(JSObject(), vim)
  }
}

struct CommandMatch {
  var type: String          // "none", "partial", "full", "clear"
  var command: KeyCommand?
  var expectLiteralNext = false
  init(type: String, command: KeyCommand? = nil, expectLiteralNext: Bool = false) {
    self.type = type; self.command = command; self.expectLiteralNext = expectLiteralNext
  }
}

struct Langmap {
  var string: String
  var keymap: [String: String]
  var remapCtrl: Bool?
}
