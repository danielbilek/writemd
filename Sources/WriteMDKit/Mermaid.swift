/* Mermaid diagrams: a code block whose language is `mermaid` is shown as the diagram its text describes, drawn by the
   Mermaid the app carries (Resources/mermaid.min.js). Nothing is ever fetched from the network for it.

   Mermaid needs a web page to measure its words in, so it runs in a web view that is never put in a window, made the
   first time a text has a diagram and let go a while after the last one was drawn: a text without a diagram costs
   nothing. Each diagram is drawn once for its text and its look, kept as its SVG (which Export as HTML writes in the
   page as it is) and as a PDF of it, a picture that stays sharp at any size, which the preview, the paper and rich text
   show. */
import AppKit
import WebKit

/// A diagram, drawn: never changed once made, so any thread may read it.
nonisolated final class MermaidDiagram: @unchecked Sendable {
  /// The SVG Mermaid wrote, with no script in it.
  let svg: String
  /// The name Mermaid gave the SVG, which its own style rules and the names inside it start with.
  let id: String
  /// The diagram as a picture: a PDF of the SVG as the web view drew it, in points.
  let image: NSImage

  init(svg: String, id: String, image: NSImage) {
    self.svg = svg
    self.id = id
    self.image = image
  }

  /// The SVG with its names made `name`: a page that shows one diagram twice must not have two elements of one name.
  func svg(named name: String) -> String { svg.replacingOccurrences(of: id, with: name) }
}

/// What came of a diagram's text: the diagram, or what Mermaid said was wrong with it.
nonisolated enum MermaidResult: @unchecked Sendable {
  case drawn(MermaidDiagram)
  case failed(String)
}

/// The diagrams a rendering away from the main thread is set with, by their text: what they were when the work was
/// handed over, never changed.
nonisolated struct MermaidDrawn: @unchecked Sendable {
  var results: [String: MermaidResult] = [:]
}

/// A diagram's text and the look it is drawn in.
nonisolated struct MermaidKey: Hashable, Sendable {
  var code: String
  /// Mermaid's settings for the look, as JSON.
  var look: String
}

