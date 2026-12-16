import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures of the Markdown beyond CommonMark, for the pull request: front matter, footnotes with their notes at the
/// end, the five callouts, highlight, `[toc]`, emoji and the safe HTML tags, each in the split view in a dark profile
/// and a light one, and a footnote's reference clicked and its arrow clicked back. Real windows that are never put on
/// screen, drawn as MarketingShotsTests draws them, two pixels to a point. Written only when WRITEMD_PROOF_DIR is set;
/// run on the code before this, the same test draws what it showed.
@MainActor struct MoreMarkdownProofTests {
  static let frontMatter = """
    ---
    title: Trip notes
    date: 2026-12-16
    tags: [travel, packing]
    draft: false
    ---

    # Trip notes

    The plan for the week, with the details above kept out of the words.

    """

  static let footnotes = """
    # Footnotes

    The train leaves at seven.[^train] The hut is two hours from the station[^hut], and the
    last bus back is at six.[^train]

    A reference with no note stays as written.[^missing]

    [^train]: Check the timetable the day before: it changes in winter.
    [^hut]: The *Alpine Club* hut, booked for two nights.

        Bring cash, they take no cards.

    """

  static let callouts = """
    > [!NOTE]
    > Useful information that users should know, even when skimming.

    > [!TIP]
    > Helpful advice for doing things better or more easily.

    > [!IMPORTANT]
    > Key information users need to know to achieve their goal.

    > [!WARNING]
    > Urgent info that needs immediate attention to avoid problems.

    > [!CAUTION]
    > Advises about risks or negative outcomes of certain actions.

    > A plain quote keeps the accent's bar.

    """

  static let highlight = """
    # Highlight

    Two equal signs on each side: ==the words that matter== stand out, and
    ==*emphasis* and **strong** inside== keep their own look.

    A comparison stays as written: a == b. So does code: `==not here==`.

    """

  static let toc = """
    [toc]

    # Packing list

    ## Clothes

    ### For the rain

    ## Food

    # The route

    ## Day one

    Click a heading above to go to it.

    """

  static let emoji = """
    # Emoji

    Packed :white_check_mark: tent :camping: stove :fire: and snacks :apple: :cookie:

    Weather :sunny: then :cloud_with_rain:, and a :+1: from the guide :tada:

    Unknown codes stay as written: :not_an_emoji:. Code too: `:smile:`

    """

  static let html = """
    # HTML

    Save with <kbd>Cmd</kbd>+<kbd>S</kbd>, open the panel with <kbd>Cmd</kbd>+<kbd>Shift</kbd>+<kbd>P</kbd>.

    Water is H<sub>2</sub>O, the area is 4 m<sup>2</sup>, <mark>this is marked</mark>,
    <u>this is underlined</u> and <small>this is small</small>.<br>And this is after a line break.

    Anything else stays text: <span style="color:red">span</span> <script>alert(1)</script>

    <details>
    <summary>What to do if the bus is late</summary>

    Call the hut, the number is on the booking.

    </details>

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let window = PreviewFixesTests()
    let controller = window.controller
    // no spelling marks: the pictures are of the Markdown
    try window.store.mutate(.correctionsEnabled(false))
    controller.window.setContentSize(NSSize(width: 1200, height: 720))
    controller.toggleSplitView()

    func shot(_ name: String) throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }
    func profile(dark: Bool) async throws {
      try window.store.mutate(.activeProfileCustomTheme(dark ? .dark : .light))
      try window.store.mutate(.activeProfileTheme(dark ? .dark : .light))
      await window.settle(0.5)
    }
    func show(_ name: String, _ text: String) async {
      controller.open(path: window.file("\(name).md", text))
      _ = await window.wait(3) { controller.preview.renderedMarkdown == text }
      await window.settle(0.4)
    }

    let pages: [(String, String)] = [
      ("front-matter", Self.frontMatter), ("footnotes", Self.footnotes), ("callouts", Self.callouts),
      ("highlight", Self.highlight), ("toc", Self.toc), ("emoji", Self.emoji), ("html", Self.html),
    ]
    for dark in [true, false] {
      try await profile(dark: dark)
      for (index, (name, text)) in pages.enumerated() {
        await show(name, text)
        _ = try shot("\(index + 1)-\(name)-\(dark ? "dark" : "light").png")
      }
    }

    // a footnote's reference clicked, then its note's arrow: a long page, so that the note is far below
    try await profile(dark: true)
    let filler = (1...24).map { "Day \($0): walk, eat, sleep, and write it all down in the notes." }.joined(separator: "\n\n")
    let long = "# A long trip\n\nThe route was planned with care.[^plan]\n\n\(filler)\n\n[^plan]: Three maps, two of them out of date.\n"
    await show("long", long)
    var frames = [try shot("8-footnote-click-1-before.png")]
    let page = controller.preview.rendered
    let shown = page.string as NSString
    let reference = shown.range(of: "1", options: .literal, range: NSRange(location: shown.range(of: "care.").location, length: 10)).location
    if reference != NSNotFound, let link = page.attribute(.link, at: reference, effectiveRange: nil) {
      controller.preview.textView.clicked(onLink: link, at: reference)
      await window.settle(0.4)
      frames.append(try shot("8-footnote-click-2-note.png"))
      let arrow = (controller.preview.rendered.string as NSString).range(of: "↩").location
      if arrow != NSNotFound, let back = controller.preview.rendered.attribute(.link, at: arrow, effectiveRange: nil) {
        controller.preview.textView.clicked(onLink: back, at: arrow)
        await window.settle(0.4)
        frames.append(try shot("8-footnote-click-3-back.png"))
      }
      try FindProofTests.writeGIF(frames, scale: 1, delay: 1.6, to: out.appendingPathComponent("footnote-click.gif"))
    }
    NSApp.appearance = nil
  }
}
