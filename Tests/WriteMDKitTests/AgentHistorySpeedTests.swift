import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the history of agent changes costs: a letter typed in the middle of a 5 MB text with no history, and again with
/// 200 entries and the History list shown, each timed with the main queue drained after it; the size of a 200-entry
/// history file, for short edits and for entries cut at their longest; and how long one entry takes to be written to a
/// full history. Measured only when WRITEMD_SPEED is set, and then best in a release build
/// (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed.
@MainActor struct AgentHistorySpeedTests {
  @Test func typingWithTwoHundredEntriesInAFiveMegabyteText() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = try SuggestionsTests()
    let speed = FindSpeedTests()
    let (text, _) = FocusTypewriterSpeedTests.largeText(bytes: 5_000_000)
    let (window, _) = await tests.open(text)
    defer { tests.finish(window) }
    await tests.settle(1)
    let view = window.textView
    print("SPEED text: \(view.string.utf8.count) bytes")

    func timed(_ count: Int) async -> [Double] {
      var times: [Double] = []
      for _ in 0..<count {
        let start = ProcessInfo.processInfo.systemUptime
        view.keyDown(with: tests.key(window, "x", 7))
        times.append((await speed.drained() - start) * 1000)
      }
      return times
    }
    func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    var results: [String: Double] = [:]
    func measure(_ label: String) async {
      let middle = (view.string as NSString).length / 2
      view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "The cat", range: NSRange(location: middle, length: 10_000)).location, length: 0))
      view.scrollRangeToVisible(view.selectedRange())
      _ = await timed(5)
      let typed = await timed(40)
      print(String(format: "SPEED letter, %@: median %.2f ms, slowest %.2f ms", label, median(typed), typed.max() ?? 0))
      results[label] = median(typed)
    }

    await measure("no history, sidebar hidden")
    window.showHistoryView()
    await tests.settle(0.3)
    await measure("no history, History shown")
    // 200 entries, as 200 agent edits of a sentence leave
    for n in 0..<200 {
      var entry = AgentHistoryEntry(kind: .edit, agent: "Claude", oldText: "The cat sat on the mat number \(n).",
                                    newText: "A cat sat on a mat, number \(n).", line: 100 + n)
      // with the text around it, as edit_document keeps it: what Revert looks for
      entry.anchors = [HistoryAnchor(before: "The dog ran. ", after: " The end.")]
      window.recordAgentChange(entry)
    }
    window.showHistoryView()
    for _ in 0..<500 where window.history.entries.count < 200 { await tests.settle(0.01) }
    #expect(window.history.entries.count == 200)
    #expect(window.review.history.views.count == 200)
    await measure("200 entries, History shown")
    #expect(window.history.entries.count == 200)
    #expect(results["200 entries, History shown"]! < results["no history, History shown"]! * 1.5 + 1)
    // the Revert buttons worked out again, once the typing stops: 200 entries against the 5 MB text
    var refresh: [Double] = []
    for _ in 0..<5 {
      let start = ProcessInfo.processInfo.systemUptime
      window.refreshRevertable()
      refresh.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
    print(String(format: "SPEED Revert buttons worked out for 200 entries: median %.1f ms, slowest %.1f ms", median(refresh), refresh.max() ?? 0))
  }

  @Test func theSizeOfAFullHistoryAndTheTimeToWriteAnEntry() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("h-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = AgentHistory(settingsFolder: folder)
    let short = HistoryPlace.file("/tmp/short.md"), long = HistoryPlace.file("/tmp/long.md")
    let page = String(repeating: "A sentence of a long text, written by an agent. ", count: 200)
    // each with the text around it at its longest, as edit_document keeps it
    func anchored(_ entry: AgentHistoryEntry) -> AgentHistoryEntry {
      var entry = entry
      let side = String(repeating: "w", count: HistoryRevert.anchorLength)
      entry.anchors = [HistoryAnchor(before: side, after: side)]
      return entry
    }
    for n in 0..<200 {
      history.record(anchored(AgentHistoryEntry(kind: .edit, agent: "Claude", oldText: "is easy to trust \(n)", newText: "earns trust \(n)", line: n)), at: short)
      history.record(anchored(AgentHistoryEntry(kind: .edit, agent: "Claude", oldText: page + "\(n)", newText: "\(n)" + page, line: n)), at: long)
    }
    history.flush()
    func size(_ place: HistoryPlace) -> Int {
      (try? FileManager.default.attributesOfItem(atPath: history.file(of: place).path)[.size] as? Int) ?? 0
    }
    print("SPEED history file, 200 short edits: \(size(short)) bytes; 200 entries cut at their longest: \(size(long)) bytes")
    #expect(history.entriesNow(at: long).allSatisfy { $0.oldCut && $0.newCut })

    // one more entry into each full history: the time on the history's queue, and the time the main thread is held
    for (label, place) in [("short", short), ("long", long)] {
      var queue: [Double] = [], main: [Double] = []
      for n in 0..<20 {
        let start = ProcessInfo.processInfo.systemUptime
        history.record(anchored(AgentHistoryEntry(kind: .edit, agent: "Claude", oldText: label == "long" ? page : "old \(n)",
                                                  newText: label == "long" ? page : "new \(n)", line: n)), at: place)
        let handed = ProcessInfo.processInfo.systemUptime
        history.flush()
        let written = ProcessInfo.processInfo.systemUptime
        main.append((handed - start) * 1000)
        queue.append((written - start) * 1000)
      }
      let sortedQueue = queue.sorted(), sortedMain = main.sorted()
      print(String(format: "SPEED one entry written to a full %@ history: median %.2f ms (slowest %.2f ms); main thread held %.3f ms",
                   label, sortedQueue[10], sortedQueue.last ?? 0, sortedMain[10]))
    }
  }
}
