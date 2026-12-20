import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The numbers the pull request reports, measured only when WRITEMD_SPEED is set, best in a release build
/// (`swift test -c release -Xswiftc -enable-testing`): Quick Open opening over a document among 10,000 files, a letter
/// typed in its field, and the memory the palette and its list hold. The window is never put on screen. The numbers
/// are printed.
@MainActor struct QuickOpenSpeedTests {
  @Test func openingAndTypingAmongTenThousandFiles() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = QuickOpenTests()
    try tests.store.mutate(.correctionsEnabled(false))
    // 9,999 files in 50 folders and the document among them: 10,000 in all, each a note as long as a name and a line;
    // made before the first count, since making them takes memory of its own
    let many = tests.folder.appendingPathComponent("Many")
    for group in 0..<50 {
      let dir = many.appendingPathComponent("group \(group)")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      for index in 0..<(group == 49 ? 199 : 200) {
        try "Note \(index) in group \(group)\n\nSome words about the day, the tram and the rain.\n".write(to: dir.appendingPathComponent("note \(index).md"), atomically: false, encoding: .utf8)
      }
    }
    // the document in front is in the folder itself, so the reading covers all 50 folders
    let document = tests.file("Many/note 42.md")
    tests.controller.open(path: document)
    await tests.settle(0.5)
    #expect(tests.controller.path == document)
    let speed = FindSpeedTests()
    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

    let before = LinearBlurTests.footprint()
    // opening: the menu item sent, and the palette laid out, its field with the keys; the first time it is made too
    var opens: [Double] = [], listed: [Double] = []
    for round in 0..<5 {
      let item = try tests.quickOpenItem()
      let started = ProcessInfo.processInfo.systemUptime
      #expect(NSApp.sendAction(item.action!, to: item.target, from: item))
      tests.controller.window.contentView?.layoutSubtreeIfNeeded()
      opens.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
      let lines = tests.lineCount ?? 0
      // the folder read again and the new list shown (the last reading's list is there from the start)
      let shown = await tests.wait(60) { tests.app.quickOpen.reads == round + 1 && tests.lineCount == 10_002 }
      #expect(shown, "the list has \(lines) lines in round \(round)")
      listed.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
      if round == 0 {
        let opened = LinearBlurTests.footprint()
        print("MEMORY before Quick Open was ever opened: \(mb(before)); after the first opening, 10,000 files listed: \(mb(opened)) (+\(mb(opened - before)))")
      }
      await tests.escape()
    }
    let closed = LinearBlurTests.footprint()
    print("MEMORY after five openings and closings, the palette closed: \(mb(closed)) (+\(mb(closed - before)))")
    let item = try tests.quickOpenItem()
    #expect(NSApp.sendAction(item.action!, to: item.target, from: item))
    let again = await tests.wait(60) { tests.lineCount == 10_002 }
    #expect(again, "the list has \(tests.lineCount ?? 0) lines")
    let reopened = LinearBlurTests.footprint()
    print("MEMORY opened again with the list shown: \(mb(reopened)) (+\(mb(reopened - before)))")
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    func line(_ label: String, _ values: [Double]) {
      print(String(format: "SPEED %@: median %.1f ms, slowest %.1f ms (%d rounds: %@)", label, median(values), values.max() ?? 0, values.count,
                   values.map { String(format: "%.1f", $0) }.joined(separator: ", ")))
    }
    line("open: palette shown with the last reading (the first round makes it)", Array(opens.dropFirst()))
    print(String(format: "SPEED open, the first time ever: %.1f ms", opens[0]))
    line("open: until the folder's 10,000 files are read and listed", listed)

    // a letter typed in the field: the main queue drained after each, so the filtering and the list's redraw are counted
    guard let field = QuickOpenTests.searchField(in: tests.controller), let editor = field.currentEditor() as? NSTextView else {
      Issue.record("the palette's field has no keys")
      tests.nothingShown()
      return
    }
    editor.selectAll(nil)
    var letters: [Double] = []
    for letter in "note 42" {
      let started = ProcessInfo.processInfo.systemUptime
      editor.insertText(String(letter), replacementRange: editor.selectedRange())
      letters.append((await speed.drained() - started) * 1000)
    }
    // the recent one, note 42.md in each of the 50 folders, and each of group 42's 199 notes by its folder's name
    let typedRight = await tests.wait(30) { tests.app.quickOpen.rows.count == 103 }
    #expect(typedRight, "after the query the list has \(tests.app.quickOpen.rows.count) lines")
    line("letter in the field, 10,000 files (n, o, t, e, space, 4, 2)", letters)
    print("SPEED letters, one by one: " + letters.map { String(format: "%.1f", $0) }.joined(separator: ", ") + " ms")
    let typed = LinearBlurTests.footprint()
    print("MEMORY after typing a query: \(mb(typed)) (+\(mb(typed - before)))")
    // the list made again for what the field holds, without the typing itself: the filtering and the table's lines
    var made: [Double] = []
    for _ in 0..<10 {
      let started = ProcessInfo.processInfo.systemUptime
      tests.app.quickOpen.typed()
      made.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
    }
    line("the list made again for what is typed (\(tests.app.quickOpen.rows.count) lines), typing not counted", made)

    // the filtering alone, without the list's redraw, ten times over
    guard let reading = tests.app.quickOpen.reading else { Issue.record("nothing was read"); tests.nothingShown(); return }
    var filters: [Double] = []
    for query in ["n", "note", "z", "group 3", "note 1"] {
      var times: [Double] = []
      for _ in 0..<20 {
        let started = ProcessInfo.processInfo.systemUptime
        _ = QuickOpenFiles.rows(for: query, of: reading)
        times.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
      }
      filters.append(median(times))
      print(String(format: "SPEED filtering 10,000 files for \"%@\", alone: median %.2f ms", query, median(times)))
    }
    line("filtering alone (the medians of five queries)", filters)
    print("SPEED files read: \(reading.files.count), recent: \(reading.recents.count)")
    tests.nothingShown()
  }
}
