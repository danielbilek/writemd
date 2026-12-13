@testable import VimMode
/* vim_test.js against the Swift engine, unchanged, in a JavaScriptCore context of its own with no vim.js;
   the calls of swift-suite.js's facade come here through __vim. Answers go back as plain values: a place as
   {line, ch}, an error as {$error}. */
import AppKit
import JavaScriptCore

final class SwiftSuite {
  let context = JSContext()!
  var lastError: String?
  private var harnesses: [Int: Harness] = [:]
  private var ids: [ObjectIdentifier: Int] = [:]
  private var nextId = 1
  private var timers: [Int: Timer] = [:], nextTimer = 1

  /// `facade`: swift-suite.js.
  init(facade: String) {
    context.name = "vim suite (Swift engine)"
    context.exceptionHandler = { [unowned self] _, exception in
      let message = exception?.toString() ?? "?"
      self.lastError = message
      FileHandle.standardError.write("JavaScript: \(message)\n".data(using: .utf8)!)
    }
    let native = JSValue(newObjectIn: context)!
    func lend(_ name: String, _ block: Any) { native.setObject(block, forKeyedSubscript: name as NSString) }
    lend("timer", { [unowned self] (fn: JSValue, ms: Double) -> Int in
      let id = self.nextTimer
      self.nextTimer += 1
      nonisolated(unsafe) let fn = fn
      /* added to the main run loop below */
      let t = Timer(timeInterval: max(0, ms) / 1000, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated { self?.timers[id] = nil; _ = fn.call(withArguments: []) }
      }
      RunLoop.main.add(t, forMode: .common)
      self.timers[id] = t
      return id
    } as @convention(block) (JSValue, Double) -> Int)
    lend("cancelTimer", { [unowned self] (id: Int) in self.timers.removeValue(forKey: id)?.invalidate() } as @convention(block) (Int) -> Void)
    lend("log", { (text: String) in print(text) } as @convention(block) (String) -> Void)
    lend("call", { [unowned self] (id: Int, method: String, args: JSValue) -> JSValue in self.call(id, method, args) }
         as @convention(block) (Int, String, JSValue) -> JSValue)
    lend("vim", { [unowned self] (method: String, args: JSValue) -> JSValue in self.vim(method, args) }
         as @convention(block) (String, JSValue) -> JSValue)
    lend("register", { [unowned self] (name: String, method: String, args: JSValue) -> JSValue in self.register(name, method, args) }
         as @convention(block) (String, String, JSValue) -> JSValue)
    lend("promptValue", { [unowned self] () -> JSValue in
      guard let h = self.current, let value = self.editor(h).promptValue else { return JSValue(nullIn: self.context) }
      return self.js(value)
    } as @convention(block) () -> JSValue)
    lend("pushText", { (name: String, op: String, text: String, linewise: Bool, blockwise: Bool) in
      Vim.shared.getRegisterController().pushText(name.isEmpty ? nil : name, op, text, linewise, blockwise)
    } as @convention(block) (String, String, String, Bool, Bool) -> Void)
    context.setObject(native, forKeyedSubscript: "__vim" as NSString)
    context.evaluateScript(facade, withSourceURL: URL(fileURLWithPath: "swift-suite.js"))
    /* as vim.js's :w calls CodeMirror.commands.save, when the suite has put one there */
    let save = Editor.commands["save"]!
    Editor.commands["save"] = { [weak self] cm in
      guard let self, let fn = self.context.objectForKeyedSubscript("CodeMirror")?.forProperty("commands")?.forProperty("save"),
            !fn.isUndefined, !fn.isNull else { save(cm); return }
      fn.call(withArguments: [self.facade(cm)])
    }
  }

  func make(_ text: String, _ options: [String: Any]) -> JSValue {
    let h = Harness(text: text, options: options)
    let id = nextId
    nextId += 1
    harnesses[id] = h   /* kept, so that nothing the engine still holds (a timer) outlives its view */
    ids[ObjectIdentifier(editor(h))] = id
    return context.evaluateScript("CodeMirror.$editor(\(id))")
  }
  var current: Harness? { harnesses[nextId - 1] }

  private func editor(_ h: Harness) -> Editor { (h.textView.driver as! SwiftVimDriver).editor }
  private func facade(_ cm: Editor?) -> JSValue {
    guard let cm, let id = ids[ObjectIdentifier(cm)] else { return JSValue(undefinedIn: context) }
    return context.evaluateScript("CodeMirror.$editor(\(id))")
  }

  // MARK: values both ways

