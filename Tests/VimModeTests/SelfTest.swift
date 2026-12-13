@testable import VimMode
/* the view's own cases: keys typed as real NSEvents through the view's own keyDown, so that AppKit's key translation and
   typing are on the path, in a window never ordered in, as a test window on a full-screen Space is not painted. A view
   built on VimTextView can run its own cases through the same harness. */
import AppKit

final class VimTextView2: VimTextView { override class var usesTextKit2: Bool { true } }

final class Harness: NSObject, NSWindowDelegate {
  let window: NSWindow
  let textView: VimTextView
  let bar: VimBar

  init(text: String, options: [String: Any] = ["tabSize": 4, "indentUnit": 2], textKit2: Bool = false,
       view: SelfTest.Views = SelfTest.vimViews) {
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled, .resizable],
                      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 30, width: 640, height: 370))
    scrollView.hasVerticalScroller = true
    let frame = NSRect(x: 0, y: 0, width: 640, height: 370)
    textView = view.make(frame, textKit2)
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    scrollView.documentView = textView
    bar = VimBar(frame: NSRect(x: 0, y: 0, width: 640, height: 30))
    bar.textView = textView
    textView.chrome = bar
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
    content.addSubview(scrollView)
    content.addSubview(bar)
    window.contentView = content
    super.init()
    window.delegate = self
    textView.attachVim(options: options)
    textView.load(text)
    window.makeFirstResponder(textView)
  }

  func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
    (client as? NSTextField) === bar.field ? bar.fieldEditor : nil
  }

  func place(_ line: Int, _ ch: Int) {
    textView.driver?.setCursor(line, ch)
    textView.flush()
  }

  var cursor: (Int, Int) { textView.driver.map { ($0.cursor.line, $0.cursor.ch) } ?? (0, 0) }

  /// Keys in vim's notation (<Esc>, <C-r>, <Up>…).
  func type(_ keys: String) {
    for key in Harness.split(keys) {
      guard let event = Harness.event(key, window: window) else { continue }
      if bar.isPromptOpen, let editor = window.firstResponder as? PromptEditor { editor.keyDown(with: event) }
      else { textView.keyDown(with: event) }
      RunLoop.current.run(until: Date())
    }
  }

  /// For the engine's timers: the search's highlight comes 50 ms after the search.
  func wait(_ seconds: TimeInterval) {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
  }

  static let named = try! NSRegularExpression(
    pattern: "^<((?:[CSAM]-)*)(Esc|CR|BS|Tab|Up|Down|Left|Right|Del|Space|Home|End|PageUp|PageDown|Ins|[^<>])>")

  static func split(_ keys: String) -> [String] {
    var out: [String] = []
    var rest = Substring(keys)
    while let first = rest.first {
      let s = String(rest)
      if first == "<", let m = named.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)),
         m.range(at: 1).length > 0 || m.range(at: 2).length > 1 {
        let token = (s as NSString).substring(with: m.range)
        out.append(token)
        rest = rest.dropFirst(token.count)
      } else {
        out.append(String(first))
        rest = rest.dropFirst()
      }
    }
    return out
  }

  static let special: [String: (UInt16, String)] = [
    "Esc": (53, "\u{1b}"), "CR": (36, "\r"), "BS": (51, "\u{7f}"), "Del": (117, "\u{f728}"), "Tab": (48, "\t"),
    "Space": (49, " "), "Up": (126, "\u{f700}"), "Down": (125, "\u{f701}"), "Left": (123, "\u{f702}"),
    "Right": (124, "\u{f703}"), "Home": (115, "\u{f729}"), "End": (119, "\u{f72b}"), "PageUp": (116, "\u{f72c}"),
    "PageDown": (121, "\u{f72d}"), "Ins": (114, "\u{f746}"),
  ]

  /// As a US keyboard sends it; C, S, A and M are Control, Shift, Option and Command.
  static func event(_ key: String, window: NSWindow) -> NSEvent? {
    var name = key, flags: NSEvent.ModifierFlags = []
    if key == "\n" { name = "CR" }
    else if let m = named.firstMatch(in: key, range: NSRange(location: 0, length: (key as NSString).length)),
            m.range.length == (key as NSString).length, key.count > 1 {
      let mods = (key as NSString).substring(with: m.range(at: 1))
      name = (key as NSString).substring(with: m.range(at: 2))
      if mods.contains("C-") { flags.insert(.control) }
      if mods.contains("S-") { flags.insert(.shift) }
      if mods.contains("A-") { flags.insert(.option) }
      if mods.contains("M-") { flags.insert(.command) }
    }
    var code: UInt16 = 0, chars = name, plain = name
    if let (c, typed) = special[name] {
      code = c; chars = typed; plain = typed
    } else {
      if let (c, shifted) = keyCodes[name] { code = c; if shifted { flags.insert(.shift) } }
      if flags.contains(.control), let scalar = name.lowercased().unicodeScalars.first?.value, scalar >= 0x61, scalar <= 0x7a {
        chars = String(UnicodeScalar(UInt8(scalar - 0x60)))
      }
    }
    return raw(chars, plain, code: code, flags: flags, window: window)
  }

  static func raw(_ chars: String, _ plain: String, code: UInt16, flags: NSEvent.ModifierFlags, window: NSWindow) -> NSEvent? {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                     windowNumber: window.windowNumber, context: nil, characters: chars,
                     charactersIgnoringModifiers: plain, isARepeat: false, keyCode: code)
  }

  /// A US keyboard's, true where Shift is down.
  static let keyCodes: [String: (UInt16, Bool)] = {
    var map: [String: (UInt16, Bool)] = [:]
    for (code, name) in VimTextView.codes {
      if name.hasPrefix("Key") { let l = String(name.dropFirst(3)); map[l.lowercased()] = (code, false); map[l] = (code, true) }
      if name.hasPrefix("Digit") { map[String(name.dropFirst(5))] = (code, false) }
    }
    let plain: [String: UInt16] = ["=": 24, "-": 27, "]": 30, "[": 33, "'": 39, ";": 41, "\\": 42, ",": 43, "/": 44,
                                   ".": 47, "`": 50, " ": 49]
    let shifted: [String: UInt16] = ["+": 24, "_": 27, "}": 30, "{": 33, "\"": 39, ":": 41, "|": 42, "<": 43, "?": 44,
                                     ">": 47, "~": 50, "!": 18, "@": 19, "#": 20, "$": 21, "^": 22, "%": 23, "(": 25,
                                     "&": 26, "*": 28, ")": 29]
    for (c, code) in plain { map[c] = (code, false) }
    for (c, code) in shifted { map[c] = (code, true) }
    return map
  }()
}

