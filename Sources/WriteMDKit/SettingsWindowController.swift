/* The Settings window: one for the app, with its tabs in the toolbar as the system's own settings windows have them. */
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// ⌘W and Escape close it; the app's menu has no Close of its own.
private final class SettingsWindow: NSWindow {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func cancelOperation(_ sender: Any?) { performClose(nil) }
}

/// Each tab has a height of its own: the window takes it, its top left corner staying where it is.
private final class SettingsTabs: NSTabViewController {
  override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
    super.tabView(tabView, didSelect: tabViewItem)
    guard let window = view.window, let item = tabViewItem else { return }
    window.title = item.label
    resize(to: item.viewController?.preferredContentSize)
  }

  /// The tab that is showing changed its own height: the window follows.
  func fit(_ controller: NSViewController) {
    guard tabViewItems.indices.contains(selectedTabViewItemIndex), tabViewItems[selectedTabViewItemIndex].viewController === controller else { return }
    resize(to: controller.preferredContentSize)
  }

  private func resize(to size: NSSize?) {
    guard let window = view.window, let size, size.height > 0 else { return }
    let wanted = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
    var frame = window.frame
    frame.origin.y += frame.height - wanted.height
    frame.size = wanted
    window.setFrame(frame, display: true, animate: window.isVisible)
  }
}

final class SettingsWindowController {
  static let width: CGFloat = 540

  let model: SettingsModel
  let window: NSWindow
  private let tabs = SettingsTabs()
  private var observer: NSObjectProtocol?
  private var closing: NSObjectProtocol?
  private var appearanceObservation: NSKeyValueObservation?
  /// Called once, when the window has closed. The app lets the controller go then: what the window's tabs hold (about
  /// 40 MB once each has been shown) is not kept while nobody looks at it, and the window is made again for ⌘,.
  var onClose: ((SettingsWindowController) -> Void)?

  init(store: SettingsStore) {
    model = SettingsModel(store: store, palette: Palette(settings: store.settings, systemIsDark: DocumentWindowController.systemIsDark))
    window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
                            styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.toolbarStyle = .preference

    tabs.tabStyle = .toolbar
    addFitted("General", "gearshape", GeneralSettingsTab(model: model))
    add("Appearance", "macwindow", height: 560, AppearanceSettingsTab(model: model))
    add("Colours", "paintpalette", height: 640, ColoursSettingsTab(model: model))
    add("Typography", "textformat", height: 480, TypographySettingsTab(model: model))
    window.contentViewController = tabs
    window.title = "General"
    // the first tab's own height, once it has been laid out; a guess at it until then
    let first = tabs.tabViewItems[0].viewController
    first?.view.layoutSubtreeIfNeeded()
    let fitting = first?.view.fittingSize ?? .zero
    window.setContentSize(NSSize(width: Self.width, height: fitting.height > 50 ? fitting.height : 320))
    window.center()

    model.pickMedia = { [weak window] done in
      guard let window else { done(nil); return }
      let panel = NSOpenPanel()
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = false
      panel.allowedContentTypes = ["jpg", "jpeg", "png", "gif", "mp4"].compactMap { UTType(filenameExtension: $0) }
      panel.beginSheetModal(for: window) { response in
        guard response == .OK, let url = panel.url, let kind = BackgroundMedia.kind(forPath: url.path) else { done(nil); return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { done(nil); return }
        done(BackgroundMedia(id: UUID().uuidString.lowercased(), name: url.lastPathComponent, path: url.path, kind: kind))
      }
    }

    observer = NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: store, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.closed() }
    }
    // after the windows have taken the profile's light or dark for the app, and when the system changes its own
    appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
      DispatchQueue.main.async { self?.refresh() }
    }
  }

  /// A tab as tall as what is in it, and no taller: it grows and shrinks with it, and the window with the tab that is
  /// showing. For a tab short enough never to need scrolling.
  private func addFitted<Content: View>(_ title: String, _ symbol: String, _ content: Content) {
    let host = NSHostingController(rootView: content.frame(width: Self.width).fixedSize(horizontal: false, vertical: true))
    host.sizingOptions = [.preferredContentSize]
    let item = NSTabViewItem(viewController: host)
    item.label = title
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    tabs.addTabViewItem(item)
    fittedSizes.append(host.observe(\.preferredContentSize) { [weak self] host, _ in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.tabs.fit(host) } }
    })
  }
  private var fittedSizes: [NSKeyValueObservation] = []

  private func add<Content: View>(_ title: String, _ symbol: String, height: CGFloat, _ content: Content) {
    let size = NSSize(width: Self.width, height: height)
    let host = NSHostingController(rootView: content.frame(width: size.width, height: size.height))
    host.sizingOptions = []
    host.preferredContentSize = size
    let item = NSTabViewItem(viewController: host)
    item.label = title
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    tabs.addTabViewItem(item)
  }

  private func refresh() {
    // with no document window open, nothing else gives the app the profile's light or dark
    DocumentWindowController.applyAppAppearance(model.store.settings.activeProfile.theme)
    model.refresh(palette: Palette(settings: model.store.settings, systemIsDark: DocumentWindowController.systemIsDark))
  }

  func show() {
    refresh()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  /// A tab by its place: the one the window was last left on, and for the pictures the tests take.
  func selectTab(_ index: Int) {
    guard tabs.tabViewItems.indices.contains(index) else { return }
    tabs.selectedTabViewItemIndex = index
  }
  var selectedTab: Int { tabs.selectedTabViewItemIndex }

  func close() {
    window.close()
  }

  private func closed() {
    for token in [observer, closing].compactMap({ $0 }) { NotificationCenter.default.removeObserver(token) }
    observer = nil
    closing = nil
    appearanceObservation = nil
    fittedSizes = []
    model.pickMedia = { done in done(nil) }
    let done = onClose
    onClose = nil
    // after the window has finished closing, not while it is: it goes with the controller
    DispatchQueue.main.async { done?(self) }
  }
}
