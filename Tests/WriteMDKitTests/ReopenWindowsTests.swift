import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Windows come back: a file window closed by mistake with ⇧⌘T, and the windows open at quit at the next launch, as
/// the Mac's own setting allows. The windows are made as the app makes them and are never put on screen; the app's
/// settings are in a folder of the test's own, and the Mac's setting is the test's answer, never the real one.
@MainActor struct ReopenWindowsTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    app = WriteMDApp(store: store)
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  func file(_ name: String, _ content: String) -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// A window with the file in it, where the person put it.
  func window(_ path: String, at frame: NSRect? = nil) -> DocumentWindowController {
    let window = app.newWindow(visibly: false)
    window.open(path: path)
    if let frame { window.window.setFrame(frame, display: false) }
    return window
  }

  /// A place on the Mac's main screen, `step` windows in from its corner.
  func frame(_ step: CGFloat, width: CGFloat = 640, height: CGFloat = 480) -> NSRect {
    let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    return NSRect(x: screen.minX + 40 + 60 * step, y: screen.minY + 40 + 30 * step, width: width, height: height)
  }

  /// ⌘W, from the File menu, to the window.
  func close(_ window: DocumentWindowController) async {
    _ = NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: window.window, from: nil)
    await settle()
  }

  /// The person clicks the window, which comes to the front.
  func bringToFront(_ window: DocumentWindowController) {
    (window as NSWindowDelegate).windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window.window))
  }

  func type(_ text: String, in window: DocumentWindowController) async {
    let end = (window.textView.string as NSString).length
    window.textView.insertText(text, replacementRange: NSRange(location: end, length: 0))
    await settle()
  }

  /// File > Reopen Closed File, as the menu has it now.
  func reopenItem() throws -> NSMenuItem {
    let menu = try #require(app.makeMenu().items.first { $0.submenu?.title == "File" }?.submenu)
    let item = try #require(menu.items.first { $0.title == "Reopen Closed File" })
    menu.update()
    return item
  }

  /// The app as it starts again, with the same settings, and the Mac's setting as given.
  func relaunch(keepingWindows: Bool = true, opening finderFiles: [String] = []) -> WriteMDApp {
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { keepingWindows }
    if !finderFiles.isEmpty { again.application(NSApp, open: finderFiles.map(URL.init(fileURLWithPath:))) }
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    return again
  }

  /// The first character of the line at the top of the editor, as it is drawn: what is shown is laid out, as drawing
  /// it does, and nothing above it.
  static func topCharacter(_ window: DocumentWindowController) -> Int {
    let text = window.textView
    let layout = text.layoutManager!, container = text.textContainer!
    let shown = text.visibleRect.offsetBy(dx: -text.textContainerOrigin.x, dy: -text.textContainerOrigin.y)
    layout.ensureLayout(forBoundingRect: shown, in: container)
    let y = max(0, shown.minY)
    let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: NSRect(x: 0, y: y + 0.5, width: container.size.width, height: 0.5), in: container)
    guard glyphs.length > 0 else { return -1 }
    var line = NSRange()
    layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line, withoutAdditionalLayout: true)
    return layout.characterIndexForGlyph(at: line.location)
  }
  func topCharacter(_ window: DocumentWindowController) -> Int { Self.topCharacter(window) }

  func scroll(_ window: DocumentWindowController, to y: CGFloat) {
    window.window.contentView?.layoutSubtreeIfNeeded()
    window.textView.layoutManager?.ensureLayout(for: window.textView.textContainer!)
    let clip = window.textView.enclosingScrollView!.contentView
    clip.scroll(to: NSPoint(x: 0, y: y))
    window.textView.enclosingScrollView!.reflectScrolledClipView(clip)
  }

  static let longText = (1...400).map { "Line \($0): a sentence long enough to be a line of its own in the editor." }.joined(separator: "\n\n")

  func closeAll(_ apps: [WriteMDApp]) {
    for app in apps { for controller in app.controllers { controller.window.close() } }
  }

  // MARK: File > Reopen Closed File

  @Test func reopenClosedFileIsShiftCommandTAndGoesBackOneFileAtATime() async throws {
    let item = try reopenItem()
    #expect(item.keyEquivalent == "t")
    #expect(item.keyEquivalentModifierMask == [.command, .shift])
    let a = window(file("a.md", "# A\n")), b = window(file("b.md", "# B\n")), c = window(file("c.md", "# C\n"))
    await close(a)
    await close(c)
    await close(b)
    #expect(app.controllers.isEmpty)

    // the last closed first, then back one at a time
    #expect(app.reopenClosedFile(visibly: false)?.name == "b.md")
    #expect(app.reopenClosedFile(visibly: false)?.name == "c.md")
    #expect(app.reopenClosedFile(visibly: false)?.name == "a.md")
    #expect(app.reopenClosedFile(visibly: false) == nil)
    #expect(app.controllers.map(\.name) == ["b.md", "c.md", "a.md"])
    #expect(app.controllers.allSatisfy { !$0.isDirty })
    closeAll([app])
  }

  @Test func reopenClosedFileIsDisabledWithNothingToReopen() async throws {
    #expect(try reopenItem().isEnabled == false)
    // an untitled window, even one let go with Don't Save, is not a file to reopen
    let untitled = app.newWindow(visibly: false)
    untitled.askToSave = { _, _, answer in answer(.dontSave) }
    await type("never saved", in: untitled)
    await close(untitled)
    #expect(app.controllers.isEmpty)
    #expect(try reopenItem().isEnabled == false)

    let file = window(file("notes.md", "notes\n"))
    await close(file)
    #expect(try reopenItem().isEnabled == true)
    #expect(app.reopenClosedFile(visibly: false)?.name == "notes.md")
    #expect(try reopenItem().isEnabled == false)
    closeAll([app])
  }

  @Test func aClosedFileThatIsGoneIsPassedOver() async throws {
    let kept = window(file("kept.md", "kept\n"))
    let gone = window(file("gone.md", "gone\n"))
    await close(kept)
    await close(gone)
    try FileManager.default.removeItem(atPath: try #require(gone.path))
    #expect(try reopenItem().isEnabled == true)
    #expect(app.reopenClosedFile(visibly: false)?.name == "kept.md")
    #expect(try reopenItem().isEnabled == false)

    // with only gone files left, there is nothing to reopen
    let alsoGone = window(file("also-gone.md", "x\n"))
    await close(alsoGone)
    try FileManager.default.removeItem(atPath: try #require(alsoGone.path))
    #expect(try reopenItem().isEnabled == false)
    closeAll([app])
  }

  @Test func aReopenedFileIsWhereItWasWithItsCaretAndScroll() async throws {
    let place = frame(2, width: 700, height: 520)
    let window = window(file("long.md", Self.longText), at: place)
    window.textView.setSelectedRange(NSRange(location: 1234, length: 5))
    scroll(window, to: 2400)
    let top = topCharacter(window)
    #expect(top > 0)
    await close(window)

    let back = try #require(app.reopenClosedFile(visibly: false))
    #expect(back.window.frame == place)
    #expect(back.textView.selectedRange() == NSRange(location: 1234, length: 5))
    #expect(topCharacter(back) == top)
    closeAll([app])
  }

  @Test func onlyTheLastTwentyClosedFilesAreKept() async throws {
    for index in 1...22 { await close(window(file("f\(index).md", "\(index)\n"))) }
    var reopened: [String] = []
    while let window = app.reopenClosedFile(visibly: false) { reopened.append(window.name) }
    #expect(reopened.count == 20)
    #expect(reopened.first == "f22.md" && reopened.last == "f3.md")
    closeAll([app])
  }

  /// Closing a file closes its window; a new window, then ⇧⌘T, gives the file back in that window, not in a second one.
  @Test func reopenClosedFileOpensInTheEmptyWindowInFront() async throws {
    let path = file("notes.md", "# Notes\n")
    await close(window(path, at: frame(1)))
    #expect(app.controllers.isEmpty)
    let empty = app.newWindow(visibly: false)   // ⌘N
    bringToFront(empty)
    #expect(app.reopenClosedFile(visibly: false) === empty)
    #expect(app.controllers.count == 1)
    #expect(empty.name == "notes.md" && empty.textView.string == "# Notes\n" && !empty.isDirty)
    closeAll([app])
  }

  /// A window in front with text in it, untitled or a file, keeps it: the closed file comes back in a window of its own.
  @Test func reopenClosedFileLeavesAWindowWithTextAlone() async throws {
    let path = file("notes.md", "# Notes\n")
    await close(window(path))
    let draft = app.newWindow(visibly: false)
    bringToFront(draft)
    await type("an untitled text", in: draft)
    let reopened = app.reopenClosedFile(visibly: false)
    #expect(reopened !== draft && reopened?.name == "notes.md")
    #expect(draft.textView.string == "an untitled text" && draft.path == nil)
    #expect(app.controllers.count == 2)
    closeAll([app])
  }

  @Test func reopenClosedFileBringsForwardTheFileWhenAnotherWindowStillShowsIt() async throws {
    let path = file("twice.md", "# Twice\n")
    let first = window(path), second = window(path)
    await close(first)
    #expect(app.reopenClosedFile(visibly: false) === second)
    #expect(app.controllers.count == 1)
    closeAll([app])
  }

  @Test func aFileClosedFromTwoWindowsIsReopenedOnce() async throws {
    let path = file("twice.md", "# Twice\n")
    let first = window(path), second = window(path)
    await close(first)
    await close(second)
    #expect(app.reopenClosedFile(visibly: false)?.name == "twice.md")
    #expect(app.reopenClosedFile(visibly: false) == nil)
    #expect(app.controllers.count == 1)
    closeAll([app])
  }

  @Test func reopenClosedFileDoesNotRestyleTheOtherWindows() async throws {
    let other = window(file("other.md", "# Other\n"))
    await close(window(file("closed.md", "# Closed\n")))
    var changes = 0
    let observer = NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: store, queue: nil) { _ in changes += 1 }
    defer { NotificationCenter.default.removeObserver(observer) }
    #expect(app.reopenClosedFile(visibly: false)?.name == "closed.md")
    #expect(changes == 0)
    #expect(app.controllers.contains { $0 === other })
    closeAll([app])
  }

  @Test func switchingWindowsReadsOnlyTheWindowsThatChanged() async throws {
    let windows = (1...4).map { window(file("w\($0).md", Self.longText), at: frame(CGFloat($0))) }
    for window in windows { bringToFront(window) }
    let before = DocumentWindowController.placesComputed
    bringToFront(windows[0])
    // the window that came to the front, and the one that was in front before it
    #expect(DocumentWindowController.placesComputed - before <= 2)
    closeAll([app])
  }

  // MARK: the next launch

  @Test func theWindowsOpenAtQuitComeBackWhereTheyWereTheFrontOneInFront() async throws {
    let a = window(file("a.md", Self.longText), at: frame(0))
    let b = window(file("b.md", "# B\n\nsecond\n"), at: frame(1, width: 560, height: 420))
    let c = window(file("c.md", "# C\n"), at: frame(2))
    a.textView.setSelectedRange(NSRange(location: 500, length: 0))
    scroll(a, to: 1800)
    let aTop = topCharacter(a)
    // clicked in turn: c, then a, then b, which is in front at quit
    bringToFront(c); bringToFront(a); bringToFront(b)
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)

    let again = relaunch()
    #expect(again.controllers.map(\.name) == ["c.md", "a.md", "b.md"])   // the back first, the front last
    #expect(again.controllers.map(\.window.frame) == [frame(2), frame(0), frame(1, width: 560, height: 420)])
    let aBack = try #require(again.controllers.first { $0.name == "a.md" })
    #expect(aBack.textView.selectedRange() == NSRange(location: 500, length: 0))
    #expect(topCharacter(aBack) == aTop)
    #expect(again.controllers.allSatisfy { !$0.isDirty })
    closeAll([app, again])
  }

  @Test func filesAndUntitledDraftsComeBackTogetherInTheirOrderAfterACrash() async throws {
    let a = window(file("a.md", "# A\n"), at: frame(0))
    let untitled = app.newWindow(visibly: false)
    untitled.window.setFrame(frame(1), display: false)
    await type("an idea, not saved yet", in: untitled)
    _ = app.newWindow(visibly: false)   // empty: nothing to come back with
    let b = window(file("b.md", "# B\n"), at: frame(2))
    bringToFront(a); bringToFront(untitled); bringToFront(b)
    await settle(1.3)   // the untitled text is kept as a draft a moment after the typing stops
    // no quit: the app crashed, or was forced to quit

    let again = relaunch()
    #expect(again.controllers.map(\.name) == ["a.md", "Untitled.md", "b.md"])
    #expect(again.controllers.map(\.window.frame) == [frame(0), frame(1), frame(2)])
    let draft = try #require(again.controllers.first { $0.name == "Untitled.md" })
    #expect(draft.textView.string == "an idea, not saved yet")
    #expect(draft.path == nil)
    closeAll([app, again])
  }

  @Test func aTextSavedInAnswerToTheQuitQuestionComesBackAsItsFile() async throws {
    let a = window(file("a.md", "# A\n"), at: frame(0))
    let untitled = app.newWindow(visibly: false)
    untitled.window.setFrame(frame(1), display: false)
    let dropped = app.newWindow(visibly: false)
    await type("saved at quit", in: untitled)
    await type("let go at quit", in: dropped)
    bringToFront(a); bringToFront(dropped); bringToFront(untitled)
    let saveTo = folder.appendingPathComponent("saved.md")
    var answers: [DocumentWindowController.SaveAnswer] = [.save, .dontSave]
    for window in [untitled, dropped] {
      window.askToSave = { _, _, answer in answer(answers.removeFirst()) }
      window.chooseSaveLocation = { saveTo }
    }
    var replies: [Bool] = []
    app.replyToQuit = { replies.append($0) }
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateLater)
    await settle()
    #expect(replies == [true])

    let again = relaunch()
    #expect(again.controllers.map(\.name) == ["a.md", "saved.md"])
    #expect(again.controllers.map(\.window.frame) == [frame(0), frame(1)])
    #expect(again.controllers.last?.textView.string == "saved at quit")
    closeAll([app, again])
  }

  @Test func aFileThatIsGoneIsLeftOutAtLaunch() async throws {
    let a = window(file("a.md", "# A\n"), at: frame(0))
    let gone = window(file("gone.md", "# gone\n"), at: frame(1))
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    try FileManager.default.removeItem(atPath: try #require(gone.path))
    let again = relaunch()
    #expect(again.controllers.map(\.name) == ["a.md"])
    #expect(a.path == again.controllers.first?.path)
    closeAll([app, again])
  }

  @Test func restoringWindowsDoesNotRestyleThemOrReorderRecentFiles() async throws {
    for name in ["a.md", "b.md", "c.md"] { _ = window(file(name, Self.longText), at: frame(1)) }
    let recent = file("recent.md", "# Recent\n")
    let last = window(recent)
    await close(last)   // the most recent file, not among the windows
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)

    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { true }
    let recentBefore = again.store.recentFiles.map(\.name)
    var changes = 0
    let observer = NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: again.store, queue: nil) { _ in changes += 1 }
    defer { NotificationCenter.default.removeObserver(observer) }
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    #expect(again.controllers.map(\.name) == ["a.md", "b.md", "c.md"])
    #expect(changes <= 1)
    #expect(again.store.recentFiles.map(\.name) == recentBefore)
    #expect(recentBefore.first == "recent.md")
    closeAll([app, again])
  }

  @Test func aWindowLeftAlmostOffTheScreenComesBackOnIt() async throws {
    let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let away = NSRect(x: screen.maxX - 5, y: screen.minY + 100, width: 600, height: 400)
    let window = window(file("away.md", "# Away\n"))
    window.window.setFrame(away, display: false)
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let again = relaunch()
    let back = try #require(again.controllers.first)
    #expect(back.window.frame.size == away.size)
    // its title bar, the strip it is moved by, is on the screen
    let titleBar = NSRect(x: back.window.frame.minX, y: back.window.frame.maxY - 28, width: back.window.frame.width, height: 28)
    #expect(screen.contains(titleBar))
    closeAll([app, again])
  }

  @Test func withTheMacSetToCloseWindowsOnQuitNoFileComesBack() async throws {
    _ = window(file("a.md", "# A\n"), at: frame(0))
    _ = window(file("b.md", "# B\n"), at: frame(1))
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let again = relaunch(keepingWindows: false)
    // one new empty window, as before
    #expect(again.controllers.count == 1)
    #expect(again.controllers.first?.path == nil)
    #expect(again.controllers.first?.textView.string == "")
    closeAll([app, again])
  }

  @Test func withNothingToRestoreThereIsOneEmptyWindow() async throws {
    let again = relaunch()
    #expect(again.controllers.count == 1)
    #expect(again.controllers.first?.path == nil)
    closeAll([again])
  }

  @Test func aFileOpenedFromFinderAtLaunchOpensInFrontOfTheRestoredWindows() async throws {
    _ = window(file("a.md", "# A\n"), at: frame(0))
    let b = window(file("b.md", "# B\n"), at: frame(1))
    bringToFront(b)
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let finder = file("from-finder.md", "# From Finder\n")

    let again = relaunch(opening: [finder])
    #expect(again.controllers.map(\.name) == ["a.md", "b.md", "from-finder.md"])
    #expect(again.controllers.map(\.window.frame).prefix(2) == [frame(0), frame(1)])
    #expect(again.controllers.last?.textView.string == "# From Finder\n")
    closeAll([app, again])
  }

  @Test func aFileFromFinderThatARestoredWindowShowsIsNotOpenedTwice() async throws {
    let a = window(file("a.md", "# A\n"), at: frame(0))
    _ = window(file("b.md", "# B\n"), at: frame(1))
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let again = relaunch(opening: [try #require(a.path)])
    #expect(again.controllers.map(\.name) == ["a.md", "b.md"])
    closeAll([app, again])
  }

  @Test func aFinderFileNamedThroughALinkedFolderIsNotOpenedTwice() async throws {
    let a = window(file("a.md", "# A\n"), at: frame(0))
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    // the same file by its other name: the temporary folder is under /var, a link to /private/var
    let path = try #require(a.path)
    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    let other = resolved != path ? resolved : "/private" + path
    #expect(FileManager.default.fileExists(atPath: other))
    let again = relaunch(opening: [other])
    #expect(again.controllers.map(\.name) == ["a.md"])
    closeAll([app, again])
  }

  @Test func theListOfWindowsIsKeptBesideTheSettingsWithoutChangingThem() async throws {
    try store.mutate(.correctionsEnabled(false))
    _ = window(file("a.md", "# A\n"), at: frame(0))
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
    let windows = try #require(root["openWindows"] as? [[String: Any]])
    #expect(windows.count == 1)
    #expect(windows.first?["path"] as? String == folder.appendingPathComponent("a.md").path)
    // the Electron app's keys are as they were
    #expect((root["settings"] as? [String: Any])?["correctionsEnabled"] as? Bool == false)
    #expect(root["recentFiles"] is [Any])
    closeAll([app])
  }

  // MARK: speed

  /// How long a 5 MB file scrolled near its end takes to come back, with ⇧⌘T and at a launch. Measured only when
  /// WRITEMD_SPEED is set, best in a release build (`swift test -c release -Xswiftc -enable-testing`); printed.
  @Test func aLargeFileScrolledToItsEndComesBackQuickly() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_SPEED"] != nil else { return }
    let paragraph = "The cat sat on the mat while the dog slept by the door, and the rain went on through the night. "
      + "Notes about **the** garden, a [link](https://example.com) and `some code` here.\n\n"
    let text = String(repeating: "## A heading\n\n" + String(repeating: paragraph, count: 6), count: 5_000_000 / (paragraph.utf8.count * 6 + 14))
    let path = file("large.md", text)
    let window = window(path, at: frame(1))
    await settle(1)
    let end = (window.textView.string as NSString).length - 400
    window.textView.setSelectedRange(NSRange(location: end, length: 0))
    window.textView.scrollRangeToVisible(NSRange(location: end, length: 0))
    await settle(0.5)
    let top = topCharacter(window)
    #expect(top > (text as NSString).length / 2)

    /// The file opened again where it was: the opening alone, then the opening with the scroll put back.
    func timed(_ body: () -> DocumentWindowController?) -> (Double, DocumentWindowController?) {
      let start = ProcessInfo.processInfo.systemUptime
      let made = body()
      return ((ProcessInfo.processInfo.systemUptime - start) * 1000, made)
    }
    let (opening, plain) = timed {
      let made = app.newWindow(visibly: false)
      made.open(path: path)
      return made
    }
    plain?.window.close()
    await close(window)
    let (reopening, back) = timed { app.reopenClosedFile(visibly: false) }
    let reopened = try #require(back)
    #expect(abs(topCharacter(reopened) - top) < 1000)
    await settle(0.5)
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { true }
    let (launching, _) = timed { again.openWindowsAtLaunch(arguments: [], visibly: false).first }
    print(String(format: "SPEED 5 MB file: opened %.0f ms; reopened with ⇧⌘T at its end %.0f ms; restored at launch %.0f ms",
                 opening, reopening, launching))
    closeAll([app, again])
  }
}
