import AppKit
import Foundation
import Testing
import WebKit
@testable import WriteMDKit

/// Pictures of Mermaid diagrams for the pull request: a flowchart and a sequence diagram in a light and a dark profile,
/// a diagram Mermaid cannot read, the exported HTML as WebKit draws it, and the page kept in place while a diagram is
/// typed into. Real windows never put on screen, drawn two pixels to a point. Written only when WRITEMD_PROOF_DIR is set.
@MainActor struct MermaidProofTests {
  static let document = """
    # Release plan

    How a change goes from a branch to the people who use it.

    ```mermaid
    flowchart LR
      A[Branch] --> B{Tests pass?}
      B -->|Yes| C[Review]
      B -->|No| A
      C --> D[Merge]
      D --> E((Release))
    ```

    Who says what, and when:

    ```mermaid
    sequenceDiagram
      participant Dev as Developer
      participant CI
      participant Owner
      Dev->>CI: Push the branch
      CI-->>Dev: Tests passed
      Dev->>Owner: Open the pull request
      Owner-->>Dev: Merge it
    ```

    The rest of the notes go on as before.
    """

  /// The owner's case: a diagram, then a code block that ends the text.
  static let install = """
    # Install

    ```mermaid
    flowchart LR
      A[Download] --> B[Install] --> C[Open]
    ```

    Install it with Homebrew:

    ```bash
    brew install my-software
    ```
    """

  static let broken = """
    # A diagram with a mistake

    ```mermaid
    flowchart LR
      A[Draft] --> B[Edit
      B --> C[Publish]
    ```

    The text after it is shown as ever, and so is the next diagram:

    ```mermaid
    pie title Time spent
      "Writing" : 60
      "Editing" : 40
    ```
    """

  func shot(_ window: PreviewFixesTests, _ markdown: String, name: String, count: Int) async -> NSImage {
    window.controller.open(path: window.file(name, markdown))
    _ = await window.wait(20) { MermaidTests.diagrams(in: window.controller.preview.rendered).count == count }
    await window.settle(0.5)
    window.controller.window.contentView?.layoutSubtreeIfNeeded()
    return MarketingShotsTests.picture(of: window.controller.window, scale: 2)
  }

  func make(dark: Bool) throws -> PreviewFixesTests {
    let window = PreviewFixesTests()
    try window.store.mutate(.activeProfileCustomTheme(dark ? .dark : .light))
    try window.store.mutate(.activeProfileTheme(dark ? .dark : .light))
    window.controller.window.setContentSize(NSSize(width: 1200, height: 900))
    window.controller.toggleSplitView()
    return window
  }

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    let light = try make(dark: false)
    try FindProofTests.writePNG(await shot(light, Self.document, name: "Release plan.md", count: 2), scale: 2, to: out.appendingPathComponent("1-light.png"))
    try FindProofTests.writePNG(await shot(light, Self.install, name: "Install.md", count: 1), scale: 2, to: out.appendingPathComponent("6-light-install.png"))
    let page = out.appendingPathComponent("Release plan.html")
    light.controller.html.chooseLocation = { _, _ in page }
    var exported: Bool?
    light.controller.exportAsHTML { exported = $0 }
    _ = await light.wait(20) { exported != nil }
    #expect(exported == true)
    let web = try await HTMLProofTests.web(url: page, width: 820, height: nil, window: light)
    try FindProofTests.writePNG(web, scale: 2, to: out.appendingPathComponent("4-exported-html.png"))

    // one profile's window at a time: two of different looks restyle each other without end
    light.controller.window.close()
    await light.settle(0.5)
    let dark = try make(dark: true)
    try FindProofTests.writePNG(await shot(dark, Self.document, name: "Release plan.md", count: 2), scale: 2, to: out.appendingPathComponent("2-dark.png"))
    try FindProofTests.writePNG(await shot(dark, Self.install, name: "Install.md", count: 1), scale: 2, to: out.appendingPathComponent("7-dark-install.png"))
    try FindProofTests.writePNG(await shot(dark, Self.broken, name: "Mistake.md", count: 1), scale: 2, to: out.appendingPathComponent("3-error.png"))

