import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Quit and Keep Windows, as in Apple's apps: holding Option turns Quit into the other way of quitting (⌥⌘Q). With the
/// Mac set to close windows when quitting, it keeps them for the next launch; with the Mac set to keep them, it is Quit
/// and Close All Windows. Once only: the launch after is the Mac's setting again. Unsaved changes are asked about as
/// with Quit. The Mac's setting is the test's answer, the app is asked to quit by the test itself, and no window is put
/// on screen.
@MainActor struct QuitKeepWindowsTests {
  let t = ReopenWindowsTests()

  /// The Write.md menu's items, as the menu has them now.
  func appMenu(_ app: WriteMDApp) throws -> [NSMenuItem] {
    let menu = try #require(app.makeMenu().items.first { $0.submenu?.title == "Write.md" }?.submenu)
    menu.update()
    return menu.items
  }

  /// The item Option shows in place of Quit Write.md.
  func otherQuit(_ app: WriteMDApp) throws -> NSMenuItem {
    let items = try appMenu(app)
    let quit = try #require(items.firstIndex { $0.title == "Quit Write.md" })
    return try #require(items.indices.contains(quit + 1) ? items[quit + 1] : nil, "nothing after Quit Write.md")
  }

  /// Chooses the item as a click on it does, with the app asked to quit as AppKit asks it: the answer it gave.
  func choose(_ item: NSMenuItem, in app: WriteMDApp) async -> NSApplication.TerminateReply? {
    var reply: NSApplication.TerminateReply?
    app.terminate = { _ in reply = (app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) }
    NSApp.sendAction(item.action!, to: item.target, from: item)
    await t.settle()
    return reply
  }

  @Test func holdingOptionTurnsQuitIntoQuitAndKeepWindowsWithOptionCommandQ() throws {
    t.app.keepsWindowsOnQuit = { false }
    let item = try otherQuit(t.app)
    #expect(item.title == "Quit and Keep Windows")
    #expect(item.isAlternate)
    #expect(item.keyEquivalent == "q")
    #expect(item.keyEquivalentModifierMask == [.command, .option])
    // the Mac set to keep the windows: Option closes them, as Apple's apps say it
    t.app.keepsWindowsOnQuit = { true }
    let other = try otherQuit(t.app)
    #expect(t.app.validateMenuItem(other))
    #expect(other.title == "Quit and Close All Windows")
    // no other item of the app's menus has ⌥⌘Q
    let all = t.app.makeMenu().items.flatMap { $0.submenu?.items ?? [] }
    #expect(all.filter { $0.keyEquivalent == "q" && $0.keyEquivalentModifierMask == [.command, .option] }.count == 1)
  }

  @Test func quitAndKeepWindowsBringsTheWindowsBackOnceWhenTheMacClosesThemOnQuit() async throws {
    t.app.keepsWindowsOnQuit = { false }
    _ = t.window(t.file("a.md", "# A\n"), at: t.frame(0))
    _ = t.window(t.file("b.md", "# B\n"), at: t.frame(1))
    #expect(await choose(try otherQuit(t.app), in: t.app) == .terminateNow)
    let again = t.relaunch(keepingWindows: false)
    #expect(again.controllers.map(\.name) == ["a.md", "b.md"])
    #expect(again.controllers.map(\.window.frame) == [t.frame(0), t.frame(1)])
    // a plain Quit after it: the Mac's setting again, and nothing comes back
    #expect((again as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let third = t.relaunch(keepingWindows: false)
    #expect(third.controllers.count == 1 && third.controllers.first?.path == nil)
    t.closeAll([t.app, again, third])
  }

  @Test func quitAndCloseAllWindowsLeavesThemClosedWhenTheMacKeepsThem() async throws {
    t.app.keepsWindowsOnQuit = { true }
    _ = t.window(t.file("a.md", "# A\n"), at: t.frame(0))
    #expect(await choose(try otherQuit(t.app), in: t.app) == .terminateNow)
    let again = t.relaunch(keepingWindows: true)
    #expect(again.controllers.count == 1 && again.controllers.first?.path == nil)
    // a file opened and a plain Quit: it comes back, as the Mac's setting says
    again.controllers.first?.open(path: t.file("b.md", "# B\n"))
    #expect((again as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let third = t.relaunch(keepingWindows: true)
    #expect(third.controllers.map(\.name) == ["b.md"])
    t.closeAll([t.app, again, third])
  }

