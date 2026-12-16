import Foundation
import Testing
@testable import WriteMDEditor

/// The style of each character, as one letter each, so a case reads at a glance:
/// `.` none, `m` mark, `e` emphasis, `s` strong, `x` strikethrough, `c` code, `l` link, `u` URL, `1` to `6` headings.
/// Where styles meet, the letters are joined in that order inside brackets.
@MainActor private func picture(_ text: String) -> String {
  let ns = text as NSString
  let lines = MarkdownHighlighter.scan(ns)
  let styles = MarkdownHighlighter.styles(ns, lines: lines, lineRange: 0..<lines.count).styles
  let names: [(MarkdownStyle, String)] = [
    (.mark, "m"), (.emphasis, "e"), (.strong, "s"), (.strikethrough, "x"), (.monospace, "c"), (.link, "l"), (.url, "u"),
    (.heading1, "1"), (.heading2, "2"), (.heading3, "3"), (.heading4, "4"), (.heading5, "5"), (.heading6, "6"),
  ]
  var out = ""
  for (i, style) in styles.enumerated() {
    let c = ns.character(at: i)
    if c == 0x0A { out += "\n"; continue }
    let letters = names.filter { style.contains($0.0) }.map(\.1).joined()
    out += letters.isEmpty ? "." : letters.count == 1 ? letters : "[" + letters + "]"
  }
  return out
}

@MainActor struct MarkdownHighlighterTests {
  @Test func plainTextHasNoStyle() {
    #expect(picture("hello world") == "...........")
  }

  @Test func emphasisAndStrongKeepTheirMarksVisibleAsMarks() {
    #expect(picture("a *b* c") == "..[me]e[me]..")
    #expect(picture("**b**") == "[ms][ms]s[ms][ms]")
    #expect(picture("_b_") == "[me]e[me]")
  }

  @Test func strongInsideEmphasis() {
    #expect(picture("***b***") == "[me][mes][mes][es][mes][mes][me]")
  }

  @Test func underscoresInsideAWordAreText() {
    #expect(picture("snake_case_name") == "...............")
  }

  @Test func aLoneStarIsText() {
    #expect(picture("2 * 3 * 4") == ".........")
  }

  @Test func strikethroughNeedsTwoTildes() {
    #expect(picture("~~a~~") == "[mx][mx]x[mx][mx]")
    #expect(picture("~a~") == "...")
  }

  @Test func inlineCodeIsMonospaceWithItsBackticks() {
    #expect(picture("a `b*c*` d") == "..[mc]cccc[mc]..")
  }

  @Test func codeTakesTheMeaningOffEmphasis() {
    #expect(picture("*a `*` b*") == "[me]ee[mec][ec][mec]ee[me]")
  }

  @Test func anEscapedStarIsText() {
    #expect(picture("\\*a\\*") == "....." )
  }

  @Test func aLinkIsALinkThroughout() {
    #expect(picture("[a](b)") == "[ml]l[ml][ml][lu][ml]")
  }

  @Test func wordsInBracketsAreALinkWithNoTarget() {
    #expect(picture("see [note] here") == "....[ml]llll[ml].....")
  }

  @Test func emptyBracketsAreText() {
    #expect(picture("a [ ] b") == ".......")
  }

  @Test func anImageIsALink() {
    #expect(picture("![a](b)") == "[ml][ml]l[ml][ml][lu][ml]")
  }

  @Test func emphasisInsideALink() {
    #expect(picture("[*a*](b)") == "[ml][mel][el][mel][ml][ml][lu][ml]")
  }

  @Test func autolinksAndBareURLs() {
    #expect(picture("<https://a.b>") == "[mu]uuuuuuuuuuu[mu]")
    #expect(picture("see https://a.b.") == "....uuuuuuuuuuu.")
    #expect(picture("www.a.b") == "uuuuuuu")
  }

  @Test func headings() {
    #expect(picture("# A") == "[m1]11")
    #expect(picture("## A") == "[m2][m2]22")
    #expect(picture("### A") == "[m3][m3][m3]33")
    #expect(picture("#### A") == "[m4][m4][m4][m4]44")
    #expect(picture("##### A") == "[m5][m5][m5][m5][m5]55")
    #expect(picture("###### A") == "[m6][m6][m6][m6][m6][m6]66")
    #expect(picture("####### A") == ".........")
    #expect(picture("#A") == "..")
  }

  @Test func aHeadingsEmphasisIsBoth() {
    #expect(picture("# *a*") == "[m1]1[me1][e1][me1]")
  }

  @Test func closingHashesAreMarks() {
    #expect(picture("# A #") == "[m1]111[m1]")
  }

  @Test func setextHeadings() {
    #expect(picture("A\n===") == "1\n[m1][m1][m1]")
    #expect(picture("A\n---") == "2\n[m2][m2][m2]")
  }

  @Test func quotesAndLists() {
    #expect(picture("> a") == "m..")
    #expect(picture("- a") == "m..")
    #expect(picture("1. a") == "mm..")
    #expect(picture("> - *a*") == "m.m.[me]e[me]")
  }

  @Test func aTaskBoxIsNotALink() {
    #expect(picture("- [ ] a") == "m......")
    #expect(picture("- [x] a") == "m......")
  }

  @Test func aRuleIsNotAList() {
    #expect(picture("---") == "...")
    #expect(picture("* * *") == ".....")
  }

  @Test func fencedCode() {
    #expect(picture("```js\n*a*\n```") == "mmm..\nccc\nmmm")
    #expect(picture("~~~\na\n~~~") == "mmm\nc\nmmm")
  }

  @Test func anUnclosedFenceRunsToTheEnd() {
    #expect(picture("```\n*a*\n\n# b") == "mmm\nccc\n\nccc")
  }

  @Test func indentedCode() {
    #expect(picture("a\n\n    b") == ".\n\nccccc")
    #expect(picture("a\n    b") == ".\n.....")
  }

  @Test func aTable() {
    #expect(picture("| a | *b* |\n|---|---|\n| c | d |") == "m...m.[me]e[me].m\nmmmmmmmmm\nm...m...m")
  }

  @Test func emphasisRunsOverALineBreakInAParagraph() {
    #expect(picture("*a\nb*") == "[me]e\ne[me]")
  }

  @Test func emphasisDoesNotRunOverABlankLine() {
    #expect(picture("*a\n\nb*") == "..\n\n..")
  }

  @Test func aLinkReference() {
    #expect(picture("[a]: http://b") == "m.mm.uuuuuuuu")
  }

  @Test func linesAreCountedWithTheEmptyLastLine() {
    #expect(MarkdownHighlighter.scan("a\n").count == 2)
    #expect(MarkdownHighlighter.scan("").count == 1)
    #expect(MarkdownHighlighter.scan("a").count == 1)
  }
}
