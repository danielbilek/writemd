import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The numbers for the pull request, appended to the file named by WRITEMD_MEMORY_REPORT; skipped when it is not set.
/// Each test is run alone, in a process of its own: the preview's time for a document of 50 formulas (KaTeX and its page
/// not loaded yet, then loaded), and the process's memory with a document without math and with one with math.
@MainActor struct MathNumbersTests {
  /// 50 formulas: 40 in lines, 10 as blocks.
  static var fifty: String {
    var text = "# Fifty formulas\n\n"
    for index in 0..<10 {
      text += "Line \(index): $x_{\(index)}^2 + y_{\(index)}^2 = r^2$, $\\alpha_{\(index)} \\le \\beta$, $\\sqrt{\(index) + n}$ and $e^{i\\theta_{\(index)}}$.\n\n"
      text += "$$\n\\sum_{k=1}^{\(index + 2)} \\frac{k^{\(index)}}{k!} = \\int_0^{\(index + 1)} f(t)\\,dt\n$$\n\n"
    }
    return text
  }
  static let plain = String(repeating: "A paragraph of words, with **bold** and *emphasis*, costing $5 and $10.\n\n", count: 50)

  func write(_ line: String) {
    guard let path = ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] else { return }
    let handle = FileHandle(forWritingAtPath: path) ?? {
      FileManager.default.createFile(atPath: path, contents: nil)
      return FileHandle(forWritingAtPath: path)!
    }()
    handle.seekToEndOfFile()
    handle.write(Data((line + "\n").utf8))
    try? handle.close()
  }

  func count(_ controller: DocumentWindowController) -> Int {
    var found = 0
    let page = controller.preview.rendered
    page.enumerateAttribute(.previewMath, in: NSRange(location: 0, length: page.length)) { value, _, _ in if value != nil { found += 1 } }
    return found
  }

  func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

  @Test func previewTimeForFiftyFormulas() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] != nil else { return }
    let window = PreviewFixesTests()
    let controller = window.controller
    controller.toggleSplitView()
    await window.settle(0.3)
    MathTeX.shared.letGo()
    MathPictures.shared.letGo()
    var started = Date()
    controller.open(path: window.file("fifty.md", Self.fifty))
    _ = await window.wait(60) {
      guard controller.preview.renderedMarkdown == Self.fifty, controller.preview.imagesForTests.readingCount == 0 else { return false }
      return count(controller) == 50
    }
    let cold = Date().timeIntervalSince(started)
    // 50 other formulas, KaTeX and its page loaded
    let other = Self.fifty.replacingOccurrences(of: "_{", with: "_{1").replacingOccurrences(of: "\\sqrt{", with: "\\sqrt{2+")
    started = Date()
    controller.open(path: window.file("other.md", other))
    // done when nothing is being drawn and the page set after that shows them all (the formulas before stand in for
    // the new ones while they are drawn, so the count alone says nothing)
    _ = await window.wait(60) {
      guard controller.preview.renderedMarkdown == other, controller.preview.imagesForTests.readingCount == 0 else { return false }
      controller.preview.renderNow()
      return count(controller) == 50
    }
    let warm = Date().timeIntervalSince(started)
    // one setting of the page with every formula drawn already, as each key in the editor costs
    var settings: [Double] = []
    for _ in 0..<5 {
      let begin = Date()
      controller.preview.renderNow()
      settings.append(Date().timeIntervalSince(begin) * 1000)
    }
    write("50 formulas: first drawn after \(String(format: "%.2f", cold)) s (KaTeX and its page not loaded), "
      + "\(String(format: "%.2f", warm)) s for 50 others with them loaded; one setting of the page with them drawn: "
      + "median \(String(format: "%.1f", settings.sorted()[2])) ms")
    #expect(count(controller) == 50)
  }

  /// What looking for formulas costs each rendering of 5 MB of text: with prices in it (a dollar, no formula), and with
  /// a formula in every paragraph.
  @Test func scanOfFiveMegabytes() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] != nil else { return }
    let paragraph = "A paragraph of plain words that goes on for a while, as a long document's paragraphs do, costing $5 and $10. "
    let prices = String(repeating: paragraph + "\n\n", count: 5_000_000 / (paragraph.utf8.count + 2))
    let formulas = prices.replacingOccurrences(of: "costing $5 and $10.", with: "with $x^2 + y^2$ in it.")
    func median(_ text: String) -> (Double, Int) {
      var times: [Double] = [], found = 0
      for _ in 0..<5 {
        let begin = Date()
        found = MathScan.substitute(text)?.spans.count ?? 0
        times.append(Date().timeIntervalSince(begin) * 1000)
      }
      return (times.sorted()[2], found)
    }
    let (plain, none) = median(prices), (math, some) = median(formulas)
    write("5 MB scan: prices only \(String(format: "%.0f", plain)) ms (\(none) formulas); a formula in each paragraph \(String(format: "%.0f", math)) ms (\(some) formulas)")
  }

  /// One setting of the preview's page, as each key costs, for a document of 3000 formulas, all drawn or not.
  @Test func settingWithThreeThousandFormulas() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] != nil else { return }
    let window = PreviewFixesTests()
    let controller = window.controller
    controller.toggleSplitView()
    let text = (0..<3000).map { "Formula \($0): $x_{\($0)} + y^{\($0)}$." }.joined(separator: "\n\n")
    controller.open(path: window.file("long.md", text))
    _ = await window.wait(60) { controller.preview.renderedMarkdown == text }
    var times: [Double] = []
    for _ in 0..<5 {
      let begin = Date()
      controller.preview.renderNow()
      times.append(Date().timeIntervalSince(begin) * 1000)
    }
    MathPictures.shared.letGo()
    write("3000 formulas: one setting of the page \(times.map { String(format: "%.0f", $0) }.joined(separator: " / ")) ms")
  }

  @Test func memoryWithoutMath() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] != nil else { return }
    let window = PreviewFixesTests()
    let controller = window.controller
    controller.toggleSplitView()
    await window.settle(1)
    let empty = LinearBlurTests.footprint()
    controller.open(path: window.file("plain.md", Self.plain))
    await window.settle(3)
    let shown = LinearBlurTests.footprint()
    write("without math: empty window \(mb(empty)), document shown \(mb(shown)) (+\(mb(shown - empty))), KaTeX loaded \(MathTeX.shared.isLoaded), page \(MathPictures.shared.isLoaded)")
  }

  @Test func memoryWithMath() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_MEMORY_REPORT"] != nil else { return }
    MathTeX.shared.idleSeconds = 5
    MathPictures.shared.idleSeconds = 5
    defer {
      MathTeX.shared.idleSeconds = 300
      MathPictures.shared.idleSeconds = 300
    }
    let window = PreviewFixesTests()
    let controller = window.controller
    controller.toggleSplitView()
    await window.settle(1)
    let empty = LinearBlurTests.footprint()
    controller.open(path: window.file("fifty.md", Self.fifty))
    _ = await window.wait(60) { count(controller) == 50 }
    await window.settle(1)
    let shown = LinearBlurTests.footprint()
    // KaTeX and its page let go (after 5 s here, five minutes in the app), the formulas still shown
    _ = await window.wait(20) { !MathTeX.shared.isLoaded && !MathPictures.shared.isLoaded }
    await window.settle(2)
    let after = LinearBlurTests.footprint()
    write("with 50 formulas: empty window \(mb(empty)), drawn \(mb(shown)) (+\(mb(shown - empty))), after KaTeX and its page are let go \(mb(after)) (+\(mb(after - empty)))")
  }
}
