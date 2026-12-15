/* The corrections: the Electron app's own spelling check (nspell with its US English dictionary), run as it was, in
   the system's JavaScript engine and off the main thread. Its check of style never gave a result (it stopped at an
   error each time and returned nothing), so there is none here either. */
import AppKit
import JavaScriptCore
import SwiftUI
import WriteMDEditor

/// Memory: the engine with its dictionary is about 19 MB, and a check of a whole long text leaves much more behind for a
/// while. So each line's answer is kept, and only lines not seen before go to the engine (a word never runs past the end
/// of a line, so the answers are the same as for the whole text at once). The engine is let go after five minutes
/// without a line to check, and loaded again, in about a tenth of a second, when one comes.
nonisolated final class SpellingEngine: @unchecked Sendable {
  static let shared = SpellingEngine()
  private let queue = DispatchQueue(label: "app.writemd.spelling", qos: .userInitiated)
  private var context: JSContext?
  /// The files were not there or did not load: not tried again.
  private var failed = false
  /// How long the engine is kept with nothing to check. A setting for tests.
  var idleSeconds: TimeInterval = 300
  private var unload: DispatchWorkItem?

  /// A word that is not one, in its line: from and to in UTF-16 units from the line's start.
  private struct Mark { var from: Int; var to: Int; var word: String; var suggestions: [String] }
  /// Each line's marks, by the line's text. Emptied when it grows past `keptLines`.
  private var lines: [String: [Mark]] = [:]
  private static let keptLines = 5000

  private func load() -> JSContext? {
    if let context { return context }
    guard !failed else { return nil }
    guard let script = AppResources.text("spell.js"), let aff = AppResources.text("en.aff"), let dic = AppResources.text("en.dic"),
          let context = JSContext() else { failed = true; return nil }
    context.evaluateScript(script)
    context.objectForKeyedSubscript("__writemdSpell")?.invokeMethod("init", withArguments: [aff, dic])
    // building the dictionary leaves several times its size in strings no longer needed
    JSGarbageCollect(context.jsGlobalContextRef)
    self.context = context
    return context
  }

  /// True while the engine is in memory. For tests.
  var isLoaded: Bool { queue.sync { context != nil } }

  /// Every run of letters that is not a word, in the order of the text. Called back on the main thread.
  func check(_ text: String, completion: @escaping @MainActor @Sendable ([EditorCorrection]) -> Void) {
    queue.async {
      let result = self.run(text)
      DispatchQueue.main.async { completion(result) }
    }
  }

  /// For tests: the check, waited for.
  func checkNow(_ text: String) -> [EditorCorrection] {
    queue.sync { run(text) }
  }

  /// On `queue`.
  private func run(_ text: String) -> [EditorCorrection] {
    let all = text as NSString
    var pieces: [(start: Int, text: String)] = []
    var start = 0
    while start < all.length {
      let found = all.range(of: "\n", options: .literal, range: NSRange(location: start, length: all.length - start))
      let end = found.location == NSNotFound ? all.length : found.location
      if end > start { pieces.append((start, all.substring(with: NSRange(location: start, length: end - start)))) }
      start = end + 1
    }
    var missing: [String] = [], asked = Set<String>()
    for piece in pieces where lines[piece.text] == nil && asked.insert(piece.text).inserted { missing.append(piece.text) }
    if !missing.isEmpty {
      if lines.count + missing.count > Self.keptLines { lines.removeAll() }
      guard ask(missing) else { return [] }
    }
    var found: [EditorCorrection] = []
    for piece in pieces {
      for mark in lines[piece.text] ?? [] {
        let from = piece.start + mark.from
        found.append(EditorCorrection(
          id: "spell:\(from)", range: NSRange(location: from, length: mark.to - mark.from), message: "\"\(mark.word)\" may be misspelled",
          suggestions: mark.suggestions, kind: .spelling, ruleID: "spelling"))
      }
    }
    return found
  }

  /// Checks `missing`, lines not seen before, in one call to the engine, and keeps each one's marks. False when the
  /// engine could not answer: nothing is kept then.
  private func ask(_ missing: [String]) -> Bool {
    // a line with no letter in it has nothing to check, and needs no engine
    let letters = missing.filter { $0.utf16.contains { ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) } }
    for line in missing where !letters.contains(line) { lines[line] = [] }
    guard !letters.isEmpty else { return true }
    guard let context = load() else { return false }
    defer { scheduleUnload() }
    let joined = letters.joined(separator: "\n")
    guard let json = context.objectForKeyedSubscript("__writemdSpell")?.invokeMethod("check", withArguments: [joined])?.toString(),
          let items = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return false }
    // where each line starts in the joined text
    var starts: [Int] = [], at = 0
    for line in letters { starts.append(at); at += (line as NSString).length + 1 }
    var marks = [[Mark]](repeating: [], count: letters.count)
    for item in items {
      guard let from = item["from"] as? Int, let to = item["to"] as? Int, let word = item["word"] as? String else { continue }
      var low = 0, high = starts.count - 1
      while low < high { let mid = (low + high + 1) / 2; if starts[mid] <= from { low = mid } else { high = mid - 1 } }
      marks[low].append(Mark(from: from - starts[low], to: to - starts[low], word: word, suggestions: item["suggestions"] as? [String] ?? []))
    }
    for (index, line) in letters.enumerated() { lines[line] = marks[index] }
    // a long text checked at once leaves many megabytes of strings behind; they go now, not when the engine next runs
    if joined.utf16.count > 20_000 { JSGarbageCollect(context.jsGlobalContextRef) }
    return true
  }

  /// On `queue`: the engine goes after `idleSeconds` with nothing new to check.
  private func scheduleUnload() {
    unload?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.context = nil }
    unload = work
    queue.asyncAfter(deadline: .now() + idleSeconds, execute: work)
  }
}

