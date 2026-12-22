import AppKit
import Testing
@testable import WriteMDEditor

/// The numbers for the pull request: what reading math costs the editor's scan of 5 MB, and one key typed in it.
/// Skipped unless WRITEMD_MEMORY_REPORT is set; printed as "editor scan:" lines.
struct MathScanSpeedTests {
  @Test func scanOfFiveMegabytes() {
    guard ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] != nil else { return }
    let paragraph = "A paragraph of plain words that goes on for a while, as a long document's paragraphs do, costing five and ten. "
    let plain = String(repeating: paragraph + "\n\n", count: 5_000_000 / (paragraph.utf8.count + 2))
    let prices = plain.replacingOccurrences(of: "costing five and ten.", with: "costing $5 and $10.")
    let formulas = plain.replacingOccurrences(of: "costing five and ten.", with: "with $x^2 + y^2$ in it.")
    func median(_ work: () -> Void) -> Double {
      var times: [Double] = []
      for _ in 0..<5 {
        let begin = Date()
        work()
        times.append(Date().timeIntervalSince(begin) * 1000)
      }
      return times.sorted()[2]
    }
    for (name, text) in [("no dollar", plain), ("prices", prices), ("a formula in each paragraph", formulas)] {
      // as the editor has its text: an NSTextStorage's string, not a Swift string seen as one
      let ns = NSTextStorage(string: text).string as NSString
      let scan = median { _ = MarkdownHighlighter.scan(ns) }
      // one key typed in the middle, and the lines found again for it
      let lines = MarkdownHighlighter.scan(ns)
      let at = ns.length / 2
      let typed = ns.replacingCharacters(in: NSRange(location: at, length: 0), with: "a") as NSString
      let key = median {
        var copy = lines
        MarkdownHighlighter.rescan(typed, lines: &copy, edited: NSRange(location: at, length: 1), delta: 1)
      }
      print("editor scan: \(name): whole \(String(format: "%.0f", scan)) ms, one key \(String(format: "%.2f", key)) ms")
    }
  }
}