nonisolated enum Mermaid {
  /// Whether a code block's language names a diagram.
  static func isDiagram(_ language: String?) -> Bool {
    guard let language else { return false }
    return language.trimmingCharacters(in: .whitespaces).lowercased() == "mermaid"
  }

  /// Mermaid's look for a palette: its dark or its default theme by the background, with the profile's colours and
  /// letters where Mermaid takes them. The diagram is drawn on nothing, straight on the page. Its shapes are filled
  /// with the page's colour mixed with a little of the accent (groups, notes and the labels on lines with less), their
  /// borders are the accent, and the words on them are the text's colour, made darker or lighter where they would not
  /// stand out from the fill. Mermaid's own lavender and its colour for each group or person are not used.
  static func look(for palette: Palette) -> String {
    let theme = palette.theme
    func hex(_ color: NSColor) -> String { HTMLLook.css(color.withAlphaComponent(1)) }
    func rgb(_ color: NSColor) -> RGB {
      let c = color.usingColorSpace(.sRGB) ?? color
      return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    let dark = palette.darkBackground
    let page = palette.seenBackground, accent = rgb(palette.accent), text = rgb(palette.text)
    let fill = page.mixed(with: accent, dark ? 0.2 : 0.12)
    let soft = page.mixed(with: accent, dark ? 0.1 : 0.06)
    func words(on surface: RGB) -> String { text.readable(on: surface, dark: dark, minimum: 4.5).hex }
    let variables: [String: Any] = [
      "darkMode": dark,
      "background": page.hex,
      "fontFamily": HTMLLook.fontFamily(theme.fontFamily),
      "fontSize": "\(Int(theme.fontSize.rounded()))px",
      "textColor": words(on: page),
      "lineColor": hex(palette.textSecondary),
      // the shapes
      "primaryColor": fill.hex,
      "mainBkg": fill.hex,
      "actorBkg": fill.hex,
      "primaryBorderColor": accent.hex,
      "nodeBorder": accent.hex,
      "actorBorder": accent.hex,
      "primaryTextColor": words(on: fill),
      "nodeTextColor": words(on: fill),
      "actorTextColor": words(on: fill),
      // groups, notes and the labels on lines
      "clusterBkg": soft.hex,
      "clusterBorder": accent.hex,
      "titleColor": words(on: soft),
      "noteBkgColor": soft.hex,
      "noteBorderColor": accent.hex,
      "noteTextColor": words(on: soft),
      "edgeLabelBackground": soft.hex,
      "flowchartEdgeLabelColor": words(on: soft),
      // one look for every group and person, not a colour of Mermaid's for each
      "borderColorArray": [String](),
      "bkgColorArray": [String](),
    ]
    let settings: [String: Any] = [
      "theme": palette.darkBackground ? "dark" : "default",
      "themeVariables": variables,
      "fontFamily": HTMLLook.fontFamily(theme.fontFamily),
    ]
    let data = (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])) ?? Data("{}".utf8)
    return String(decoding: data, as: UTF8.self)
  }

  /// The texts of the diagrams in a parsed document, in their order.
  static func codes(in parsed: PreviewRenderer.Parsed) -> [String] {
    var codes: [String] = []
    for part in parsed.parts {
      for block in part.blocks {
        guard case .code(let language) = block.kind, isDiagram(language) else { continue }
        codes.append(code(of: block))
      }
    }
    return codes
  }

  static func code(of block: PreviewRenderer.Block) -> String {
    var code = block.pieces.map(\.text).joined()
    if code.hasSuffix("\n") { code.removeLast() }
    return code
  }

  /// The first line of what Mermaid said was wrong, which is what the preview shows under the code.
  static func firstLine(of message: String) -> String {
    let line = message.split(whereSeparator: \.isNewline).first.map(String.init) ?? message
    return line.trimmingCharacters(in: .whitespaces)
  }

  /// SVG that must not be shown: anything that could run. Mermaid's strict mode takes such things out of the diagram's
  /// text; this is the check that it did. Only the markup is looked at: a label's words ("set online = true", "javascript:
  /// links") are text between the tags, escaped, and run nothing.
  static func runs(_ svg: String) -> Bool {
    let patterns = [
      #"<\s*script"#,                                              // a script element
      #"<[^>]*\son[a-z]+\s*="#,                                    // an attribute that runs on an event
      #"<[^>]*\s(xlink:)?href\s*=\s*["']?\s*javascript:"#,         // a link that runs
    ]
    return patterns.contains { svg.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
  }
}

/// Draws diagrams, one at a time, on the main thread, and keeps what it drew. One for the app.
final class MermaidEngine: NSObject, WKNavigationDelegate {
  static let shared = MermaidEngine()

  /// How long the web view is kept with no diagram to draw. A setting for tests.
  var idleSeconds: TimeInterval = 300 {
    didSet { if drawing == nil, queue.isEmpty { scheduleUnload() } }
  }
  /// How long the engine waits after the last change to a diagram's text before it draws it: typing does not draw each
  /// letter's diagram.
  var settleSeconds: TimeInterval = 0.25
  /// True while the web view is in memory. For tests.
  var isLoaded: Bool { web != nil }
  /// How many diagrams have been drawn, or tried. For tests.
  private(set) var renders = 0
  /// The web view, while it is kept. For tests that measure the process it draws in.
  var webViewForTests: WKWebView? { web }

