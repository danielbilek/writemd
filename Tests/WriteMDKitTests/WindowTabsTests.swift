import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// Window tabs, the Mac way: each tab is a document window, one document to a window, and the Mac's setting "Prefer
/// tabs when opening documents" says when an opened document is a tab. The windows are made as the app makes them and
/// are never put on screen; the Mac's setting is the test's answer, never the real one, and the app's settings are in a
/// folder of the test's own.
@MainActor struct WindowTabsTests {
  let folder: URL
  let store: SettingsStore
  let app: WriteMDApp

  init() {
    _ = NSApplication.shared
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: folder.appendingPathComponent("settings/config.json"))
    app = WriteMDApp(store: store)
    app.tabbingPreference = { .manual }
  }

  nonisolated func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  func settle(_ seconds: Double = 0.1) async {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { pump(); try? await Task.sleep(nanoseconds: 5_000_000) }
  }

  func file(_ name: String, _ content: String = "# A note\n\nSome words.\n") -> String {
    let url = folder.appendingPathComponent(name)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  /// A window with the file in it.
  func window(_ path: String) -> DocumentWindowController {
    let window = app.newWindow(visibly: false)
    window.open(path: path)
    return window
  }

  /// The window comes to the front, as when the person clicks it. Its tab is not chosen in its group: AppKit would put
  /// that window on screen.
  func bringToFront(_ window: DocumentWindowController) {
    (window as NSWindowDelegate).windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window.window))
  }

  /// The windows of `controller`'s tab group, as controllers, in the order of their tabs.
  func tabs(of controller: DocumentWindowController) -> [DocumentWindowController] {
    (controller.window.tabGroup?.windows ?? [controller.window]).compactMap { window in app.controllers.first { $0.window === window } }
  }

  func names(_ controllers: [DocumentWindowController]) -> [String] { controllers.map(\.name) }

  /// The windows made into one tab group, in their order, the one at `selected` the tab selected: the group is built
  /// around it, as the app builds the groups it restores, so that no window is put on screen.
  func group(_ controllers: [DocumentWindowController], selected: Int) {
    let base = controllers[selected].window
    for (position, controller) in controllers.enumerated() where position != selected {
      base.tabGroup?.insertWindow(controller.window, at: position)
    }
  }

  /// None of the app's windows was put on screen.
  func nothingShown(_ apps: [WriteMDApp]? = nil) {
    for app in apps ?? [self.app] {
      #expect(app.controllers.allSatisfy { !$0.window.isVisible }, "a window was put on screen")
    }
  }

  func menu(_ title: String) throws -> NSMenu {
    try #require(app.makeMenu().items.first { $0.submenu?.title == title }?.submenu)
  }

  func closeAll(_ apps: [WriteMDApp]) {
    nothingShown(apps)
    for app in apps { app.controllers.forEach { $0.window.close() } }
  }

  // MARK: tabbing on

  @Test func documentWindowsCanBeTabsOfEachOtherAsTheMacsSettingSaysButSettingsCannot() {
    let one = app.newWindow(visibly: false), two = app.newWindow(visibly: false)
    #expect(one.window.tabbingMode == .automatic)
    #expect(one.window.tabbingIdentifier == two.window.tabbingIdentifier)
    #expect(!one.window.tabbingIdentifier.isEmpty)
    let settings = app.showSettings(visibly: false)
    #expect(settings.window.tabbingMode == .disallowed)
    #expect(settings.window.tabbingIdentifier != one.window.tabbingIdentifier)
    closeAll([app])
    settings.window.close()
  }

  @Test func newTabIsCommandTAndOpensAnUntitledTabOfTheWindowInFrontWhateverTheSetting() throws {
    let item = try #require(try menu("File").items.first { $0.title == "New Tab" })
    #expect(item.keyEquivalent == "t")
    #expect(item.keyEquivalentModifierMask == [.command])
    let notes = window(file("notes.md"))
    let tab = app.newTab(visibly: false)
    #expect(tab.isEmptyUntitled)
    #expect(tabs(of: notes).map { $0 === notes || $0 === tab } == [true, true])
    #expect(tabs(of: notes).last === tab)
    #expect(app.controllers.count == 2)
    closeAll([app])
  }

  @Test func newTabGoesRightAfterTheTabInFront() {
    let one = window(file("one.md")), two = app.newTab(visibly: false)
    two.open(path: file("two.md"))
    bringToFront(one)
    let three = app.newTab(visibly: false)
    #expect(tabs(of: one).map { $0 === one ? "one" : $0 === two ? "two" : $0 === three ? "new" : "?" } == ["one", "new", "two"])
    closeAll([app])
  }

  @Test func newTabWithNoWindowOpenIsAWindowOfItsOwn() {
    let tab = app.newTab(visibly: false)
    #expect(app.controllers.count == 1)
    #expect(tabs(of: tab).count == 1)
    #expect(tab.isShownTab)
    closeAll([app])
  }

  // MARK: the Mac's setting

  @Test func withTabsPreferredAlwaysOpenedFilesAreTabsOfTheWindowInFront() async throws {
    app.tabbingPreference = { .always }
    let notes = window(file("notes.md"))
    // ⌘O and Open Recent open through the same door, from the window in front
    let opened = try #require(app.open(path: file("opened.md"), from: app.frontController, visibly: false))
    #expect(opened !== notes)
    #expect(tabs(of: notes).count == 2)
    #expect(tabs(of: notes).contains { $0 === opened })
    // dropped on the window
    let front = try #require(app.frontController)
    app.openDropped([file("dropped.md")], on: front)
    #expect(names(tabs(of: notes)).sorted() == ["dropped.md", "notes.md", "opened.md"])
    #expect(app.controllers.allSatisfy { $0.window.tabGroup === notes.window.tabGroup })
    // from Finder as the app starts, its windows put back: a tab of the one in front
    app.recordWindows()
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { true }
    again.tabbingPreference = { .always }
    again.application(NSApp, open: [URL(fileURLWithPath: file("finder.md"))])
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    let finder = try #require(again.controllers.first { $0.name == "finder.md" })
    #expect(tabs(of: finder, in: again).count == 4)
    closeAll([app, again])
  }

  @Test func withTabsPreferredAlwaysCommandNMakesATabToo() {
    app.tabbingPreference = { .always }
    let notes = window(file("notes.md"))
    bringToFront(notes)
    let made = app.newWindowOrTab(visibly: false)
    #expect(tabs(of: notes).contains { $0 === made })
    app.tabbingPreference = { .manual }
    let apart = app.newWindowOrTab(visibly: false)
    #expect(tabs(of: apart).count == 1)
    closeAll([app])
  }

  @Test func anEmptyUntitledTabInFrontTakesTheFile() throws {
    app.tabbingPreference = { .always }
    let notes = window(file("notes.md"))
    let empty = app.newTab(visibly: false)
    bringToFront(empty)
    let opened = try #require(app.open(path: file("opened.md"), from: app.frontController, visibly: false))
    #expect(opened === empty)
    #expect(empty.name == "opened.md")
    #expect(tabs(of: notes).count == 2)
    closeAll([app])
  }

  @Test func withTabsNeverOrOnlyInFullScreenOpenedFilesAreWindowsOfTheirOwn() throws {
    for preference in [NSWindow.UserTabbingPreference.manual, .inFullScreen] {
      app.tabbingPreference = { preference }
      let notes = window(file("notes-\(preference.rawValue).md"))
      let opened = try #require(app.open(path: file("opened-\(preference.rawValue).md"), from: notes, visibly: false))
      #expect(opened !== notes)
      #expect(tabs(of: notes).count == 1)
      #expect(tabs(of: opened).count == 1)
      #expect(!app.opensAsTab(of: notes))
      closeAll([app])
    }
    // with no window there is nothing to be a tab of
    app.tabbingPreference = { .always }
    #expect(!app.opensAsTab(of: nil))
  }

  // MARK: closing and quitting

  /// The person's answers to the question about unsaved text, in turn, and the texts asked about.
  final class Person {
    var asked: [String] = []
    var answers: [DocumentWindowController.SaveAnswer] = []
    var quitReplies: [Bool] = []
  }

  func listen(_ window: DocumentWindowController, as person: Person) {
    window.askToSave = { controller, _, answer in
      person.asked.append(controller.textView.string)
      answer(person.answers.isEmpty ? .cancel : person.answers.removeFirst())
    }
    app.replyToQuit = { person.quitReplies.append($0) }
  }

  @Test func commandWClosesTheTabInFrontAndAsksAboutItsTextAlone() async throws {
    let person = Person()
    let first = app.newWindow(visibly: false), second = app.newTab(visibly: false)
    [first, second].forEach { listen($0, as: person) }
    first.textView.insertText("First tab's words.", replacementRange: NSRange(location: 0, length: 0))
    second.textView.insertText("Second tab's words.", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    person.answers = [.cancel]
    _ = NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: second.window, from: nil)
    await settle()
    #expect(person.asked == ["Second tab's words."])
    #expect(app.controllers.count == 2)
    person.answers = [.dontSave]
    _ = NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: second.window, from: nil)
    await settle()
    #expect(person.asked == ["Second tab's words.", "Second tab's words."])
    #expect(app.controllers.count == 1)
    #expect(app.controllers.first === first)
    #expect(first.textView.string == "First tab's words.")
    closeAll([app])
  }

  @Test func quittingAsksAboutEachTabInTurn() async throws {
    let person = Person()
    let first = app.newWindow(visibly: false), second = app.newTab(visibly: false), third = app.newTab(visibly: false)
    for (index, tab) in [first, second, third].enumerated() {
      listen(tab, as: person)
      tab.textView.insertText("Tab \(index + 1).", replacementRange: NSRange(location: 0, length: 0))
    }
    await settle()
    person.answers = [.dontSave, .cancel]
    let reply = (app as NSApplicationDelegate).applicationShouldTerminate?(NSApp)
    #expect(reply == .terminateLater)
    await settle()
    #expect(person.asked.count == 2)
    #expect(person.quitReplies == [false])
    #expect(app.controllers.count == 2)
    // asked again, the two left are asked about, each in turn
    person.answers = [.dontSave, .dontSave]
    _ = (app as NSApplicationDelegate).applicationShouldTerminate?(NSApp)
    await settle()
    #expect(person.asked.count == 4)
    #expect(person.quitReplies == [false, true])
    #expect(app.controllers.isEmpty)
  }

  // MARK: ⇧⌘T

  @Test func aClosedTabIsReopenedIntoItsTabGroupAtItsPlace() async throws {
    let one = window(file("one.md")), two = app.newTab(visibly: false), three = app.newTab(visibly: false)
    two.open(path: file("two.md"))
    three.open(path: file("three.md"))
    let other = window(file("other.md"))   // a window of its own, in front
    bringToFront(other)
    #expect(names(tabs(of: one)) == ["one.md", "two.md", "three.md"])
    two.window.close()
    await settle()
    #expect(names(tabs(of: one)) == ["one.md", "three.md"])
    let reopened = try #require(app.reopenClosedFile(visibly: false))
    #expect(reopened.name == "two.md")
    #expect(names(tabs(of: one)) == ["one.md", "two.md", "three.md"])
    #expect(tabs(of: other).count == 1)
    #expect(reopened.window.frame.size == one.window.frame.size)
    closeAll([app])
  }

  @Test func aClosedTabWhoseGroupIsGoneIsReopenedAsAWindow() async throws {
    let one = window(file("one.md")), two = app.newTab(visibly: false)
    two.open(path: file("two.md"))
    let other = window(file("other.md"))
    two.window.close()
    one.window.close()
    await settle()
    let reopened = try #require(app.reopenClosedFile(visibly: false))   // one.md, closed last, was alone by then
    #expect(reopened.name == "one.md")
    let again = try #require(app.reopenClosedFile(visibly: false))
    #expect(again.name == "two.md")
    #expect(app.controllers.allSatisfy { tabs(of: $0).count == 1 })
    _ = other
    closeAll([app])
  }

  // MARK: restored at launch

  /// The app as it starts again, with the same settings, keeping windows.
  func relaunch(preference: NSWindow.UserTabbingPreference = .manual) -> WriteMDApp {
    let again = WriteMDApp(store: SettingsStore(fileURL: store.fileURL))
    again.keepsWindowsOnQuit = { true }
    again.tabbingPreference = { preference }
    again.openWindowsAtLaunch(arguments: [], visibly: false)
    return again
  }

  func tabs(of controller: DocumentWindowController, in app: WriteMDApp) -> [DocumentWindowController] {
    (controller.window.tabGroup?.windows ?? [controller.window]).compactMap { window in app.controllers.first { $0.window === window } }
  }

  @Test func tabsComeBackAtLaunchAsTabsTogetherInOrderWithTheSelectedTabSelected() async throws {
    let alone = window(file("alone.md"))
    let a = window(file("a.md")), b = window(file("b.md")), c = window(file("c.md")), draft = app.newWindow(visibly: false)
    draft.textView.insertText("An untitled tab.", replacementRange: NSRange(location: 0, length: 0))
    await settle(1.2)   // its draft is written
    group([a, b, c, draft], selected: 1)
    let second = window(file("second-1.md")), secondTab = window(file("second-2.md"))
    group([second, secondTab], selected: 1)
    bringToFront(alone); bringToFront(c); bringToFront(b); bringToFront(secondTab)
    app.recordWindows()
    #expect(names(tabs(of: a)) == ["a.md", "b.md", "c.md", "Untitled.md"])

    let again = relaunch()
    #expect(again.controllers.count == 7)
    let restoredA = try #require(again.controllers.first { $0.name == "a.md" })
    let group = tabs(of: restoredA, in: again)
    #expect(names(group) == ["a.md", "b.md", "c.md", "Untitled.md"])
    #expect(group.last?.textView.string == "An untitled tab.")
    #expect(restoredA.window.tabGroup?.selectedWindow === group[1].window)
    #expect(group.filter(\.isShownTab).map(\.name) == ["b.md"])
    let restoredSecond = try #require(again.controllers.first { $0.name == "second-1.md" })
    #expect(names(tabs(of: restoredSecond, in: again)) == ["second-1.md", "second-2.md"])
    #expect(restoredSecond.window.tabGroup?.selectedWindow === tabs(of: restoredSecond, in: again)[1].window)
    let restoredAlone = try #require(again.controllers.first { $0.name == "alone.md" })
    #expect(tabs(of: restoredAlone, in: again).count == 1)
    // the window in front is in front again
    #expect(again.frontController?.name == "second-2.md")
    _ = (alone, second)
    closeAll([app, again])
  }

  @Test func withTabsPreferredAlwaysWindowsThatWereApartComeBackApart() async throws {
    app.tabbingPreference = { .always }
    _ = window(file("one.md"))
    _ = app.newWindow(visibly: false, tabOf: nil).open(path: file("two.md"))
    app.recordWindows()
    let again = relaunch(preference: .always)
    #expect(again.controllers.count == 2)
    #expect(again.controllers.allSatisfy { tabs(of: $0, in: again).count == 1 })
    closeAll([app, again])
  }

  @Test func aListKeptBeforeThereWereTabsComesBackAsWindowsOfTheirOwn() throws {
    let one = file("one.md"), two = file("two.md")
    // as an earlier version wrote it: no tab keys
    let config = store.fileURL
    try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
    let places: [[String: Any]] = [one, two].enumerated().map { index, path in
      ["path": path, "x": 100 + 40 * index, "y": 100, "width": 700, "height": 500, "selectionStart": 0, "selectionLength": 0, "top": 0]
    }
    let data = try JSONSerialization.data(withJSONObject: ["openWindows": places])
    try data.write(to: config)
    let again = relaunch()
    #expect(again.controllers.map(\.name) == ["one.md", "two.md"])
    #expect(again.controllers.allSatisfy { tabs(of: $0, in: again).count == 1 })
    closeAll([again])
  }

  @Test func aPlacesTabIsKeptBesideItsOtherKeysAndReadBack() throws {
    let place = WindowPlace(path: "/tmp/a.md", draft: nil, frame: NSRect(x: 1, y: 2, width: 300, height: 200),
                            selection: NSRange(location: 3, length: 4), top: 5, tab: .init(group: 1, index: 2, selected: true))
    let json = place.json
    #expect(json["tabGroup"] as? Int == 1)
    #expect(json["tabIndex"] as? Int == 2)
    #expect(json["tabSelected"] as? Bool == true)
    // numbers no list of the app's holds are not read as a tab
    var wrong = json
    wrong["tabGroup"] = 1e300
    #expect(WindowPlace(json: wrong)?.tab == nil)
    wrong["tabGroup"] = 1
    wrong["tabIndex"] = -3
    #expect(WindowPlace(json: wrong)?.tab == nil)
    // through the settings file's JSON and back
    let data = try JSONSerialization.data(withJSONObject: json)
    let read = WindowPlace(json: try JSONSerialization.jsonObject(with: data))
    #expect(read == place)
    // a window on its own writes no tab keys
    var alone = place
    alone.tab = nil
    #expect(alone.json["tabGroup"] == nil)
    #expect(WindowPlace(json: alone.json)?.tab == nil)
  }

  @Test func theTabsOfAQuitAreKeptAsTheyWereThen() async throws {
    let a = window(file("a.md")), b = app.newTab(visibly: false)
    b.open(path: file("b.md"))
    #expect((app as NSApplicationDelegate).applicationShouldTerminate?(NSApp) == .terminateNow)
    let kept = SettingsStore(fileURL: store.fileURL).openWindows
    #expect(kept.map(\.tab?.group) == [0, 0])
    #expect(kept.compactMap(\.tab?.index).sorted() == [0, 1])
    _ = a
    closeAll([app])
  }

  // MARK: found in review

  @Test func aTabSavedInAnswerToTheQuitQuestionComesBackAsATabOfItsGroup() async throws {
    let person = Person()
    let notes = window(file("notes.md")), draft = app.newTab(visibly: false)
    [notes, draft].forEach { listen($0, as: person) }
    let saved = folder.appendingPathComponent("saved at quit.md")
    draft.chooseSaveLocation = { saved }
    draft.textView.insertText("Kept at quit.", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    person.answers = [.save]
    _ = (app as NSApplicationDelegate).applicationShouldTerminate?(NSApp)
    await settle()
    #expect(person.quitReplies == [true])
    let kept = SettingsStore(fileURL: store.fileURL).openWindows
    #expect(kept.compactMap { $0.path.map { ($0 as NSString).lastPathComponent } }.sorted() == ["notes.md", "saved at quit.md"])
    #expect(kept.map(\.tab?.group) == [0, 0])
    #expect(kept.first { $0.path == notes.path }?.tab?.selected == true)
    #expect(kept.first { $0.path == saved.path }?.tab?.selected == false)
    let again = relaunch()
    let restored = try #require(again.controllers.first { $0.name == "notes.md" })
    #expect(names(tabs(of: restored, in: again)) == ["notes.md", "saved at quit.md"])
    closeAll([app, again])
  }

  @Test func filesOpenedTogetherAsTabsKeepTheirOrder() async throws {
    app.tabbingPreference = { .always }
    let notes = window(file("notes.md"))
    app.openDropped([file("one.md"), file("two.md"), file("three.md")], on: notes)
    #expect(names(tabs(of: notes)) == ["notes.md", "one.md", "two.md", "three.md"])
    // from Finder at once, into the window in front
    app.openDropped([file("four.md"), file("five.md")], on: notes)
    #expect(names(tabs(of: notes)) == ["notes.md", "one.md", "two.md", "three.md", "four.md", "five.md"])
    closeAll([app])
  }

  @Test func aFileThatCannotBeReadAddsNoTabNotEvenForAMoment() throws {
    app.tabbingPreference = { .always }
    let notes = window(file("notes.md"))
    let group = try #require(notes.window.tabGroup)
    var changes = 0
    let watching = group.observe(\.windows) { _, _ in changes += 1 }
    #expect(app.open(path: folder.appendingPathComponent("not there.md").path, from: notes, visibly: false) == nil)
    let unreadable = file("locked.md")
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable)
    #expect(app.open(path: unreadable, from: notes, visibly: false) == nil)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable)
    watching.invalidate()
    #expect(changes == 0)
    #expect(app.controllers.count == 1)
    closeAll([app])
  }

  @Test func aTabBehindTheSelectedOneComesBackScrolledForTheWidthItIsShownAt() async throws {
    let paragraph = String(repeating: "A long paragraph that wraps at every width the window can have, ", count: 6)
    let text = (1...300).map { "\($0). " + paragraph }.joined(separator: "\n\n")
    let path = file("long.md", text), other = file("other.md", "# Other\n")
    // the place of paragraph 200's start: a line's start at any width
    let top = (text as NSString).range(of: "\n\n200. ").location + 2
    let narrow = NSRect(x: 100, y: 100, width: 520, height: 500), wide = NSRect(x: 100, y: 100, width: 1100, height: 500)
    let places: [[String: Any]] = [
      ["path": path, "x": narrow.minX, "y": narrow.minY, "width": narrow.width, "height": narrow.height, "selectionStart": top,
       "selectionLength": 0, "top": top, "tabGroup": 0, "tabIndex": 0, "tabSelected": false],
      ["path": other, "x": wide.minX, "y": wide.minY, "width": wide.width, "height": wide.height, "selectionStart": 0,
       "selectionLength": 0, "top": 0, "tabGroup": 0, "tabIndex": 1, "tabSelected": true],
    ]
    try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: ["openWindows": places]).write(to: store.fileURL)
    let again = relaunch()
    let behind = try #require(again.controllers.first { $0.name == "long.md" })
    #expect(names(tabs(of: behind, in: again)) == ["long.md", "other.md"])
    behind.window.contentView?.layoutSubtreeIfNeeded()
    #expect(behind.window.frame.width == wide.width)
    #expect(ReopenWindowsTests.topCharacter(behind) == top)
    closeAll([again])
  }

  @Test func theWindowsAreKeptForTheNextLaunchAsSoonAsTheirTabsChange() throws {
    let one = window(file("one.md")), two = window(file("two.md"))
    app.recordWindows()
    #expect(SettingsStore(fileURL: store.fileURL).openWindows.allSatisfy { $0.tab == nil })
    // a tab added to the first, with no window coming to the front
    let three = app.newTab(visibly: false, from: one)
    three.open(path: file("three.md"))
    var kept = SettingsStore(fileURL: store.fileURL).openWindows
    #expect(kept.filter { $0.tab != nil }.count == 2)
    // the tabs put in another order
    app.moveTab(from: 0, to: 1, besides: one)
    kept = SettingsStore(fileURL: store.fileURL).openWindows
    let order = kept.filter { $0.tab != nil }.sorted { $0.tab!.index < $1.tab!.index }.map { ($0.path! as NSString).lastPathComponent }
    #expect(order == ["three.md", "one.md"])
    _ = two
    closeAll([app])
  }

  // MARK: the window with tabs

  @Test func withTabsTheSystemsTabBarStaysHiddenAndTheTextStartsUnderTheStripAsBefore() async throws {
    let notes = window(file("notes.md", "# Heading\n\nText.\n"))
    store.setOutlineShown(true)
    let header = notes.headerHeight
    #expect(notes.panesTopForTests == header)
    let tab = app.newTab(visibly: false), third = app.newTab(visibly: false)
    await settle(0.2)
    for controller in [notes, tab, third] {
      let root = try #require(controller.window.contentView)
      root.layoutSubtreeIfNeeded()
      // no second row: the system's tab bar is hidden, and the title area is the strip alone
      #expect(controller.window.titlebarAccessoryViewControllers.allSatisfy { $0.isHidden })
      #expect(root.bounds.height - controller.window.contentLayoutRect.maxY == header)
      #expect(controller.panesTopForTests == header)
      // the outline and the find panel where they were (the outline's column is the sidebar's, read in the window)
      #expect(root.bounds.height - controller.outline.convert(controller.outline.bounds, to: root).maxY == header)
      #expect(controller.isOutlineVisible)
      controller.find.show(for: controller.textView, replace: false)
      root.layoutSubtreeIfNeeded()
      #expect(root.bounds.height - controller.find.panel.frame.maxY >= header)
      controller.find.close()
    }
    closeAll([app])
  }

  @Test func eachTabSaysItsFileWithTheDotWhileItHasUnsavedChanges() async throws {
    let notes = window(file("notes.md"))
    #expect(notes.window.tab.title == "notes.md")
    let tab = app.newTab(visibly: false)
    tab.textView.insertText("New words.", replacementRange: NSRange(location: 0, length: 0))
    await settle()
    #expect(tab.window.tab.title == "● Untitled.md")
    #expect(notes.window.tab.title == "notes.md")
    closeAll([app])
  }

  @Test func everyTabFollowsTheAppsSettingsAsWindowsDo() async throws {
    let notes = window(file("notes.md", "# Heading\n\nText.\n")), tab = app.newTab(visibly: false)
    tab.open(path: file("tab.md", "# Other\n\nMore.\n"))
    let size = notes.palette.theme.fontSize
    _ = NSApp.sendAction(#selector(WriteMDApp.zoomInAction(_:)), to: app, from: nil)
    #expect(notes.palette.theme.fontSize > size)
    #expect(tab.palette.theme.fontSize == notes.palette.theme.fontSize)
    _ = NSApp.sendAction(#selector(WriteMDApp.toggleOutlineAction(_:)), to: app, from: nil)
    #expect(notes.isOutlineVisible && tab.isOutlineVisible)
    // a change to the profile (its font size, not its light or dark look, which would restyle every window the other
    // tests left open)
    var bigger = store.settings.activeProfile.customTheme
    bigger.fontSize = 21
    try store.mutate(.activeProfileCustomTheme(bigger))
    #expect(notes.palette.theme.fontSize == tab.palette.theme.fontSize)
    #expect(tab.palette == notes.palette)
    app.showSettings(visibly: false).model.applyViewMode(.split)
    #expect(notes.viewMode == .split && tab.viewMode == .split)
    closeAll([app])
  }

  // MARK: the menus

  @Test func theWindowAndViewMenusHaveTheMacsTabItems() throws {
    let window = try menu("Window").items
    func find(_ items: [NSMenuItem], _ action: Selector) -> NSMenuItem? { items.first { $0.action == action } }
    let previous = try #require(find(window, #selector(NSWindow.selectPreviousTab(_:))))
    let next = try #require(find(window, #selector(NSWindow.selectNextTab(_:))))
    #expect(previous.title == "Show Previous Tab" && next.title == "Show Next Tab")
    #expect(next.keyEquivalent == "\t" && next.keyEquivalentModifierMask == [.control])
    #expect(previous.keyEquivalent == "\t" && previous.keyEquivalentModifierMask == [.control, .shift])
    // by the app, which shows the strips again after
    let move = try #require(find(window, #selector(WriteMDApp.moveTabToNewWindowAction(_:))))
    let merge = try #require(find(window, #selector(WriteMDApp.mergeAllWindowsAction(_:))))
    #expect(move.title == "Move Tab to New Window" && move.target === app)
    #expect(merge.title == "Merge All Windows" && merge.target === app)
    let view = try menu("View").items
    // the system's tab bar is never shown, so there is nothing for Show Tab Bar to do
    #expect(find(view, #selector(NSWindow.toggleTabBar(_:))) == nil)
    #expect(!view.contains { $0.title.hasSuffix("Tab Bar") })
    let overview = try #require(find(view, #selector(NSWindow.toggleTabOverview(_:))))
    #expect(overview.title == "Show All Tabs")
    #expect(overview.keyEquivalent == "\\" && overview.keyEquivalentModifierMask == [.command, .shift])
  }

  /// Which of the tab items a key pressed would choose, as AppKit matches menu shortcuts.
  final class Chosen: NSObject {
    var chosen: [String] = []
    @objc func previous(_ sender: Any?) { chosen.append("previous") }
    @objc func next(_ sender: Any?) { chosen.append("next") }
    @objc func overview(_ sender: Any?) { chosen.append("overview") }
  }

  /// Tab is the same key in every keyboard layout; the backslash is not, so Show All Tabs is checked by its menu item.
  @Test func controlTabAndControlShiftTabChooseTheNextAndPreviousTab() throws {
    let window = try menu("Window").items, view = try menu("View").items
    let chosen = Chosen()
    let stand = NSMenu()
    for (items, action, mine) in [(window, #selector(NSWindow.selectPreviousTab(_:)), #selector(Chosen.previous(_:))),
                                  (window, #selector(NSWindow.selectNextTab(_:)), #selector(Chosen.next(_:))),
                                  (view, #selector(NSWindow.toggleTabOverview(_:)), #selector(Chosen.overview(_:)))] {
      let source = try #require(items.first { $0.action == action })
      let copy = NSMenuItem(title: source.title, action: mine, keyEquivalent: source.keyEquivalent)
      copy.keyEquivalentModifierMask = source.keyEquivalentModifierMask
      copy.target = chosen
      stand.addItem(copy)
    }
    /// The key as the keyboard sends it, its characters made by the Mac's keyboard layout; not posted anywhere.
    func press(_ key: CGKeyCode, _ flags: CGEventFlags) throws -> Bool {
      let made = try #require(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true))
      made.flags = flags
      return stand.performKeyEquivalent(with: try #require(NSEvent(cgEvent: made)))
    }
    let tab: CGKeyCode = 48
    #expect(try press(tab, [.maskControl]))
    #expect(try press(tab, [.maskControl, .maskShift]))
    #expect(chosen.chosen == ["next", "previous"])
  }
}
