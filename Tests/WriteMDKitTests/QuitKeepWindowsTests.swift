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
}