  private var web: WKWebView?
  private var ready = false
  private var whenReady: [() -> Void] = []
  private var results: [MermaidKey: MermaidResult] = [:]
  /// The order the results were last used in, least recently first: past `kept`, the least recently used that no
  /// preview shows and no command waits for are let go.
  private var order: [MermaidKey] = []
  /// How many results are kept at most, unless more are on screen. A setting for tests.
  var kept = 200
  /// What each preview shows now and has not been drawn, by the preview.
  private var wanted: [ObjectIdentifier: (owner: Weak, keys: [MermaidKey])] = [:]
  /// What each preview showed in its last rendering, drawn or not, by the preview: never let go while shown.
  private var shown: [ObjectIdentifier: (owner: Weak, keys: Set<MermaidKey>)] = [:]
  /// Asked for by a command that has not finished waiting: never let go before it has them.
  private var pinned: [MermaidKey: Int] = [:]
  /// Asked for by a command that waits for them (print, export, copy), with what to call once each is drawn.
  private var waiting: [MermaidKey: [(MermaidResult) -> Void]] = [:]
  private var queue: [MermaidKey] = []
  private var drawing: MermaidKey?
  private var settle: DispatchWorkItem?
  private var unload: DispatchWorkItem?
  private var serial = 0

  final class Weak { weak var value: PreviewDiagrams?; init(_ value: PreviewDiagrams) { self.value = value } }

  func result(_ key: MermaidKey) -> MermaidResult? {
    guard let result = results[key] else { return nil }
    if order.last != key, let at = order.lastIndex(of: key) { order.remove(at: at); order.append(key) }
    return result
  }