enum SelfTest {
  struct Case {
    var name: String
    var text: String
    var at: (Int, Int) = (0, 0)
    var keys: String
    var expect: String? = nil
    var cursor: (Int, Int)? = nil
    var check: ((Harness) -> String?)? = nil
    var vim = true   /* false: vim detached */
    var vimsWay = false   /* where the Swift engine does as Vim does and vim.js does not: not run on vim.js */
  }

  static let cases: [Case] = [
    Case(name: "hjkl", text: "abc\ndef\nghi", keys: "jjllkh", cursor: (1, 1)),
    Case(name: "l stops at the line's end", text: "abc\ndef", keys: "llll", cursor: (0, 2)),
    Case(name: "w b e", text: "one two three", keys: "wwbe", cursor: (0, 6)),
    Case(name: "$", text: "  hello world", at: (0, 5), keys: "$", cursor: (0, 12)),
    Case(name: "0 ^", text: "  hello world", at: (0, 5), keys: "0^", cursor: (0, 2)),
    Case(name: "G", text: "one\n  two\nthree", at: (1, 3), keys: "G", cursor: (2, 0)),
    Case(name: "gg", text: "one\n  two\nthree", at: (2, 3), keys: "gg", cursor: (0, 0)),
    Case(name: "dd", text: "a\nb\nc", at: (1, 0), keys: "dd", expect: "a\nc", cursor: (1, 0)),
    Case(name: "yy p", text: "a\nb", keys: "yyp", expect: "a\na\nb", cursor: (1, 0)),
    Case(name: "x", text: "abc", at: (0, 1), keys: "x", expect: "ac", cursor: (0, 1)),
    Case(name: "dw", text: "one two", keys: "dw", expect: "two", cursor: (0, 0)),
    Case(name: "cw", text: "one two", keys: "cwONE<Esc>", expect: "ONE two", cursor: (0, 2)),
    Case(name: "ciw", text: "foo bar baz", at: (0, 5), keys: "ciwX<Esc>", expect: "foo X baz", cursor: (0, 4)),
    Case(name: "ci\"", text: "say \"hello\" now", at: (0, 7), keys: "ci\"bye<Esc>", expect: "say \"bye\" now", cursor: (0, 7)),
    Case(name: "diw", text: "foo bar baz", at: (0, 5), keys: "diw", expect: "foo  baz", cursor: (0, 4)),
    Case(name: "daw", text: "foo bar baz", at: (0, 5), keys: "daw", expect: "foo baz", cursor: (0, 4)),
    Case(name: "3j", text: "a\nb\nc\nd\ne", keys: "3j", cursor: (3, 0)),
    Case(name: "2dd", text: "a\nb\nc\nd", keys: "2dd", expect: "c\nd", cursor: (0, 0)),
    Case(name: ". repeats dw", text: "a b c d", keys: "dw..", expect: "d"),
    Case(name: ". repeats an insert", text: "x\ny", keys: "Ahi<Esc>j.", expect: "xhi\nyhi"),
    Case(name: "u undoes an insert in one step", text: "hello", keys: "ifoo bar<Esc>u", expect: "hello", cursor: (0, 0)),
    Case(name: "Ctrl-r redoes it", text: "hello", keys: "ifoo bar<Esc>u<C-r>", expect: "foo barhello"),
    Case(name: "u undoes the last insert only", text: "x", keys: "ifoo<Esc>abar<Esc>u", expect: "foox"),
    Case(name: "u undoes one command at a time", text: "abc", keys: "xxu", expect: "bc"),
    Case(name: "cw and its insert are one step", text: "one two", keys: "cwONE<Esc>u", expect: "one two"),
    /* an insert's step broken as vim breaks it (an arrow, :help ins-special-special) and as CodeMirror's history does (a
       pause, an edit away from the last one); with vim off the same */
    Case(name: "an arrow in an insert begins a step", text: "", keys: "ifoo<Left>bar<Esc>u", expect: "foo"),
    Case(name: "a pause in an insert begins a step", text: "", keys: "", check: { h in
      h.type("ifoo"); Thread.sleep(forTimeInterval: VimTextView.undoPause + 0.1); h.type("bar<Esc>u")
      return h.textView.string == "foo" ? nil : "the text is \(h.textView.string.debugDescription)"
    }),
    Case(name: "an edit away from the last begins a step", text: "a\nb", keys: "", check: { h in
      h.type("Ax")
      h.textView.setSelectedRange(NSRange(location: (h.textView.string as NSString).length, length: 0))
      h.type("y<Esc>u")
      return h.textView.string == "ax\nb" ? nil : "the text is \(h.textView.string.debugDescription)"
    }),
    Case(name: "Edit › Undo and Redo walk vim's steps", text: "hello", keys: "", check: { h in
      let v = h.textView, undo = NSMenuItem(title: "Undo", action: #selector(VimTextView.undo(_:)), keyEquivalent: "z")
      h.type("ifoo <Esc>")
      guard v.validateUserInterfaceItem(undo) else { return "Undo is off after an insert" }
      guard v.tryToPerform(#selector(VimTextView.undo(_:)), with: undo), v.string == "hello" else { return "after Undo the text is \(v.string.debugDescription)" }
      guard !v.validateUserInterfaceItem(undo) else { return "Undo is on with nothing to undo" }
      guard v.tryToPerform(#selector(VimTextView.redo(_:)), with: nil), v.string == "foo hello" else { return "after Redo the text is \(v.string.debugDescription)" }
      return nil
    }),
    Case(name: "with vim off, an arrow begins a step", text: "", keys: "", check: { h in
      h.type("foo<Left>bar"); h.textView.vimUndo.undo()
      return h.textView.string == "foo" ? nil : "the text is \(h.textView.string.debugDescription)"
    }, vim: false),
    Case(name: "o", text: "a\nb", keys: "onew<Esc>", expect: "a\nnew\nb", cursor: (1, 2)),
    Case(name: "O", text: "a\nb", at: (1, 0), keys: "Otop<Esc>", expect: "a\ntop\nb", cursor: (1, 2)),
    Case(name: "A I", text: "  mid", at: (0, 3), keys: "Aend<Esc>Istart<Esc>", expect: "  startmidend", cursor: (0, 6)),
    Case(name: "v d", text: "hello world", keys: "vlld", expect: "lo world", cursor: (0, 0)),
    // P leaves the cursor after the text, not on its last character as Vim does: vim.js's continuePaste adds the
    // text's length, as the CodeMirror 6 adapter shows too
    Case(name: "v y P", text: "hello world", keys: "veyP", expect: "hellohello world", cursor: (0, 5)),
    Case(name: "gq on a line indented past the width", text: String(repeating: " ", count: 90) + "word\nnext",
         keys: "gqq", expect: String(repeating: " ", count: 90) + "word\nnext"),
    Case(name: "V d", text: "a\nb\nc", at: (1, 0), keys: "Vd", expect: "a\nc"),
    Case(name: "V y p", text: "a\nb\nc", keys: "VjyGp", expect: "a\nb\nc\na\nb", cursor: (3, 0)),
    Case(name: ">>", text: "foo\nbar", keys: ">>", expect: "  foo\nbar", cursor: (0, 2)),
    Case(name: "<<", text: "    foo", at: (0, 4), keys: "<<", expect: "  foo"),
    Case(name: "r", text: "abc", keys: "rx", expect: "xbc", cursor: (0, 0)),
    Case(name: "J", text: "a\n  b", keys: "J", expect: "a b", cursor: (0, 1)),
    Case(name: "/search", text: "foo bar foo baz foo", keys: "/foo<CR>", cursor: (0, 8)),
    Case(name: "/search n", text: "foo bar foo baz foo", keys: "/foo<CR>n", cursor: (0, 16)),
    Case(name: "?search N", text: "foo bar foo baz foo", at: (0, 16), keys: "?foo<CR>N", cursor: (0, 16)),
    Case(name: "the search is highlighted", text: "foo bar foo baz foo", keys: "/foo<CR>", check: { h in
      h.wait(0.2)
      return h.textView.highlightCount == 3 ? nil : "\(h.textView.highlightCount) matches highlighted, not 3"
    }),
    Case(name: ":s on a line", text: "aaa\naaa", keys: ":s/a/b/g<CR>", expect: "bbb\naaa"),
    Case(name: ":%s", text: "aaa\naaa", keys: ":%s/a/c/g<CR>", expect: "ccc\nccc"),
    Case(name: ":%s is one undo step", text: "aaa\naaa", keys: ":%s/a/c/g<CR>u", expect: "aaa\naaa"),
    Case(name: ":s///c takes y and n as keys", text: "a a a", keys: ":s/a/b/gc<CR>yny", expect: "b a b"),
    Case(name: "Esc leaves the command line", text: "abc", keys: ":s/a/b/<Esc>x", expect: "bc"),
    Case(name: "a line number past Int goes to the last line", text: "a\nb", keys: ":99999999999999999999<CR>x", expect: "a\n"),
    Case(name: ":set tw= with no number is ignored", text: "abc", keys: ":set tw=abc<CR>x", expect: "bc"),
    // where vim.js leaves Vim's way and the Swift engine keeps it (DEVIATIONS.md)
    Case(name: ". after 3o adds three lines", text: "a", keys: "3ofoo<Esc>.", expect: "a\nfoo\nfoo\nfoo\nfoo\nfoo\nfoo",
         vimsWay: true),
    Case(name: "a counted append played from a macro", text: "a\nb", keys: "qa3Ax<Esc>jq@a", expect: "axxx\nbxxx", vimsWay: true),
    Case(name: "a counted o played from a macro", text: "a", keys: "qa2ox<Esc>q@a", expect: "a\nx\nx\nx\nx", vimsWay: true),
    Case(name: "the . register takes a Backspace", text: "", keys: "ifoo<BS>x<Esc>\".p", expect: "foxfox", vimsWay: true),
    Case(name: ":s with no pattern yet says so", text: "abc", keys: "", expect: "abc", check: { h in
      Vim.shared.resetVimGlobalState()   /* the last search is every view's */
      h.type(":s//x/<CR>")
      return h.bar.lastMessage == "No previous regular expression" ? nil : "the message is \(h.bar.lastMessage.debugDescription)"
    }, vimsWay: true),
    Case(name: "a backreference of twenty digits is searched for", text: "abc", keys: "/\\11111111111111111111<CR>",
         expect: "abc"),
    Case(name: "<C-a> on the largest 64-bit number", text: "9223372036854775807", keys: "<C-a>", check: { h in
      let s = h.textView.string
      return !s.isEmpty && s.allSatisfy(\.isNumber) && s != "9223372036854775807" ? nil : "the text is \(s.debugDescription)"
    }),
    Case(name: ":set tw to 1e19 and read it back", text: "abc", keys: ":set tw=1e19<CR>:set tw?<CR>", expect: "abc",
         check: { h in
      h.bar.lastMessage.contains("tw=10000000000000000000") ? nil : "the message is \(h.bar.lastMessage.debugDescription)"
    }),
    Case(name: "vim turned off while a search's highlight is due", text: "abc", keys: "", expect: "abc", check: { h in
      h.type("/b<CR>")
      h.textView.detachVim()
      h.wait(0.1)
      return nil
    }),
    Case(name: "a paste counted past the longest string does nothing", text: "abc", keys: "x9999999999999999p", expect: "bc",
         vimsWay: true),
    Case(name: "Edit › Undo in normal mode is u", text: "a\nb", keys: "ddx", check: { h in
      h.textView.undo(nil); h.textView.undo(nil)
      return h.textView.string == "a\nb" && h.textView.mode == .normal ? nil
        : "text \(h.textView.string.debugDescription), mode \(h.textView.mode)"
    }),
    Case(name: "Edit › Undo in visual mode leaves it first", text: "abc", keys: "xvl", check: { h in
      h.textView.undo(nil)
      return h.textView.string == "abc" && h.textView.mode == .normal ? nil
        : "text \(h.textView.string.debugDescription), mode \(h.textView.mode)"
    }),
    Case(name: "Edit › Undo in insert mode stays in it, and . repeats what follows", text: "x\ny", keys: "", check: { h in
      h.type("ifoo")
      h.textView.undo(nil)
      guard h.textView.string == "x\ny", h.textView.isInserting else {
        return "text \(h.textView.string.debugDescription), mode \(h.textView.mode)"
      }
      h.type("bar<Esc>j0.")
      return h.textView.string == "barx\nbary" ? nil : "then the text is \(h.textView.string.debugDescription)"
    }, vimsWay: true),
    Case(name: "a click back in the text leaves the prompt", text: "abc", keys: "", expect: "abc", check: { h in
      h.type(":s")
      guard h.bar.isPromptOpen else { return "no prompt" }
      h.window.makeFirstResponder(h.textView)
      return !h.bar.isPromptOpen && h.textView.mode == .normal ? nil : "prompt open \(h.bar.isPromptOpen), mode \(h.textView.mode)"
    }),
    Case(name: "⌘V in normal mode pastes before the cursor and stays in normal mode", text: "abc", at: (0, 1), keys: "",
         check: { h in
      VimTextView.pasteboard.clearContents()
      VimTextView.pasteboard.setString("XY", forType: .string)
      _ = h.textView.readSelection(from: VimTextView.pasteboard)
      h.textView.flush()
      return h.textView.string == "aXYbc" && h.textView.mode == .normal && h.cursor == (0, 3) ? nil
        : "text \(h.textView.string.debugDescription), mode \(h.textView.mode), cursor \(h.cursor)"
    }),
    Case(name: "text inserted in normal mode by no key (dictation, Services) is text, not keys", text: "a\nb", keys: "",
         check: { h in
      h.textView.insertText("dd", replacementRange: NSRange(location: NSNotFound, length: 0))
      h.textView.flush()
      return h.textView.string == "dda\nb" && h.textView.mode == .normal ? nil
        : "text \(h.textView.string.debugDescription), mode \(h.textView.mode)"
    }),
    Case(name: "ex(_:) maps keys for every view, and is cleared the same way", text: "abc", keys: "", check: { h in
      h.textView.ex("imap jk <Esc>")
      h.type("ijkx")
      let mapped = h.textView.string
      h.textView.ex("imapclear")
      return mapped == "bc" && h.textView.mode == .normal ? nil : "text \(mapped.debugDescription), mode \(h.textView.mode)"
    }),
    Case(name: "ex(_:) runs a command, undone in one step", text: "aa\na", keys: "", check: { h in
      h.textView.ex("%s/a/b/g")
      guard h.textView.string == "bb\nb" else { return "after :s, \(h.textView.string.debugDescription)" }
      h.type("u")
      return h.textView.string == "aa\na" ? nil : "after u, \(h.textView.string.debugDescription)"
    }),
    Case(name: "<C-o> in an insert: . repeats what is typed after it", text: "xx\nyy", keys: "ifoo<C-o>lbar<Esc>j0.",
         expect: "fooxbarx\nbaryy", vimsWay: true),
    Case(name: "Edit › Redo is <C-r>", text: "abc", keys: "x", check: { h in
      h.textView.undo(nil)
      guard h.textView.string == "abc" else { return "undone to \(h.textView.string.debugDescription)" }
      h.textView.redo(nil)
      return h.textView.string == "bc" && h.textView.mode == .normal ? nil
        : "text \(h.textView.string.debugDescription), mode \(h.textView.mode)"
    }),
    Case(name: ":g over 2,500 lines", text: Array(repeating: "a", count: 2500).joined(separator: "\n"),
         keys: ":g/a/s/a/b/<CR>", expect: Array(repeating: "b", count: 2500).joined(separator: "\n")),
    Case(name: "f ;", text: "a,b,c,d", keys: "f,;", cursor: (0, 3)),
    Case(name: "t", text: "abc,def", keys: "t,", cursor: (0, 2)),
    Case(name: "%", text: "if (a(b)) x", at: (0, 3), keys: "%", cursor: (0, 8)),
    Case(name: "ma 'a", text: "a\nb\nc", keys: "majj'a", cursor: (0, 0)),
    Case(name: "a mark follows an edit", text: "a\nb\nc", at: (1, 0), keys: "maggOnew<Esc>G'a", cursor: (2, 0)),
    Case(name: "\"ayy \"ap", text: "one\ntwo", keys: "\"ayyj\"ap", expect: "one\ntwo\none", cursor: (2, 0)),
    Case(name: "qa…q @a", text: "a\nb\nc", keys: "qaA!<Esc>jq@a", expect: "a!\nb!\nc"),
    Case(name: "a multi-line insert", text: "x", keys: "oone<CR>two<CR>three<Esc>", expect: "x\none\ntwo\nthree", cursor: (3, 4)),
    Case(name: "a multi-line insert, then u", text: "x", keys: "oone<CR>two<CR>three<Esc>u", expect: "x", cursor: (0, 0)),
    Case(name: "Return keeps the indentation", text: "  a", keys: "A<CR>b<Esc>", expect: "  a\n  b"),
    Case(name: "Backspace in insert mode, and its .", text: "abc\nabc", keys: "A<BS>X<Esc>j.", expect: "abX\nabX"),
    Case(name: "Tab is not typed in normal mode", text: "abc", keys: "<Tab>", expect: "abc", cursor: (0, 0)),
    Case(name: "Ctrl-v block insert", text: "ab\ncd\nef", keys: "<C-v>jjI-<Esc>", expect: "-ab\n-cd\n-ef"),
    Case(name: "Ctrl-d scrolls half a page", text: (1...200).map { "line \($0)" }.joined(separator: "\n"),
         keys: "<C-d>", check: { h in h.cursor.0 > 5 ? nil : "the cursor is on line \(h.cursor.0)" }),
    Case(name: "gj on a wrapped line", text: String(repeating: "word ", count: 60) + "\nnext", keys: "gj",
         check: { h in h.cursor.0 == 0 && h.cursor.1 > 20 ? nil : "the cursor is at \(h.cursor)" }),
    Case(name: "j and k over a short line under a tall one", text: "Title\n\nbody", keys: "", check: { h in
      guard let ts = h.textView.textStorage else { return "no text" }
      ts.addAttribute(.font, value: NSFont.systemFont(ofSize: 40), range: NSRange(location: 0, length: 6))
      let gap = NSMutableParagraphStyle(); gap.maximumLineHeight = 6; gap.minimumLineHeight = 6
      ts.addAttribute(.paragraphStyle, value: gap, range: NSRange(location: 6, length: 1))
      h.textView.setSelectedRange(NSRange(location: 0, length: 0)); h.textView.flush()
      h.type("j"); let down = h.textView.selectedRange().location
      h.type("j"); let body = h.textView.selectedRange().location
      h.type("k"); let up = h.textView.selectedRange().location
      return (down, body, up) == (6, 7, 6) ? nil : "j to \(down), j to \(body), k to \(up) (wanted 6, 7, 6)"
    }),
    Case(name: "a click in normal mode, then x", text: "hello", keys: "", check: { h in
      h.textView.setSelectedRange(NSRange(location: 3, length: 0))
      h.textView.flush()
      h.type("x")
      return h.textView.string == "helo" ? nil : "the text is \(h.textView.string.debugDescription)"
    }),
    Case(name: "a selection made by AppKit is visual mode", text: "hello world", keys: "", check: { h in
      h.textView.setSelectedRange(NSRange(location: 0, length: 5))
      h.textView.flush()
      let mode = h.textView.mode
      h.type("d")
      return mode == .visual && h.textView.string == " world" ? nil : "mode \(mode), text \(h.textView.string.debugDescription)"
    }),
    /* an input method's calls as it makes them: its commit replaces the marked text with the same characters */
    Case(name: "an input method's commit, and its .", text: "x\ny", keys: "", check: { h in
      h.type("o")
      let none = NSRange(location: NSNotFound, length: 0)
      h.textView.setMarkedText("にほんご", selectedRange: NSRange(location: 4, length: 0), replacementRange: none)
      h.textView.setMarkedText("日本語", selectedRange: NSRange(location: 3, length: 0), replacementRange: none)
      h.textView.insertText("日本語", replacementRange: none)
      h.textView.flush()
      h.type("<Esc>j.")
      let want = "x\n日本語\ny\n日本語"
      return h.textView.string == want ? nil : "the text is \(h.textView.string.debugDescription)"
    }),
    Case(name: ":w asks the app to save", text: "abc", keys: "", check: { h in
      var saved = false
      h.bar.onSave = { saved = true }
      h.type(":w<CR>")
      return saved ? nil : "no save"
    }),
  ]

  /// The Bool: TextKit 2.
  struct Views { var make: (NSRect, Bool) -> VimTextView }
  static let vimViews = Views { frame, textKit2 in textKit2 ? VimTextView2(frame: frame) : VimTextView(frame: frame) }

  /// The number of failures.
  static func run(_ cases: [Case] = cases, view: Views = vimViews) -> Int32 {
    _ = NSApplication.shared
    var failures = 0
    let followsVim = Harness(text: "", view: view).textView.driver?.followsVim ?? true
    let cases = cases.filter { !$0.vimsWay || followsVim }
    for kit in [1, 2] { for c in cases {
      let h = Harness(text: c.text, textKit2: kit == 2, view: view)
      weak let driver = h.textView.driver   /* a case may turn vim off, which must free it */
      if !c.vim { h.textView.detachVim() }
      if c.vim { h.place(c.at.0, c.at.1) }
      h.type(c.keys)
      var problems: [String] = []
      if let expect = c.expect, h.textView.string != expect {
        problems.append("text \(h.textView.string.debugDescription), expected \(expect.debugDescription)")
      }
      if let want = c.cursor, h.cursor != want { problems.append("cursor \(h.cursor), expected \(want)") }
      if let check = c.check, let problem = check(h) { problems.append(problem) }
      if let error = driver?.uncaughtError { problems.append("engine error: \(error)") }
      driver?.clearError()
      if h.bar.isPromptOpen { problems.append("the command line is still open") }
      if kit == 2 && h.textView.textLayoutManager == nil { problems.append("the view fell back to TextKit 1") }
      if problems.isEmpty { print("PASS  TextKit \(kit)  \(c.name)") }
      else { failures += 1; print("FAIL  TextKit \(kit)  \(c.name): \(problems.joined(separator: "; "))") }
    } }
    print("\(cases.count * 2 - failures) of \(cases.count * 2) passed (each case on TextKit 1 and on TextKit 2)")
    return Int32(failures)
  }
}