  private var undefined: JSValue { JSValue(undefinedIn: context) }
  private func js(_ v: Any?) -> JSValue { v.map { JSValue(object: $0, in: context) } ?? undefined }
  private func js(_ p: Pos?) -> JSValue { p.map { js(["line": $0.line, "ch": $0.ch]) } ?? JSValue(nullIn: context) }
  private func js(_ o: OptionValue?) -> JSValue {
    switch o {
    case .bool(let b)?: return JSValue(bool: b, in: context)
    case .number(let n)?: return JSValue(double: n, in: context)
    case .string(let s)?: return js(s)
    case .error(let m)?: return js(["$error": m])
    case nil: return undefined
    }
  }
  private func option(_ v: JSValue?) -> OptionValue? {
    guard let v, !v.isUndefined, !v.isNull else { return nil }
    if v.isBoolean { return .bool(v.toBool()) }
    if v.isNumber { return .number(v.toDouble()) }
    return .string(v.toString())
  }
  private func pos(_ v: JSValue) -> Pos { Pos(Int(v.forProperty("line").toInt32()), Int(v.forProperty("ch").toInt32())) }
  private func string(_ v: JSValue?) -> String? { v.flatMap { $0.isUndefined || $0.isNull ? nil : $0.toString() } }

  // MARK: the editor's calls

  private func call(_ id: Int, _ method: String, _ args: JSValue) -> JSValue {
    guard let h = harnesses[id] else { return undefined }
    let cm = editor(h)
    func a(_ i: Int) -> JSValue { args.atIndex(i) }
    func given(_ i: Int) -> Bool { !a(i).isUndefined && !a(i).isNull }
    func int(_ i: Int) -> Int { Int(a(i).toInt32()) }
    switch method {
    case "getValue": return js(cm.getValue())
    case "setValue": cm.setValue(a(0).toString())
    case "getCursor": return js(cm.getCursor(string(a(0)) ?? "head"))
    case "setCursor": cm.setCursor(int(0), int(1))
    case "lineCount": return js(cm.lineCount())
    case "lastLine": return js(cm.lastLine())
    case "getLine": return js(cm.getLine(int(0)))
    case "getRange": return js(cm.getRange(pos(a(0)), pos(a(1))))
    case "getSelection": return js(cm.getSelection())
    case "getSelections": return js(cm.getSelections())
    case "listSelections":
      return js(cm.listSelections().map { ["anchor": ["line": $0.anchor.line, "ch": $0.anchor.ch], "head": ["line": $0.head.line, "ch": $0.head.ch]] })
    case "setSelections":
      let n = Int(a(0).forProperty("length").toInt32())
      let ranges = (0..<n).map { i -> CMRange in let r = a(0).atIndex(i)!; return CMRange(anchor: pos(r.forProperty("anchor")), head: pos(r.forProperty("head"))) }
      cm.setSelections(ranges, int(1))
    case "somethingSelected": return js(cm.somethingSelected())
    case "replaceRange": cm.replaceRange(a(0).toString(), pos(a(1)), given(2) ? pos(a(2)) : nil, string(a(3)))
    case "replaceSelection": cm.replaceSelection(a(0).toString())
    case "indexFromPos": return js(cm.indexFromPos(pos(a(0))))
    case "posFromIndex": return js(cm.posFromIndex(int(0)))
    case "clipPos": return js(cm.clipPos(pos(a(0))))
    case "getOption": return js(cm.getOption(a(0).toString()))
    case "setOption": cm.setOption(a(0).toString(), option(a(1)))
    case "charCoords":
      let c = cm.charCoords(pos(a(0)), string(a(1)) ?? "page")
      return js(["left": c.left, "top": c.top, "bottom": c.bottom])
    case "getScrollInfo":
      let s = cm.getScrollInfo()
      return js(["left": s.left, "top": s.top, "width": s.width, "height": s.height, "clientWidth": s.clientWidth, "clientHeight": s.clientHeight])
    case "defaultTextHeight": return js(cm.defaultTextHeight())
    case "setSize": cm.setSize(a(0).toDouble().isNaN ? nil : a(0).toDouble(), a(1).toDouble().isNaN ? nil : a(1).toDouble())
    case "scrollTo": cm.scrollTo(a(0).toDouble().isNaN ? nil : a(0).toDouble(), a(1).toDouble().isNaN ? nil : a(1).toDouble())
    case "scrollIntoView": cm.scrollIntoView(given(0) ? pos(a(0)) : nil, given(1) ? a(1).toDouble() : 0)
    case "focus": cm.focus()
    case "execCommand": cm.execCommand(a(0).toString())
    case "operation": return cm.operation { a(0).call(withArguments: []) ?? undefined }
    case "forEachSelection": cm.forEachSelection { a(0).call(withArguments: []) }
    case "on":
      let fn = a(1)
      cm.on(a(0).toString(), Listener { [unowned self] args in
        let out: [Any] = args.map { arg in
          if let m = arg as? ModeChange { return ["mode": m.mode, "subMode": m.subMode ?? ""] as [String: Any] }
          if let s = arg as? String { return s }
          return NSNull()
        }
        _ = self
        fn.call(withArguments: out)
      })
    case "message": return cm.messageText.map { js($0) } ?? JSValue(nullIn: context)
    case "hasVim": return js(cm.state.vim != nil)
    case "state":
      switch a(0).toString() {
      case "overwrite": return js(cm.state.overwrite)
      case "currentNotificationClose": return cm.state.currentNotificationClose != nil ? js(true) : JSValue(nullIn: context)
      case "dialog": return cm.state.dialog != nil ? js(true) : JSValue(nullIn: context)
      default: return undefined
      }
    case "inOperation": return js(cm.curOp != nil)
    case "setVimOp": cm.curOp?.isVimOp = a(0).toBool()
    case "isVimOp": return js(cm.curOp?.isVimOp ?? false)
    case "maybeInitVimState": Vim.shared.maybeInitVimState(cm)
    case "handleKey":
      let r = Vim.shared.handleKey(cm, a(0).toString(), string(a(1)))
      h.textView.flush()
      return r.map { js($0) } ?? undefined
    case "vim":
      guard let vim = cm.state.vim else { return undefined }
      switch a(0).toString() {
      case "insertMode": return js(vim.insertMode)
      case "visualMode": return js(vim.visualMode)
      case "visualLine": return js(vim.visualLine)
      case "visualBlock": return js(vim.visualBlock)
      case "status": return js(vim.status)
      case "sel": return js(["anchor": ["line": vim.sel.anchor.line, "ch": vim.sel.anchor.ch], "head": ["line": vim.sel.head.line, "ch": vim.sel.head.ch]])
      case "hasSearchState": return js(vim.searchState_ != nil)
      case "overlay": return js(vim.searchState_?.getOverlay() != nil)
      case "highlightTimeout": return vim.searchState_?.highlightTimeout.map { js($0) } ?? undefined
      default: return undefined
      }
    default:
      lastError = "the facade has no \(method)"
    }
    return undefined
  }

