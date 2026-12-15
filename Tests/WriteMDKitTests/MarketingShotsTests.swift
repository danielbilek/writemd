import AppKit
import Foundation
import Testing
@testable import VimMode
@testable import WriteMDKit

/// The pictures for the website and the README: whole windows, drawn at more than the screen's own sharpness without
/// being put on screen, each on a plain backdrop. Written only when WRITEMD_MARKETING_DIR is set.
/// What is the app's own is as the app draws it. Three things are added to each window, since a window that is not on
/// screen has none of them: the colours of its three buttons (which are grey in a window that is not in front), its
/// rounded corners and its shadow. The glass behind a see-through window cannot be drawn, so no profile here uses it.
@MainActor struct MarketingShotsTests {
  nonisolated static func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { Self.pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  /// A window as it is, its title area and buttons with it, `scale` pixels to a point, with round corners.
  static func picture(of window: NSWindow, scale: CGFloat) -> NSImage {
    let frame = window.contentView!.superview!
    window.layoutIfNeeded()
    frame.layoutSubtreeIfNeeded()
    let size = frame.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()), pixelsHigh: Int((size.height * scale).rounded()),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    frame.cacheDisplay(in: frame.bounds, to: rep)
    // the three buttons in the colours they have in the window in front
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let colours: [(NSWindow.ButtonType, NSColor, NSColor)] = [
      (.closeButton, NSColor(srgbRed: 1, green: 0.373, blue: 0.341, alpha: 1), NSColor(srgbRed: 0.88, green: 0.27, blue: 0.24, alpha: 1)),
      (.miniaturizeButton, NSColor(srgbRed: 0.996, green: 0.737, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.87, green: 0.62, blue: 0.13, alpha: 1)),
      (.zoomButton, NSColor(srgbRed: 0.157, green: 0.784, blue: 0.251, alpha: 1), NSColor(srgbRed: 0.11, green: 0.67, blue: 0.19, alpha: 1)),
    ]
    for (kind, fill, edge) in colours {
      guard let button = window.standardWindowButton(kind) else { continue }
      let box = button.convert(button.bounds, to: frame)
      let side = min(box.width, box.height, 12.5)
      let disc = NSRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
      fill.setFill(); edge.setStroke()
      let path = NSBezierPath(ovalIn: disc.insetBy(dx: 0.25, dy: 0.25))
      path.fill(); path.lineWidth = 0.5; path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    // the corners the system cuts a window to
    let radius = DocumentWindowController.cornerRadius(of: window)
    let image = NSImage(size: size)
    image.lockFocus()
    NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: radius, yRadius: radius).addClip()
    rep.draw(in: NSRect(origin: .zero, size: size))
    image.unlockFocus()
    image.addRepresentation(rep)   // kept for its pixels' count
    return NSImage(size: size, flipped: false) { rect in
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
      rep.draw(in: rect)
      return true
    }
  }

  /// `windows` side by side in the middle of a backdrop of `pixels`, each with a shadow, written as a PNG.
  static func compose(_ windows: [NSImage], scale: CGFloat, backdrop: String, pixels: NSSize, to url: URL, gap: CGFloat = 36) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = pixels
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    (RGB(hex: backdrop) ?? RGB(240, 240, 240)).color().setFill()
    NSRect(origin: .zero, size: pixels).fill()
    let total = windows.reduce(0) { $0 + $1.size.width * scale } + gap * CGFloat(windows.count - 1)
    var x = ((pixels.width - total) / 2).rounded()
    for window in windows {
      let size = NSSize(width: (window.size.width * scale).rounded(), height: (window.size.height * scale).rounded())
      let rect = NSRect(x: x, y: ((pixels.height - size.height) / 2).rounded(), width: size.width, height: size.height)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
      shadow.shadowBlurRadius = 44
      shadow.shadowOffset = NSSize(width: 0, height: -20)
      shadow.set()
      window.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      x += size.width + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
  }

