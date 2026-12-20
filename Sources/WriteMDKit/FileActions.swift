/* What the Files view of the sidebar does to files (FilesView.swift): makes a file or a folder under a name nothing
   has yet, renames, and moves to the Trash. Nothing is ever overwritten, and nothing is deleted outright: what goes
   away goes to the Trash. Finder and the clipboard are reached through hooks, so that the tests never open a Finder
   window or touch the Mac's clipboard or Trash. */
import AppKit

enum FileActions {
  // MARK: what the app does not do itself in a test

  /// Where a file goes when it is moved to the Trash: the Mac's own. The tests keep one of theirs, as Drafts' do.
  nonisolated(unsafe) static var moveToTrash: @MainActor (URL) throws -> Void = FileActions.toTheTrash
  static func toTheTrash(_ url: URL) throws { _ = try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

  /// Shows a file in Finder. The tests listen themselves.
  nonisolated(unsafe) static var revealInFinder: @MainActor (URL) -> Void = FileActions.inFinder
  static func inFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

  /// Whether two names are one file: the same name under another case on a disk that does not tell cases apart, or
  /// two files on one that does. The tests give their own answer, as no such disk is made in a test.
  nonisolated(unsafe) static var sameFile: @MainActor (URL, URL) -> Bool = FileActions.oneFile

  /// One file when the disk gives both names the same identity.
  static func oneFile(_ one: URL, _ other: URL) -> Bool {
    func identity(_ url: URL) -> AnyObject? {
      (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
    }
    guard let first = identity(one), let second = identity(other) else { return false }
    return first.isEqual(second)
  }

  /// Puts a path on the clipboard. The tests listen themselves.
  nonisolated(unsafe) static var copyPath: @MainActor (String) -> Void = FileActions.toTheClipboard
  static func toTheClipboard(_ path: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(path, forType: .string)
  }

  // MARK: making

  /// A new, empty "Untitled.md" in `folder`, or "Untitled 2.md" and on while the name is taken. It is made so that
  /// nothing there can be overwritten.
  static func newFile(in folder: URL) throws -> URL {
    let url = DocumentPictures.unused("Untitled.md", in: folder)
    let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    close(descriptor)
    return url
  }

  /// A new "Untitled Folder" in `folder`, or "Untitled Folder 2" and on while the name is taken.
  static func newFolder(in folder: URL) throws -> URL {
    let url = DocumentPictures.unused("Untitled Folder", in: folder)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
  }

  // MARK: renaming

  /// A file renamed: where it is now, whether its pictures folder was renamed with it, and whether that folder is
  /// still under the file's old name (it could not be renamed, or the new name has one already).
  struct Renamed {
    var url: URL
    var pictures: Bool
    var picturesLeft: Bool
  }

  /// Whether the pictures folder named for `url` (`<name>.assets`) is the file's own to take along: the file is a
  /// Markdown document, and no other Markdown document beside it has the same name, for the folder may be theirs too.
  /// A folder of that name, or a text file, is not the one the folder was named for.
  static func ownsPicturesFolder(_ url: URL) -> Bool {
    let manager = FileManager.default
    var isFolder: ObjCBool = false
    guard !manager.fileExists(atPath: url.path, isDirectory: &isFolder) || !isFolder.boolValue,
          DocumentPictures.markdownExtensions.contains(url.pathExtension.lowercased()) else { return false }
    let stem = url.deletingPathExtension().lastPathComponent
    let names = (try? manager.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
    return !names.contains { name in
      let other = name as NSString
      return other.deletingPathExtension == stem && name != url.lastPathComponent
        && DocumentPictures.markdownExtensions.contains(other.pathExtension.lowercased())
    }
  }

  /// Renames the file at `url` to `name`, in its own folder. Nothing is overwritten: a name that is taken, empty, a
  /// dot name, or has a slash in it is refused before anything moves. The file goes first.
  static func rename(_ url: URL, to name: String) throws -> Renamed {
    let manager = FileManager.default
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw CocoaError(.fileWriteInvalidFileName) }
    let to = url.deletingLastPathComponent().appendingPathComponent(name)
    let ownsPictures = ownsPicturesFolder(url)   // read before anything moves
    if to.path == url.path { return Renamed(url: url, pictures: false, picturesLeft: false) }
    if manager.fileExists(atPath: to.path) {
      // the name is there. Only the case differing is the same file on a disk that does not tell cases apart, and
      // the file is renamed under its new case; on a disk that does, the other file stays and nothing is overwritten
      // (rename(2) would replace it)
      let caseOnly = name.caseInsensitiveCompare(url.lastPathComponent) == .orderedSame
      guard caseOnly, sameFile(url, to) else {
        // the name as every SDK has it (a newer one calls it fileWriteFileExists)
        throw CocoaError(.fileWriteFileExistsError, userInfo: [NSFilePathErrorKey: to.path])
      }
      guard Darwin.rename(url.path, to.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    } else {
      try manager.moveItem(at: url, to: to)
    }
    // Its pictures folder (`<name>.assets`, beside it) follows when the file is the Markdown document it was named
    // for, there is one under the old name and none under the new. When the new name has one already nothing is
    // overwritten, and when it cannot be moved the file's renaming stands: either way the folder stays, and with it
    // the links to it.
    let old = DocumentPictures.assetsFolder(forDocument: url.path), new = DocumentPictures.assetsFolder(forDocument: to.path)
    var pictures = false, left = false
    var isFolder: ObjCBool = false
    if ownsPictures, old.path != new.path, manager.fileExists(atPath: old.path, isDirectory: &isFolder), isFolder.boolValue {
      if manager.fileExists(atPath: new.path) {
        left = true
      } else {
        try? manager.moveItem(at: old, to: new)
        pictures = manager.fileExists(atPath: new.path) && !manager.fileExists(atPath: old.path)
        left = !pictures
      }
    }
    return Renamed(url: to, pictures: pictures, picturesLeft: left)
  }

  // MARK: links

  /// The Markdown that links to `file` from a document in `folder`: `[name](path)`, the name without its extension and
  /// the path from the document's folder. An untitled text has no folder, and links by the whole path.
  static func link(to file: URL, from folder: URL?) -> String {
    let target = folder.map { DocumentPictures.relativePath(from: $0, to: file) } ?? file.path
    let name = file.hasDirectoryPath ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent
    let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    return "[\(escaped)](\(DocumentPictures.encoded(target)))"
  }
}
