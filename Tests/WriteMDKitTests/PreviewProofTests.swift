import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Pictures that show the preview's fixes, for the pull request: pictures found beside the document by their relative
/// paths, a task box ticked by a click, and the six heading levels in the editor and the preview. Real windows that are
/// never put on screen, drawn as MarketingShotsTests draws them, two pixels to a point. Written only when
/// WRITEMD_PROOF_DIR is set; run on the code before the fixes, the same test draws what it showed.
@MainActor struct PreviewProofTests {
  static let pictures = """
    # Trip notes

    The route, from the folder next to this file:

    ![The route](route.png)

    ![Packing list](./images/packing.png)

    ![Shared logo](../shared/logo.png)

    """

  static let tasks = """
    # Before the trip

    - [ ] Book the train
    - [x] Pack the tent
    - [ ] Charge the camera
      - [ ] Spare battery

    """

  static let headings = """
    # Heading 1
    ## Heading 2
    ### Heading 3
    #### Heading 4
    ##### Heading 5
    ###### Heading 6

    Body text under the six levels, to compare them with.

    """

  @Test func proof() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_PROOF_DIR"] else { return }
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let window = PreviewFixesTests()
    let controller = window.controller
    try window.store.mutate(.activeProfileCustomTheme(.dark))
    try window.store.mutate(.activeProfileTheme(.dark))
    controller.window.setContentSize(NSSize(width: 1100, height: 760))
    controller.toggleSplitView()
    await window.settle(0.4)

    func shot(_ name: String) throws -> NSImage {
      controller.window.contentView?.layoutSubtreeIfNeeded()
      let picture = MarketingShotsTests.picture(of: controller.window, scale: 2)
      try FindProofTests.writePNG(picture, scale: 2, to: out.appendingPathComponent(name))
      return picture
    }

    // pictures beside the file, by three kinds of relative path
    let trip = window.folder.appendingPathComponent("trip")
    try Self.illustration(trip.appendingPathComponent("route.png"), title: "route.png", hue: 0.55)
    try Self.illustration(trip.appendingPathComponent("images/packing.png"), title: "./images/packing.png", hue: 0.08)
    try Self.illustration(window.folder.appendingPathComponent("shared/logo.png"), title: "../shared/logo.png", hue: 0.8)
    controller.open(path: window.file("trip/Trip notes.md", Self.pictures))
    _ = await window.wait(3) { window.pictures.count == 3 }
    await window.settle(0.3)
    _ = try shot("1-relative-pictures.png")

    // a task box ticked by a click in the preview, and unticked by another
    controller.open(path: window.file("trip/Before the trip.md", Self.tasks))
    await window.settle(0.4)
    var frames = [try shot("2-tasks-before-click.png")]
    await window.click(box: 0)
    await window.settle(0.3)
    frames.append(try shot("3-tasks-after-click.png"))
    await window.click(box: 0)
    await window.settle(0.3)
    frames.append(try shot("4-tasks-clicked-again.png"))
    try FindProofTests.writeGIF(frames, scale: 1, delay: 1.5, to: out.appendingPathComponent("task-box.gif"))

    // the six heading levels, dark and light
    controller.open(path: window.file("trip/Headings.md", Self.headings))
    await window.settle(0.4)
    _ = try shot("5-headings-dark.png")
    try window.store.mutate(.activeProfileCustomTheme(.light))
    try window.store.mutate(.activeProfileTheme(.light))
    await window.settle(0.5)
    _ = try shot("6-headings-light.png")
    NSApp.appearance = nil
  }

  /// A picture with colours going across it and its own path written on it, so that each is told apart at a glance.
  static func illustration(_ url: URL, title: String, hue: CGFloat) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 480, height: 150)   // two pixels a point, as a screenshot on a Retina screen
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1),
                        NSColor(hue: hue + 0.12, saturation: 0.75, brightness: 0.55, alpha: 1)])!.draw(in: NSRect(x: 0, y: 0, width: 480, height: 150), angle: 20)
    let words = NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.white,
    ])
    let size = words.size()
    words.draw(at: NSPoint(x: (480 - size.width) / 2, y: (150 - size.height) / 2))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [.compressionFactor: 1])!.write(to: url)
  }
}
