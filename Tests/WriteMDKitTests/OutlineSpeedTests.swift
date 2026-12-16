import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the outline costs in a 5 MB text of about 2,000 headings: a letter typed with the outline hidden and shown,
/// how long reading the headings takes once the typing stops, and the memory it holds. Measured only when WRITEMD_SPEED
/// is set, and then best in a release build (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed.
@MainActor struct OutlineSpeedTests {
  @Test func typingStaysQuickWithTheOutlineShownInALargeText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = OutlineTests()
    let speed = FindSpeedTests()
    let controller = tests.controller
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    var sections: [String] = []
    var size = 0, n = 0
    while size < 5_000_000 {
      n += 1
      let section = "\(String(repeating: "#", count: n % 3 + 1)) Section \(n) with **bold** words\n\n" + String(repeating: paragraph, count: 13)
      sections.append(section)
      size += section.utf8.count
    }
    let text = sections.joined()
    controller.open(path: tests.file("large.md", text))
    await tests.settle(1)
    let view = controller.textView
    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))

    func letters(_ count: Int) async -> [Double] {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        view.insertText("x", replacementRange: view.selectedRange())
        times.append((await speed.drained() - start) * 1000)
      }
      return times
    }
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    func line(_ label: String, _ values: [Double]) {
      print(String(format: "SPEED %@: median %.1f ms, slowest %.1f ms (%d letters)", label, median(values), values.max() ?? 0, values.count))
    }
    func megabytes(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    print("SPEED text: \(view.string.utf8.count) bytes, \(n) headings")

    _ = await letters(5)
    let off = await letters(30)
    line("letter, outline hidden", off)
    await tests.settle(1)
    let before = LinearBlurTests.footprint()

    tests.store.setOutlineShown(true)
    await tests.settle(1)
    #expect(controller.outline.items.count == n)
    let afterShown = LinearBlurTests.footprint()
    _ = await letters(5)
    let on = await letters(30)
    line("letter, outline shown", on)

    // the headings read once the typing stops: as the timer does it
    var reads: [Double] = []
    for _ in 0..<10 {
      let start = ProcessInfo.processInfo.systemUptime
      controller.readOutline()
      reads.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
    print(String(format: "SPEED headings read after the pause: median %.1f ms, slowest %.1f ms", median(reads), reads.max() ?? 0))

    // a letter and the pause after it: the headings are all there again
    await tests.settle(0.5)
    view.insertText("x", replacementRange: view.selectedRange())
    #expect(await tests.wait { controller.outline.items.count == n })

    // the list scrolled from its top to its foot: its rows are made as they are shown and used again
    let table = controller.outline.table
    for row in stride(from: 0, to: table.numberOfRows, by: 20) {
      table.scrollRowToVisible(row)
      controller.window.contentView?.layoutSubtreeIfNeeded()
      table.displayIfNeeded()
    }
    await tests.settle(0.5)
    let afterScrolled = LinearBlurTests.footprint()
    print("SPEED memory: \(megabytes(before)) before, \(megabytes(afterShown)) shown (+\(megabytes(afterShown - before))), "
      + "\(megabytes(afterScrolled)) after scrolling the list through (+\(megabytes(afterScrolled - before)))")
    var rows = 0
    table.enumerateAvailableRowViews { _, _ in rows += 1 }
    print("SPEED rows made: \(rows) of \(table.numberOfRows)")
    #expect(rows < 100)
    #expect(median(on) < median(off) * 1.25 + 2)
    tests.store.setOutlineShown(false)
  }
}
