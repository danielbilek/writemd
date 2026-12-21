/* Untitled texts kept on disk, so that a crash or a forced quit does not lose them: each untitled window's text in a
   file of its own, in the "drafts" folder beside the settings, written a second after the typing stops. The next launch
   opens the drafts still there as untitled windows again. A draft goes when its text is saved to a file, when the
   person chooses Don't Save, and when its window is emptied. The pictures pasted into an untitled text are kept beside
   its draft, in a folder of their own (DocumentPictures.swift): its first save copies them beside the file. The folder
   goes to the Trash, never deleted, when the window closes or on Don't Save, unless an open window names it or a file
   was saved naming it (it is then marked kept, and stays). */
import Foundation

struct Drafts {
  let folder: URL

  init(store: SettingsStore) {
    folder = store.fileURL.deletingLastPathComponent().appendingPathComponent("drafts", isDirectory: true)
  }

  private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".md") }

  func write(_ text: String, id: String) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? text.write(to: file(id), atomically: true, encoding: .utf8)
  }

  func remove(id: String) {
    try? FileManager.default.removeItem(at: file(id))
  }

  /// The folder the pictures of draft `id` are kept in: `<id>.assets`, beside it.
  func pictures(_ id: String) -> URL { folder.appendingPathComponent(id + ".assets", isDirectory: true) }

  /// Where a folder no longer needed goes: the Trash, never deleted outright. The tests keep their own.
  static var moveToTrash: @MainActor (URL) -> Void = { url in _ = try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }

  /// Marks as kept each folder of draft pictures `text` names, for a text written to a file: a file saved while a
  /// picture could not be copied beside it, or with a line borrowed from an untitled window. A kept folder is never put
  /// in the Trash by the app; a few left in the settings folder are better than a picture lost.
  func keepPictures(namedIn text: String) {
    // searched by Foundation, as before, but in the text's own UTF-16: a long text in milliseconds, not most of a second
    let units = text as NSString
    guard units.range(of: folder.lastPathComponent).location != NSNotFound
            || units.range(of: DocumentPictures.encoded(folder.path)).location != NSNotFound else { return }
    for pictures in pictureFolders() where DocumentPictures.names(pictures, in: text) {
      let mark = pictures.appendingPathComponent(Self.keepMark)
      if !FileManager.default.fileExists(atPath: mark.path) { FileManager.default.createFile(atPath: mark.path, contents: Data()) }
    }
  }

  static let keepMark = ".keep"
  static func isKept(_ pictures: URL) -> Bool { FileManager.default.fileExists(atPath: pictures.appendingPathComponent(keepMark).path) }

  /// The folders of pictures there are, whatever draft they were kept for.
  func pictureFolders() -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.filter { $0.hasSuffix(".assets") }.sorted().map { folder.appendingPathComponent($0, isDirectory: true) }
  }

  /// The drafts there are, the one last written last, so that its window ends up in front.
  func all() -> [(id: String, text: String)] {
    let key = URLResourceKey.contentModificationDateKey
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key])) ?? []
    return files.filter { $0.pathExtension == "md" }
      .map { (url: $0, date: (try? $0.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast) }
      .sorted { $0.date < $1.date }
      .compactMap { file in
        guard let text = try? String(contentsOf: file.url, encoding: .utf8), !text.isEmpty else { return nil }
        return (file.url.deletingPathExtension().lastPathComponent, text)
      }
  }
}