  /// The diagrams a preview shows now (`shown`), and those it has not got (`keys`): drawn once the text has been still
  /// for `settleSeconds`. What it asked for before and does not show now is not drawn.
  func want(_ keys: [MermaidKey], shown all: Set<MermaidKey>, for owner: PreviewDiagrams) {
    shown[ObjectIdentifier(owner)] = all.isEmpty ? nil : (Weak(owner), all)
    let missing = keys.filter { results[$0] == nil }
    if missing.isEmpty { wanted[ObjectIdentifier(owner)] = nil } else { wanted[ObjectIdentifier(owner)] = (Weak(owner), missing) }
    guard !missing.isEmpty else { return }
    settle?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.takeWanted() }
    settle = work
    DispatchQueue.main.asyncAfter(deadline: .now() + settleSeconds, execute: work)
  }

  /// Draws each of `keys` that is not drawn yet, at once, and calls `done` when all are, or `timeout` has passed, with
  /// what there is then. For a command that sets the text once (print, export, copy).
  func draw(_ keys: [MermaidKey], timeout: TimeInterval, _ done: @escaping @MainActor ([MermaidKey: MermaidResult]) -> Void) {
    final class Wait {
      var done: (@MainActor ([MermaidKey: MermaidResult]) -> Void)?
      var left: Int
      init(left: Int) { self.left = left }
    }
    let unique = Array(Set(keys))
    let missing = unique.filter { results[$0] == nil }
    let wait = Wait(left: missing.count)
    wait.done = done
    for key in unique { pinned[key, default: 0] += 1 }
    let finish = { [weak self] in
      guard let done = wait.done else { return }
      wait.done = nil
      var made: [MermaidKey: MermaidResult] = [:]
      for key in unique {
        if let result = self?.results[key] { made[key] = result }
        if let count = self?.pinned[key] { self?.pinned[key] = count > 1 ? count - 1 : nil }
      }
      done(made)
    }
    guard !missing.isEmpty else { finish(); return }
    for key in missing {
      waiting[key, default: []].append { _ in
        wait.left -= 1
        if wait.left == 0 { finish() }
      }
      if drawing != key, !queue.contains(key) { queue.append(key) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { MainActor.assumeIsolated { finish() } }
    next()
  }

  /// The diagrams of `parsed`, drawn in the look of `palette`, by their text: for a command that sets the text once.
  func drawn(in parsed: PreviewRenderer.Parsed, palette: Palette, timeout: TimeInterval,
             _ done: @escaping @MainActor (MermaidDrawn) -> Void) {
    let codes = Mermaid.codes(in: parsed)
    guard !codes.isEmpty else { done(MermaidDrawn()); return }
    let look = Mermaid.look(for: palette)
    draw(codes.map { MermaidKey(code: $0, look: look) }, timeout: timeout) { made in
      var drawn = MermaidDrawn()
      for (key, result) in made { drawn.results[key.code] = result }
      done(drawn)
    }
  }

  private func takeWanted() {
    for (id, entry) in wanted {
      guard entry.owner.value != nil else { wanted[id] = nil; continue }
      for key in entry.keys where results[key] == nil && drawing != key && !queue.contains(key) { queue.append(key) }
    }
    next()
  }

  /// Whether some preview still shows the text, or a command waits for it.
  private func isWanted(_ key: MermaidKey) -> Bool {
    if waiting[key] != nil { return true }
    return wanted.values.contains { $0.owner.value != nil && $0.keys.contains(key) }
  }

  private func next() {
    guard drawing == nil else { return }
    while let key = queue.first {
      queue.removeFirst()
      guard results[key] == nil, isWanted(key) else { continue }
      drawing = key
      unload?.cancel()
      loaded { [weak self] in self?.render(key) }
      return
    }
    scheduleUnload()
  }

  private func finished(_ key: MermaidKey, _ result: MermaidResult) {
    drawing = nil
    results[key] = result
    order.removeAll { $0 == key }
    order.append(key)
    letGoUnused()
    for call in waiting.removeValue(forKey: key) ?? [] { call(result) }
    var told: [PreviewDiagrams] = []
    for (id, entry) in wanted where entry.keys.contains(key) {
      if let owner = entry.owner.value { told.append(owner) } else { wanted[id] = nil }
    }
    for owner in told { owner.drawn() }
    next()
  }

  /// Past `kept`, the least recently used results that nothing shows or waits for are let go. Those on screen are kept
  /// however many there are: letting one go would draw it again at once, and that again let another go.
  private func letGoUnused() {
    guard order.count > kept else { return }
    var inUse = Set(pinned.keys)
    if let drawing { inUse.insert(drawing) }
    for (id, entry) in shown {
      if entry.owner.value == nil { shown[id] = nil } else { inUse.formUnion(entry.keys) }
    }
    var over = order.count - kept
    order.removeAll { key in
      guard over > 0, !inUse.contains(key) else { return false }
      over -= 1
      results[key] = nil
      return true
    }
  }

  private func scheduleUnload() {
    unload?.cancel()
    guard web != nil else { return }
    let work = DispatchWorkItem { [weak self] in self?.letGo() }
    unload = work
    DispatchQueue.main.asyncAfter(deadline: .now() + idleSeconds, execute: work)
  }

  /// The web view and the process it draws in are let go; the diagrams drawn are kept.
  private func letGo() {
    guard drawing == nil, queue.isEmpty else { return }
    web?.navigationDelegate = nil
    web = nil
    // what was freed with it is handed back to the system, not kept by the allocator for later
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) }
    ready = false
    whenReady = []
  }

  // MARK: the web view

  /// The page Mermaid runs in: nothing may be loaded into it from anywhere, and no script but Mermaid's and the app's.
  /// Mermaid is read by WebKit from the app's own file, never by the app: the 2.6 MB of its script would otherwise be
  /// held, and copied, in the app's memory as well as in the web process.
  static let page = """
    <!DOCTYPE html><html><head><meta charset="utf-8">\
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src writemd-mermaid:; style-src 'unsafe-inline'; img-src data:; font-src data:">\
    <style>html, body { margin: 0; padding: 0; background: transparent; }</style>\
    <script src="mermaid.min.js"></script></head><body></body></html>
    """
  /// The page's address. Nothing else may be loaded as a page.
  static let pageBase = URL(string: "writemd-mermaid://app/")!

  /// The app's part, run after Mermaid: draws one diagram and measures it.
  private static let script = """
    window.__writemdDraw = async function (id, code, look) {
      const settings = JSON.parse(look);
      settings.startOnLoad = false;
      settings.securityLevel = 'strict';
      settings.suppressErrorRendering = true;
      mermaid.initialize(settings);
      document.body.style.background = 'transparent';
      document.body.innerHTML = '';
      try {
        await mermaid.parse(code);
        const made = await mermaid.render(id, code);
        document.body.innerHTML = made.svg;
        const svg = document.body.querySelector('svg');
        if (!svg) return { error: 'Mermaid drew nothing.' };
        const box = svg.viewBox && svg.viewBox.baseVal;
        const shown = svg.getBoundingClientRect();
        const width = Math.ceil(box && box.width ? box.width : shown.width);
        const height = Math.ceil(box && box.height ? box.height : shown.height);
        svg.setAttribute('width', width);
        svg.setAttribute('height', height);
        svg.style.maxWidth = 'none';
        return { svg: made.svg, width: width, height: height };
      } catch (error) {
        const left = document.getElementById('d' + id);
        if (left) left.remove();
        return { error: String((error && error.message) || error) };
      }
    };
    """

  private func loaded(_ then: @escaping () -> Void) {
    if web != nil, ready { then(); return }
    whenReady.append(then)
    guard web == nil else { return }
    guard let file = AppResources.url("mermaid.min.js") else {
      whenReady = []
      if let key = drawing { finished(key, .failed("Mermaid is missing from the app.")) }
      return
    }
    let configuration = WKWebViewConfiguration()
    configuration.setURLSchemeHandler(MermaidScript(file: file), forURLScheme: "writemd-mermaid")
    // nothing kept on the disk, and nothing from the web
    configuration.websiteDataStore = .nonPersistent()
    let content = WKUserContentController()
    content.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    configuration.userContentController = content
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1600, height: 1200), configuration: configuration)
    view.navigationDelegate = self
    web = view
    ready = false
    // drawn on nothing: the page's own background is let through, so the diagram stands on the preview's
    view.setValue(false, forKey: "drawsBackground")
    view.loadHTMLString(Self.page, baseURL: Self.pageBase)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === web, !ready else { return }
    ready = true
    let calls = whenReady
    whenReady = []
    for call in calls { call() }
  }

  /// Only the page itself is let in: a link in a diagram goes nowhere.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
    let url = action.request.url
    let page = url == nil || url?.absoluteString == "about:blank" || url == Self.pageBase
    decisionHandler(page ? .allow : .cancel)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard webView === web else { return }
    web = nil
    ready = false
    whenReady = []
    if let key = drawing { finished(key, .failed("Mermaid stopped while it drew the diagram.")) }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failLoad(webView) }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failLoad(webView) }

  private func failLoad(_ webView: WKWebView) {
    guard webView === web, !ready else { return }
    web = nil
    whenReady = []
    if let key = drawing { finished(key, .failed("Mermaid could not be started.")) }
  }

  private func render(_ key: MermaidKey) {
    guard let web, drawing == key else { return }
    renders += 1
    serial += 1
    let id = "writemd-mermaid-\(serial)"
    // a diagram that never comes back is given up, and the web view with it
    var over = false
    let guardTime = DispatchWorkItem { [weak self] in
      guard let self, !over, self.drawing == key else { return }
      over = true
      self.web = nil
      self.ready = false
      self.finished(key, .failed("Mermaid took too long to draw the diagram."))
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: guardTime)
    web.callAsyncJavaScript("return await window.__writemdDraw(id, code, look);",
                            arguments: ["id": id, "code": key.code, "look": key.look],
                            in: nil, in: .page) { [weak self] outcome in
      guard let self, !over, self.drawing == key else { return }
      let value = (try? outcome.get()) as? [String: Any]
      if let error = value?["error"] as? String {
        over = true; guardTime.cancel()
        self.finished(key, .failed(error))
        return
      }
      guard let svg = value?["svg"] as? String, let width = (value?["width"] as? NSNumber)?.doubleValue,
            let height = (value?["height"] as? NSNumber)?.doubleValue, width > 0, height > 0 else {
        over = true; guardTime.cancel()
        self.finished(key, .failed((try? outcome.get()) == nil ? "Mermaid could not draw the diagram." : "Mermaid drew nothing."))
        return
      }
      guard !Mermaid.runs(svg) else {
        over = true; guardTime.cancel()
        self.finished(key, .failed("The diagram was not drawn: it had something in it that could run."))
        return
      }
      let pdf = WKPDFConfiguration()
      pdf.rect = CGRect(x: 0, y: 0, width: width, height: height)
      web.createPDF(configuration: pdf) { [weak self] made in
        guard let self, !over, self.drawing == key else { return }
        over = true; guardTime.cancel()
        guard let data = try? made.get(), let image = NSImage(data: data), image.size.width > 0 else {
          self.finished(key, .failed("Mermaid could not draw the diagram."))
          return
        }
        self.finished(key, .drawn(MermaidDiagram(svg: svg, id: id, image: image)))
      }
    }
  }
}

