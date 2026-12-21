/* The search in the folder (FolderSearchView.swift): the Markdown and text files of the folder the Files view shows,
   read as Quick Open reads a folder (QuickOpenFiles.walk), each searched by the find panel's rules (FindController), away
   from the main thread. What it finds is handed back a few files at a time, as it is found, and the search stops at a
   cap. A document open in a window is searched as its text is in the editor, not as it is on disk. */
import Foundation

/// One match, as its line shows it.
nonisolated struct FolderSearchHit: Sendable, Equatable {
  /// Where the match is in the file's text.
  var range: NSRange
  /// The match's line, cut around the match so that it fits one line of the sidebar.
  var line: String
  /// Where the match is in `line`.
  var mark: NSRange
}

/// What one file has: its matches in order, at most `FolderSearch.perFileCap` of them, and whether it has more.
nonisolated struct FolderSearchFile: Sendable, Equatable {
  var path: String
  var hits: [FolderSearchHit]
  var more: Bool
}

/// A search to make: what is looked for, where, and in which texts.
nonisolated struct FolderSearchJob: Sendable {
  /// The folder, as the Files view names it, and the same with links followed: the results name files under the first,
  /// the texts of open documents are found by the second.
  var root: String
  var rootReal: String
  /// The files to search; nil with no `folders`: every file in the folder, which is listed first.
  var paths: [String]?
  /// Folders that changed on disk: the files directly in them are listed again and searched, with `paths`.
  var folders: [String]?
  var pattern: String
  var options: NSRegularExpression.Options
  /// The texts of the documents open in windows, by their path with links followed (under `rootReal`).
  var texts: [String: String]
  /// The most matches to find in all.
  var limit: Int
}

/// What a search hands back as it goes: the files it found matches in since the last time, the files it has searched
/// (for a search of some files, those whose old results go), and at its end whether it stopped at the cap.
nonisolated struct FolderSearchBatch: Sendable {
  var files: [FolderSearchFile] = []
  var searched: [String] = []
  /// The folder's files, once they were listed (a search of every file lists them first).
  var listed: [String]?
  /// The files left out because they are larger than `FolderSearch.sizeCap`.
  var tooLarge: [String] = []
  var done = false
  /// The search stopped at its cap: there are more matches than it kept.
  var stopped = false
}