    // typing into a diagram: the page keeps the diagram it had until the new one is drawn
    _ = await shot(dark, Self.document, name: "Release plan.md", count: 2)
    let textView = dark.controller.textView
    var frames: [(NSImage, String)] = [(MarketingShotsTests.picture(of: dark.controller.window, scale: 1), "The diagrams as drawn")]
    let place = (textView.string as NSString).range(of: "D --> E((Release))").location + 18
    textView.insertText("\n  E --> F[Tell everyone]", replacementRange: NSRange(location: place, length: 0))
    await dark.settle(0.05)
    frames.append((MarketingShotsTests.picture(of: dark.controller.window, scale: 1), "A line typed: the old diagram stays while it is drawn"))
    let before = MermaidTests.diagrams(in: dark.controller.preview.rendered).first
    _ = await dark.wait(20) { MermaidTests.diagrams(in: dark.controller.preview.rendered).first !== before }
    await dark.settle(0.3)
    frames.append((MarketingShotsTests.picture(of: dark.controller.window, scale: 1), "Drawn again with the new step"))
    try UnsavedTextProofTests.gif(frames, to: out.appendingPathComponent("5-typing.gif"))
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }
}

/// The numbers, printed when WRITEMD_SPEED is set: how long the first diagram takes to show with Mermaid not loaded, and
/// a changed one with it loaded; the app's memory with no diagram and with one, and the memory of the web process that
/// draws them, while it is kept.
@MainActor struct MermaidNumbersTests {
  static func footprint(of pid: pid_t) -> Int {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return result == 0 ? Int(info.ri_phys_footprint) : -1
  }

  @Test func numbers() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    func ms(_ seconds: Double) -> String { String(format: "%.0f ms", seconds * 1000) }
    let engine = MermaidEngine.shared
    let window = PreviewFixesTests()
    window.controller.show(viewMode: .split)
    window.controller.open(path: window.file("plain.md", "# Notes\n\n" + String(repeating: "A paragraph of plain notes.\n\n", count: 50)))
    await window.settle(3)
    let without = LinearBlurTests.footprint()
    #expect(!engine.isLoaded)

    var started = Date()
    window.controller.textView.insertText("\n```mermaid\n\(MermaidTests.flowchart)\n```\n", replacementRange: NSRange(location: 0, length: 0))
    _ = await window.wait(30) { MermaidTests.diagrams(in: window.controller.preview.rendered).count == 1 }
    let first = Date().timeIntervalSince(started)
    await window.settle(3)
    let with = LinearBlurTests.footprint()
    let pid = (engine.webViewForTests?.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
    let web = pid > 0 ? Self.footprint(of: pid) : -1

    let drawn = MermaidTests.diagrams(in: window.controller.preview.rendered).first
    started = Date()
    let place = (window.controller.textView.string as NSString).range(of: "[Ship it]").location
    window.controller.textView.insertText(" now", replacementRange: NSRange(location: place + 8, length: 0))
    _ = await window.wait(30) { MermaidTests.diagrams(in: window.controller.preview.rendered).first !== drawn }
    let again = Date().timeIntervalSince(started)
    // let go: the web view and its process, the diagram kept as a picture
    let idle = engine.idleSeconds
    defer { engine.idleSeconds = idle }
    engine.idleSeconds = 0.5
    _ = await window.wait(10) { !engine.isLoaded }
    await window.settle(3)
    let after = LinearBlurTests.footprint()
    let gone = pid > 0 ? Self.footprint(of: pid) : -1
    print("SPEED Mermaid: first diagram shown \(ms(first)) after it was typed (Mermaid not loaded, \(ms(engine.settleSeconds)) of it the wait for the typing to stop); "
      + "a changed diagram \(ms(again)) (loaded, the same wait); app memory \(mb(without)) with no diagram, \(mb(with)) with one; "
      + "the drawing web process \(mb(web)) while it is kept; after Mermaid was let go the app \(mb(after)), the web process "
      + (gone < 0 ? "ended" : "still \(mb(gone))"))
  }
}
