/* The corrections: spelling, checked by macOS's own spelling checker, in the languages the Mac has for spelling (System
   Settings, Keyboard, Text Input, Spelling). A document is checked in the language each paragraph is in, or in the one
   chosen for it in the status bar. The checker is the system's and runs outside the app. */
import AppKit
import NaturalLanguage
import SwiftUI
import WriteMDEditor

nonisolated final class SpellingEngine: @unchecked Sendable {
  static let shared = SpellingEngine()
  /// Posted on the main thread when a word was learned: what was marked may not be any more.
  static let wordsChanged = Notification.Name("WriteMDSpellingWordsChanged")
  private let queue = DispatchQueue(label: "app.writemd.spelling", qos: .userInitiated)
  private var checker: NSSpellChecker { .shared }

  /// A word that is not one, in its paragraph: from and to in UTF-16 units from the paragraph's start.
  private struct Mark { var from: Int; var to: Int; var word: String; var suggestions: [String] }
  /// Each paragraph's marks, by the language it was checked in and its text. Only paragraphs not seen before are
  /// checked. Emptied when it grows past `keptParagraphs`, and when a word is learned.
  private var paragraphs: [String: [Mark]] = [:]
  private static let keptParagraphs = 5000
  /// A paragraph with fewer letters than this says too little of its language: the document's is taken for it.
  static let lettersToKnowLanguage = 40

  /// The languages offered for a document: the ones the Mac has for spelling, in its order.
  static var languages: [String] { NSSpellChecker.shared.userPreferredLanguages }
  /// A language's name, in English as the rest of the app is: "Czech".
  static func name(of language: String) -> String {
    Locale(identifier: "en").localizedString(forIdentifier: language) ?? language
  }

  /// Every word that is not one, in the order of the text, checked in `language`, or in each paragraph's own when nil.
  /// Called back on the main thread.
  func check(_ text: String, language: String?, tag: Int,
             completion: @escaping @MainActor @Sendable ([EditorCorrection]) -> Void) {
    queue.async {
      let result = self.run(text, language: language, tag: tag)
      DispatchQueue.main.async { completion(result) }
    }
  }

  /// The check, waited for: for the self-test and the tests.
  func checkNow(_ text: String, language: String? = nil, tag: Int = 0) -> [EditorCorrection] {
    queue.sync { run(text, language: language, tag: tag) }
  }

  /// What learns a word: the Mac's own dictionary, which other apps use too. A setting for tests.
  var learner: (String) -> Void = { NSSpellChecker.shared.learnWord($0) }

  /// On the main thread: `word` is a word from now on, here and in every app that uses the Mac's spelling.
  func learn(_ word: String) {
    learner(word)
    queue.sync { paragraphs.removeAll() }
    NotificationCenter.default.post(name: Self.wordsChanged, object: self)
  }

  /// On `queue`.
  private func run(_ text: String, language: String?, tag: Int) -> [EditorCorrection] {
    let pieces = Self.paragraphs(of: text)
    // the document's own language, for paragraphs too short to tell theirs: found once, only when one needs it
    var documentLanguage: String??
    func documentsLanguage() -> String? {
      if let known = documentLanguage { return known }
      let found = Self.recognize(text)
      documentLanguage = .some(found)
      return found
    }
    var found: [EditorCorrection] = []
    for piece in pieces {
      let short = Self.letterCount(piece.text) < Self.lettersToKnowLanguage
      let checkIn = language ?? (short ? documentsLanguage() : Self.recognize(piece.text))
      // a word right in the paragraph's language or the document's is not marked, wherever the checker put the line
      let rightIn = language == nil ? Array(Set([checkIn, documentsLanguage()].compactMap { $0 })).sorted() : []
      let key = (language ?? "auto") + "\u{0}" + (checkIn ?? "") + "\u{0}" + rightIn.joined(separator: ",") + "\u{0}" + piece.text
      let marks: [Mark]
      if let known = paragraphs[key] {
        marks = known
      } else {
        marks = ask(piece.text, forced: language, suggestIn: checkIn, rightIn: rightIn, tag: tag)
        if paragraphs.count >= Self.keptParagraphs { paragraphs.removeAll() }
        paragraphs[key] = marks
      }
      for mark in marks {
        let from = piece.start + mark.from
        found.append(EditorCorrection(
          id: "spell:\(from)", range: NSRange(location: from, length: mark.to - mark.from), message: "\"\(mark.word)\" may be misspelled",
          suggestions: mark.suggestions, kind: .spelling, ruleID: "spelling"))
      }
    }
    return found
  }

  /// The paragraphs of `text`: runs of lines that are not blank, each with where it starts, in UTF-16 units.
  static func paragraphs(of text: String) -> [(start: Int, text: String)] {
    let all = text as NSString
    var pieces: [(start: Int, text: String)] = []
    var start: Int?, end = 0, at = 0
    while at < all.length {
      let found = all.range(of: "\n", options: .literal, range: NSRange(location: at, length: all.length - at))
      let lineEnd = found.location == NSNotFound ? all.length : found.location
      let line = all.substring(with: NSRange(location: at, length: lineEnd - at))
      if line.allSatisfy(\.isWhitespace) {
        if let from = start { pieces.append((from, all.substring(with: NSRange(location: from, length: end - from)))) }
        start = nil
      } else {
        if start == nil { start = at }
        end = lineEnd
      }
      at = lineEnd + 1
    }
    if let from = start { pieces.append((from, all.substring(with: NSRange(location: from, length: end - from)))) }
    return pieces
  }

  static func letterCount(_ text: String) -> Int { text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count }

  /// The language of `text`, among those the Mac has for spelling; nil when it cannot tell.
  static func recognize(_ text: String) -> String? {
    let offered = languages
    let recognizer = NLLanguageRecognizer()
    recognizer.languageConstraints = offered.map { NLLanguage(rawValue: String($0.split(separator: "_")[0])) }
    recognizer.processString(text)
    guard let best = recognizer.dominantLanguage?.rawValue else { return nil }
    return offered.first { $0 == best || $0.hasPrefix(best + "_") }
  }

  /// What is marked that is not a word to correct: more than one word (the checker marks some whole headings and table
  /// rows in a language it does not know), and a file's name, an address or a number with letters (README.md,
  /// github.com, 28denní).
  static func isWord(_ text: String) -> Bool {
    !text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.decimalDigits.contains($0) || "./@_:\\".unicodeScalars.contains($0) }
  }

  /// The marks of one paragraph: in `forced` when a language was chosen for the document, else in the languages the
  /// checker finds in it, less the words right in one of `rightIn` (a Czech word in a line the checker took for
  /// English: "| 4 | Význam studie | Key study |"); suggestions in `suggestIn`.
  private func ask(_ paragraph: String, forced: String?, suggestIn: String?, rightIn: [String], tag: Int) -> [Mark] {
    let text = paragraph as NSString
    var ranges: [NSRange] = []
    if let forced {
      var start = 0
      while start < text.length {
        let range = checker.checkSpelling(of: paragraph, startingAt: start, language: forced, wrap: false, inSpellDocumentWithTag: tag, wordCount: nil)
        if range.location == NSNotFound || range.location < start || range.length == 0 { break }
        ranges.append(range)
        start = NSMaxRange(range)
      }
    } else {
      ranges = checker.check(paragraph, range: NSRange(location: 0, length: text.length), types: NSTextCheckingResult.CheckingType.spelling.rawValue,
                             options: nil, inSpellDocumentWithTag: tag, orthography: nil, wordCount: nil)
        .filter { $0.resultType == .spelling }.map(\.range)
    }
    return ranges.compactMap { range in
      let word = text.substring(with: range)
      guard Self.isWord(word) else { return nil }
      for language in rightIn where checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                                          inSpellDocumentWithTag: tag, wordCount: nil).location == NSNotFound { return nil }
      let guesses = checker.guesses(forWordRange: range, in: paragraph, language: suggestIn, inSpellDocumentWithTag: tag) ?? []
      return Mark(from: range.location, to: NSMaxRange(range), word: word, suggestions: Array(guesses.prefix(5)))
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

/// As a Mac's own menu for a misspelled word: the suggestions, then what can be done with the word, each on a line of
/// its own with all of its name. Escape or a click outside closes it.
struct CorrectionPopup: View {
  let correction: EditorCorrection
  /// The word that is marked, as it is in the text.
  let word: String
  let palette: Palette
  let textFont: NSFont
  let onApply: (String) -> Void
  let onIgnore: () -> Void
  let onLearn: () -> Void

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
      Rectangle().fill(Color(nsColor: palette.border)).frame(height: 1).padding(.vertical, 4)
      VStack(spacing: 1) {
        action("Learn \"\(word)\"", onLearn)
        action("Hide spelling marks in this window", onIgnore)
      }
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
      Text(title).font(.system(size: 12))
        .lineLimit(1).truncationMode(.middle)
        .foregroundColor(Color(nsColor: hovering ? palette.text : palette.textSecondary))
        .padding(.vertical, 6).padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color(nsColor: palette.surfaceHover) : .clear))
        .contentShape(Rectangle())
    }
  }
}