nonisolated enum FolderSearch {
  /// The most matches a search keeps, and the most one file shows.
  static let cap = 5_000, perFileCap = 200
  /// A file larger than this is left out, and the view says so.
  static let sizeCap = 10 * 1024 * 1024
  /// The most files a folder is searched in.
  static let fileCap = 100_000
  /// How often what was found is handed back, at most, while the search goes on: in seconds.
  static let deliveryInterval: TimeInterval = 0.05
  /// For the tests: a pause before each file is searched, as a slow disk would make. 0 in the app.
  nonisolated(unsafe) static var fileDelay: TimeInterval = 0

  /// The folder's Markdown and text files, as Quick Open reads a folder, in the order a person reads them.
  static func files(in root: String) -> [String] {
    var found: [String] = []
    let real = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
    QuickOpenFiles.walk(URL(fileURLWithPath: root, isDirectory: true)) { entry in
      // as the folder is named, not as the disk names it (/var, not /private/var)
      let path = entry.standardizedFileURL.path
      let under = path.hasPrefix(root + "/") ? root.count : path.hasPrefix(real + "/") ? real.count : path.count - entry.lastPathComponent.count - 1
      found.append(root + path.dropFirst(under))
      return found.count < fileCap
    }
    return sorted(found)
  }

  /// Paths in the order the results show them, which is the Files view's: folder by folder, a folder's folders before
  /// its files, each alphabetical as Finder sorts.
  static func sorted(_ paths: [String]) -> [String] {
    paths.map { ($0, $0.split(separator: "/", omittingEmptySubsequences: false)) }.sorted { one, other in
      comesFirst(one.1, other.1)
    }.map(\.0)
  }

  static func comesFirst(_ path: String, _ other: String) -> Bool {
    comesFirst(path.split(separator: "/", omittingEmptySubsequences: false), other.split(separator: "/", omittingEmptySubsequences: false))
  }

  private static func comesFirst(_ one: [Substring], _ other: [Substring]) -> Bool {
    var index = 0
    while index < one.count, index < other.count, one[index] == other[index] { index += 1 }
    guard index < one.count, index < other.count else { return one.count < other.count }
    // a folder (more after it) before a file
    let oneFolder = index < one.count - 1, otherFolder = index < other.count - 1
    if oneFolder != otherFolder { return oneFolder }
    return one[index].localizedStandardCompare(other[index]) == .orderedAscending
  }

  /// The Markdown and text files directly in `folder`, for a folder that changed on disk.
  static func filesDirectly(in folder: String) -> [String] {
    let url = URL(fileURLWithPath: folder, isDirectory: true)
    let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
    return entries.filter { entry in
      QuickOpenFiles.extensions.contains(entry.pathExtension.lowercased())
        && (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true
    }.map { folder + "/" + $0.lastPathComponent }
  }

  /// Whether a folder that changed is one whose files are searched: under the folder, and not in a dot folder or a
  /// pictures folder.
  static func isSearched(folder: String, under root: String) -> Bool {
    guard folder == root || folder.hasPrefix(root + "/") else { return false }
    let below = folder.dropFirst(root.count).split(separator: "/")
    return !below.contains { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".assets") }
  }

  /// The text of a file on disk; nil when it cannot be read as UTF-8 text. `large`: it is over the size cap, and was
  /// not read.
  static func read(_ path: String) -> (text: String?, large: Bool) {
    let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
    if size > sizeCap { return (nil, true) }
    return (try? String(contentsOfFile: path, encoding: .utf8), false)
  }

  /// The matches in `text`, at most `limit`, each with its line. Stops when the task is cancelled.
  static func hits(in text: String, regex: NSRegularExpression, limit: Int) -> (hits: [FolderSearchHit], more: Bool) {
    let string = text as NSString
    var hits: [FolderSearchHit] = [], more = false
    regex.enumerateMatches(in: text, options: FindController.matching, range: NSRange(location: 0, length: string.length)) { match, _, stop in
      guard let range = match?.range, range.length > 0 else { return }
      if hits.count >= limit || Task.isCancelled {
        more = hits.count >= limit
        stop.pointee = true
        return
      }
      let (line, mark) = snippet(of: range, in: string)
      hits.append(FolderSearchHit(range: range, line: line, mark: mark))
    }
    return (hits, more)
  }

  /// How much of a line is kept before the match, and after it: little before, so that the match is in sight in a
  /// narrow sidebar.
  static let before = 12, after = 160

  /// The match's line, cut so that the match is near its start: the space at the line's start goes, and a long line
  /// loses what is far before the match (an ellipsis says so) and far after it.
  static func snippet(of range: NSRange, in text: NSString) -> (String, NSRange) {
    let lineRange = text.lineRange(for: NSRange(location: range.location, length: 0))
    var start = lineRange.location
    var end = NSMaxRange(lineRange)
    // the line's end without its line break
    while end > start, let scalar = Unicode.Scalar(text.character(at: end - 1)), CharacterSet.newlines.contains(scalar) { end -= 1 }
    while start < range.location, let scalar = Unicode.Scalar(text.character(at: start)), CharacterSet.whitespaces.contains(scalar) { start += 1 }
    var prefix = ""
    // cut only when it saves more than a word or two
    if range.location - start > before + 10 {
      // from a word's start near the cut, so that the line does not begin in the middle of a word
      var cut = range.location - before
      let floor = max(start, cut - 8)
      while cut > floor, let scalar = Unicode.Scalar(text.character(at: cut - 1)), !CharacterSet.whitespaces.contains(scalar) { cut -= 1 }
      start = text.rangeOfComposedCharacterSequence(at: cut).location
      prefix = "…"
    }
    let matchEnd = min(NSMaxRange(range), end)
    var stop = max(matchEnd, min(end, matchEnd + after))
    if stop < end { stop = NSMaxRange(text.rangeOfComposedCharacterSequence(at: stop - 1)) }
    let line = prefix + text.substring(with: NSRange(location: start, length: stop - start))
    let markStart = (prefix as NSString).length + range.location - start
    return (line, NSRange(location: markStart, length: max(0, matchEnd - range.location)))
  }

  /// How many files are searched at a time, and by how many workers.
  static let chunkSize = 64, workers = 4

  /// What one file has, as a worker found it.
  struct Outcome: Sendable {
    var hits: [FolderSearchHit] = []
    var more = false
    var large = false
  }

  /// The files of `chunk` searched by a few workers at once, each at most `perFileCap` matches: their outcomes in the
  /// chunk's order.
  static func search(_ chunk: [String], job: FolderSearchJob, regex: NSRegularExpression) -> [Outcome] {
    let box = OutcomeBox(count: chunk.count)
    DispatchQueue.concurrentPerform(iterations: min(workers, chunk.count)) { worker in
      var index = worker
      while index < chunk.count {
        let path = chunk[index]
        if fileDelay > 0 { usleep(useconds_t(fileDelay * 1_000_000)) }
        let outcome: Outcome = autoreleasepool {
          var outcome = Outcome()
          let text: String?
          if !job.texts.isEmpty, let open = job.texts[job.rootReal + path.dropFirst(job.root.count)] {
            text = open
          } else {
            let read = read(path)
            outcome.large = read.large
            text = read.text
          }
          if let text { (outcome.hits, outcome.more) = hits(in: text, regex: regex, limit: perFileCap) }
          return outcome
        }
        box.set(index, outcome)
        index += workers
      }
    }
    return box.outcomes
  }

  /// Searches the job's files, handing what it finds to `deliver` a few files at a time, and once more at the end.
  /// `deliver` answers false when the search is no longer wanted; a cancelled task stops too.
  static func run(_ job: FolderSearchJob, deliver: @Sendable (FolderSearchBatch) async -> Bool) async {
    guard let regex = try? NSRegularExpression(pattern: job.pattern, options: job.options) else {
      var end = FolderSearchBatch()
      end.done = true
      _ = await deliver(end)
      return
    }
    var batch = FolderSearchBatch()
    let paths: [String]
    if let folders = job.folders {
      let direct = folders.flatMap(filesDirectly(in:))
      batch.listed = direct
      paths = sorted(Array(Set((job.paths ?? []) + direct)))
    } else if let given = job.paths {
      paths = given
    } else {
      paths = files(in: job.root)
      batch.listed = paths
    }
    var found = 0
    // what was found is handed back a few files at a time: a small folder's results come all at once
    var lastDelivery = ProcessInfo.processInfo.systemUptime
    var start = 0
    files: while start < paths.count {
      if Task.isCancelled { return }
      // a few files at a time, each searched by one of a few workers, and taken in their order
      let chunk = Array(paths[start..<min(paths.count, start + chunkSize)])
      start += chunk.count
      let outcomes = search(chunk, job: job, regex: regex)
      if Task.isCancelled { return }
      for (path, outcome) in zip(chunk, outcomes) {
        if outcome.large { batch.tooLarge.append(path) }
        batch.searched.append(path)
        if !outcome.hits.isEmpty {
          let room = job.limit - found
          let kept = outcome.hits.count > room ? Array(outcome.hits.prefix(room)) : outcome.hits
          found += kept.count
          batch.files.append(FolderSearchFile(path: path, hits: kept, more: outcome.more || kept.count < outcome.hits.count))
        }
        if found >= job.limit {
          batch.stopped = true
          break files
        }
      }
      let now = ProcessInfo.processInfo.systemUptime
      if !batch.files.isEmpty, now - lastDelivery >= deliveryInterval {
        lastDelivery = now
        guard await deliver(batch) else { return }
        batch = FolderSearchBatch()
      }
    }
    batch.done = true
    _ = await deliver(batch)
  }
}

/// The outcomes of a chunk, written by the workers each at its own place.
nonisolated final class OutcomeBox: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [FolderSearch.Outcome]

  init(count: Int) { items = Array(repeating: FolderSearch.Outcome(), count: count) }

  func set(_ index: Int, _ outcome: FolderSearch.Outcome) {
    lock.lock()
    items[index] = outcome
    lock.unlock()
  }

  var outcomes: [FolderSearch.Outcome] {
    lock.lock()
    defer { lock.unlock() }
    return items
  }
}
