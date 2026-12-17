import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The numbers the pull request reports, measured only when asked, best in a release build
/// (`swift test -c release -Xswiftc -enable-testing`): typing in a 5 MB text in a window of its own and in one of 30
/// tabs (WRITEMD_SPEED), and the memory of tabs against as many windows, each with a 70 KB document
/// (WRITEMD_TABS_MEMORY set to `tabs` or `windows`, WRITEMD_TABS_COUNT to how many, one run each, so that neither counts
/// what the other left behind). The windows are never on screen, so what an on-screen window adds, its picture for the
/// screen, is not in the memory measured.
@MainActor struct TabsSpeedTests {
  @Test func typingInALargeTextAloneAndAmongThirtyTabs() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let line = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night.\n\n"
    let text = "# A long text\n\nA first paragraph, typed in.\n\n" + String(repeating: line, count: 5_000_000 / line.utf8.count)
    /// The median and the slowest of eight letters typed in the first paragraph, after three that are not counted.
    func letters(amongTabs: Bool) async throws -> (median: Double, slowest: Double) {
      let tests = WindowTabsTests()
      try tests.store.mutate(.correctionsEnabled(false))
      let controller = tests.window(tests.file("large.md", text))
      if amongTabs {
        for index in 1..<30 { tests.app.newTab(visibly: false, from: controller).open(path: tests.file("other \(index).md", Self.document)) }
      }
      tests.bringToFront(controller)
      controller.window.contentView?.layoutSubtreeIfNeeded()
      #expect(controller.tabStrip.items.count == (amongTabs ? 30 : 0))
      await tests.settle(1)
      let view = controller.textView
      view.setSelectedRange(NSRange(location: (text as NSString).range(of: "first").location, length: 0))
      var times: [Double] = []
      for index in 0..<11 {
        let start = ProcessInfo.processInfo.systemUptime
        view.insertText("x", replacementRange: view.selectedRange())
        let took = (await FindSpeedTests().drained() - start) * 1000
        if index >= 3 { times.append(took) }
      }
      tests.closeAll([tests.app])
      return (times.sorted()[times.count / 2], times.max() ?? 0)
    }
    // each twice, in turn, so that neither is always the first
    var without: [Double] = [], with: [Double] = [], slowestWithout = 0.0, slowestWith = 0.0
    for _ in 0..<2 {
      let alone = try await letters(amongTabs: false), tabbed = try await letters(amongTabs: true)
      without.append(alone.median); with.append(tabbed.median)
      slowestWithout = max(slowestWithout, alone.slowest); slowestWith = max(slowestWith, tabbed.slowest)
    }
    print(String(format: "SPEED letter in 5 MB, a window on its own: median %.2f ms (runs %.2f, %.2f), slowest %.2f ms", without.sorted()[0], without[0], without[1], slowestWithout))
    print(String(format: "SPEED letter in 5 MB, one of 30 tabs: median %.2f ms (runs %.2f, %.2f), slowest %.2f ms", with.sorted()[0], with[0], with[1], slowestWith))
  }

  /// About 70 KB of Markdown, as a long note is: headings, paragraphs, lists, a table and code.
  static let document: String = {
    var text = "# A long note\n\n"
    var section = 0
    while text.utf8.count < 70_000 {
      section += 1
      text += """
        ## Section \(section)

        This paragraph is here to make the note long, with **bold**, *italic*, `code` and a [link](https://example.com) in it, as notes have.
        Another sentence follows it on the next line, and the paragraph goes on for a while before it ends.

        - an item in a list
        - [x] a task that is done
        - [ ] a task that is not

        | Name | Count |
        | --- | --- |
        | apples | \(section) |

        ```swift
        let total = items.reduce(0) { $0 + $1.count }
        ```


        """
    }
    return text
  }()

  @Test func memoryOfTabsAgainstAsManyWindows() async throws {
    guard let kind = ProcessInfo.processInfo.environment["WRITEMD_TABS_MEMORY"], ["tabs", "windows"].contains(kind) else { return }
    let tests = WindowTabsTests()
    // a first window, opened and closed, so that what the first window of a process loads once is not counted
    let warm = tests.window(tests.file("warm.md", Self.document))
    await tests.settle(2)
    warm.window.close()
    await tests.settle(2)
    let before = LinearBlurTests.footprint()
    let count = Int(ProcessInfo.processInfo.environment["WRITEMD_TABS_COUNT"] ?? "") ?? 10
    var made: [DocumentWindowController] = []
    for index in 1...count {
      let controller = kind == "tabs" && !made.isEmpty ? tests.app.newTab(visibly: false) : tests.app.newWindow(visibly: false)
      controller.open(path: tests.file("note \(index).md", Self.document))
      controller.window.contentView?.layoutSubtreeIfNeeded()
      made.append(controller)
    }
    // the spelling checks and the outline's reading done
    await tests.settle(4)
    let after = LinearBlurTests.footprint()
    let groups = Set(made.map { ObjectIdentifier($0.window.tabGroup!) }).count
    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    print("MEMORY \(count) \(kind) (\(groups) tab group\(groups == 1 ? "" : "s")) of a \(Self.document.utf8.count / 1000) KB document: footprint before \(mb(before)), with them \(mb(after)), \(mb(after - before)) for the \(count), \(mb((after - before) / count)) each")
    tests.closeAll([tests.app])
  }
}