// MARK: the popup

private struct PopupButton<Label: View>: View {
  @State private var hovering = false
  let action: () -> Void
  let label: (Bool) -> Label
  var body: some View {
    Button(action: action) { label(hovering) }.buttonStyle(.plain).onHover { hovering = $0 }
  }
}

struct CorrectionPopup: View {
  let correction: EditorCorrection
  let palette: Palette
  let textFont: NSFont
  let onApply: (String) -> Void
  let onIgnore: () -> Void
  let onClose: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(correction.message).font(.system(size: 12)).foregroundColor(Color(nsColor: palette.textSecondary))
        .padding(.vertical, 6).padding(.horizontal, 10)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 6)
      if !correction.suggestions.isEmpty {
        VStack(spacing: 1) {
          ForEach(Array(correction.suggestions.enumerated()), id: \.offset) { index, suggestion in
            PopupButton(action: { onApply(suggestion) }) { hovering in
              Text(suggestion).font(Font(textFont))
                .foregroundColor(Color(nsColor: hovering && index == 0 ? palette.accentForeground : palette.text))
                .padding(.vertical, 7).padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color(nsColor: index == 0 ? palette.accent : palette.accentSoft) : .clear))
                .contentShape(Rectangle())
            }
          }
        }
        .padding(.bottom, 2)
      }
      Rectangle().fill(Color(nsColor: palette.border)).frame(height: 1).padding(.top, 4)
      HStack(spacing: 2) {
        action("Ignore rule", onIgnore)
        action("Close", onClose)
      }
      .padding(.top, 4)
    }
    .padding(6)
    .frame(minWidth: 220, maxWidth: 300)
    .background(Color(nsColor: palette.bgGlassStrong))
    .background(.ultraThinMaterial)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: palette.borderStrong), lineWidth: 1))
    .font(.system(size: 13))
    .environment(\.colorScheme, palette.resolvedTheme == .dark ? .dark : .light)
  }

  private func action(_ title: String, _ run: @escaping () -> Void) -> some View {
    PopupButton(action: run) { hovering in
      Text(title).font(.system(size: 11))
        .foregroundColor(Color(nsColor: hovering ? palette.textSecondary : palette.textMuted))
        .padding(.vertical, 5).padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color(nsColor: palette.surfaceHover) : .clear))
        .contentShape(Rectangle())
    }
  }
}

/// The popup in its window: put where the click was, closed by Escape or a press outside it.
final class CorrectionPopupController {
  private let container = NSView()
  private var monitors: [Any] = []
  let correction: EditorCorrection

  init(correction: EditorCorrection, at windowPoint: NSPoint, root: NSView, window: NSWindow, palette: Palette, textFont: NSFont,
       onApply: @escaping (String) -> Void, onIgnore: @escaping () -> Void, onClose: @escaping () -> Void) {
    self.correction = correction
    let host = NSHostingView(rootView: CorrectionPopup(correction: correction, palette: palette, textFont: textFont,
                                                       onApply: onApply, onIgnore: onIgnore, onClose: onClose))
    let size = host.fittingSize
    container.wantsLayer = true
    container.layer?.masksToBounds = false
    container.shadow = NSShadow()
    container.layer?.shadowColor = NSColor.black.cgColor
    container.layer?.shadowOpacity = palette.resolvedTheme == .dark ? 0.35 : 0.15
    container.layer?.shadowRadius = 24
    container.layer?.shadowOffset = CGSize(width: 0, height: -16)
    let point = root.convert(windowPoint, from: nil)
    container.frame = Self.frame(size: size, click: point, in: root.bounds)
    host.frame = container.bounds
    container.addSubview(host)
    root.addSubview(container)

    monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
      if event.keyCode == 53, event.window === window { onClose() }
      return event
    } as Any)
    monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self, weak window] event in
      guard let self, event.window === window else { return event }
      let inside = self.container.convert(event.locationInWindow, from: nil)
      if !self.container.bounds.contains(inside) { onClose() }
      return event
    } as Any)
  }

  /// Where the popup goes: its top left corner at the click, moved left as far as it must to stay in the window, and
  /// put above the click when there is no room under it. `bounds` counts from the bottom, as the window's content does.
  static func frame(size: CGSize, click: CGPoint, in bounds: CGRect, margin: CGFloat = 8) -> CGRect {
    let x = max(bounds.minX + margin, min(click.x, bounds.maxX - size.width - margin))
    var y = click.y - size.height
    if y < bounds.minY + margin {
      // above the word that was clicked, clear of its line
      y = min(click.y + 14, bounds.maxY - size.height - margin)
    }
    return CGRect(x: x, y: max(bounds.minY + margin, y), width: size.width, height: size.height)
  }

  func close() {
    monitors.forEach(NSEvent.removeMonitor(_:))
    monitors = []
    container.removeFromSuperview()
  }
}
