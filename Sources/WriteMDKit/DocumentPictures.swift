/* Pictures pasted or dropped into a document, kept beside it as Typora keeps them: in a folder named after the file
   (`notes.md` keeps them in `notes.assets/`), linked by a relative path, which the preview reads from the document's
   folder. A picture already in the document's folder, or below it, is linked where it is and not copied. A file keeps
   its name and its bytes; a picture's bytes alone keep their format when it is GIF, JPEG or PNG and are written as PNG
   otherwise, named for the time. The copying and writing are done away from the main thread, one picture after
   another.

   An untitled text keeps its pictures in its draft's folder in the settings folder (Drafts.swift) and links them by
   their whole paths. Its first save copies the pictures its text names (in any way: a link, a link with a title, a
   reference, an HTML img) beside the file and makes those names relative; the draft's folder stays until the window
   closes, so that an undo of the save still shows them, and then goes to the Trash. A picture that cannot be copied
   keeps its whole path, and its folder is kept. A Save As of a file to another folder takes along the pictures in its
   own `.assets` folder and makes its other relative names right from the new folder. */
import AppKit
import ImageIO
import UniformTypeIdentifiers
import WriteMDEditor

nonisolated struct DocumentPictures: Sendable {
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

  // MARK: pasted and dropped

  /// What is to be done for one picture, made on the main thread (a drag's pasteboard is gone once the drop is over)
  /// and done away from it.
  enum Job: Sendable {
    /// Already in the document's folder: its Markdown, nothing to write.
    case link(String)
    case copy(URL)
    /// Bytes to write as they are, with this extension, or to write as PNG.
    case write(Data, kind: String, asPNG: Bool, stamp: String)
  }

  /// The jobs for `sources`, and how many could not even be read.
  func jobs(for sources: [PictureSource]) -> (jobs: [Job], unreadable: Int) {
    var jobs: [Job] = [], unreadable = 0
    let stamp = Self.stamp(Date())
    for source in sources {
      switch source {
      case .file(let url):
        if let relative = path(of: url) {
          jobs.append(.link(Self.markdown(alt: url.deletingPathExtension().lastPathComponent, target: Self.encoded(relative))))
        } else {
          jobs.append(.copy(url))
        }
      case .data(let pasteboard, let type):
        guard let data = pasteboard.data(forType: type) else { unreadable += 1; continue }
        switch type.rawValue {
        case UTType.gif.identifier: jobs.append(.write(data, kind: "gif", asPNG: false, stamp: stamp))
        case UTType.jpeg.identifier: jobs.append(.write(data, kind: "jpg", asPNG: false, stamp: stamp))
        case UTType.png.identifier: jobs.append(.write(data, kind: "png", asPNG: false, stamp: stamp))
        default: jobs.append(.write(data, kind: "png", asPNG: true, stamp: stamp))
        }
      }
    }
    return (jobs, unreadable)
  }

  /// Does a job: its Markdown, or the reason it could not be done. Each picture's bytes are let go once written.
  func perform(_ job: Job) -> Result<String, Error> {
    autoreleasepool {
      Result {
        let manager = FileManager.default
        switch job {
        case .link(let markdown):
          return markdown
        case .copy(let url):
          try manager.createDirectory(at: folder, withIntermediateDirectories: true)
          let destination = Self.unused(url.lastPathComponent, in: folder)
          try manager.copyItem(at: url, to: destination)
          return link(to: destination)
        case .write(let data, let kind, let asPNG, let stamp):
          try manager.createDirectory(at: folder, withIntermediateDirectories: true)
          let destination = Self.unused("image-\(stamp).\(kind)", in: folder)
          if asPNG { try Self.writePNG(from: data, to: destination) } else { try data.write(to: destination) }
          return link(to: destination)
        }
      }
    }
  }

  /// Does the jobs one picture after another, away from the main thread, so that two pastes never take one name.
  static let writer = Writer()
  actor Writer {
    func perform(_ jobs: [Job], for pictures: DocumentPictures) -> [Result<String, Error>] { jobs.map(pictures.perform) }
  }

  /// A picture kept in `folder`: relative to the document's folder, or its whole path while the text is untitled.
  private func link(to file: URL) -> String {
    let target = path(of: file) ?? file.path
    return Self.markdown(alt: file.deletingPathExtension().lastPathComponent, target: Self.encoded(target))
  }

  /// `file`'s path from the document's folder, when it is in it or below it; nil when it is not, or there is none.
  private func path(of file: URL) -> String? {
    guard let documentPath else { return nil }
    let base = Self.real(URL(fileURLWithPath: documentPath).deletingLastPathComponent())
    let path = Self.real(file)
    let prefix = base.hasSuffix("/") ? base : base + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
  }

  static func real(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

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

  // MARK: saved

  /// What a save did with the pictures: the text with their new names, and how many could not be copied.
  struct Carried {
    var text: String
    var failed = 0
    var problem: Error?
  }

  /// Whether `text` names anything in `folder`, by its whole path, written as it is or percent-encoded.
  static func names(_ folder: URL, in text: String) -> Bool {
    let path = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
    return text.contains(path) || text.contains(encoded(path))
  }

  /// The first save of an untitled text to `path`: the pictures of any draft (`drafts` is the drafts folder) that the
  /// text names, in any way, copied into the `.assets` folder beside `path`, under names not taken there, and every
  /// name of each made relative to the file. A picture that cannot be copied keeps its whole path. Nothing is moved
  /// or deleted.
  static func copyDraftPictures(from drafts: URL, toDocument path: String, in text: String) -> Carried {
    let manager = FileManager.default
    let folders = ((try? manager.contentsOfDirectory(at: drafts, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "assets" }
    // as the links were written: the drafts folder's path as the app knows it, not the system's name for it
    var files: [URL] = []
    for folder in folders {
      let inside = drafts.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
      for name in (try? manager.contentsOfDirectory(atPath: inside.path)) ?? [] where !name.hasPrefix(".") {
        files.append(inside.appendingPathComponent(name))
      }
    }
    // the longest first, so that no path is found inside another's
    files.sort { $0.path.count > $1.path.count }
    var carried = Carried(text: text)
    let assets = assetsFolder(forDocument: path)
    for file in files {
      let forms = Array(Set([encoded(file.path), file.path])).sorted { $0.count > $1.count }
      guard forms.contains(where: carried.text.contains) else { continue }
      do {
        try manager.createDirectory(at: assets, withIntermediateDirectories: true)
        let destination = unused(file.lastPathComponent, in: assets)
        try manager.copyItem(at: file, to: destination)
        let relative = encoded(assets.lastPathComponent + "/" + destination.lastPathComponent)
        for form in forms { carried.text = carried.text.replacingOccurrences(of: form, with: relative) }
      } catch {
        carried.failed += 1
        carried.problem = carried.problem ?? error
      }
    }
    return carried
  }

  /// The places in `text` that name a file by a path: a link's or a picture's target (with or without a title), a
  /// reference's, and an HTML img's src. Each with the path as written.
  static func targets(in text: String) -> [(range: NSRange, written: String)] {
    let patterns = [
      #"\]\(\s*(<[^>\n]*>|[^\s)]+)"#,
      #"(?m)^ {0,3}\[[^\]\n]+\]:[ \t]*(<[^>\n]*>|\S+)"#,
      #"<img\b[^>]*?\bsrc\s*=\s*"([^"\n]*)""#,
      #"<img\b[^>]*?\bsrc\s*=\s*'([^'\n]*)'"#,
    ]
    let whole = NSRange(location: 0, length: (text as NSString).length)
    var found: [(NSRange, String)] = []
    for pattern in patterns {
      let expression = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
      for match in expression.matches(in: text, range: whole) where match.range(at: 1).location != NSNotFound {
        found.append((match.range(at: 1), (text as NSString).substring(with: match.range(at: 1))))
      }
    }
    return found.sorted { $0.0.location < $1.0.location }
  }

  /// Save As of a document from `old` to `new`: the pictures its relative names point to inside its own `.assets`
  /// folder copied into the new one (the old file and folder are left as they are), and every relative name of a file
  /// that is there made right from the new folder. A picture that cannot be copied is named where it is.
  static func carryPictures(fromDocument old: String, toDocument new: String, in text: String) -> Carried {
    let manager = FileManager.default
    let oldFolder = URL(fileURLWithPath: old).deletingLastPathComponent()
    let newFolder = URL(fileURLWithPath: new).deletingLastPathComponent()
    let oldAssets = real(assetsFolder(forDocument: old)) + "/"
    let newAssets = assetsFolder(forDocument: new)
    var carried = Carried(text: text)
    var copied: [String: String] = [:]
    var edits: [(NSRange, String)] = []
    for target in targets(in: text) {
      var written = target.written
      if written.hasPrefix("<"), written.hasSuffix(">") { written = String(written.dropFirst().dropLast()) }
      guard !written.isEmpty, !written.hasPrefix("/"), !written.hasPrefix("#"), !written.contains(":"),
            let path = written.removingPercentEncoding else { continue }
      let file = URL(fileURLWithPath: path, relativeTo: oldFolder).standardizedFileURL
      guard manager.fileExists(atPath: file.path) else { continue }
      let whole = real(file)
      var replacement: String
      if whole.hasPrefix(oldAssets) {
        if let done = copied[whole] {
          replacement = done
        } else {
          do {
            try manager.createDirectory(at: newAssets, withIntermediateDirectories: true)
            let destination = unused(file.lastPathComponent, in: newAssets)
            try manager.copyItem(at: file, to: destination)
            replacement = encoded(newAssets.lastPathComponent + "/" + destination.lastPathComponent)
          } catch {
            carried.failed += 1
            carried.problem = carried.problem ?? error
            replacement = encoded(relativePath(from: newFolder, to: file))
          }
          copied[whole] = replacement
        }
      } else {
        replacement = encoded(relativePath(from: newFolder, to: file))
      }
      if replacement != target.written { edits.append((target.range, replacement)) }
    }
    let changed = NSMutableString(string: text)
    for (range, replacement) in edits.reversed() { changed.replaceCharacters(in: range, with: replacement) }
    carried.text = changed as String
    return carried
  }

  /// The path from `folder` to `file`, with `..` for each folder to go up.
  static func relativePath(from folder: URL, to file: URL) -> String {
    let from = real(folder).split(separator: "/"), to = real(file).split(separator: "/")
    var common = 0
    while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
    return (Array(repeating: "..", count: from.count - common) + to[common...].map(String.init)).joined(separator: "/")
  }
}