  // MARK: CodeMirror.Vim

  private func vim(_ method: String, _ args: JSValue) -> JSValue {
    let v = Vim.shared
    func a(_ i: Int) -> JSValue { args.atIndex(i) }
    func editorArg(_ i: Int) -> Editor? { let id = Int(a(i).toInt32()); return harnesses[id].map(editor) }
    switch method {
    case "suppressErrorLogging": return js(v.suppressErrorLogging)
    case "setSuppressErrorLogging": v.suppressErrorLogging = a(0).toBool()
    case "resetVimGlobalState": v.resetVimGlobalState()
    case "mapclear": v.mapclear(string(a(0)))
    case "langmap": v.updateLangmap(string(a(0)) ?? "", a(1).isUndefined || a(1).isNull ? nil : a(1).toBool())
    case "map": v.map(a(0).toString(), a(1).toString(), string(a(2)))
    case "noremap": v.noremap(a(0).toString(), a(1).toString(), string(a(2)))
    case "unmap": return v.unmap(a(0).toString(), string(a(1))).map { js($0) } ?? undefined
    case "setOption": return js(v.setOption(a(0).toString(), option(a(1)), editorArg(2), string(a(3)).map { OptionScope(scope: $0) }))
    case "getOption": return js(v.getOption(a(0).toString(), editorArg(1), string(a(2)).map { OptionScope(scope: $0) }))
    case "defineOption":
      let callback = a(4)
      let aliases: [String]? = a(3).isNull || a(3).isUndefined ? nil : (a(3).toArray() as? [String])
      var fn: ((OptionValue?, Editor?) -> OptionValue?)?
      if !callback.isNull && !callback.isUndefined {
        fn = { [unowned self] value, cm in
          self.option(cm == nil ? callback.call(withArguments: value == nil ? [] : [self.js(value)])
                                : callback.call(withArguments: [self.js(value), self.facade(cm)]))
        }
      }
      v.defineOption(a(0).toString(), option(a(1)), string(a(2)), aliases, fn)
    case "defineEx":
      let fn = a(2)
      v.defineEx(a(0).toString(), string(a(1))) { [unowned self] cm, params in
        var p: [String: Any] = [:]
        if let x = params.commandName { p["commandName"] = x }
        if let x = params.argString { p["argString"] = x }
        if let x = params.input { p["input"] = x }
        if let x = params.args { p["args"] = x }
        if let x = params.line { p["line"] = x }
        if let x = params.lineEnd { p["lineEnd"] = x }
        if let x = params.selectionLine { p["selectionLine"] = x }
        if let x = params.selectionLineEnd { p["selectionLineEnd"] = x }
        fn.call(withArguments: [self.facade(cm), p])
      }
    default:
      lastError = "the facade's Vim has no \(method)"
    }
    return undefined
  }

  private func register(_ name: String, _ method: String, _ args: JSValue) -> JSValue {
    let r = Vim.shared.getRegisterController().getRegister(name.isEmpty ? nil : name)
    switch method {
    case "toString": return js(r.toString())
    case "linewise": return js(r.linewise)
    case "blockwise": return js(r.blockwise)
    case "setText": r.setText(string(args.atIndex(0)), args.atIndex(1).toBool(), args.atIndex(2).toBool())
    case "pushText": r.pushText(args.atIndex(0).toString(), args.atIndex(1).toBool())
    default: break
    }
    return undefined
  }
}
