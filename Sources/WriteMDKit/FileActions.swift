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

  // MARK: moving

  /// What to do when a file or folder dragged into a folder has a name that folder has already: Replace moves the one
  /// there to the Trash first, Keep Both gives the one moved a name not taken ("notes 2.md"), Stop moves nothing.
  enum Clash { case replace, keepBoth, stop }

  /// What a move into `folder` would do: nothing (the item is in that folder already, or the folder is the item itself
  /// or inside it), a clash with what the folder holds, or a plain move.
  enum MoveCheck: Equatable { case nothing, clash, free }

  /// A file or folder moved: where it is now, the files that went to the Trash for it, and whether a Markdown
  /// document's pictures folder came along under a new name (Keep Both), so that the links into it are renamed too.
  struct Moved {
    var url: URL
    var replaced: [(url: URL, isFolder: Bool)] = []
    var picturesRenamed = false
    /// Its pictures folder could not come along and stays where it was.
    var picturesLeft = false
  }

  /// The pictures folder (`<name>.assets`) that goes along with `url` when it moves: the one named for it, when the
  /// file is the Markdown document it was named for and it is there.
  static func picturesFolder(of url: URL) -> URL? {
    let pictures = DocumentPictures.assetsFolder(forDocument: url.path)
    var isFolder: ObjCBool = false
    guard ownsPicturesFolder(url), FileManager.default.fileExists(atPath: pictures.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
    return pictures
  }

  /// Whether `url` moved into `folder` would do anything, and whether a name there is in the way: the item's own, or
  /// that of the pictures folder that goes with it.
  static func checkMove(_ url: URL, into folder: URL) -> MoveCheck {
    let item = DocumentPictures.real(url), into = DocumentPictures.real(folder)
    if into == item || into.hasPrefix(item + "/") { return .nothing }
    if DocumentPictures.real(url.deletingLastPathComponent()) == into { return .nothing }
    let manager = FileManager.default
    if manager.fileExists(atPath: folder.appendingPathComponent(url.lastPathComponent).path) { return .clash }
    if let pictures = picturesFolder(of: url), manager.fileExists(atPath: folder.appendingPathComponent(pictures.lastPathComponent).path) { return .clash }
    return .free
  }

  /// Moves the file or folder at `url` into `folder`, as Finder does, with the pictures folder of a Markdown document
  /// along with it. Nothing is overwritten and nothing is deleted: with `.replace` what was in the way goes to the
  /// Trash first (with the pictures folder it owned), with `.keepBoth` the item takes a name not taken, under which
  /// its pictures folder is free too. Nil when nothing moved (`.stop`, or a move that would do nothing). An item that
  /// would replace a folder it is inside is refused before anything moves.
  static func move(_ url: URL, into folder: URL, clash: Clash? = nil) throws -> Moved? {
    let manager = FileManager.default
    let check = checkMove(url, into: folder)
    if check == .nothing { return nil }
    if check == .clash, clash == nil || clash == .stop { return nil }
    let pictures = picturesFolder(of: url)
    var name = url.lastPathComponent
    var moved = Moved(url: folder.appendingPathComponent(name))
    if check == .clash, clash == .keepBoth {
      // a name under which neither the item nor its pictures folder is taken
      let base = (name as NSString).deletingPathExtension, kind = (name as NSString).pathExtension
      var number = 2
      func taken(_ candidate: String) -> Bool {
        if manager.fileExists(atPath: folder.appendingPathComponent(candidate).path) { return true }
        guard pictures != nil else { return false }
        return manager.fileExists(atPath: DocumentPictures.assetsFolder(forDocument: folder.appendingPathComponent(candidate).path).path)
      }
      while taken(name) {
        name = kind.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(kind)"
        number += 1
      }
      moved.url = folder.appendingPathComponent(name)
      moved.picturesRenamed = pictures != nil && name != url.lastPathComponent
    } else if check == .clash {
      // Replace: what is in the way goes to the Trash, unless the item is inside it
      let item = DocumentPictures.real(url)
      var inTheWay: [URL] = []
      let there = folder.appendingPathComponent(name)
      if manager.fileExists(atPath: there.path) {
        if item.hasPrefix(DocumentPictures.real(there) + "/") { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: there.path]) }
        // its own pictures folder goes with it, as it was the document's
        if let theirs = picturesFolder(of: there) { inTheWay.append(theirs) }
        inTheWay.insert(there, at: 0)
      }
      if let pictures {
        let theirs = folder.appendingPathComponent(pictures.lastPathComponent)
        if manager.fileExists(atPath: theirs.path), !inTheWay.contains(where: { $0.path == theirs.path }) {
          if item.hasPrefix(DocumentPictures.real(theirs) + "/") { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: theirs.path]) }
          inTheWay.append(theirs)
        }
      }
      for gone in inTheWay {
        let wasFolder = (try? gone.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        try moveToTrash(gone)
        moved.replaced.append((gone, wasFolder))
      }
    }
    try manager.moveItem(at: url, to: moved.url)
    if let pictures {
      let to = DocumentPictures.assetsFolder(forDocument: moved.url.path)
      if !manager.fileExists(atPath: to.path) { try? manager.moveItem(at: pictures, to: to) }
      // it could not follow: the person is told by the caller
      if manager.fileExists(atPath: pictures.path) {
        moved.picturesRenamed = false
        moved.picturesLeft = true
      }
    }
    return moved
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
