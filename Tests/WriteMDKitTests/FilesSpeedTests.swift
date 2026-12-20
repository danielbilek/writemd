import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the Files view costs with a folder of 20,000 files in 1,000 folders, and a 5 MB text: how long the tree takes
/// to show (its first folder listed, then every folder opened), how long one more file takes to appear, the memory it
/// holds, and a letter typed with the view shown and hidden. Measured only when WRITEMD_SPEED is set, and then in a
/// release build (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed. The letter typed with the
/// sidebar hidden is compared with OutlineSpeedTests' on the main branch, which types into the same text.
@MainActor struct FilesSpeedTests {
  /// What the allocator has in use in its default zone, as PrintTests reads it: what was freed is not in it.
  static func inUse() -> Int {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return Int(stats.size_in_use)
  }

  @Test func aFolderOfTwentyThousandFilesShowsQuicklyAndTypingStaysAsQuick() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = FilesViewTests()
    let speed = FindSpeedTests()
    let controller = tests.controller
    let big = tests.documents.appendingPathComponent("Big", isDirectory: true)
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
    let manager = FileManager.default
    try manager.createDirectory(at: big, withIntermediateDirectories: true)
    let made = ProcessInfo.processInfo.systemUptime
    for folder in 0..<1_000 {
      let url = big.appendingPathComponent(String(format: "folder%04d", folder), isDirectory: true)
      try manager.createDirectory(at: url, withIntermediateDirectories: false)
      for file in 0..<20 { manager.createFile(atPath: url.appendingPathComponent("note\(file).md").path, contents: nil) }
    }
    try sections.joined().write(to: big.appendingPathComponent("large.md"), atomically: true, encoding: .utf8)
    let seconds = { (from: Double) in String(format: "%.0f ms", (ProcessInfo.processInfo.systemUptime - from) * 1000) }
    let megabytes = { (bytes: Int) in String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    /// What the process holds: its footprint, and what the allocator has in use (freed memory kept for reuse is in
    /// the first and not in the second).
    func memory(_ label: String) {
      print("SPEED memory, \(label): footprint \(megabytes(LinearBlurTests.footprint())), in use \(megabytes(Self.inUse()))")
    }
    print("SPEED fixture: 20,000 files in 1,000 folders and a 5 MB text, made in \(seconds(made))")

    // an empty window with the sidebar on Files, then File > Open Folder…: the time until the folder's own rows are
    // there (nothing under them read yet)
    tests.store.setSidebarView(.files)
    await tests.settle(0.3)
    memory("before")
    FolderRead.listings = 0
    let shown = ProcessInfo.processInfo.systemUptime
    controller.open(folder: big)
    guard await tests.wait(60, until: { controller.files.tree.rows.count == 1_001 }) else { Issue.record("the folder's rows never came"); return }
    await tests.settle(0.05)
    print("SPEED tree shown (the folder's 1,000 folders and its one file listed, \(FolderRead.listings) listing): \(seconds(shown))")
    memory("tree shown")
    // every folder opened, one at a time as a click opens each
    let opening = ProcessInfo.processInfo.systemUptime
    for node in controller.files.tree.rows where node.isFolder { controller.files.tree.setExpanded(node, true) }
    guard await tests.wait(120, until: { controller.files.tree.rows.count == 21_001 }) else {
      Issue.record("rows \(controller.files.tree.rows.count) after opening every folder"); return
    }
    print("SPEED every folder opened (21,001 rows, \(FolderRead.listings) listings in all): \(seconds(opening))")
    memory("every folder opened")
    // one file more on disk in one of them: its row comes in
    let changing = ProcessInfo.processInfo.systemUptime
    let folder = big.appendingPathComponent("folder0500", isDirectory: true)
    manager.createFile(atPath: folder.appendingPathComponent("new.md").path, contents: nil)
    controller.files.tree.refresh([folder.path], everything: false)
    guard await tests.wait(30, until: { controller.files.tree.rows.count == 21_002 }) else { Issue.record("the new file's row never came"); return }
    print("SPEED one file added with 21,001 rows: its row in after \(seconds(changing))")
    // every folder closed again, and the tree let go: what is held for the rows, and what is given back
    for node in controller.files.tree.rows where node.isFolder && node.expanded { controller.files.tree.setExpanded(node, false) }
    await tests.settle(0.5)
    #expect(controller.files.tree.rows.count == 1_001)
    memory("every folder closed again")
    controller.files.show(folder: nil, reread: true)
    await tests.settle(0.5)
    memory("no folder shown")
    // the folder again, every folder open: what was given back is held again
    controller.open(folder: big)
    guard await tests.wait(60, until: { controller.files.tree.rows.count == 1_001 }) else { Issue.record("the folder's rows never came back"); return }
    for node in controller.files.tree.rows where node.isFolder { controller.files.tree.setExpanded(node, true) }
    guard await tests.wait(120, until: { controller.files.tree.rows.count == 21_002 }) else {
      Issue.record("rows \(controller.files.tree.rows.count) after opening every folder again"); return
    }
    memory("every folder opened again")

    // a letter typed in the middle of the 5 MB text, with the sidebar hidden and with all 21,002 rows shown (the
    // folder opened for the window stays when the document comes)
    controller.open(path: big.appendingPathComponent("large.md").path)
    await tests.settle(1)
    #expect(controller.files.tree.rows.count == 21_002)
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
    tests.store.setOutlineShown(false)
    await tests.settle(1)
    _ = await letters(5)
    let off = await letters(30)
    line("letter, sidebar hidden", off)
    tests.store.setOutlineShown(true)
    await tests.settle(2)
    #expect(controller.files.tree.rows.count == 21_002)
    _ = await letters(5)
    let on = await letters(30)
    line("letter, files shown (21,002 rows)", on)
    // the list made rows only for those on screen
    var rowsMade = 0
    controller.files.table.enumerateAvailableRowViews { _, _ in rowsMade += 1 }
    print("SPEED rows made: \(rowsMade) of \(controller.files.table.numberOfRows)")
    #expect(rowsMade < 200)
    #expect(median(on) < median(off) * 1.25 + 2)
    tests.store.setOutlineShown(false)
  }
}
