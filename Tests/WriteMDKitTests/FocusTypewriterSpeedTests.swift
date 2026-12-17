import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What Focus Mode and Typewriter Mode cost in a 5 MB text, and in one of 0.5 MB to show that it does not grow with the
/// text: a letter typed as a key (each mode off and on), the letter with the text on screen drawn after it, and the
/// caret moved paragraph by paragraph with ⌥↓ with Focus Mode off and on. Measured only when WRITEMD_SPEED is set, and then best in a release build
/// (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed.
@MainActor struct FocusTypewriterSpeedTests {
  static func largeText(bytes: Int = 5_000_000) -> (text: String, paragraphs: Int) {
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    let blocks = "- An item of a list\n  that wraps on\n- Another item\n\n> A quote of two\n> lines\n\n"
      + "| Name | Size |\n| ---- | ---- |\n| Cat  | 4    |\n\n```swift\nlet x = 1\n```\n\n"
    var sections: [String] = []
    var size = 0, n = 0
    while size < bytes {
      n += 1
      let section = "## Section \(n)\n\n" + String(repeating: paragraph, count: 10) + blocks
      sections.append(section)
      size += section.utf8.count
    }
    return (sections.joined(), n * 16)
  }

  @Test func typingAndMovingStayQuickWithBothModesInALargeText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    // a tenth of the size first: what the modes add per key must be the same in both, not grow with the text
    let small = try await run(bytes: 500_000)
    let large = try await run(bytes: 5_000_000)
    for label in ["focus on", "typewriter on", "both on"] {
      let addedSmall = small[label + " drawn"]! - small["both off drawn"]!, addedLarge = large[label + " drawn"]! - large["both off drawn"]!
      print(String(format: "SPEED %@ adds %.2f ms a key in 0.5 MB, %.2f ms in 5 MB", label, addedSmall, addedLarge))
      #expect(addedLarge < addedSmall + 3)
    }
  }

  func run(bytes: Int) async throws -> [String: Double] {
    let tests = OutlineTests()
    try tests.store.mutate(.correctionsEnabled(false))
    let speed = FindSpeedTests()
    let controller = tests.controller
    controller.window.setContentSize(NSSize(width: 900, height: 700))
    let (text, _) = Self.largeText(bytes: bytes)
    controller.open(path: tests.file("large.md", text))
    await tests.settle(1)
    let view = controller.textView
    let middle = (view.string as NSString).length / 2
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "The cat", range: NSRange(location: middle, length: 10_000)).location, length: 0))
    view.scrollRangeToVisible(view.selectedRange())
    print("SPEED text: \(view.string.utf8.count) bytes")
    defer { controller.window.close() }

    func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
      NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                       windowNumber: controller.window.windowNumber, context: nil, characters: characters,
                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    /// The text on screen drawn, as the window would draw it after the key.
    func draw() {
      let rect = view.visibleRect
      let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
      view.cacheDisplay(in: rect, to: rep)
    }
    func timed(_ count: Int, drawing: Bool = false, _ event: () -> NSEvent) async -> [Double] {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        view.keyDown(with: event())
        if drawing { draw() }
        times.append((await speed.drained() - start) * 1000)
      }
      return times
    }
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    func line(_ label: String, _ values: [Double]) {
      print(String(format: "SPEED %@: median %.2f ms, slowest %.2f ms (%d keys)", label, median(values), values.max() ?? 0, values.count))
    }
    let letter = { key("x", 7) }
    let paragraphDown = { key(String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!), 125, [.option, .numericPad, .function]) }

    var results: [String: Double] = [:]
    func measure(_ label: String) async {
      _ = await timed(5, letter)
      let typed = await timed(30, letter)
      line("letter, \(label)", typed)
      let drawn = await timed(30, drawing: true, letter)
      line("letter and drawing, \(label)", drawn)
      results[label] = median(typed)
      results[label + " drawn"] = median(drawn)
    }

    await measure("both off")
    tests.store.setFocusMode(true)
    await tests.settle(0.2)
    await measure("focus on")
    tests.store.setFocusMode(false)
    tests.store.setTypewriterMode(true)
    await tests.settle(0.2)
    await measure("typewriter on")
    tests.store.setFocusMode(true)
    await tests.settle(0.2)
    await measure("both on")
    tests.store.setFocusMode(false)
    tests.store.setTypewriterMode(false)
    await tests.settle(0.2)

    // paragraph by paragraph, ⌥↓, from the middle on
    _ = await timed(5, paragraphDown)
    let movedOff = await timed(60, drawing: true, paragraphDown)
    line("⌥↓ and drawing, focus off", movedOff)
    tests.store.setFocusMode(true)
    await tests.settle(0.2)
    _ = await timed(5, paragraphDown)
    let movedOn = await timed(60, drawing: true, paragraphDown)
    line("⌥↓ and drawing, focus on", movedOn)
    tests.store.setFocusMode(false)

    // neither mode may cost more than a little over typing without it, nor anything near the text's size
    #expect(results["focus on"]! < results["both off"]! * 1.5 + 1)
    #expect(results["typewriter on"]! < results["both off"]! * 1.5 + 1)
    #expect(results["both on drawn"]! < results["both off drawn"]! * 1.5 + 2)
    #expect(median(movedOn) < median(movedOff) * 1.5 + 1)
    return results
  }
}