/// Hands Mermaid's script to the page, from the app's file mapped into memory, not read into it: the page asks for
/// it by an address only this web view knows, and nothing else is answered.
final class MermaidScript: NSObject, WKURLSchemeHandler {
  let file: URL
  init(file: URL) { self.file = file }

  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    guard let url = task.request.url, url.lastPathComponent == "mermaid.min.js",
          let data = try? Data(contentsOf: file, options: .alwaysMapped) else {
      task.didFailWithError(URLError(.fileDoesNotExist))
      return
    }
    task.didReceive(URLResponse(url: url, mimeType: "text/javascript", expectedContentLength: data.count, textEncodingName: "utf-8"))
    task.didReceive(data)
    task.didFinish()
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// The diagrams of one preview: what its last rendering showed, which a rendering shows while a changed diagram is
/// being drawn again, so the page neither jumps nor flickers as the text changes.
final class PreviewDiagrams {
  /// What a rendering sets for a diagram.
  enum Shown {
    case diagram(MermaidDiagram)
    /// The code, and the first line of what Mermaid said was wrong with it.
    case failed(String)
    /// The code, as any other code block, until it is first drawn.
    case code
  }

  var onChange: () -> Void = {}
  private let engine: MermaidEngine
  /// What the last rendering showed for each diagram, by its place among the diagrams.
  private var last: [Int: Shown] = [:]
  private var now: [Int: Shown] = [:]
  private var count = 0
  private var asked: [MermaidKey] = []
  private var all = Set<MermaidKey>()
  /// The diagrams as the last rendering had them, by their text.
  private var drawnNow = MermaidDrawn()
  private(set) var drawnLast = MermaidDrawn()

  init(engine: MermaidEngine = .shared) { self.engine = engine }

  func beginRendering() {
    now.removeAll(keepingCapacity: true)
    asked.removeAll(keepingCapacity: true)
    all.removeAll(keepingCapacity: true)
    drawnNow = MermaidDrawn()
    count = 0
  }

  func shown(code: String, look: String) -> Shown {
    let place = count
    count += 1
    let key = MermaidKey(code: code, look: look)
    all.insert(key)
    var shown: Shown
    switch engine.result(key) {
    case .drawn(let diagram)?: shown = .diagram(diagram); drawnNow.results[code] = .drawn(diagram)
    case .failed(let message)?: shown = .failed(Mermaid.firstLine(of: message)); drawnNow.results[code] = .failed(message)
    case nil:
      asked.append(key)
      shown = last[place] ?? .code
    }
    now[place] = shown
    return shown
  }

  func endRendering() {
    last = now
    drawnLast = drawnNow
    engine.want(asked, shown: all, for: self)
  }

  /// A diagram this preview asked for has been drawn.
  func drawn() { onChange() }
}
