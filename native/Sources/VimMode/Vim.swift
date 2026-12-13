/* a port of CodeMirror's vim mode (vim.js, @replit/codemirror-vim-core, MIT, its notice kept with this code's licence), line
   by line, so that its test suite (vim_test.js) is the engine's specification.
   initVim's local variables are this class's properties, its functions methods of the same name, each file a section
   of vim.js. A table's entry is a method prefixed with its table: motion_moveToEol is motions.moveToEol, where
   moveToEol is the helper of that name. */
import Foundation

final class Vim {
  /// As every editor on a page shares one vim: the registers, the histories, a macro recorded in one and played in another.
  static let shared = Vim()

  /* the keymap: the user's mappings first, then the defaults (defaultKeymapLength of them) */
  var defaultKeymap: [KeyCommand] = []
  var defaultKeymapLength = 0
  var defaultExCommandMap: [ExCommandDefinition] = []
  /// How many mappings use each key: a key no mapping uses is read by its place on the keyboard when it is not ASCII.
  var usedKeys: [String: Int] = [:]
  var langmap = Langmap(string: "", keymap: [:], remapCtrl: nil)
  var options: [String: VimOption] = [:]
  var vimGlobalState: VimGlobalState!
  var validRegisters = ["-", "\"", ".", ":", "_", "/", "+"]
  var suppressErrorLogging = false
  var lastInsertModeKeyTimer: Int?
  var keyToKeyStack: [AnyObject] = []
  var noremap = false
  var virtualPrompt: PromptOptions?
  var highlightTimeout = 0
  var keyDepth = 0, unwindingKeys = false
  static var maxKeyDepth = 1000
  /// True keeps vim.js's way where the port does as Vim (DEVIATIONS.md), for comparing the two engines key by key.
  static var likeVimJS = false

  var motions: [String: MotionFn] = [:]
  var operators: [String: OperatorFn] = [:]
  var actions: [String: ActionFn] = [:]
  var exCommands: [String: ExFn] = [:]
  lazy var exCommandDispatcher = ExCommandDispatcher(self)

  /* one object each, as vim.js passes one function to on and off */
  lazy var onCursorActivityListener = Listener { [unowned self] args in self.onCursorActivity(args[0] as! Editor) }
  lazy var onChangeListener = Listener { [unowned self] args in self.onChange(args[0] as! Editor, args[1] as! Change) }
  lazy var onKeyEventTargetKeyDownListener = Listener { [unowned self] args in self.onKeyEventTargetKeyDown(args[0] as! KeyEvent) }

  init() {
    setUpKeymap()
    setUpOptions()
    setUpMotions()
    setUpOperators()
    setUpActions()
    setUpSearch()
    setUpExCommands()
    setUpInsertMode()
    resetVimGlobalState()
  }
}
