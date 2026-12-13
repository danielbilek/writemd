@testable import VimMode
/* vim_test.js, the engine's own suite, written for the CodeMirror adapters, run against native views: suite.js its
   harness in `context`, each editor it asks for made by `make` on a Harness, each key typed through the view */
import AppKit
import JavaScriptCore

struct SuiteResult {
  let name: String
  let error: String?
  /// Marked so by vim_test.js itself.
  let expectedFail: Bool
}

enum SuiteRun {
  /// nil when the suite did not finish; `last` is the test it was in.
  static func run(context: JSContext, harness harnessScript: String, tests: String, testsURL: URL, filter: String = "",
                  make: @escaping (String, [String: Any]) -> (JSValue, Harness),
                  lastError: @escaping () -> String?, clearError: @escaping () -> Void) -> (results: [SuiteResult]?, last: String) {
    _ = NSApplication.shared
    var harness: Harness?
    var finished: String?
    var current = ""

    let suite = JSValue(newObjectIn: context)!
    func lend(_ name: String, _ block: Any) { suite.setObject(block, forKeyedSubscript: name as NSString) }
    lend("make", { (text: String, options: JSValue) -> JSValue in
      harness?.window.close()
      var opts = options.toDictionary() as? [String: Any] ?? [:]
      if opts["indentUnit"] == nil { opts["indentUnit"] = 2 }
      let (cm, h) = make(text, opts)
      harness = h
      return cm
    } as @convention(block) (String, JSValue) -> JSValue)
    lend("key", { (key: String) in harness?.type(key) } as @convention(block) (String) -> Void)
    lend("raw", { (text: String, letter: String, option: Bool) in
      guard let h = harness else { return }
      let (code, shifted) = Harness.keyCodes[letter] ?? (0, false)
      var flags: NSEvent.ModifierFlags = option ? [.option] : []
      if shifted { flags.insert(.shift) }
      if let event = Harness.raw(text, letter, code: code, flags: flags, window: h.window) {
        h.textView.keyDown(with: event)
      }
    } as @convention(block) (String, String, Bool) -> Void)
    lend("begin", { (name: String) in current = name; clearError() } as @convention(block) (String) -> Void)
    lend("end", { () -> String in lastError() ?? "" } as @convention(block) () -> String)
    lend("done", { (json: String) in finished = json } as @convention(block) (String) -> Void)
    context.setObject(suite, forKeyedSubscript: "__suite" as NSString)

    context.evaluateScript(harnessScript, withSourceURL: URL(fileURLWithPath: "suite.js"))
    let module = tests.replacingOccurrences(of: "export function vimTests", with: "function vimTests")
    context.evaluateScript(module, withSourceURL: testsURL)
    // the suite's own typeKey, a global of its file, is put back to the harness's
    context.evaluateScript("typeKey = globalThis.__harnessTypeKey || typeKey;")
    context.evaluateScript("vimTests(CodeMirror, __suiteTest); __runSuite(\(filter.debugDescription));")

    let deadline = Date(timeIntervalSinceNow: 900)
    while finished == nil && Date() < deadline {
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    harness?.window.close()
    guard let finished, let data = finished.data(using: .utf8),
          let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return (nil, current) }
    let results = rows.map {
      SuiteResult(name: $0["name"] as? String ?? "?", error: $0["error"] as? String, expectedFail: $0["expectedFail"] as? Bool ?? false)
    }
    return (results, current)
  }
}
