import AppKit
import Foundation
import Testing
import WriteMDEditor
@testable import WriteMDKit

/// The headings a person sees: the ones the outline lists and the editor sets large are the ones the preview shows.
/// The preview reads the text as CommonMark does, so a `---` under a list item or under a quote's line is a rule, not
/// a heading's underline, and a `===` there is text.
@MainActor struct HeadingFormsTests {
  /// The titles the outline lists for `text`.
  func outline(_ text: String) -> [String] {
    let string = text as NSString
    return Outline.headings(in: string, lines: MarkdownHighlighter.scan(string)).map(\.title)
  }

  /// The titles of the headings the preview shows for `text`.
  func preview(_ text: String) -> [String] {
    let page = PreviewRenderer(palette: Palette(theme: .dark, resolvedTheme: .dark), images: PreviewImages()).render(text)
    var titles: [String] = []
    page.enumerateAttribute(.previewHeading, in: NSRange(location: 0, length: page.length)) { value, range, _ in
      guard value != nil else { return }
      let words = (page.string as NSString).substring(with: range)
        .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
      if !words.isEmpty { titles.append(words) }
    }
    return titles
  }

  /// The heading level the editor sets `word` in, 0 for body text.
  func editorLevel(of word: String, in text: String) -> Int {
    let string = text as NSString
    let lines = MarkdownHighlighter.scan(string)
    let (base, styles) = MarkdownHighlighter.styles(string, lines: lines, lineRange: 0..<lines.count)
    let place = string.range(of: word).location - base.location
    return styles[place].headingLevel
  }

  @Test(arguments: [
    "- Foo\n---\n",
    "* Foo\n---\n",
    "1. Foo\n---\n",
    "- Foo\n===\n",
    "- Foo\nbar\n---\n",
    "> Foo\nbar\n---\n",
    "> - Foo\n> ---\n",
    "- one\n\n  Foo\n---\n",
  ])
  func aRuleOrTextUnderAListItemOrAQuoteMakesNoHeading(_ text: String) {
    #expect(preview(text) == [], "the preview reads \(text.debugDescription) with no heading")
    #expect(outline(text) == [], "the outline lists a heading the preview does not have in \(text.debugDescription)")
    #expect(editorLevel(of: "Foo", in: text) == 0, "the editor sets Foo as a heading in \(text.debugDescription)")
  }

  @Test(arguments: [
    ("Foo\n---\n", "Foo", 2),
    ("Foo\n===\n", "Foo", 1),
    ("Foo\nbar\n---\n", "Foo bar", 2),
    ("- Foo\n  ---\n", "Foo", 2),
    ("> Foo\n> ---\n", "Foo", 2),
    ("> - Foo\n>   ---\n", "Foo", 2),
    ("- one\n\n  Foo\n  ===\n", "Foo", 1),
    ("Text\n\n- one\n\nFoo\n---\n", "Foo", 2),
  ])
  func aRealUnderlinedHeadingStaysAHeadingEverywhere(_ text: String, _ title: String, _ level: Int) {
    #expect(preview(text) == [title], "the preview reads \(text.debugDescription)")
    #expect(outline(text) == [title], "the outline for \(text.debugDescription)")
    #expect(editorLevel(of: "Foo", in: text) == level, "the editor's level of Foo in \(text.debugDescription)")
  }
}
