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

  /// The kinds of file that keeps its pictures in such a folder: Markdown documents, not plain text.
  nonisolated static let markdownExtensions: Set<String> = ["md", "markdown", "mdx"]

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
      case .data(let pasteboard, var type):
        // a GIF beside the others is taken only when it moves
        let gif = NSPasteboard.PasteboardType(UTType.gif.identifier)
        if type != gif, pasteboard.types?.contains(gif) == true, let moving = pasteboard.data(forType: gif),
           let source = CGImageSourceCreateWithData(moving as CFData, nil), CGImageSourceGetCount(source) > 1 {
          type = gif
        }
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
  /// For the tests: how long each write takes at least, as a large picture on a slow disk would.
  nonisolated(unsafe) static var writeDelay: Double = 0
  actor Writer {
    func perform(_ jobs: [Job], for pictures: DocumentPictures) async -> [Result<String, Error>] {
      let delay = DocumentPictures.writeDelay
      if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
      return jobs.map(pictures.perform)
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
    /// What each picture copied, or not copied, is named by now, by the file it was copied from: what a second pass
    /// over a text that changed meanwhile uses, so that no picture is copied twice.
    var copied: [String: String?] = [:]
    /// The links written again, each by its place in the text it was read from: `text` is that text with them made.
    var edits: [(range: NSRange, text: String)] = []
  }

  /// Whether `text` names anything in `folder`, by its whole path, written as it is or percent-encoded, anywhere: what
  /// decides that a folder is kept errs on the side of keeping it.
  static func names(_ folder: URL, in text: String) -> Bool {
    let path = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
    // searched by Foundation, as before, but in the text's own UTF-16: a long text in milliseconds, not most of a second
    let units = text as NSString
    return units.range(of: path).location != NSNotFound
      || units.range(of: encoded(path)).location != NSNotFound
  }

  /// A file's path as a link names it: in `< >` or not, percent-encoded or not. Nil for a web address, a mail address,
  /// a place in the page, or anything else with a scheme.
  static func path(fromTarget written: String) -> String? {
    var target = written
    if target.hasPrefix("<"), target.hasSuffix(">") { target = String(target.dropFirst().dropLast()) }
    guard !target.isEmpty, !target.hasPrefix("#") else { return nil }
    if let colon = target.firstIndex(of: ":"), !target[..<colon].contains("/") { return nil }
    return target.removingPercentEncoding ?? target
  }

  /// A document renamed from `old` to `new` in its folder, its pictures folder with it (`<old name>.assets`, now
  /// `<new name>.assets`): the text with every link that led into the old folder leading into the new one. Only links
  /// whose file is really in that folder are rewritten, as whole targets (targets), never code; the rest is as it was.
  static func renamedPictures(fromDocument old: String, toDocument new: String, in text: String) -> String {
    let folder = URL(fileURLWithPath: old).deletingLastPathComponent()
    let oldName = assetsFolder(forDocument: old).lastPathComponent, newName = assetsFolder(forDocument: new).lastPathComponent
    guard oldName != newName, text.contains(oldName) || text.contains(encoded(oldName)) else { return text }
    let inside = real(assetsFolder(forDocument: old)) + "/"
    var edits: [(NSRange, String)] = []
    for target in targets(in: text) {
      guard let path = Self.path(fromTarget: target.written), !path.hasPrefix("/"),
            real(URL(fileURLWithPath: path, relativeTo: folder)).hasPrefix(inside) else { continue }
      let plain = path.replacingOccurrences(of: oldName, with: newName)
      let rewritten = plain != path ? plain : path.replacingOccurrences(of: encoded(oldName), with: encoded(newName))
      guard rewritten != path else { continue }
      edits.append((target.range, retarget(target.written, with: rewritten)))
    }
    return applying(edits, to: text)
  }

  /// A target written again with `path`, in the form it had: in `< >` when it was.
  private static func retarget(_ written: String, with path: String) -> String {
    written.hasPrefix("<") && written.hasSuffix(">") ? "<\(encoded(path))>" : encoded(path)
  }

  /// The first save of an untitled text to `path`: the pictures of any draft (`drafts` is the drafts folder) that the
  /// text links to, copied into the `.assets` folder beside `path`, under names not taken there, and those links made
  /// relative to the file. Only whole link targets are read (DocumentPictures.targets), never code. A picture that
  /// cannot be copied keeps its whole path. Nothing is moved or deleted.
  static func copyDraftPictures(from drafts: URL, toDocument path: String, in text: String, known: [String: String?] = [:]) -> Carried {
    let manager = FileManager.default
    let prefix = drafts.standardizedFileURL.path + "/"
    let assets = assetsFolder(forDocument: path)
    var carried = Carried(text: text)
    var copied = known
    var edits: [(NSRange, String)] = []
    for target in targets(in: text) {
      guard let file = Self.path(fromTarget: target.written), file.hasPrefix("/") else { continue }
      let whole = URL(fileURLWithPath: file).standardizedFileURL
      guard whole.path.hasPrefix(prefix), whole.deletingLastPathComponent().pathExtension == "assets",
            manager.fileExists(atPath: whole.path) else { continue }
      if copied[whole.path] == nil {
        do {
          try manager.createDirectory(at: assets, withIntermediateDirectories: true)
          let destination = unused(whole.lastPathComponent, in: assets)
          try manager.copyItem(at: whole, to: destination)
          copied[whole.path] = .some(assets.lastPathComponent + "/" + destination.lastPathComponent)
        } catch {
          carried.failed += 1
          carried.problem = carried.problem ?? error
          copied[whole.path] = .some(nil)
        }
      }
      if let relative = copied[whole.path] ?? nil { edits.append((target.range, retarget(target.written, with: relative))) }
    }
    carried.text = applying(edits, to: text)
    carried.copied = copied
    carried.edits = edits.map { (range: $0.0, text: $0.1) }
    return carried
  }

  /// Save As of a document from `old` to `new`: the pictures its relative links point to inside its own `.assets`
  /// folder copied into the new one (the old file and folder are left as they are), and every relative link to a file
  /// that is there made right from the new folder. A picture that cannot be copied is linked where it is.
  static func carryPictures(fromDocument old: String, toDocument new: String, in text: String, known: [String: String?] = [:]) -> Carried {
    let manager = FileManager.default
    let oldFolder = URL(fileURLWithPath: old).deletingLastPathComponent()
    let newFolder = URL(fileURLWithPath: new).deletingLastPathComponent()
    let oldAssets = real(assetsFolder(forDocument: old)) + "/"
    let newAssets = assetsFolder(forDocument: new)
    var carried = Carried(text: text)
    var copied: [String: String] = known.compactMapValues { $0 }
    var edits: [(NSRange, String)] = []
    for target in targets(in: text) {
      guard let path = Self.path(fromTarget: target.written), !path.hasPrefix("/") else { continue }
      let file = URL(fileURLWithPath: path, relativeTo: oldFolder).standardizedFileURL
      guard manager.fileExists(atPath: file.path) else { continue }
      let whole = real(file)
      let replacement: String
      if let done = copied[whole] {
        replacement = done
      } else if whole.hasPrefix(oldAssets) {
        do {
          try manager.createDirectory(at: newAssets, withIntermediateDirectories: true)
          let destination = unused(file.lastPathComponent, in: newAssets)
          try manager.copyItem(at: file, to: destination)
          replacement = newAssets.lastPathComponent + "/" + destination.lastPathComponent
        } catch {
          carried.failed += 1
          carried.problem = carried.problem ?? error
          replacement = relativePath(from: newFolder, to: file)
        }
        copied[whole] = replacement
      } else {
        replacement = relativePath(from: newFolder, to: file)
      }
      if replacement != path { edits.append((target.range, retarget(target.written, with: replacement))) }
    }
    carried.text = applying(edits, to: text)
    carried.copied = copied
    carried.edits = edits.map { (range: $0.0, text: $0.1) }
    return carried
  }

  static func applying(_ edits: [(NSRange, String)], to text: String) -> String {
    let changed = NSMutableString(string: text)
    for (range, replacement) in edits.sorted(by: { $0.0.location > $1.0.location }) { changed.replaceCharacters(in: range, with: replacement) }
    return changed as String
  }

  // MARK: link targets

  /// The places in `text` that name a file as a whole target: a link's or a picture's destination (in `< >`, or with
  /// its parentheses balanced, with or without a title after it), a reference definition's, and an HTML img's src.
  /// Never in a code block or in inline code.
  static func targets(in text: String) -> [(range: NSRange, written: String)] {
    let ns = text as NSString
    var found: [(range: NSRange, written: String)] = []
    for line in MarkdownHighlighter.scan(ns) {
      switch line.kind {
      case .fenceOpen, .fenceClose, .fencedCode, .indentedCode: continue
      default: break
      }
      let range = line.range
      guard range.length > 0 else { continue }
      let code = inlineCode(in: ns, range: range)
      func inCode(_ at: Int) -> Bool { code.contains { NSLocationInRange(at, $0) } }
      var place = range.location
      let end = NSMaxRange(range)
      // a reference definition: [label]: target
      if let match = referenceDefinition.firstMatch(in: text, range: range), match.range.location == range.location,
         let target = destination(in: ns, from: NSMaxRange(match.range), end: end) {
        found.append((target, ns.substring(with: target)))
      }
      // link and picture destinations: ](target
      while place < end - 1 {
        let opening = ns.range(of: "](", options: [], range: NSRange(location: place, length: end - place))
        guard opening.location != NSNotFound else { break }
        place = NSMaxRange(opening)
        guard !inCode(opening.location), let target = destination(in: ns, from: place, end: end) else { continue }
        found.append((target, ns.substring(with: target)))
        place = NSMaxRange(target)
      }
      for match in imageSource.matches(in: text, range: range) where !inCode(match.range.location) {
        let value = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
        if value.location != NSNotFound, value.length > 0 { found.append((value, ns.substring(with: value))) }
      }
    }
    return found.sorted { $0.range.location < $1.range.location }
  }

  private static let referenceDefinition = try! NSRegularExpression(pattern: #"^ {0,3}(?:> ?)*\[[^\]\n]+\]:[ \t]*"#)
  private static let imageSource = try! NSRegularExpression(pattern: #"<img\b[^>]*?\bsrc\s*=\s*(?:"([^"\n]*)"|'([^'\n]*)')"#, options: [.caseInsensitive])

  /// A destination starting at `from` (spaces before it skipped): `<...>`, or up to a space or the parenthesis that
  /// closes the link, its own parentheses balanced, backslash escapes stepped over.
  private static func destination(in ns: NSString, from: Int, end: Int) -> NSRange? {
    var at = from
    while at < end, [0x20, 0x09].contains(ns.character(at: at)) { at += 1 }
    guard at < end else { return nil }
    if ns.character(at: at) == 0x3C {   // <
      let close = ns.range(of: ">", options: [], range: NSRange(location: at, length: end - at))
      return close.location == NSNotFound ? nil : NSRange(location: at, length: NSMaxRange(close) - at)
    }
    let start = at
    var depth = 0
    while at < end {
      let unit = ns.character(at: at)
      if unit == 0x5C, at + 1 < end { at += 2; continue }   // \
      if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D { break }
      if unit == 0x28 { depth += 1 }
      if unit == 0x29 {
        if depth == 0 { break }
        depth -= 1
      }
      at += 1
    }
    return at > start ? NSRange(location: start, length: at - start) : nil
  }

  /// The inline code spans of a line: a run of backticks to the next run as long.
  private static func inlineCode(in ns: NSString, range: NSRange) -> [NSRange] {
    var spans: [NSRange] = []
    var at = range.location
    let end = NSMaxRange(range)
    func run(_ from: Int) -> Int {
      var to = from
      while to < end, ns.character(at: to) == 0x60 { to += 1 }
      return to - from
    }
    while at < end {
      guard ns.character(at: at) == 0x60 else { at += 1; continue }
      let length = run(at)
      var look = at + length
      var closed: Int?
      while look < end {
        if ns.character(at: look) == 0x60 {
          let other = run(look)
          if other == length { closed = look; break }
          look += other
        } else {
          look += 1
        }
      }
      if let closed {
        spans.append(NSRange(location: at, length: closed + length - at))
        at = closed + length
      } else {
        at += length
      }
    }
    return spans
  }

  /// The path from `folder` to `file`, with `..` for each folder to go up.
  static func relativePath(from folder: URL, to file: URL) -> String {
    let from = real(folder).split(separator: "/"), to = real(file).split(separator: "/")
    var common = 0
    while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
    return (Array(repeating: "..", count: from.count - common) + to[common...].map(String.init)).joined(separator: "/")
  }
}