  @Test func unsavedChangesStillAskAndACancelledQuitLeavesTheNextQuitPlain() async throws {
    t.app.keepsWindowsOnQuit = { false }
    _ = t.window(t.file("a.md", "# A\n"), at: t.frame(0))
    let untitled = t.app.newWindow(visibly: false)
    await t.type("not saved yet", in: untitled)
    var asked = 0
    untitled.askToSave = { _, _, answer in asked += 1; answer(.cancel) }
    var replies: [Bool] = []
    t.app.replyToQuit = { replies.append($0) }
    #expect(await choose(try otherQuit(t.app), in: t.app) == .terminateLater)
    #expect(asked == 1 && replies == [false])
    // a plain Quit now, the text let go: the Mac closes windows on quit, and a.md does not come back
    untitled.askToSave = { _, _, answer in asked += 1; answer(.dontSave) }
    #expect((t.app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateLater)
    await t.settle()
    #expect(asked == 2 && replies == [false, true])
    let again = t.relaunch(keepingWindows: false)
    #expect(!again.controllers.contains { $0.name == "a.md" })
    t.closeAll([t.app, again])
  }

  // MARK: the real quit, in a process of its own

  /// The settings folder of a worktree's dev app, as the app names it from its bundle identifier, in a folder of the
  /// test's own (never the Mac's Application Support).
  static func devSettings(in folder: URL) -> URL {
    folder.appendingPathComponent(SettingsStore.devFolder(bundleIdentifier: "app.writemd.desktop.native-dev.leftover-extras"))
      .appendingPathComponent("config.json")
  }

  /// Run only as the child of the test below: a window on a file, then ⌥⌘Q pressed as the menu bar takes it, and
  /// AppKit's own terminate, which ends this process.
  @Test func childQuitsWithOptionCommandQ() async throws {
    guard let folder = ProcessInfo.processInfo.environment["WRITEMD_QUIT_CHILD"] else { return }
    _ = NSApplication.shared
    let root = URL(fileURLWithPath: folder)
    let app = WriteMDApp(store: SettingsStore(fileURL: Self.devSettings(in: root)))
    app.keepsWindowsOnQuit = { false }   // this Mac's setting: "Close windows when quitting an application" on
    app.newWindow(visibly: false).open(path: root.appendingPathComponent("a.md").path)
    NSApp.delegate = app
    NSApp.mainMenu = app.makeMenu()
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: 0, context: nil,
                               characters: "\u{0153}", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12)!
    _ = NSApp.mainMenu?.performKeyEquivalent(with: key)
    Issue.record("the app did not quit")
  }

  @Test func optionCommandQThroughAppKitsOwnQuitBringsTheWindowsBackAtTheNextLaunch() async throws {
    guard ProcessInfo.processInfo.environment["WRITEMD_QUIT_CHILD"] == nil else { return }
    let root = t.folder
    _ = t.file("a.md", "# A\n")
    // the same test bundle, run again with only the child test, as swift test runs it
    var arguments = Array(CommandLine.arguments.dropFirst())
    let filter = "QuitKeepWindowsTests/childQuitsWithOptionCommandQ"
    if let at = arguments.firstIndex(of: "--filter"), at + 1 < arguments.count { arguments[at + 1] = filter } else { arguments += ["--filter", filter] }
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["WRITEMD_QUIT_CHILD"] = root.path
    child.environment = environment
    child.standardOutput = FileHandle.nullDevice
    child.standardError = FileHandle.nullDevice
    try child.run()
    let deadline = Date(timeIntervalSinceNow: 60)
    while child.isRunning, Date() < deadline { await t.settle(0.1) }
    if child.isRunning { child.terminate(); Issue.record("the child did not end") }
    #expect(child.terminationStatus == 0, "the child ended with \(child.terminationStatus)")
    // the next launch, the Mac still set to close windows: the window comes back, once
    let settings = Self.devSettings(in: root)
    let again = WriteMDApp(store: SettingsStore(fileURL: settings))
    again.keepsWindowsOnQuit = { false }
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    #expect(again.controllers.map(\.name) == ["a.md"])
    #expect(SettingsStore(fileURL: settings).windowsAtNextLaunch == nil)
    #expect(again.controllers.allSatisfy { !$0.window.isVisible })
    t.closeAll([again])
  }
}
