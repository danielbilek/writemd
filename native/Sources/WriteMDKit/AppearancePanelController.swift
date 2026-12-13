/* The appearance panel in its window: where it sits, how it is dragged, what closes it. */
import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class AppearancePanelController {
  static let margin: CGFloat = 12, topMargin: CGFloat = 50

  let model: AppearanceModel
  private let container = NSView()
  private let host: NSHostingView<AppearancePanel>
  private weak var root: NSView?
  /// The panel's left and top, from the window's top left corner, as the Electron app placed it.
  private var position = CGPoint.zero
  private var dragStart: CGPoint?
  private var monitors: [Any] = []
  private var resizeObserver: NSObjectProtocol?

  init(store: SettingsStore, palette: Palette, root: NSView, window: NSWindow, onClose: @escaping () -> Void) {
    model = AppearanceModel(store: store, palette: palette)
    host = NSHostingView(rootView: AppearancePanel(model: model))
    self.root = root
    model.onClose = onClose
    model.onDrag = { [weak self] translation, ended in self?.drag(translation, ended: ended) }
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

    container.wantsLayer = true
    container.layer?.masksToBounds = false
    container.shadow = NSShadow()
    container.layer?.shadowColor = NSColor.black.cgColor
    container.layer?.shadowRadius = 24
    container.layer?.shadowOffset = CGSize(width: 0, height: -16)
    host.autoresizingMask = [.width, .height]
    container.addSubview(host)
    root.addSubview(container)   // over everything, the window's border included

    let size = panelSize()
    let usable = root.bounds.height - Self.topMargin - Self.margin
    position = clamp(CGPoint(x: (root.bounds.width - size.width) / 2, y: Self.topMargin + (usable - size.height) / 2), size)
    layout()

    root.postsFrameChangedNotifications = true
    resizeObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: root, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.layout() }
    }
    // Escape anywhere in the window closes the open menu, then the panel; the key still goes where it was going
    monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
      if event.keyCode == 53, event.window === window { self?.model.escape() }
      return event
    } as Any)
    // a press outside the profile menu closes it, after the press has done what it does
    monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      if self?.model.menuOpen == true { DispatchQueue.main.async { self?.model.menuOpen = false } }
      return event
    } as Any)
  }

  func close() {
    monitors.forEach(NSEvent.removeMonitor(_:))
    monitors = []
    if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
    container.removeFromSuperview()
  }

  func refresh(palette: Palette) {
    model.refresh(palette: palette)
    container.layer?.shadowOpacity = Float(model.colors.shadow)
  }

  private func panelSize() -> CGSize {
    guard let root else { return .zero }
    let narrow = root.bounds.width <= 720
    return CGSize(width: narrow ? root.bounds.width - 24 : min(820, root.bounds.width - 24),
                  height: min(narrow ? 720 : 640, root.bounds.height - 62))
  }

  private func clamp(_ point: CGPoint, _ size: CGSize) -> CGPoint {
    guard let root else { return point }
    let maxLeft = max(Self.margin, root.bounds.width - size.width - Self.margin)
    let maxTop = max(Self.topMargin, root.bounds.height - size.height - Self.margin)
    return CGPoint(x: min(max(point.x, Self.margin), maxLeft), y: min(max(point.y, Self.topMargin), maxTop))
  }

  private func layout() {
    guard let root else { return }
    let size = panelSize()
    position = clamp(position, size)
    model.narrow = root.bounds.width <= 720
    // the window's content counts up from its foot
    container.frame = NSRect(x: position.x, y: root.bounds.height - position.y - size.height, width: size.width, height: size.height)
    host.frame = container.bounds
    container.layer?.shadowOpacity = Float(model.colors.shadow)
  }

  private func drag(_ translation: CGSize, ended: Bool) {
    let start = dragStart ?? position
    dragStart = ended ? nil : start
    position = clamp(CGPoint(x: start.x + translation.width, y: start.y + translation.height), panelSize())
    layout()
  }
}
