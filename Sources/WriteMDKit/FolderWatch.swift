/* Watches the folder shown in the Files view for changes on disk, with FSEvents: one stream for the whole tree,
   however many folders it holds, and nothing done while nothing changes. It says which folders changed, and the tree
   reads those again (FolderTree.refresh). FSEvents reports local volumes only: a folder on a network volume is read
   again each time the view is shown.

   A stream calls back on its own queue, at any time, even one already on its way after the stream was let go of: so
   the callback never touches an object of the app's. It names a handler by a number in a table of the app's; a watch
   takes its handler out of the table before its stream goes, and a call that comes late finds nothing and does nothing. */
import CoreServices
import Foundation

/// What a change under the watched folder is told as: the folders it happened in, as FSEvents names them, and whether
/// all of the tree is to be read again (the folder itself was moved or went, or the change did not say where it was).
typealias FolderChangeHandler = @MainActor (_ paths: [String], _ everything: Bool) -> Void

nonisolated final class FolderWatch: @unchecked Sendable {
  private let id: Int
  private let box: StreamBox?

  init(path: String, onChange: @escaping FolderChangeHandler) {
    id = FolderWatchStreams.shared.add(onChange)
    box = Self.makeStream(path: path, id: id).map(StreamBox.init)
  }

  func start() { box?.start() }

  /// For good: the handler is let go first, then the stream stops, so that a call still on its way finds nothing to
  /// tell. Stopped, the stream costs nothing.
  func stop() {
    FolderWatchStreams.shared.remove(id)
    box?.stop()
  }

  /// Only the handler: the stream goes with its box, once.
  deinit { FolderWatchStreams.shared.remove(id) }

  /// The stream on `path`, made off the main actor so that its callback is not tied to it. NoDefer: a change is said
  /// at once, not held back to be merged with the next. WatchRoot: the folder itself is reported when it is moved or
  /// goes.
  private nonisolated static func makeStream(path: String, id: Int) -> FSEventStreamRef? {
    var context = FSEventStreamContext(version: 0, info: UnsafeMutableRawPointer(bitPattern: id), retain: nil, release: nil, copyDescription: nil)
    return FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
      folderWatchCallback(info, count, paths, flags)
    }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
      FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot))
  }
}

/// The stream's call, reached on the stream's queue without the main actor: it only hands over what changed to the
/// table, which hops to the main actor.
private nonisolated func folderWatchCallback(_ info: UnsafeMutableRawPointer?, _ count: Int, _ paths: UnsafeMutableRawPointer?, _ flags: UnsafePointer<FSEventStreamEventFlags>?) {
  guard let info, let paths, let flags, count > 0 else { return }
  var everything = false
  var changed: [String] = []
  // the paths: a C array of C strings, gone when the callback returns
  let cStrings = UnsafeBufferPointer(start: paths.assumingMemoryBound(to: UnsafePointer<CChar>.self), count: count)
  let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs), root = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
  for index in 0..<count {
    if flags[index] & (rescan | root) != 0 { everything = true }
    changed.append(String(cString: cStrings[index]))
  }
  FolderWatchStreams.shared.tell(Int(bitPattern: info), changed, everything)
}

/// A stream, stopped and invalidated once when it goes, and released then.
nonisolated final class StreamBox: @unchecked Sendable {
  private let stream: FSEventStreamRef
  private var started = false
  /// Stopped and invalidated by `stop`: the deinit only releases the stream then.
  private var finished = false

  init(_ stream: FSEventStreamRef) {
    self.stream = stream
    FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "app.writemd.folder-watch", qos: .utility))
  }

  func start() {
    guard !started else { return }
    started = true
    FSEventStreamStart(stream)
  }

  func stop() {
    guard started else { return }
    started = false
    finished = true
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
  }

  deinit {
    if started { FSEventStreamStop(stream) }
    if !finished { FSEventStreamInvalidate(stream) }
    FSEventStreamRelease(stream)
  }
}

/// The handlers of the streams there are, by number, with a lock: the streams call from their own queues.
nonisolated final class FolderWatchStreams: @unchecked Sendable {
  static let shared = FolderWatchStreams()

  private let lock = NSLock()
  private var handlers: [Int: @Sendable ([String], Bool) -> Void] = [:]
  private var next = 1

  /// Puts `onChange` in, made to hop to the main actor, and gives it a number.
  func add(_ onChange: @escaping FolderChangeHandler) -> Int {
    let handler: @Sendable ([String], Bool) -> Void = { paths, everything in
      Task { @MainActor in onChange(paths, everything) }
    }
    lock.lock()
    defer { lock.unlock() }
    let id = next
    next += 1
    handlers[id] = handler
    return id
  }

  func remove(_ id: Int) {
    lock.lock()
    handlers[id] = nil
    lock.unlock()
  }

  func tell(_ id: Int, _ paths: [String], _ everything: Bool) {
    lock.lock()
    let handler = handlers[id]
    lock.unlock()
    handler?(paths, everything)
  }
}
