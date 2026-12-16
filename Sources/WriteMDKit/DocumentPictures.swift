/* Pictures pasted or dropped into a document, kept beside it as Typora keeps them: in a folder named after the file
   (`notes.md` keeps them in `notes.assets/`), linked by a relative path, which the preview reads from the document's
   folder. A picture already in the document's folder, or below it, is linked where it is and not copied. A file keeps
   its name and its bytes; a picture's bytes alone are written as PNG, named for the time. An untitled text keeps its
   pictures in its draft's folder in the settings folder (Drafts.swift) and links them by their whole paths; its first
   save moves them beside the file and makes the links relative. */
import AppKit
import ImageIO
import UniformTypeIdentifiers
import WriteMDEditor

struct DocumentPictures {
  /// The document's file; nil while the text is untitled.
  let documentPath: String?
  /// Where an untitled text's pictures are kept.
  let draftFolder: URL

  /// `notes.md` → `notes.assets`, beside it.
  static func assetsFolder(forDocument path: String) -> URL {
    let file = URL(fileURLWithPath: path)
    return file.deletingLastPathComponent()
      .appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".assets", isDirectory: true)
  }

  /// Where a picture that is copied goes.
  var folder: URL { documentPath.map(Self.assetsFolder(forDocument:)) ?? draftFolder }

  /// Keeps each picture and returns its Markdown, in order; one that could not be read or written is left out. Each
  /// picture's bytes are let go once it is written, so that three large screenshots are not held at once.
  func store(_ sources: [PictureSource]) -> [String] {
    sources.compactMap { source in
      autoreleasepool { () -> String? in try? store(source) }
    }
  }

  private func store(_ source: PictureSource) throws -> String {
    let manager = FileManager.default
    switch source {
    case .file(let url):
      let alt = url.deletingPathExtension().lastPathComponent
      if let relative = path(of: url) { return Self.markdown(alt: alt, target: Self.encoded(relative)) }
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
      let destination = Self.unused(url.lastPathComponent, in: folder)
      try manager.copyItem(at: url, to: destination)
      return link(to: destination)
    case .data(let pasteboard, let type):
      guard let data = pasteboard.data(forType: type) else { throw CocoaError(.fileReadCorruptFile) }
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
      let destination = Self.unused("image-\(Self.stamp(Date())).png", in: folder)
      // PNG is written as it came; anything else is written as PNG by ImageIO, with no NSImage made of it
      if type == .png { try data.write(to: destination) } else { try Self.writePNG(from: data, to: destination) }
      return link(to: destination)
    }
  }

  /// A picture kept in `folder`: relative to the document's folder, or its whole path while the text is untitled.
  private func link(to file: URL) -> String {
    let target = path(of: file) ?? file.path
    return Self.markdown(alt: file.deletingPathExtension().lastPathComponent, target: Self.encoded(target))
  }

  /// `file`'s path from the document's folder, when it is in it or below it; nil when it is not, or there is none.
  private func path(of file: URL) -> String? {
    guard let documentPath else { return nil }
    func real(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
    let base = real(URL(fileURLWithPath: documentPath).deletingLastPathComponent())
    let path = real(file)
    let prefix = base.hasSuffix("/") ? base : base + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
  }

  static func markdown(alt: String, target: String) -> String {
    let escaped = alt.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "[", with: "\\[")
      .replacingOccurrences(of: "]", with: "\\]")
    return "![\(escaped)](\(target))"
  }

  /// What a path may keep in a link as it is: ASCII letters and digits and the marks a path takes. Spaces, brackets,
  /// colons (which would make a scheme of what is before them) and letters beyond ASCII are percent-encoded.
  private static let kept = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/!$&'*+,;=@")

  static func encoded(_ path: String) -> String { path.addingPercentEncoding(withAllowedCharacters: kept) ?? path }

  /// `name` in `folder`, or, when that is taken, `name 2`, `name 3`, and on, before its extension.
  static func unused(_ name: String, in folder: URL) -> URL {
    let manager = FileManager.default
    var url = folder.appendingPathComponent(name)
    let base = (name as NSString).deletingPathExtension, kind = (name as NSString).pathExtension
    var number = 2
    while manager.fileExists(atPath: url.path) {
      url = folder.appendingPathComponent(kind.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(kind)")
      number += 1
    }
    return url
  }

  /// `20261216-101112`, the time on the Mac's clock.
  static func stamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return formatter.string(from: date)
  }

  /// A picture's bytes, of whatever kind ImageIO reads, written to `url` as PNG. Straight to the file: a PNG made in
  /// memory first (CGImageDestinationCreateWithData) stayed in memory, its whole size, after each paste.
  static func writePNG(from data: Data, to url: URL) throws {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    CGImageDestinationAddImageFromSource(destination, source, 0, nil)
    guard CGImageDestinationFinalize(destination) else {
      try? FileManager.default.removeItem(at: url)
      throw CocoaError(.fileWriteUnknown)
    }
  }

  // MARK: an untitled text saved

  /// A picture moved on the first save, from the draft's folder to the file's `.assets` folder.
  struct Move {
    var from: URL
    var to: URL
  }

  /// The pictures of an untitled text that its links name, moved from its draft's folder into the `.assets` folder
  /// beside `path`, under names not taken there; and the text with those links made relative to the file. Pictures no
  /// link names (a paste that was undone) are left behind, and go with the draft.
  static func moveDraftPictures(from draftFolder: URL, toDocument path: String, in text: String) -> (text: String, moves: [Move]) {
    let manager = FileManager.default
    let files = (try? manager.contentsOfDirectory(at: draftFolder, includingPropertiesForKeys: nil)) ?? []
    guard !files.isEmpty else { return (text, []) }
    let assets = assetsFolder(forDocument: path)
    var text = text
    var moves: [Move] = []
    for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      // as the link was written: the draft folder's path as the app knows it, not the system's name for it
      let whole = draftFolder.appendingPathComponent(file.lastPathComponent).path
      let written = ["](\(encoded(whole)))", "](\(whole))", "](<\(whole)>)"].filter(text.contains)
      guard !written.isEmpty else { continue }
      try? manager.createDirectory(at: assets, withIntermediateDirectories: true)
      let destination = unused(file.lastPathComponent, in: assets)
      guard (try? manager.moveItem(at: file, to: destination)) != nil else { continue }
      moves.append(Move(from: file, to: destination))
      let relative = "](\(encoded(assets.lastPathComponent + "/" + destination.lastPathComponent)))"
      for old in written { text = text.replacingOccurrences(of: old, with: relative) }
    }
    return (text, moves)
  }

  /// The moves taken back, when the file could not be written after all.
  static func undo(_ moves: [Move]) {
    for move in moves.reversed() { try? FileManager.default.moveItem(at: move.to, to: move.from) }
    if let assets = moves.first?.to.deletingLastPathComponent(),
       (try? FileManager.default.contentsOfDirectory(atPath: assets.path))?.isEmpty == true {
      try? FileManager.default.removeItem(at: assets)
    }
  }
}
