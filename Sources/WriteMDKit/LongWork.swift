/* Work on a long document away from the main thread: an export, a copy, the pages of a print, the pictures of a Save
   As. The window stays free while it works, from a copy of the text taken when the command began, so what is typed
   meanwhile changes nothing of it. A small panel with Cancel shows when it takes longer than a moment. What comes back
   after the work was cancelled, after its window closed, or after the window took another document, is dropped. */
import AppKit

/// A value handed between the main thread and the work away from it, never used by both at once.
nonisolated final class Handed<Value>: @unchecked Sendable {
  let value: Value
  init(_ value: Value) { self.value = value }
}

/// One piece of a window's long work: its words in the panel, whether it was cancelled, and whether it is over.
final class LongJob {
  /// What the panel says, as the print panel does: "Exporting “notes.html”…".
  let words: String
  private(set) var cancelled = false
  private(set) var over = false
  /// Told once when the work is cancelled, by Cancel or by the window closing: the command's own ending.
  private var onCancel: (@MainActor () -> Void)?
  /// Closes the panel, once it is shown.
  private var closePanel: (@MainActor () -> Void)?
  weak var owner: DocumentWindowController?

  init(words: String, owner: DocumentWindowController, onCancel: (@MainActor () -> Void)?) {
    self.words = words
    self.owner = owner
    self.onCancel = onCancel
  }

  /// Still wanted: not cancelled, not over, its window still open.
  var isLive: Bool { !cancelled && !over && owner != nil }

  /// Whether Cancel is offered: a Save As's pictures are not stopped half copied.
  var cancellable: Bool { onCancel != nil }

  func showPanel(_ show: () -> (@MainActor () -> Void)) {
    guard !over, !cancelled, closePanel == nil else { return }
    closePanel = show()
  }

  /// Cancel, or the window closing: the panel goes, the command is told, and what the work hands back is dropped.
  func cancel() {
    guard !over, !cancelled, let told = onCancel else { return }
    cancelled = true
    onCancel = nil
    hidePanel()
    told()
  }

  /// The work is over: the panel goes, and nothing more is shown.
  func finish() {
    over = true
    onCancel = nil
    hidePanel()
  }

  private func hidePanel() {
    let close = closePanel
    closePanel = nil
    close?()
  }
}

/// The panel of long work: the job's words, a bar that moves, and Cancel. A small window of its own at the top of the
/// document's, not a sheet, so the document's window still takes keys and clicks while it shows.
enum LongWorkPanel {
  /// Shows the panel over `window` and returns what closes it. `cancel` is nil for work that cannot be cancelled.
  static func show(_ words: String, over window: NSWindow, cancel: (@MainActor () -> Void)?) -> (@MainActor () -> Void) {
    // a window that is not on screen shows nothing over it
    guard window.isVisible else { return {} }
    let made = make(words, cancel: cancel)
    made.panel.setFrameOrigin(place(of: made.panel.frame.size, over: window.frame))
    window.addChildWindow(made.panel, ordered: .above)
    made.bar.startAnimation(nil)
    return {
      _ = made.target
      made.bar.stopAnimation(nil)
      window.removeChildWindow(made.panel)
      made.panel.orderOut(nil)
    }
  }

  /// Where the panel stands: in the middle of the window's width, just under its title.
  static func place(of size: NSSize, over frame: NSRect) -> NSPoint {
    NSPoint(x: (frame.midX - size.width / 2).rounded(), y: frame.maxY - 52 - size.height)
  }

  /// The panel, not yet shown: its words over a bar, and Cancel below them on the right.
  static func make(_ words: String, cancel: (@MainActor () -> Void)?) -> (panel: NSPanel, bar: NSProgressIndicator, target: CancelTarget?) {
    let width: CGFloat = 360, height: CGFloat = cancel == nil ? 64 : 92
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.becomesKeyOnlyIfNeeded = true
    let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    background.material = .popover
    background.state = .active
    background.wantsLayer = true
    background.layer?.cornerRadius = 10
    background.layer?.masksToBounds = true
    let label = NSTextField(labelWithString: words)
    label.lineBreakMode = .byTruncatingMiddle
    label.frame = NSRect(x: 18, y: height - 34, width: width - 36, height: 18)
    let bar = NSProgressIndicator(frame: NSRect(x: 18, y: height - 56, width: width - 36, height: 16))
    bar.style = .bar
    bar.isIndeterminate = true
    background.addSubview(label)
    background.addSubview(bar)
    var target: CancelTarget?
    if let cancel {
      let made = CancelTarget(cancel)
      let button = NSButton(title: "Cancel", target: made, action: #selector(CancelTarget.pressed(_:)))
      button.bezelStyle = .push
      button.sizeToFit()
      button.frame.origin = NSPoint(x: width - 14 - button.frame.width, y: 8)
      background.addSubview(button)
      target = made
    }
    panel.contentView = background
    return (panel, bar, target)
  }

  final class CancelTarget: NSObject {
    let cancel: @MainActor () -> Void
    init(_ cancel: @escaping @MainActor () -> Void) { self.cancel = cancel }
    @objc func pressed(_ sender: Any?) { cancel() }
  }
}

extension DocumentWindowController {
  /// How long work goes before its panel shows.
  static let longWorkPanelDelay: TimeInterval = 0.3

  /// Starts a job of this window: its panel shows once it has gone on for `longWorkPanelDelay`. `onCancel` is the
  /// command's ending when it is cancelled; nil for work that cannot be cancelled.
  func startJob(_ words: String, onCancel: (@MainActor () -> Void)?) -> LongJob {
    let job = LongJob(words: words, owner: self, onCancel: onCancel)
    longJobs.append(job)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.longWorkPanelDelay) { [weak self, weak job] in
      MainActor.assumeIsolated { if let job { self?.showPanel(of: job) } }
    }
    return job
  }

  /// The job's panel over the window, while the job goes on.
  private func showPanel(of job: LongJob) {
    guard job.isLive else { return }
    var cancel: (@MainActor () -> Void)?
    if job.cancellable {
      cancel = { [weak self, weak job] in
        job?.cancel()
        self?.longJobs.removeAll { !$0.isLive }
      }
    }
    job.showPanel { showLongWorkPanel(job.words, window, cancel) }
  }

  /// Ends a job: its panel goes.
  func finishJob(_ job: LongJob) {
    job.finish()
    longJobs.removeAll { $0 === job || !$0.isLive }
  }

  /// Every job of the window cancelled: it closes, or takes another document.
  func cancelLongWork() {
    let jobs = longJobs
    longJobs = []
    jobs.forEach { $0.cancel() }
  }

  /// `work` done away from the main thread with `input`; then `then` on the main thread with what it made, unless the
  /// job was cancelled, is over, or its window has gone meanwhile.
  func away<Input, Output>(_ job: LongJob, _ input: Input, _ work: @escaping @Sendable (Input) -> Output,
                           then: @escaping @MainActor (Output) -> Void) {
    let handed = Handed(input)
    workAway {
      let made = Handed(work(handed.value))
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard job.isLive else { return }
          then(made.value)
        }
      }
    }
  }
}
