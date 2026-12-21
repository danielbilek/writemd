/* The files Quick Open lists (QuickOpen.swift): the recent files and the Markdown and text files around the document
   in front (its folder, and the window's open folder or the folders just above), read off the main thread with a cap,
   and the fuzzy match that finds them as the person types. */
import Foundation

/// A file Quick Open can list.
nonisolated struct QuickOpenFile: Sendable, Equatable {
  var path: String
  /// Its name alone, as it is written.
  var name: String
  /// Where it is shown beside the name: its folders under the folder listed, or that folder's own name; for a recent
  /// file elsewhere, its folder with the home folder as ~.
  var folder: String
  /// Its place among the recent files, the most recent at 0; nil for a file that is not one of them.
  var recency: Int?
  /// Its place in the list it was read in, alphabetical for a folder's files: the last word between two that match as
  /// well.
  var order: Int
  /// A file of the folder that is a recent file too: it is listed under Recent alone.
  var listedAsRecent = false
  /// When it was last changed, in seconds since 2001: with nothing typed, the newest is listed first.
  var modified: Double = 0
  /// Its place among the folder's files by that date, the newest at 0: worked out once, as it is read.
  var newest = 0
  /// The name as the match reads it: one code for each of its characters, lower case and without accents, with the top
  /// bit set where a word starts.
  var nameCodes: [UInt32]
  /// The way it is matched by after its name: where it is shown to be and the name together, without the listed
  /// folder's own name; read the same way. The name's codes start at `nameAt`.
  var pathCodes: [UInt32]
  var nameAt: Int
}

/// A line of the list: a group's name, or a file with the characters of its name that the query's letters are on.
nonisolated enum QuickOpenRow: Equatable, Sendable {
  case group(String)
  case file(QuickOpenFile, marked: [Int])

  var file: QuickOpenFile? {
    if case .file(let file, _) = self { return file }
    return nil
  }
}

/// Where Quick Open reads for a document: the folder read whole (the window's open folder when the document is in it,
/// else the document's own folder), the document's folder read first in it so that the cap never leaves it out, and
/// the folders just above the document's whose own files are listed too. The files are shown under `root` (the open
/// folder, or the document's), or under the top folder above it that has files of its own listed.
nonisolated struct QuickOpenScope: Sendable, Equatable {
  var walked: URL
  var first: URL?
  var above: [URL]
  var root: URL
  /// What a reading of it is known by: the list of another scope is never shown.
  var key: String { ([walked, first].compactMap { $0?.path } + above.map(\.path)).joined(separator: "\n") }

  /// A folder of its own, read whole.
  init(folder: URL) {
    walked = folder
    first = nil
    above = []
    root = folder
  }

  init(walked: URL, first: URL?, above: [URL], root: URL) {
    self.walked = walked
    self.first = first
    self.above = above
    self.root = root
  }
}

/// What was read for a document: the recent files that are still there, and the files in its folder.
nonisolated struct QuickOpenReading: Sendable {
  /// The folder the files are shown under; nil for an untitled text, which has none.
  var folder: String?
  /// The scope it was read for (QuickOpenScope.key); nil for an untitled text.
  var scope: String?
  /// The folder's name, as the list's second group is named by it.
  var folderName: String
  /// In alphabetical order.
  var files: [QuickOpenFile]
  /// The most recent first.
  var recents: [QuickOpenFile]
}

/// How well one file matches a query.
nonisolated struct QuickOpenMatch: Sendable, Equatable {
  /// Higher is a better match.
  var score: Int
  /// The characters of the name, by their place, that the query's letters are on.
  var marked: [Int]
}