  /// `windows` side by side with their shadows and nothing behind them, `width` pixels wide in all: the page they are
  /// shown on decides what is behind. Written as a PNG.
  static func export(_ windows: [NSImage], width: CGFloat = 1600, to url: URL, gap: CGFloat = 40) throws {
    let side: CGFloat = 70, top: CGFloat = 46, bottom: CGFloat = 96   // room for the shadow, which falls downwards
    let points = windows.reduce(0) { $0 + $1.size.width }
    let scale = (width - 2 * side - gap * CGFloat(windows.count - 1)) / points
    let tallest = windows.map { $0.size.height * scale }.max() ?? 0
    let pixels = NSSize(width: width, height: (tallest + top + bottom).rounded())
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = pixels
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    var x = side
    for window in windows {
      let size = NSSize(width: (window.size.width * scale).rounded(), height: (window.size.height * scale).rounded())
      let rect = NSRect(x: x.rounded(), y: pixels.height - top - size.height, width: size.width, height: size.height)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 46; shadow.shadowOffset = NSSize(width: 0, height: -22)
      shadow.set()
      window.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      x += size.width + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
  }

  /// The upper `height` points of a window's picture, its foot going out into nothing: for a tall window of which the
  /// top is what there is to see.
  static func upperPart(of window: NSImage, height: CGFloat, fade: CGFloat = 70) -> NSImage {
    let size = NSSize(width: window.size.width, height: min(height, window.size.height))
    return NSImage(size: size, flipped: false) { rect in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      // what is shown: all of it at the top, less and less over the last `fade` points
      let space = CGColorSpaceCreateDeviceGray()
      guard let mask = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let gradient = CGGradient(colorsSpace: space, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 1, alpha: 1)] as CFArray, locations: [0, 1]) else { return false }
      mask.setFillColor(CGColor(gray: 1, alpha: 1))
      mask.fill(CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2))
      mask.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: fade * 2), options: [])
      if let image = mask.makeImage() { context.clip(to: rect, mask: image) }
      window.draw(in: NSRect(x: 0, y: size.height - window.size.height, width: window.size.width, height: window.size.height))
      return true
    }
  }

  // MARK: the looks

  static func ember() -> CustomTheme {
    var t = CustomTheme.dark
    t.textColor = "#f2f2f2"; t.backgroundColor = "#0a0a0a"; t.backgroundOpacity = 1; t.accentColor = "#ff4f00"
    t.headerBackgroundColor = "#0a0a0a"; t.footerBackgroundColor = "#0a0a0a"; t.headerBackgroundOpacity = 1; t.footerBackgroundOpacity = 1
    t.fontFamily = "local:Helvetica Neue"; t.fontSize = 17; t.lineHeight = 1.5; t.linkColor = "#ff7a3d"; t.markColor = "#55534d"
    t.codeBackgroundColor = "#141414"; t.cursorColor = "#ff4f00"; t.titleColor = "#8c8c8c"; t.statusTextColor = "#8c8c8c"
    t.windowBorderVisible = true; t.windowBorderColor = "#2c2c2c"; t.windowBorderWidth = 1
    return t
  }
  static func paper() -> CustomTheme {
    var t = CustomTheme.light
    t.textColor = "#2b2620"; t.backgroundColor = "#f6f1e7"; t.backgroundOpacity = 1; t.accentColor = "#b4432c"
    t.headerBackgroundColor = "#f6f1e7"; t.footerBackgroundColor = "#f6f1e7"; t.headerBackgroundOpacity = 1; t.footerBackgroundOpacity = 1
    t.fontFamily = "book"; t.fontSize = 17; t.lineHeight = 1.7; t.markColor = "#b9ad98"; t.codeBackgroundColor = "#ebe4d5"
    t.titleColor = "#8a7f6d"; t.statusTextColor = "#8a7f6d"; t.windowBorderVisible = true; t.windowBorderColor = "#dccfb8"; t.windowBorderWidth = 1
    return t
  }
  static func wave(picture: String, blur: Double, opacity: Double = 0.5) -> CustomTheme {
    var t = CustomTheme.dark
    t.textColor = "#f4efe6"; t.backgroundColor = "#0b1220"; t.backgroundOpacity = opacity; t.accentColor = "#e6c384"
    t.backgroundMode = .regions; t.headerBackgroundColor = "#0f1a2b"; t.footerBackgroundColor = "#0f1a2b"
    t.headerBackgroundOpacity = 0.92; t.footerBackgroundOpacity = 0.92; t.backdropMode = .clear
    t.backgroundMedia = BackgroundMedia(id: "wave", name: "wave.jpg", path: picture, kind: .image); t.backgroundMediaBlur = blur
    t.fontFamily = "serif"; t.fontSize = 18; t.lineHeight = 1.7; t.markColor = "#8794a8"
    t.windowBorderVisible = true; t.windowBorderColor = "#0f1a2b"; t.windowBorderWidth = 3
    return t
  }
  static func moss() -> CustomTheme {
    var t = CustomTheme.dark
    t.textColor = "#d3e4c5"; t.backgroundColor = "#10150f"; t.backgroundOpacity = 1; t.accentColor = "#8fd16a"
    t.headerBackgroundColor = "#10150f"; t.footerBackgroundColor = "#10150f"; t.headerBackgroundOpacity = 1; t.footerBackgroundOpacity = 1
    t.fontFamily = "mono"; t.fontSize = 15; t.lineHeight = 1.65; t.headingColor = "#f0d98c"; t.markColor = "#4d5c47"
    t.codeBackgroundColor = "#19211a"; t.selectionColor = "#2f4a2a"; t.windowBorderVisible = true; t.windowBorderColor = "#243022"; t.windowBorderWidth = 1
    return t
  }

  static func harbour() -> CustomTheme {
    var t = CustomTheme.light
    t.textColor = "#23262d"; t.backgroundColor = "#fbfaf6"; t.backgroundOpacity = 1; t.accentColor = "#c2572b"
    t.backgroundMode = .regions; t.headerBackgroundColor = "#23304a"; t.footerBackgroundColor = "#23304a"
    t.headerBackgroundOpacity = 1; t.footerBackgroundOpacity = 1
    t.fontFamily = "humanist"; t.fontSize = 17; t.lineHeight = 1.7; t.markColor = "#b3b6bd"
    return t
  }

  // MARK: the texts

  static let marksText = """
    # Reading list

    Books I **actually finished** this year, each with `one line` and a [link](https://example.org/notes) to my notes.

    - [ ] *The Peregrine*, which I keep meaning to start again from the first page, because its second half deserves a slower reader than I was
    - [x] a short one about maps
    """
  static let previewText = """
    # Word counts

    A small script I keep beside my drafts. It answers one question: **how long is this, really?**

    ```swift
    func words(in text: String) -> Int {
      // every run of letters counts once
      text.split { $0.isWhitespace }.count
    }
    ```

    | Draft    | Words | Minutes |
    |----------|-------|---------|
    | Opening  | 420   | 2       |
    | Middle   | 1310  | 7       |

    - [x] count the words
    - [ ] cut a third of them

    > If it reads long, it is long.
    """
  static let vimText = """
    # Draft two

    The first draft was written fast and reads like it. This one is slower.

    ## To change

    - the opening paragraph says too much
    - every "very" in the draft can go
    - the draft ends twice

    Search and replace does the rest.
    """

  static let emberText = """
    # Ship the small thing

    Most of what I build starts as a note to myself. A line in a file, then a second one, then a list that will not stay short.

    This week the note was about **tools that stay out of the way**. An editor should open at once, keep my files where I put them, and look the way I want it to look.

    ## What I keep

    - plain Markdown files, in ordinary folders
    - one window, no account, nothing to sync
    - a look I chose, and can change tomorrow

    > Software you own is software you can still open in ten years.

    More on [the blog](https://danielbilek.me/blog/), when it is ready.
    """
  static let paperText = """
    # Morning pages

    The first page is always the worst one. I write it anyway, because the second page does not exist without it.

    There is a rule I borrowed from a friend: *do not read back until the kettle has boiled*. By then the sentence that embarrassed me has three more behind it, and it no longer matters.

    ## Today

    1. finish the chapter on the lighthouse
    2. cut the paragraph I am fond of
    3. walk before lunch

    What stays on the page is rarely what I meant to write. It is usually **better**.
    """
  static let waveText = """
    # The room around the words

    I used to think the writing environment did not matter. Open a file, type the words, save it. Everything else was decoration.

    Then I noticed how differently I wrote at different times of day.

    In the morning I wanted a bright page, narrow lines, and almost nothing around them. At night I preferred darker colours, softer contrast, and a picture behind the text.

    The document was still plain Markdown:

    - one heading
    - a few paragraphs
    - ordinary local files

    Only the room around it changed.
    """
  static let mossText = """
    # Release checklist

    Run before every release. Nothing here needs a network.

    ## Steps

    - [x] tests pass on a clean checkout
    - [x] version bumped in `VERSION`
    - [ ] draft installed and tried by hand

    ```sh
    make test
    make dev
    ```

    | Step    | Time  | Owner |
    |---------|-------|-------|
    | Build   | 7 min | CI    |
    | Publish | 1 min | me    |

    > A draft nobody tried is not a release.
    """
  static let slipsBefore = """
    # Notes from the workshop

    Yesterday workshop was about how to write a documentation that people actualy read. The speaker said there is not shortcut, you have to know who are you writing for.

    I wanna remember three things:

    - lets start with the example, not the theory
    - a good title is half of work
    - if reader cant find it, it does not exist

    This means having ability to cut. Most of first drafts are twice as long as they should be.
    """
  static let slipsFixes: [(String, String)] = [
    ("Yesterday workshop", "Yesterday's workshop"), ("write a documentation", "write documentation"), ("actualy", "actually"),
    ("there is not shortcut", "there is no shortcut"), ("who are you writing for", "who you are writing for"), ("I wanna remember", "I want to remember"),
    ("lets start", "let's start"), ("half of work", "half of the work"), ("if reader cant find it", "if the reader can't find it"),
    ("having ability to cut", "having the ability to cut"), ("Most of first drafts", "Most first drafts"),
  ]

  @Test func pictures() async throws {
    guard let directory = ProcessInfo.processInfo.environment["WRITEMD_MARKETING_DIR"] else { return }
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    try store.mutate(.correctionsEnabled(false))
    let app = WriteMDApp(store: store)
    let wavePicture = ProcessInfo.processInfo.environment["WRITEMD_MARKETING_WAVE"] ?? ""
    let canvas = NSSize(width: 1600, height: 1000)

    /// One document window with a look and a text; the file's name is what the strip at the top shows.
    func window(_ name: String, _ text: String, _ theme: CustomTheme, mode: ThemeMode, size: NSSize, view: ViewMode = .unified) async throws -> DocumentWindowController {
      try store.mutate(.activeProfileTheme(mode))
      try store.mutate(.activeProfileCustomTheme(theme))
      let controller = app.newWindow(visibly: false)
      let file = folder.appendingPathComponent(name)
      try (text + "\n").write(to: file, atomically: true, encoding: .utf8)
      controller.open(path: file.path)
      controller.show(viewMode: view)
      controller.window.setContentSize(size)
      await settle(1.0)
      return controller
    }
    func shot(_ controllers: [DocumentWindowController], scale: CGFloat, backdrop: String, to name: String) async throws {
      await settle(0.3)
      _ = (scale, backdrop)   // each picture is now the window alone; the page decides its size and what is behind it
      try Self.export(controllers.map { Self.picture(of: $0.window, scale: 2) }, to: out.appendingPathComponent(name))
      controllers.forEach { $0.window.close() }
    }
    let wide = NSSize(width: 980, height: 686), small = NSSize(width: 760, height: 520)

    // the gallery: four looks
    try await shot([try await window("ship.md", Self.emberText, Self.ember(), mode: .dark, size: wide)], scale: 4.0 / 3, backdrop: "#f3d9c9", to: "look-ember.png")
    try await shot([try await window("morning.md", Self.paperText, Self.paper(), mode: .light, size: wide)], scale: 4.0 / 3, backdrop: "#cfd8c8", to: "look-paper.png")
    if !wavePicture.isEmpty {
      try await shot([try await window("room.md", Self.waveText, Self.wave(picture: wavePicture, blur: 10), mode: .dark, size: wide)], scale: 4.0 / 3, backdrop: "#efcfc6", to: "look-wave.png")
    }
    if !wavePicture.isEmpty {
      let hero = try await window("room.md", Self.waveText, Self.wave(picture: wavePicture, blur: 10), mode: .dark, size: NSSize(width: 900, height: 640))
      await settle(0.3)
      try Self.export([Self.picture(of: hero.window, scale: 2)], width: 1900, to: out.appendingPathComponent("hero-window.png"))
      hero.window.close()
    }
    try await shot([try await window("release.md", Self.mossText, Self.moss(), mode: .dark, size: NSSize(width: 1100, height: 700), view: .split)], scale: 1.2, backdrop: "#d9d2ea", to: "look-moss-split.png")

    // a busy picture, sharp and blurred, the same text on both
    if !wavePicture.isEmpty {
      let sharp = try await window("room.md", Self.waveText, Self.wave(picture: wavePicture, blur: 0, opacity: 0.25), mode: .dark, size: NSSize(width: 600, height: 620))
      let sharpImage = Self.picture(of: sharp.window, scale: 2)
      sharp.window.close()
      let soft = try await window("room.md", Self.waveText, Self.wave(picture: wavePicture, blur: 14, opacity: 0.25), mode: .dark, size: NSSize(width: 600, height: 620))
      let softImage = Self.picture(of: soft.window, scale: 2)
      soft.window.close()
      try Self.export([sharpImage, softImage], to: out.appendingPathComponent("blur-before-after.png"))
    }

    // the marks, close up: what is typed stays there, dimmed
    try await shot([try await window("reading.md", Self.marksText, Self.paper(), mode: .light, size: NSSize(width: 640, height: 400))], scale: 2.1, backdrop: "#cfd8c8", to: "marks-close-up.png")
    // the preview alone: a table, code in colours, task boxes, a quote
    try await shot([try await window("counts.md", Self.previewText, Self.ember(), mode: .dark, size: NSSize(width: 760, height: 620), view: .preview)], scale: 1.5, backdrop: "#f3d9c9", to: "preview.png")
    // regions: the strip at the top and the status bar in a colour of their own
    try await shot([try await window("morning.md", Self.paperText, Self.harbour(), mode: .light, size: small)], scale: 1.72, backdrop: "#d7dde8", to: "regions.png")
    // a border that is meant to be seen
    var bordered = Self.ember()
    bordered.windowBorderColor = "#ff4f00"; bordered.windowBorderWidth = 3
    try await shot([try await window("ship.md", Self.emberText, bordered, mode: .dark, size: small)], scale: 1.72, backdrop: "#e9e3d6", to: "border.png")
    // vim in normal mode with its command line open
    let command = try await window("draft.md", Self.vimText, Self.moss(), mode: .dark, size: small)
    command.toggleVim()
    await settle(0.3)
    let colon = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: command.window.windowNumber, context: nil,
                                 characters: ":", charactersIgnoringModifiers: ":", isARepeat: false, keyCode: 41)!
    command.textView.keyDown(with: colon)
    await settle(0.3)
    #expect(command.vimBarForTests.isPromptOpen)
    command.vimBarForTests.field.stringValue = "%s/draft/essay/g"
    try await shot([command], scale: 1.72, backdrop: "#d9d2ea", to: "vim-command.png")
    try store.mutate(.vimMode(false))

    // vim: normal mode, the badge in the status bar
    let vim = try await window("ship.md", Self.emberText, Self.ember(), mode: .dark, size: small)
    vim.toggleVim()
    vim.textView.setSelectedRange((vim.textView.string as NSString).range(of: "tools"))
    try await shot([vim], scale: 1.72, backdrop: "#f3d9c9", to: "vim.png")
    try store.mutate(.vimMode(false))   // toggling it is kept as the setting: off again for the windows after this one

    // a correction: the word marked, and what a click on it shows
    try store.mutate(.correctionsEnabled(true))
    let spelling = try await window("morning.md", Self.paperText.replacingOccurrences(of: "embarrassed", with: "embarassed"), Self.paper(), mode: .light, size: small)
    await settle(1.6)
    if let correction = spelling.textView.corrections.first {
      spelling.textView.layoutManager!.ensureLayout(for: spelling.textView.textContainer!)   // the word's real place, not a guess at it
      let glyphs = spelling.textView.layoutManager!.glyphRange(forCharacterRange: correction.range, actualCharacterRange: nil)
      var box = spelling.textView.layoutManager!.boundingRect(forGlyphRange: glyphs, in: spelling.textView.textContainer!)
      box.origin.x += spelling.textView.textContainerOrigin.x; box.origin.y += spelling.textView.textContainerOrigin.y
      let click = spelling.textView.convert(NSPoint(x: box.minX, y: box.maxY + 4), to: nil)
      spelling.textView.onCorrectionClick?(correction, click)
    }
    try await shot([spelling], scale: 1.72, backdrop: "#cfd8c8", to: "correction.png")
    try store.mutate(.correctionsEnabled(false))

    // an agent at work: the same text before and after it fixed the slips, with "agent" in the status bar while it is connected
    try store.mutate(.agentAccess(true))
    let socket = AgentSocket.path(in: folder)
    app.applyAgentAccess(socketPath: socket)
    let connection = AgentConnection(path: socket)
    #expect(connection.connect())
    let before = try await window("workshop.md", Self.slipsBefore, Self.paper(), mode: .light, size: NSSize(width: 600, height: 560))
    await settle(0.4)
    #expect(before.statusBar.agentConnected)
    let beforeImage = Self.picture(of: before.window, scale: 2)
    var fixed = Self.slipsBefore + "\n"
    for (old, new) in Self.slipsFixes {
      #expect(fixed.components(separatedBy: old).count == 2)
      fixed = fixed.replacingOccurrences(of: old, with: new)
    }
    _ = try AgentTools(app: app).run("write_document", ["document": before.agentID, "text": fixed])   // as the agent's own tool does it
    await settle(0.6)
    #expect(before.textView.string == fixed)
    let afterImage = Self.picture(of: before.window, scale: 2)
    before.window.close()
    try Self.export([beforeImage, afterImage], to: out.appendingPathComponent("agent-before-after.png"))
    // and the look an agent built from a website's colours, with the agent still there
    try await shot([try await window("ship.md", Self.emberText, Self.ember(), mode: .dark, size: wide)], scale: 4.0 / 3, backdrop: "#f3d9c9", to: "agent-built-profile.png")

    // Settings: each tab, on a profile with a picture so that the blur is there to see
    SettingsModel.agentProgramForPictures = "/Applications/Write.md.app/Contents/MacOS/Write.md"
    try store.mutate(.correctionsEnabled(true))
    try store.mutate(.activeProfileTheme(.dark))
    try store.mutate(.activeProfileCustomTheme(wavePicture.isEmpty ? Self.ember() : Self.wave(picture: wavePicture, blur: 10)))
    try store.mutate(.renameProfile(id: store.settings.activeAppearanceProfileId, name: "Great Wave"))
    let settings = app.showSettings(visibly: false)
    for (index, name) in ["general", "appearance", "colours", "typography"].enumerated() {
      settings.selectTab(index)
      await settle(0.7)
      var image = Self.picture(of: settings.window, scale: 2)
      // the two long tabs: their upper part, which is what there is to read
      if name == "appearance" { image = Self.upperPart(of: image, height: 600) }   // down to the picture and its blur
      if name == "colours" { image = Self.upperPart(of: image, height: 690) }      // down to the colours that are automatic
      try Self.export([image], width: 1200, to: out.appendingPathComponent("settings-\(name).png"))
    }
    settings.close()
    try store.mutate(.agentAccess(false))
    app.applyAgentAccess(socketPath: socket)
    SettingsModel.agentProgramForPictures = nil
    NSApp.appearance = nil
  }

  // MARK: the clip

  static let clipText = """
    # Ship the small thing

    Most of what I build starts as a note to myself. A line in a file, then a second one, then a list that will not stay short.

    This week the note was about **tools that stay out of the way**.

    ## What I keep

    - plain Markdown files, in ordinary folders
    - one window, no account, nothing to sync
    - a look I choosed, and can change tomorrow

    More on [the blog](https://danielbilek.me/blog/).
    """

  /// One line of what the agent's side shows, from `at` seconds on; `typed` is how long its letters take to appear.
  struct Line { var at: Double; var kind: Kind; var text: String; var typed: Double = 0.35
    enum Kind { case you, tool, detail, note } }

  /// The frames of a short film of an agent building a look, for ffmpeg to join: each a real picture of the window after
  /// a real call of one of the app's own tools, beside the calls as they are made. Written only when WRITEMD_MARKETING_CLIP
  /// names a folder for the frames. The agent's side is set in type here: what it shows are the tools' names and what was
  /// given to them, and a few words of what an agent says between them.
  @Test func clip() async throws {
    guard let frames = ProcessInfo.processInfo.environment["WRITEMD_MARKETING_CLIP"] else { return }
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: frames)
    try? FileManager.default.removeItem(at: out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = SettingsStore(fileURL: folder.appendingPathComponent("config.json"))
    try store.mutate(.correctionsEnabled(false))
    // the default look, made solid: glass cannot be drawn off screen
    var plain = CustomTheme.dark
    plain.backgroundOpacity = 1; plain.headerBackgroundOpacity = 1; plain.footerBackgroundOpacity = 1
    try store.mutate(.activeProfileTheme(.dark))
    try store.mutate(.activeProfileCustomTheme(plain))
    try store.mutate(.agentAccess(true))
    let app = WriteMDApp(store: store)
    let socket = AgentSocket.path(in: folder)
    app.applyAgentAccess(socketPath: socket)
    let connection = AgentConnection(path: socket)
    #expect(connection.connect())
    let controller = app.newWindow(visibly: false)
    let file = folder.appendingPathComponent("ship.md")
    try (Self.clipText + "\n").write(to: file, atomically: true, encoding: .utf8)
    controller.open(path: file.path)
    controller.window.setContentSize(NSSize(width: 760, height: 560))
    await settle(1.0)
    #expect(controller.statusBar.agentConnected)
    let tools = AgentTools(app: app)

    // the window after each of the agent's calls, each call the app's own tool
    var states: [NSImage] = [Self.picture(of: controller.window, scale: 2)]
    func step(_ tool: String, _ arguments: [String: Any]) async throws {
      _ = try tools.run(tool, arguments)
      await settle(0.7)
      states.append(Self.picture(of: controller.window, scale: 2))
    }
    try await step("create_profile", ["name": "Ember", "appearance": "dark", "settings": ["textColor": "#f2f2f2", "backgroundColor": "#0a0a0a", "backgroundOpacity": 1, "accentColor": "#ff4f00"]])
    try await step("update_profile", ["settings": ["fontFamily": "Helvetica Neue", "fontSize": 17, "lineHeight": 1.5, "linkColor": "#ff7a3d"]])
    try await step("update_profile", ["settings": ["markColor": "#55534d", "titleColor": "#8c8c8c", "statusTextColor": "#8c8c8c", "windowBorderVisible": true, "windowBorderColor": "#2c2c2c", "headingColor": "#ff7a3d"]])
    try await step("edit_document", ["old_text": "choosed", "new_text": "chose"])
    #expect(controller.textView.string.contains("a look I chose,"))
    controller.window.close()

    // when each state comes in, and what the agent's side says when
    let changes: [Double] = [0, 2.7, 6.5, 8.4, 11.9]
    let looks: [Double] = [3.9, 9.6]
    let lines: [Line] = [
      Line(at: 0.3, kind: .you, text: "Build me a Write.md profile from my site's colours. Look at it and improve it.", typed: 1.7),
      Line(at: 2.3, kind: .tool, text: "create_profile"), Line(at: 2.5, kind: .detail, text: "Ember: black, off-white, orange"),
      Line(at: 3.8, kind: .tool, text: "look_at_window"), Line(at: 4.7, kind: .note, text: "Readable. The font is not the site's, and links are faint.", typed: 0.9),
      Line(at: 6.1, kind: .tool, text: "update_profile"), Line(at: 6.3, kind: .detail, text: "fontFamily, fontSize, linkColor"),
      Line(at: 8.0, kind: .tool, text: "update_profile"), Line(at: 8.2, kind: .detail, text: "headings, marks, border"),
      Line(at: 9.5, kind: .tool, text: "look_at_window"), Line(at: 10.3, kind: .note, text: "Matches the site now.", typed: 0.5),
      Line(at: 11.5, kind: .tool, text: "edit_document"), Line(at: 11.7, kind: .detail, text: "\"choosed\" to \"chose\""),
      Line(at: 12.8, kind: .note, text: "Done. One ⌘Z takes the edit back.", typed: 0.7),
    ]
    let backdrop = ProcessInfo.processInfo.environment["WRITEMD_MARKETING_CLIP_BACKDROP"] ?? "#ebe6dd"
    let fps = 30.0, seconds = 15.0, pixels = NSSize(width: 1600, height: 1000)
    let scale: CGFloat = 1.27
    let windowSize = NSSize(width: (states[0].size.width * scale).rounded(), height: (states[0].size.height * scale).rounded())
    let panel = NSRect(x: 64, y: 150, width: 470, height: 700)
    let windowRect = NSRect(x: 1600 - 64 - windowSize.width, y: ((1000 - windowSize.height) / 2).rounded(), width: windowSize.width, height: windowSize.height)
    let mono = NSFont.monospacedSystemFont(ofSize: 21, weight: .medium), small = NSFont.monospacedSystemFont(ofSize: 17, weight: .regular)
    let body = NSFont.systemFont(ofSize: 22, weight: .regular), label = NSFont.systemFont(ofSize: 14, weight: .semibold)
    func colour(_ hex: String, _ alpha: Double = 1) -> NSColor { (RGB(hex: hex) ?? RGB(0, 0, 0)).color(alpha) }

    for frame in 0..<Int(fps * seconds) {
      let t = Double(frame) / fps
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      rep.size = pixels
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      // the tint the website has behind every picture, so that the film is one of them; given as the frame's own
      // numbers, since a browser reads a film's numbers as they are
      let tint = RGB(hex: backdrop) ?? RGB(235, 230, 221)
      NSColor(deviceRed: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255, blue: CGFloat(tint.blue) / 255, alpha: 1).setFill()
      NSRect(origin: .zero, size: pixels).fill()

      // the window: the state of now, the one before it going out under it for a third of a second
      let index = changes.lastIndex { $0 <= t } ?? 0
      let fade = min(1, (t - changes[index]) / 0.35)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.28); shadow.shadowBlurRadius = 44; shadow.shadowOffset = NSSize(width: 0, height: -20)
      shadow.set()
      states[max(0, index - 1)].draw(in: windowRect, from: .zero, operation: .sourceOver, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      if index > 0 { states[index].draw(in: windowRect, from: .zero, operation: .sourceOver, fraction: fade) }
      // a look at the window: a ring around it that comes and goes
      if let looked = looks.last(where: { $0 <= t }), t - looked < 0.7 {
        let strength = sin((t - looked) / 0.7 * .pi)
        colour("#ff4f00", 0.85 * strength).setStroke()
        let ring = NSBezierPath(roundedRect: windowRect.insetBy(dx: -7, dy: -7), xRadius: 16 * scale + 7, yRadius: 16 * scale + 7)
        ring.lineWidth = 4
        ring.stroke()
      }

      // the agent's side
      NSGraphicsContext.saveGraphicsState()
      let panelShadow = NSShadow()
      panelShadow.shadowColor = NSColor.black.withAlphaComponent(0.2); panelShadow.shadowBlurRadius = 30; panelShadow.shadowOffset = NSSize(width: 0, height: -12)
      panelShadow.set()
      colour("#17171b").setFill()
      NSBezierPath(roundedRect: panel, xRadius: 20, yRadius: 20).fill()
      NSGraphicsContext.restoreGraphicsState()
      ("AGENT" as NSString).draw(at: NSPoint(x: panel.minX + 28, y: panel.maxY - 46), withAttributes: [.font: label, .foregroundColor: colour("#8c8c96"), .kern: 1.6])
      var y = panel.maxY - 74
      for line in lines where line.at <= t {
        let progress = min(1, (t - line.at) / max(0.01, line.typed))
        let shown = String(line.text.prefix(Int((Double(line.text.count) * progress).rounded(.up))))
        var attributes: [NSAttributedString.Key: Any] = [:], indent: CGFloat = 0, gapBefore: CGFloat = 0
        switch line.kind {
        case .you: attributes = [.font: body, .foregroundColor: colour("#f2f2f2")]; gapBefore = 0
        case .tool: attributes = [.font: mono, .foregroundColor: colour("#ff7a3d")]; gapBefore = 20
        case .detail: attributes = [.font: small, .foregroundColor: colour("#8c8c96")]; indent = 0; gapBefore = 2
        case .note: attributes = [.font: body, .foregroundColor: colour("#c9c9d1")]; gapBefore = 12
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        attributes[.paragraphStyle] = paragraph
        let width = panel.width - 56 - indent
        // room for the whole line from its first letter, so that what is under it does not move as it is typed
        let whole = NSAttributedString(string: (line.kind == .tool ? "→ " : "") + line.text, attributes: attributes)
        let height = ceil(whole.boundingRect(with: NSSize(width: width, height: 1000), options: [.usesLineFragmentOrigin]).height)
        y -= gapBefore + height
        NSAttributedString(string: (line.kind == .tool ? "→ " : "") + shown, attributes: attributes)
          .draw(with: NSRect(x: panel.minX + 28 + indent, y: y, width: width, height: height), options: [.usesLineFragmentOrigin])
      }
      NSGraphicsContext.restoreGraphicsState()
      try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.95])!.write(to: out.appendingPathComponent(String(format: "f%04d.jpg", frame)))
    }
    try store.mutate(.agentAccess(false))
    app.applyAgentAccess(socketPath: socket)
    NSApp.appearance = nil
  }
}