/// The popup in its window: put where the click was, closed by Escape or a press outside it.
final class CorrectionPopupController {
  private let container = NSView()
  private var monitors: [Any] = []
  let correction: EditorCorrection

  init(correction: EditorCorrection, word: String, at windowPoint: NSPoint, root: NSView, window: NSWindow, palette: Palette,
       textFont: NSFont, onApply: @escaping (String) -> Void, onIgnore: @escaping () -> Void, onLearn: @escaping () -> Void,
       onClose: @escaping () -> Void) {
    self.correction = correction
    let host = NSHostingView(rootView: CorrectionPopup(correction: correction, word: word, palette: palette, textFont: textFont,
                                                       onApply: onApply, onIgnore: onIgnore, onLearn: onLearn))
    let size = host.fittingSize
    container.wantsLayer = true
    container.layer?.masksToBounds = false
    container.shadow = NSShadow()
    container.layer?.shadowColor = NSColor.black.cgColor
    container.layer?.shadowOpacity = palette.resolvedTheme == .dark ? 0.35 : 0.15
    container.layer?.shadowRadius = 24
    container.layer?.shadowOffset = CGSize(width: 0, height: -16)
    let point = root.convert(windowPoint, from: nil)
    // on whole pixels: put between two, its text was drawn half in each, and blurred
    container.frame = root.backingAlignedRect(Self.frame(size: size, click: point, in: root.bounds), options: .alignAllEdgesNearest)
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
