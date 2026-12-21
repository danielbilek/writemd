/* The colours of code in the preview: highlight.js, the same version the Electron app's preview used, run in the
   system's JavaScript engine. Only a block that names its language is coloured, and only the languages the Electron
   app's set (lowlight's "common") knew. */
import AppKit
import JavaScriptCore

nonisolated struct CodeToken: Equatable {
  var text: String
  /// highlight.js's classes on the spans around the text, outermost first: "hljs-title function_".
  var scopes: [String]
}

/// Used by the preview on the main thread and by an export or a copy on a thread of its own: one at a time, behind a
/// lock. The engine is let go on the main thread's clock.
nonisolated final class CodeHighlighter: @unchecked Sendable {
  static let shared = CodeHighlighter()
  private let lock = NSRecursiveLock()

  /// lowlight's `common`.
  static let languages: Set<String> = [
    "arduino", "bash", "c", "cpp", "csharp", "css", "diff", "go", "graphql", "ini", "java", "javascript", "json", "kotlin",
    "less", "lua", "makefile", "markdown", "objectivec", "perl", "php", "php-template", "plaintext", "python",
    "python-repl", "r", "ruby", "rust", "scss", "shell", "sql", "swift", "typescript", "vbnet", "wasm", "xml", "yaml",
  ]

  /// Memory: highlight.min.js carries only the languages above, not all of highlight.js's 190 (built from highlight.js's
  /// own source at the commit the full file named, 5697ae5187, with `node tools/build.js -t cdn` and the names in
  /// `languages`; the colours are the same as the full file's). Loaded, it is still several megabytes, so it is let go
  /// after five minutes without a block to colour and loaded again when one comes; blocks coloured before are kept.
  private var loaded: JSContext?
  private var failed = false
  /// How long the engine is kept with nothing to colour. A setting for tests.
  var idleSeconds: TimeInterval {
    get { lock.withLock { idle } }
    set { lock.withLock { idle = newValue } }
  }
  private var idle: TimeInterval = 300
  private var unload: DispatchWorkItem?
  /// True while the engine is in memory. For tests.
  var isLoaded: Bool { lock.withLock { loaded != nil } }

  private var context: JSContext? {
    if let loaded { return loaded }
    guard !failed else { return nil }
    guard let made = Self.makeContext() else { failed = true; return nil }
    loaded = made
    return made
  }

  private func scheduleUnload() {
    unload?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.letGo() }
    unload = work
    DispatchQueue.main.asyncAfter(deadline: .now() + idle, execute: work)
  }

  private func letGo() { lock.withLock { loaded = nil } }

  private static func makeContext() -> JSContext? {
    guard let source = AppResources.text("highlight.min.js"), let context = JSContext() else { return nil }
    context.evaluateScript(source)
    context.evaluateScript("""
      function __writemdHighlight(code, name) {
        var language = hljs.getLanguage(name);
        if (!language) return null;
        var canonical = (language.name || '').toLowerCase();
        var id = null;
        var all = hljs.listLanguages();
        for (var i = 0; i < all.length; i++) { if (hljs.getLanguage(all[i]) === language) { id = all[i]; break; } }
        if (!id) return null;
        return JSON.stringify({ id: id, html: hljs.highlight(code, { language: id, ignoreIllegals: true }).value });
      }
      """)
    return context
  }
  private var cache: [String: [CodeToken]?] = [:]

  /// nil when the language is not one that is coloured: the code is then shown plain.
  func tokens(code: String, language: String) -> [CodeToken]? {
    lock.lock()
    defer { lock.unlock() }
    let key = language + "\u{0}" + code
    if let known = cache[key] { return known }
    defer { if loaded != nil { scheduleUnload() } }
    var result: [CodeToken]?
    if let value = context?.objectForKeyedSubscript("__writemdHighlight")?.call(withArguments: [code, language.lowercased()]),
       value.isString, let data = value.toString().data(using: .utf8),
       let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
       let id = object["id"], Self.languages.contains(id), let html = object["html"] {
      result = Self.parse(html)
    }
    if cache.count > 400 { cache.removeAll() }
    cache[key] = result
    return result
  }

  /// highlight.js's output is text with entities, in spans with a class and nothing else.
  static func parse(_ html: String) -> [CodeToken] {
    var tokens: [CodeToken] = [], stack: [String] = [], text = ""
    func flush() {
      if !text.isEmpty { tokens.append(CodeToken(text: text, scopes: stack)); text = "" }
    }
    var i = html.startIndex
    while i < html.endIndex {
      let c = html[i]
      if c == "<" {
        guard let close = html[i...].firstIndex(of: ">") else { break }
        let tag = html[html.index(after: i)..<close]
        flush()
        if tag.hasPrefix("/") {
          if !stack.isEmpty { stack.removeLast() }
        } else if let from = tag.range(of: "class=\""), let to = tag[from.upperBound...].firstIndex(of: "\"") {
          stack.append(String(tag[from.upperBound..<to]))
        } else {
          stack.append("")
        }
        i = html.index(after: close)
      } else if c == "&", let end = html[i...].firstIndex(of: ";") {
        switch html[i...end] {
        case "&lt;": text.append("<")
        case "&gt;": text.append(">")
        case "&amp;": text.append("&")
        case "&quot;": text.append("\"")
        case "&#x27;", "&#39;": text.append("'")
        default: text.append(contentsOf: html[i...end])
        }
        i = html.index(after: end)
      } else {
        text.append(c)
        i = html.index(after: i)
      }
    }
    flush()
    return tokens
  }

  /// The colour the preview's CSS gave a span, from the innermost span that has one.
  static func color(for scopes: [String], palette: Palette) -> NSColor? {
    for scope in scopes.reversed() {
      let classes = scope.split(separator: " ").map(String.init)
      guard let first = classes.first else { continue }
      if first == "hljs-title", classes.contains("class_") || classes.contains("function_") { return palette.syntaxTitle }
      switch first {
      case "hljs-comment", "hljs-quote", "hljs-doctag": return palette.syntaxComment
      case "hljs-keyword", "hljs-selector-tag", "hljs-literal", "hljs-title", "hljs-section", "hljs-type", "hljs-name", "hljs-strong":
        return palette.syntaxKeyword
      case "hljs-string", "hljs-attribute", "hljs-symbol", "hljs-bullet", "hljs-addition", "hljs-emphasis": return palette.syntaxString
      case "hljs-number", "hljs-built_in", "hljs-code", "hljs-variable", "hljs-template-variable": return palette.syntaxNumber
      case "hljs-tag", "hljs-selector-attr", "hljs-selector-pseudo", "hljs-template-tag", "hljs-meta", "hljs-regexp", "hljs-link":
        return palette.syntaxMeta
      case "hljs-deletion": return palette.syntaxDeletion
      default: continue
      }
    }
    return nil
  }
}