nonisolated enum QuickOpenFiles {
  /// The files listed, by their extension.
  static let extensions: Set<String> = ["md", "markdown", "txt", "mdx"]
  /// At most this many files are listed, and only from folders this deep under the document's.
  static let cap = 10_000, maxDepth = 8
  /// A file whose name matches comes before one that only its way does, however well.
  static let nameBonus = 1000
  /// The top bit of a code, set where a word starts.
  static let wordStart: UInt32 = 0x8000_0000
  /// How long a reading waits before it starts, for the tests to make a disk slow. 0 in the app.
  nonisolated(unsafe) static var readDelay: TimeInterval = 0
  /// How many folders above the document's have their own files listed, when the window has no open folder around it.
  static let foldersAbove = 2

  // MARK: where to read

  /// Where Quick Open reads for the document at `document` in a window whose open folder is `openFolder`: the open
  /// folder when the document is in it, or else the document's folder and the files of up to `foldersAbove` folders
  /// above it. Never the home folder or a folder above it, a disk's top folder, or the temporary folder: those are
  /// read only when the document is in them itself, as before. Nil for an untitled text.
  static func scope(document: String?, openFolder: URL?, home: String = NSHomeDirectory(), temporary: String = NSTemporaryDirectory()) -> QuickOpenScope? {
    guard let document else { return nil }
    let folder = URL(fileURLWithPath: document).deletingLastPathComponent().standardizedFileURL
    let limits = [home, temporary].map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    func tooWide(_ path: String) -> Bool {
      if path == "/" { return true }
      // a disk's top folder
      let parts = (path as NSString).pathComponents
      if parts.count <= 3, parts.count >= 2, parts[1] == "Volumes" { return true }
      return limits.contains { $0 == path || $0.hasPrefix(path.hasSuffix("/") ? path : path + "/") }
    }
    if let open = openFolder?.standardizedFileURL, folder.path == open.path || folder.path.hasPrefix(open.path + "/"), !tooWide(open.path) {
      return QuickOpenScope(walked: open, first: folder.path == open.path ? nil : folder, above: [], root: open)
    }
    var above: [URL] = []
    var at = folder
    while above.count < foldersAbove {
      let up = at.deletingLastPathComponent().standardizedFileURL
      guard up.path != at.path, !tooWide(up.path) else { break }
      above.append(up)
      at = up
    }
    return QuickOpenScope(walked: folder, first: nil, above: above, root: folder)
  }

  static func isWordStart(_ code: UInt32) -> Bool { code & wordStart != 0 }

  // MARK: reading

  /// The recent files `recent` that can still be read, the most recent first, and the files in `folder` in alphabetical
  /// order: at most `cap` of them, from at most `maxDepth` folders deep. Reads the disk, so it is called off the main
  /// thread.
  static func read(folder: URL?, recent: [RecentFile], cap: Int = QuickOpenFiles.cap, maxDepth: Int = QuickOpenFiles.maxDepth) -> QuickOpenReading {
    read(scope: folder.map(QuickOpenScope.init(folder:)), recent: recent, cap: cap, maxDepth: maxDepth)
  }

  /// The same for a document's scope: its folder first, then the rest of the folder read whole, then the files of the
  /// folders above. A file is listed once, however it was met.
  static func read(scope: QuickOpenScope?, recent: [RecentFile], cap: Int = QuickOpenFiles.cap, maxDepth: Int = QuickOpenFiles.maxDepth) -> QuickOpenReading {
    if readDelay > 0 { Thread.sleep(forTimeInterval: readDelay) }
    var folding = QuickOpenFolding()
    // the files of the folders above, read first: they are few, and the files are shown under the top folder that has
    // any, or under the folder read whole when none has
    var aboveFiles: [URL] = []
    var top = scope?.root
    for folder in scope?.above ?? [] {
      let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
      let files = entries.filter { entry in
        extensions.contains(entry.pathExtension.lowercased()) && (try? entry.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
      }
      if !files.isEmpty { top = folder }
      aboveFiles += files
    }
    let root = top?.standardizedFileURL.path
    let folderName = root.map { name -> String in
      let last = (name as NSString).lastPathComponent
      return last.isEmpty || last == "/" ? (name as NSString).abbreviatingWithTildeInPath : last
    } ?? ""
    var files: [(key: String, file: QuickOpenFile)] = []
    if let scope, let root {
      var seen = Set<String>()
      func add(_ entry: URL) -> Bool {
        if files.count == cap { return false }
        let path = entry.standardizedFileURL.path
        guard seen.insert(path).inserted else { return true }
        var found = file(path: path, name: entry.lastPathComponent, root: root, folderName: folderName, recency: nil, folding: &folding)
        found.modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
        files.append((path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path, found))
        return true
      }
      let depth = { (folder: URL) in max(0, folder.standardizedFileURL.pathComponents.count - scope.walked.standardizedFileURL.pathComponents.count) }
      if let first = scope.first { walk(first, maxDepth: maxDepth, keys: [.contentModificationDateKey], visit: add) }
      walk(scope.walked, maxDepth: maxDepth + (scope.first.map(depth) ?? 0), skipping: scope.first, keys: [.contentModificationDateKey], visit: add)
      for entry in aboveFiles where !add(entry) { break }
    }
    files.sort { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    var recents: [QuickOpenFile] = []
    for entry in recent where FileManager.default.isReadableFile(atPath: entry.path) {
      recents.append(file(path: URL(fileURLWithPath: entry.path).standardizedFileURL.path, name: entry.name, root: root, folderName: folderName, recency: recents.count, folding: &folding))
    }
    let recentPaths = Set(recents.map(\.path))
    // each file's place by its date, the newest first; alphabetical between two of the same date
    let byDate = files.indices.sorted { files[$0].file.modified > files[$1].file.modified || (files[$0].file.modified == files[$1].file.modified && $0 < $1) }
    for (place, index) in byDate.enumerated() { files[index].file.newest = place }
    return QuickOpenReading(
      folder: root, scope: scope?.key, folderName: folderName,
      files: files.enumerated().map { var file = $0.element.file; file.order = $0.offset; file.listedAsRecent = recentPaths.contains(file.path); return file },
      recents: recents.map { var file = $0; file.order = file.recency ?? 0; return file })
  }

  /// The Markdown and text files under `folder`, at most `maxDepth` folders deep, each handed to `visit` as it is met,
  /// until `visit` says to stop. Dot files and dot folders (.git, .obsidian), the app's picture folders and folders that
  /// are only links to one (which may lead round in a circle) are not looked into: Quick Open and the search in the
  /// folder (FolderSearch.swift) read a folder alike. Reads the disk, so it is called off the main thread.
  /// `skipping`: a folder under it not looked into (read already). `keys`: what else to fetch with each entry.
  static func walk(_ folder: URL, maxDepth: Int = .max, skipping: URL? = nil, keys extra: [URLResourceKey] = [], visit: (URL) -> Bool) {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
    let skipped = skipping.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
    guard let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys) + extra, options: [.skipsPackageDescendants]) else { return }
    for case let entry as URL in entries {
      let name = entry.lastPathComponent
      if name.hasPrefix(".") {
        entries.skipDescendants()
        continue
      }
      // read from what the enumerator fetched with the entry
      let values = try? entry.resourceValues(forKeys: keys)
      if values?.isDirectory ?? false {
        if values?.isSymbolicLink ?? false || name.lowercased().hasSuffix(".assets") || entries.level > maxDepth { entries.skipDescendants() }
        else if let skipped, entry.resolvingSymlinksInPath().standardizedFileURL.path == skipped { entries.skipDescendants() }
        continue
      }
      guard extensions.contains(entry.pathExtension.lowercased()) else { continue }
      if !visit(entry) { return }
    }
  }

  /// A file as the list shows and matches it. `root`: the folder listed, which a recent file may be outside of.
  /// Shown beside the name is where the file is: its folders under the folder listed, or that folder's own name; for a
  /// recent file elsewhere, its folder with the home folder as ~. The way it is matched by after its name is the same
  /// without the listed folder's own name: that is every file's there, and would find them all.
  private static func file(path: String, name: String, root: String?, folderName: String, recency: Int?, folding: inout QuickOpenFolding) -> QuickOpenFile {
    let parent = (path as NSString).deletingLastPathComponent
    let folder: String, way: String
    if let root, parent == root {
      folder = folderName
      way = name
    } else if let root, parent.hasPrefix(root + "/") {
      let under = String(parent.dropFirst(root.count + 1))
      folder = folderName + "/" + under
      way = under + "/" + name
    } else {
      folder = (parent as NSString).abbreviatingWithTildeInPath
      way = folder + "/" + name
    }
    let nameFolded = folding.merged(name), pathFolded = folding.merged(way)
    return QuickOpenFile(path: path, name: name, folder: folder, recency: recency, order: 0,
                         nameCodes: nameFolded, pathCodes: pathFolded, nameAt: pathFolded.count - nameFolded.count)
  }

  // MARK: the list

  /// The query as the match reads it: its letters only, for where a word starts in it is nothing to the match.
  static func pattern(_ query: String) -> [UInt32] {
    var folding = QuickOpenFolding()
    return folding.merged(query).map { $0 & ~wordStart }
  }

  /// The list for `query`: the recent files that match, the best first, under "Recent", then the folder's files that
  /// match and are not recent ones, under "In <folder>". Among equal matches a more recent file comes first. With
  /// nothing typed, the folder's files are listed the newest first.
  static func rows(for query: String, of reading: QuickOpenReading) -> [QuickOpenRow] {
    let pattern = Self.pattern(query)
    let scratch = Scratch()
    var recent: [(score: Int, order: Int, row: QuickOpenRow)] = [], near: [(score: Int, order: Int, row: QuickOpenRow)] = []
    for file in reading.recents {
      guard let found = match(pattern, file, scratch: scratch) else { continue }
      recent.append((found.score, file.recency ?? file.order, .file(file, marked: found.marked)))
    }
    // a file of the folder that is a recent file is listed once, under Recent
    for file in reading.files where !file.listedAsRecent {
      guard let found = match(pattern, file, scratch: scratch) else { continue }
      // with nothing typed, the newest first
      near.append((found.score, pattern.isEmpty ? file.newest : file.order, .file(file, marked: found.marked)))
    }
    // the places alone are put in order, not the rows with their files
    func sorted(_ found: [(score: Int, order: Int, row: QuickOpenRow)]) -> [QuickOpenRow] {
      found.indices.sorted { found[$0].score > found[$1].score || (found[$0].score == found[$1].score && found[$0].order < found[$1].order) }
        .map { found[$0].row }
    }
    let recentRows = sorted(recent), nearRows = sorted(near)
    return (recentRows.isEmpty ? [] : [.group("Recent")] + recentRows)
      + (nearRows.isEmpty ? [] : [.group("In " + reading.folderName)] + nearRows)
  }

  // MARK: matching

  /// Room to match a text in, used again for each file of a list: ten thousand files are not matched through ten
  /// thousand little arrays.
  final class Scratch {
    var left: [Int] = [], right: [Int] = [], first: [Int] = [], second: [Int] = [], best: [Int] = []
  }

  /// Whether the query's letters are all in the file, in order, in its name or else in its way: by their codes, so
  /// without regard to case and accents, and with any of " -_./" matching any other. A name match scores `nameBonus`
  /// over one found only in the way.
  static func match(_ pattern: [UInt32], _ file: QuickOpenFile, scratch: Scratch) -> QuickOpenMatch? {
    guard !pattern.isEmpty else { return QuickOpenMatch(score: 0, marked: []) }
    if places(of: pattern, in: file.nameCodes, scratch: scratch) {
      return QuickOpenMatch(score: nameBonus + score(scratch.best, of: file.nameCodes), marked: scratch.best)
    }
    guard places(of: pattern, in: file.pathCodes, scratch: scratch) else { return nil }
    // only the letters that fell on the name are marked: the others fell on its folder
    let onName = scratch.best.filter { $0 >= file.nameAt }.map { $0 - file.nameAt }
    return QuickOpenMatch(score: score(scratch.best, of: file.pathCodes), marked: onName)
  }

  /// The same for one file, with room of its own.
  static func match(_ pattern: [UInt32], _ file: QuickOpenFile) -> QuickOpenMatch? { match(pattern, file, scratch: Scratch()) }

  /// Whether the query's letters are all in `codes`, in order. The places found are copied into `scratch.best`.
  static func places(of pattern: [UInt32], in codes: [UInt32], scratch: Scratch) -> Bool {
    guard !pattern.isEmpty else {
      scratch.best.removeAll()
      return true
    }
    // from the left: each letter the first there is after the one before it
    var left = scratch.left
    left.removeAll(keepingCapacity: true)
    var at = 0
    for letter in pattern {
      guard let found = earliest(letter, in: codes, from: at) else { return false }
      left.append(found)
      at = found + 1
    }
    // from the right: each letter the last there is before the one after it; they are all there, as the left pass found
    var right = scratch.right
    right.removeAll(keepingCapacity: true)
    right.append(contentsOf: repeatElement(0, count: pattern.count))
    var before = codes.count
    for index in stride(from: pattern.count - 1, through: 0, by: -1) {
      let found = latest(pattern[index], in: codes, upTo: before) ?? before
      right[index] = found
      before = found
    }
    // each letter the first there is after the one before it, which is where it is or nearer to it: a run of letters
    func drawnTogether(_ places: [Int], into kept: inout [Int]) -> Int {
      kept.removeAll(keepingCapacity: true)
      kept.append(contentsOf: places)
      for index in 1..<pattern.count {
        kept[index] = earliest(pattern[index], in: codes, from: kept[index - 1] + 1) ?? kept[index]
      }
      return score(kept, of: codes)
    }
    var best = left, bestScore = score(left, of: codes)
    let rightScore = score(right, of: codes)
    if rightScore > bestScore { best = right; bestScore = rightScore }
    var first = scratch.first, second = scratch.second
    let firstScore = drawnTogether(left, into: &first), secondScore = drawnTogether(right, into: &second)
    if firstScore > bestScore { best = first; bestScore = firstScore }
    if secondScore > bestScore { best = second }
    scratch.left = left; scratch.right = right; scratch.first = first; scratch.second = second
    // copied, so that the list's line keeps its places when the room is used again
    scratch.best.removeAll(keepingCapacity: true)
    scratch.best.append(contentsOf: best)
    return true
  }

  /// The places of the pattern's letters in `codes`, in order, or nil when they are not all there: for one text.
  static func places(of pattern: [UInt32], in codes: [UInt32]) -> [Int]? {
    let scratch = Scratch()
    return places(of: pattern, in: codes, scratch: scratch) ? scratch.best : nil
  }

  /// A letter, a word it starts, and the run of letters next to each other count for it; the letters skipped between
  /// two of the pattern's against it, up to eight.
  static func score(_ places: [Int], of codes: [UInt32]) -> Int {
    var score = 0, previous = -2
    for place in places {
      score += 1
      if isWordStart(codes[place]) { score += 8 }
      if place == previous + 1 {
        score += 5
      } else if previous >= 0 {
        score -= min(place - previous - 1, 8)
      }
      previous = place
    }
    return score
  }

  private static func earliest(_ letter: UInt32, in codes: [UInt32], from start: Int) -> Int? {
    var at = max(0, start)
    while at < codes.count {
      if same(codes[at], letter) { return at }
      at += 1
    }
    return nil
  }

  private static func latest(_ letter: UInt32, in codes: [UInt32], upTo end: Int) -> Int? {
    var at = min(end, codes.count) - 1
    while at >= 0 {
      if same(codes[at], letter) { return at }
      at -= 1
    }
    return nil
  }

  private static let separators: Set<UInt32> = [32, 45, 46, 47, 95]   // space, -, ., /, _
  /// `one` is a code of a text, with perhaps the top bit; `other` one of the query, without.
  private static func same(_ one: UInt32, _ other: UInt32) -> Bool {
    let letter = one & ~wordStart
    return letter == other || (separators.contains(letter) && separators.contains(other))
  }
}

