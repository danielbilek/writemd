import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// How long the preview of a 5 MB text that uses none of the extras takes to render, and how much memory the process
/// holds with the page, as the numbers the pull request reports. Measured only when WRITEMD_SPEED is set, best in a release build
/// (`swift test -c release -Xswiftc -enable-testing`); the same test runs on the code before the extras.
@MainActor struct MoreMarkdownSpeedTests {
  @Test func previewOfALargeTextWithoutTheExtras() {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    let text = String(repeating: "## A heading\n\n" + String(repeating: paragraph, count: 6), count: 5_000_000 / (paragraph.utf8.count * 6 + 14))
    let palette = DocumentWindowController(store: SettingsStore(fileURL: FileManager.default.temporaryDirectory
      .appendingPathComponent("writemd-\(UUID().uuidString)/config.json"))).palette
    let start = Double(LinearBlurTests.footprint()) / 1_048_576
    // once to warm up, then three times measured
    _ = autoreleasepool { PreviewRenderer(palette: palette, images: PreviewImages()).render(text).length }
    var times: [Double] = [], held: [Double] = []
    for _ in 0..<3 {
      autoreleasepool {
        let began = ProcessInfo.processInfo.systemUptime
        let page = PreviewRenderer(palette: palette, images: PreviewImages()).render(text)
        times.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
        // the whole process's memory with the page in it: the same steps on the code before and after
        held.append(Double(LinearBlurTests.footprint()) / 1_048_576)
        #expect(page.length > 0)
      }
    }
    print(String(format: "SPEED preview of 5 MB without the extras: median %.0f ms, process %.0f MB before and %.0f MB with the page", times.sorted()[1], start, held.sorted()[1]))
  }

  /// A letter typed in the first paragraph of a 5 MB text whose first line is a `---` that nothing closes, with `...` in
  /// most of its lines: each key asks where the front matter ends (the rescan, the word count, the preview), which must
  /// go over the text once, not once from each `...`.
  @Test func typingUnderAnUnclosedFrontMatterInALargeText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let line = "Then we walked on... and on, for hours... until the hut came in sight, and the rain stopped.\n\n"
    let body = "A first paragraph, typed in.\n\n" + String(repeating: line, count: 5_000_000 / line.utf8.count)
    /// The median of five letters typed in the first paragraph, after three that are not counted.
    func letters(in text: String) async -> (median: Double, slowest: Double) {
      let find = FindReplaceTests()
      let controller = find.controller
      controller.open(path: find.file("unclosed.md", text))
      await find.settle(1)
      let view = controller.textView
      view.setSelectedRange(NSRange(location: (text as NSString).range(of: "first").location, length: 0))
      var times: [Double] = []
      for index in 0..<8 {
        let start = ProcessInfo.processInfo.systemUptime
        view.insertText("x", replacementRange: view.selectedRange())
        let took = (await FindSpeedTests().drained() - start) * 1000
        if index >= 3 { times.append(took) }
      }
      return (times.sorted()[times.count / 2], times.max() ?? 0)
    }
    let plain = await letters(in: body)
    let unclosed = await letters(in: "---\n" + body)
    print(String(format: "SPEED letter in 5 MB with no front matter: median %.1f ms, slowest %.1f ms", plain.median, plain.slowest))
    print(String(format: "SPEED letter in 5 MB under a `---` nothing closes: median %.1f ms, slowest %.1f ms", unclosed.median, unclosed.slowest))
  }
}
