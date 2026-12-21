import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// What the search in the folder costs: the time to its first results and to all of them in a folder of 20,000 files
/// in 1,000 folders and in one 5 MB file, and the memory it holds. Measured only when WRITEMD_SPEED is set, and then in
/// a release build (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed. The typing in a 5 MB
/// text is FolderSearchTypingSpeedTests', which runs on the main branch too.
@MainActor struct FolderSearchSpeedTests {
  /// The 5 MB text of FilesSpeedTests and OutlineSpeedTests: sections of paragraphs, with a tram in each section.
  static func largeText() -> String {
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    var sections: [String] = []
    var size = 0, n = 0
    while size < 5_000_000 {
      n += 1
      let section = "\(String(repeating: "#", count: n % 3 + 1)) Section \(n) with **bold** words and a tram\n\n" + String(repeating: paragraph, count: 13)
      sections.append(section)
      size += section.utf8.count
    }
    return sections.joined()
  }

  @Test func aFolderOfTwentyThousandFilesAndOneOfFiveMegabytes() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let tests = FolderSearchTests()
    let speed = FindSpeedTests()
    let controller = tests.controller
    let manager = FileManager.default
    let big = tests.documents.appendingPathComponent("Big", isDirectory: true)
    try manager.createDirectory(at: big, withIntermediateDirectories: true)
    let plain = Data("# Note\n\nSome words about the day, the weather and the walk home.\n".utf8)
    let tram = Data("# Note\n\nSome words about the day, and the tram home.\n".utf8)
    for folder in 0..<1_000 {
      let url = big.appendingPathComponent(String(format: "folder%04d", folder), isDirectory: true)
      try manager.createDirectory(at: url, withIntermediateDirectories: false)
      for file in 0..<20 { manager.createFile(atPath: url.appendingPathComponent("note\(file).md").path, contents: file == 7 ? tram : plain) }
    }
    let seconds = { (from: Double, to: Double?) in to.map { String(format: "%.0f ms", ($0 - from) * 1000) } ?? "never" }
    let megabytes = { (bytes: Int) in String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    func memory(_ label: String) {
      print("SPEED memory, \(label): footprint \(megabytes(LinearBlurTests.footprint())), in use \(megabytes(FilesSpeedTests.inUse()))")
    }
    controller.open(path: tests.make("Big/start.md", "# Start\n"))
    _ = await tests.pressShiftCommandF()
    await tests.settle(0.5)
    memory("before, Search shown and empty")

    // a search of every file: 1,000 of them have a tram, one line each
    func search(_ query: String, _ label: String, expect: String) async {
      let search = controller.search
      let before = search.timing.started
      try? await tests.type(query)
      // how long the main thread is held at most while the search runs: a key typed waits that long at worst
      var longest = 0.0
      let deadline = ProcessInfo.processInfo.systemUptime + 120
      while !(search.timing.started != before && search.timing.done != nil && search.query == query) {
        guard ProcessInfo.processInfo.systemUptime < deadline else { Issue.record("\(label) never ended"); return }
        let asked = ProcessInfo.processInfo.systemUptime
        longest = max(longest, await speed.drained() - asked)
        try? await Task.sleep(nanoseconds: 5_000_000)
      }
      print(String(format: "SPEED %@: the main thread held at most %.1f ms while it ran", label, longest * 1000))
      print("SPEED \(label): first results \(seconds(search.timing.started, search.timing.first)), all \(seconds(search.timing.started, search.timing.done)), \(tests.summary ?? "")")
      #expect(tests.summary == expect)
    }
    await search("tram", "20,000 files, first search (folder listed)", expect: "\(1_000.formatted()) results in \(1_000.formatted()) files")
    memory("after the first search")
    try await tests.type("")
    await tests.settle(0.3)
    await search("tram", "20,000 files, again (list kept)", expect: "\(1_000.formatted()) results in \(1_000.formatted()) files")
    memory("after the second search")
    await search("weather", "20,000 files, 19,000 matches (stopped at the cap)", expect: "\(5_000.formatted()) results in \(5_000.formatted()) files\nSearch stopped at \(5_000.formatted()) results")
    memory("after a search that stopped at the cap")

    // one 5 MB file alone in its folder, not open, then open in the window
    let one = tests.documents.appendingPathComponent("One", isDirectory: true)
    try manager.createDirectory(at: one, withIntermediateDirectories: true)
    try Self.largeText().write(to: one.appendingPathComponent("large.md"), atomically: true, encoding: .utf8)
    controller.open(path: tests.make("One/start.md", "# Start\n"))
    try await tests.type("")
    await tests.settle(0.3)
    await search("tram", "one 5 MB file on disk", expect: "200 results in 1 file")
    memory("after the 5 MB file on disk")
    controller.open(path: one.appendingPathComponent("large.md").path)
    await tests.settle(1)
    memory("the 5 MB file open in the window")
    try await tests.type("")
    await tests.settle(0.3)
    await search("tram", "one 5 MB file open in the window", expect: "200 results in 1 file")
    memory("after the 5 MB file")
  }
}
