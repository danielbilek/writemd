import AppKit
import Testing
import VimMode

/// What an app sees: `import VimMode`, never `@testable`.
@MainActor struct PublicAPITests {
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled],
                        backing: .buffered, defer: true)
  let view: VimTextView
  let bar: VimBar

  init() {
    view = VimTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 290))
    bar = VimBar(for: view)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
    content.addSubview(view)
    content.addSubview(bar)
    window.contentView = content
    window.makeFirstResponder(view)
  }

  /// US key codes.
  static let codes: [Character: UInt16] = ["d": 2, "w": 13, "x": 7, "v": 9, "i": 34, "u": 32, "j": 38, "0": 29]

  func type(_ keys: String) {
    for c in keys {
      let code: UInt16 = c == "\u{1B}" ? 53 : PublicAPITests.codes[c] ?? 0
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: String(c),
                                   charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: code)!
      view.keyDown(with: event)
      RunLoop.current.run(until: Date())
    }
  }

  @Test func deletesAWord() {
    view.attachVim()
    view.load("hello world")
    type("dw")
    #expect(view.string == "world")
  }

  @Test func undoesWithU() {
    view.attachVim()
    view.load("hello world")
    type("xu")
    #expect(view.string == "hello world")
  }

  @Test func tellsTheMode() {
    var seen: [VimTextView.Mode] = []
    view.onModeChange = { seen.append($0) }
    view.attachVim()
    view.load("hello")
    type("v")
    #expect(view.mode == .visual)
    type("\u{1B}i")
    #expect(view.isInserting)
    #expect(seen == [.visual, .normal, .insert])
  }

  @Test func runsAnExCommand() {
    view.attachVim()
    view.load("hello world")
    view.ex("s/world/vim/")
    #expect(view.string == "hello vim")
  }

  @Test func typesAsAPlainViewWhenDetached() {
    view.attachVim()
    view.detachVim()
    #expect(!view.hasVim)
    #expect(view.mode == .normal)
  }
}
