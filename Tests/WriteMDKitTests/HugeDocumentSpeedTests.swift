import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// How long Export as HTML, Copy as Rich Text, Copy as HTML, Print, Export as PDF and Save As hold the window's main
/// thread with a 5 MB document, and how much memory each takes at its highest. Measured only when WRITEMD_SPEED is set,
/// and then best in a release build (`swift test -c release -Xswiftc -enable-testing`); the numbers are printed. No
/// panel is shown: Print and Export as PDF are measured up to the moment the system's panel would be shown.
@MainActor struct HugeDocumentSpeedTests {
  /// Asks the main queue every 2 ms, on a thread of its own, how long it takes to answer: the longest wait is the
  /// longest time the window could not take a key. The footprint is read at the same time.
  nonisolated final class Watch: @unchecked Sendable {
    private let lock = NSLock()
    private var longest = 0.0, highest = 0, done = false
    var stopped: Bool {
      get { lock.withLock { done } }
      set { lock.withLock { done = newValue } }
    }
    var longestStall: Double { lock.withLock { longest } }
    var peak: Int { lock.withLock { highest } }

    nonisolated func start() {
      Thread.detachNewThread { [self] in
        while !self.stopped {
          let asked = ProcessInfo.processInfo.systemUptime
          let answered = DispatchSemaphore(value: 0)
          DispatchQueue.main.async { answered.signal() }
          // the footprint is read while the main thread is held too, when the work is on it
          while answered.wait(timeout: .now() + 0.05) == .timedOut {
            if self.stopped { return }
            self.note(stall: ProcessInfo.processInfo.systemUptime - asked)
            self.note(footprint: Self.footprint())
          }
          self.note(stall: ProcessInfo.processInfo.systemUptime - asked)
          self.note(footprint: Self.footprint())
          usleep(2_000)
        }
      }
    }
    /// The process's footprint, read here: the tests' own helper is the main thread's.
    nonisolated static func footprint() -> Int {
      var info = task_vm_info_data_t()
      var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
      _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
      return Int(info.phys_footprint)
    }
    private func note(stall: Double) { lock.withLock { longest = max(longest, stall) } }
    private func note(footprint: Int) { lock.withLock { highest = max(highest, footprint) } }
  }

  /// A 5 MB document of headings, paragraphs, lists, tasks and code, with ten pictures from its folder.
  static func text(pictures: [String]) -> String {
    var text = "# A long document\n\n"
    var section = 0
    let paragraph = "This paragraph is here to make the document long, with **bold**, *italic* and `code` in it, and a [link](https://example.com) as well. "
    while text.utf8.count < 5_000_000 {
      section += 1
      text += "## Section \(section)\n\n" + String(repeating: paragraph, count: 4) + "\n\n- one item\n- [x] a task\n\n"
      if section % 7 == 0 { text += "```swift\nlet rows = \(section)\n```\n\n" }
      if section % 400 == 0, section / 400 <= pictures.count { text += "![Photo \(section / 400)](\(pictures[section / 400 - 1]))\n\n" }
    }
    return text
  }

  @Test func eachCommandWithAFiveMegabyteDocument() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let window = PreviewFixesTests()
    let controller = window.controller
    try window.store.mutate(.correctionsEnabled(false))
    var pictures: [String] = []
    for index in 1...10 {
      let url = window.folder.appendingPathComponent("long.assets/photo \(index).png")
      try autoreleasepool { _ = try PreviewFixesTests.png(url, width: 1200, height: 800, color: NSColor(calibratedHue: CGFloat(index) / 10, saturation: 0.6, brightness: 0.8, alpha: 1)) }
      pictures.append("long.assets/photo%20\(index).png")
    }
    let text = Self.text(pictures: pictures)
    controller.open(path: window.file("long.md", text))
    await window.settle(2)
    let board = NSPasteboard(name: NSPasteboard.Name("writemd-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    controller.html.pasteboard = { board }
    print("SPEED text: \(text.utf8.count) bytes")

    func measure(_ label: String, _ start: (@escaping @MainActor (Bool) -> Void) -> Void) async {
      await window.settle(0.5)
      let before = LinearBlurTests.footprint()
      let watch = Watch()
      watch.start()
      let started = ProcessInfo.processInfo.systemUptime
      var result: Bool?
      start { result = $0 }
      _ = await window.wait(300) { result != nil }
      let seconds = ProcessInfo.processInfo.systemUptime - started
      // the main queue's last answer comes in too
      await window.settle(0.1)
      watch.stopped = true
      print(String(format: "SPEED %@: main thread held at most %.0f ms, %.2f s to the end, footprint +%.0f MB at its highest (%@)", label,
                   watch.longestStall * 1000, seconds, Double(watch.peak - before) / 1_048_576, result == true ? "done" : "not done"))
    }

    controller.html.chooseLocation = { _, _ in window.folder.appendingPathComponent("long.html") }
    await measure("Export as HTML") { done in controller.exportAsHTML(done: done) }
    await measure("Copy as Rich Text") { done in controller.copyAsRichText(done: done) }
    await measure("an app asks the rich copy for RTF") { done in
      _ = board.data(forType: .rtf)
      done(true)
    }
    func megabytes(_ type: NSPasteboard.PasteboardType) -> String { String(format: "%.0f MB", Double(board.data(forType: type)?.count ?? 0) / 1_048_576) }
    print("SPEED the rich copy's sizes: RTF \(megabytes(.rtf)), RTFD \(megabytes(.rtfd)), HTML \(megabytes(.html))")
    await measure("Copy as HTML") { done in controller.copyAsHTML(done: done) }
    // up to the moment the system would show its panel: the operation is not run
    let paper = PrintTests.paper()
    await measure("Print, up to its panel") { done in
      controller.printing.run = { _, _, finished in finished(false); done(true) }
      controller.printDocument(printInfo: paper)
    }
    controller.printing.chooseLocation = { _, _ in window.folder.appendingPathComponent("long.pdf") }
    await measure("Export as PDF, up to its progress panel") { done in
      controller.printing.run = { _, _, finished in finished(false); done(true) }
      controller.exportAsPDF(printInfo: paper) { _ in }
    }
    // Save As to another folder: the ten pictures are copied into the new .assets folder
    let other = window.folder.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    controller.chooseSaveLocation = { other.appendingPathComponent("moved.md") }
    await measure("Save As with 10 pictures") { done in Self.saveAs(controller, done) }
  }

  /// Save As, told when it is over: the window counts as saved once its title has the new name and it has no changes.
  static func saveAs(_ controller: DocumentWindowController, _ done: @escaping @MainActor (Bool) -> Void) {
    let saved = controller.saveAs()
    if saved { done(true); return }
    func look() {
      if controller.path?.hasSuffix("moved.md") == true, !controller.isDirty { done(true); return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { look() }
    }
    look()
  }
}
