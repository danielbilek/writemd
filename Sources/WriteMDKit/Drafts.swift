/* Untitled texts kept on disk, so that a crash or a forced quit does not lose them: each untitled window's text in a
   file of its own, in the "drafts" folder beside the settings, written a second after the typing stops. The next launch
   opens the drafts still there as untitled windows again. A draft goes when its text is saved to a file, when the
   person chooses Don't Save, and when its window is emptied. The pictures pasted into an untitled text are kept beside
   its draft, in a folder of their own (DocumentPictures.swift): its first save moves them beside the file, Don't Save
   deletes them, and so does closing the window once its text is empty. */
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

  func removePictures(id: String) {
    try? FileManager.default.removeItem(at: pictures(id))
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