/// Folds text as the match reads it: each character one code, lower case and without accents, so that "zprava" finds
/// "Zpráva.md", with the top bit set where a word starts. It keeps a table of the characters it has met, so that a
/// folder of many files is folded quickly.
nonisolated struct QuickOpenFolding: Sendable {
  private var codes: [UInt32: UInt32] = [:]

  mutating func merged(_ text: String) -> [UInt32] {
    var codes: [UInt32] = []
    codes.reserveCapacity(text.count)
    var previousWord = false, previousUpper = false
    for character in text {
      // a letter with its accents is the letter itself, without the marks on it
      let scalars = character.unicodeScalars
      var base = scalars.first ?? " "
      if Self.isMark(base) || scalars.count > 1 {
        base = scalars.first { !Self.isMark($0) } ?? base
      }
      let word = Self.isWord(base), upper = base.properties.isUppercase
      // a word starts at its first letter or digit only: at the start, after anything else, or at a capital after a small letter
      let starts = word && (codes.isEmpty || !previousWord || (upper && !previousUpper))
      codes.append(code(base) | (starts ? QuickOpenFiles.wordStart : 0))
      previousWord = word
      previousUpper = upper
    }
    return codes
  }

  /// The same as two lists: the codes without the top bit, and where the words start.
  func fold(_ text: String) -> (codes: [UInt32], starts: [Bool]) {
    var folding = self
    let merged = folding.merged(text)
    return (merged.map { $0 & ~QuickOpenFiles.wordStart }, merged.map(QuickOpenFiles.isWordStart))
  }

  /// The character's code: its lower case without accents, as one character; the first of what it folds to when that
  /// is more than one (an İ that lower-cases to two), and nothing when it folds to nothing (a lone accent).
  private mutating func code(_ scalar: Unicode.Scalar) -> UInt32 {
    if let known = codes[scalar.value] { return known }
    let folded = String(scalar).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    let code = folded.unicodeScalars.first?.value ?? 0
    codes[scalar.value] = code
    return code
  }

  private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
    [.nonspacingMark, .spacingMark, .enclosingMark].contains(scalar.properties.generalCategory)
  }

  private static func isWord(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber:
      return true
    default:
      return false
    }
  }
}
