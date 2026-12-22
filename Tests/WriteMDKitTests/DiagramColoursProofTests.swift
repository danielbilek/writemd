import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures for the pull request: a note with a display formula in the middle of a paragraph and two diagrams, in the
/// paper look and a dark look, split view. The diagrams' shapes are filled in the profile's colours, and the line after
/// the formula starts with its word. Real windows never put on screen, drawn two pixels to a point. Written only when
/// WRITEMD_PROOF_DIR is set.
@MainActor struct DiagramColoursProofTests {
  static let document = """
    # Loan notes

    The monthly payment is
    $$M = P \\frac{r(1+r)^n}{(1+r)^n - 1}$$
    where $r$ is the monthly rate. A fee of $5 is added once.

    ```mermaid
    flowchart LR
      subgraph Desk [Loan desk]
        A[Apply] --> B{Approved?}
      end
      B -- yes --> C[Sign]
      B -- no --> D[Try again]
    ```

    ```mermaid
    sequenceDiagram
      participant You
      participant Bank
      You->>Bank: Send the form
      Note right of Bank: Checks it within a week
      Bank-->>You: Approved
    ```
    """

  func shot(_ theme: CustomTheme, dark: Bool, to url: URL) async throws {
    let window = PreviewFixesTests()
    try window.store.mutate(.activeProfileCustomTheme(theme))
    try window.store.mutate(.activeProfileTheme(dark ? .dark : .light))
    window.controller.window.setContentSize(NSSize(width: 1300, height: 1000))
    window.controller.open(path: window.file("loan-notes.md", Self.document))
    window.controller.show(viewMode: .split)
    _ = await window.wait(30) { MermaidTests.diagrams(in: window.controller.preview.rendered).count == 2 }
    var formulas = 0
    _ = await window.wait(20) {
      formulas = 0
      let page = window.controller.preview.rendered
      page.enumerateAttribute(.previewMath, in: NSRange(location: 0, length: page.length)) { value, _, _ in if value != nil { formulas += 1 } }
      return formulas == 2
    }
    await window.settle(0.5)
    window.controller.window.contentView?.layoutSubtreeIfNeeded()
    try FindProofTests.writePNG(MarketingShotsTests.picture(of: window.controller.window, scale: 2), scale: 2, to: url)
    window.controller.window.close()
    await window.settle(0.5)
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try await shot(MarketingShotsTests.paper(), dark: false, to: out.appendingPathComponent("paper.png"))
    try await shot(MarketingShotsTests.ember(), dark: true, to: out.appendingPathComponent("dark.png"))
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}
