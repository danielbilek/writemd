/* The corrections: the Electron app's own spelling check (nspell with its US English dictionary), run as it was, in
   the system's JavaScript engine and off the main thread. Its check of style never gave a result (it stopped at an
   error each time and returned nothing), so there is none here either. */
import AppKit
import JavaScriptCore
import SwiftUI
import WriteMDEditor

nonisolated final class SpellingEngine: @unchecked Sendable {
  static let shared = SpellingEngine()
  private let queue = DispatchQueue(label: "app.writemd.spelling", qos: .userInitiated)
  private var context: JSContext?
  private var loaded = false

  private func load() {
    guard !loaded else { return }
    loaded = true
    guard let script = AppResources.text("spell.js"), let aff = AppResources.text("en.aff"), let dic = AppResources.text("en.dic"),
          let context = JSContext() else { return }
    context.evaluateScript(script)
    context.objectForKeyedSubscript("__writemdSpell")?.invokeMethod("init", withArguments: [aff, dic])
    // building the dictionary leaves several times its size in strings no longer needed
    JSGarbageCollect(context.jsGlobalContextRef)
    self.context = context
  }

  /// Every run of letters that is not a word, in the order of the text. Called back on the main thread.
  func check(_ text: String, completion: @escaping @MainActor @Sendable ([EditorCorrection]) -> Void) {
    queue.async {
      self.load()
      var found: [EditorCorrection] = []
      if let json = self.context?.objectForKeyedSubscript("__writemdSpell")?.invokeMethod("check", withArguments: [text])?.toString(),
         let items = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] {
        for item in items {
          guard let from = item["from"] as? Int, let to = item["to"] as? Int, let word = item["word"] as? String else { continue }
          found.append(EditorCorrection(
            id: "spell:\(from)", range: NSRange(location: from, length: to - from), message: "\"\(word)\" may be misspelled",
            suggestions: item["suggestions"] as? [String] ?? [], kind: .spelling, ruleID: "spelling"))
        }
      }
      let result = found
      DispatchQueue.main.async { completion(result) }
    }
  }

  /// For tests: the check, waited for.
  func checkNow(_ text: String) -> [EditorCorrection] {
    queue.sync {
      load()
      guard let json = context?.objectForKeyedSubscript("__writemdSpell")?.invokeMethod("check", withArguments: [text])?.toString(),
            let items = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return [] }
      return items.compactMap { item in
        guard let from = item["from"] as? Int, let to = item["to"] as? Int, let word = item["word"] as? String else { return nil }
        return EditorCorrection(id: "spell:\(from)", range: NSRange(location: from, length: to - from),
                                message: "\"\(word)\" may be misspelled", suggestions: item["suggestions"] as? [String] ?? [],
                                kind: .spelling, ruleID: "spelling")
      }
    }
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
