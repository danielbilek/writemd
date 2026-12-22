import Foundation
import Testing
@testable import WriteMDEditor
@testable import WriteMDKit

/// The outline and the editor read math where the preview does: one reader for all three.
@MainActor struct MathEditorOutlineTests {
  static let text = """
    # Matrices

    $$
    A
    =
    \\begin{pmatrix} 1 & 2 \\end{pmatrix}
    ---
    $$

    Inline $x
    =$ goes on.

    Real
    ----

    """

  @Test func aDisplayFormulasEqualsSignIsNoHeadingInTheOutline() {
    let ns = Self.text as NSString
    let headings = Outline.headings(in: ns, lines: MarkdownHighlighter.scan(ns))
    #expect(headings.map(\.title) == ["Matrices", "Real"])
    #expect(headings.map(\.level) == [1, 2])
  }

  /// Every formula the editor styles is one the preview draws, dollars and all, in texts with prices, code and escapes.
  @Test func theEditorFindsTheFormulasThePreviewFinds() {
    let texts = [
      Self.text,
      "Prices $5 and $10, `$x$` in code, \\$y$ escaped, $a$ and $$b$$.\n\n> $$\n> c\n> =\n> $$\n\n- $d\n  =$ item\n",
      "Text\n\n```\n$$\n=\n$$\n```\n\n    $indented$\n\n| a | $|x|$ |\n| - | - |\n| 1 | 2 |\n",
    ]
    for source in texts {
      let ns = source as NSString
      let lines = MarkdownHighlighter.scan(ns)
      let editor = Set(lines.flatMap(\.math).map { ns.substring(with: $0) })
      let preview = Set(MathScan.substitute(source)?.spans.map(\.original) ?? [])
      #expect(editor == preview, "\(source.debugDescription)")
      #expect(!preview.isEmpty)
    }
  }
}
