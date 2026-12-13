/* Updates, as the Electron app gave them (src/main/updater.ts): the same file read from the same place (latest-mac.yml
   of the newest release on GitHub), a check 15 seconds after the app opens and every four hours, and the same
   questions in the same words. Nothing is downloaded before the person says so.

   What is downloaded replaces the app only if its checksum is the one the release names, and if it is this app signed
   by the same developer: it must meet the running app's own designated requirement, as Squirrel asked of the Electron
   app's updates. */
import AppKit
import CryptoKit

public struct UpdateInfo: Equatable, Sendable {
  public var version: String
  public var zipURL: URL
  /// The zip's SHA-512, base64, as latest-mac.yml gives it.
  public var sha512: String
  public var size: Int?
}

public enum UpdateFeed {
  public static let latest = URL(string: "https://github.com/danielbilek/writemd/releases/latest/download/latest-mac.yml")!

  /// Where a release keeps the files its latest-mac.yml names.
  public static func downloadBase(version: String) -> URL {
    URL(string: "https://github.com/danielbilek/writemd/releases/download/v\(version)/")!
  }

  /// The version and the zip of a latest-mac.yml as electron-builder writes it. `base` nil is the release on GitHub.
  public static func parse(_ yml: String, base: URL? = nil) -> UpdateInfo? {
    func value(_ line: Substring, _ key: String) -> String? {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      let body = trimmed.hasPrefix("- ") ? String(trimmed.dropFirst(2)) : trimmed
      guard body.hasPrefix(key + ":") else { return nil }
      var v = body.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
      if v.count >= 2, (v.hasPrefix("'") && v.hasSuffix("'")) || (v.hasPrefix("\"") && v.hasSuffix("\"")) { v = String(v.dropFirst().dropLast()) }
      return v
    }
    var version: String?, files: [(url: String, sha: String?, size: Int?)] = [], path: String?
    var inFiles = false
    for line in yml.split(whereSeparator: \.isNewline) {
      let indented = line.hasPrefix(" ") || line.hasPrefix("-")
      if !indented {
        inFiles = line.hasPrefix("files:")
        if let v = value(line, "version") { version = v }
        if let v = value(line, "path") { path = v }
        continue
      }
      guard inFiles else { continue }
      if let url = value(line, "url") { files.append((url, nil, nil)) }
      else if let sha = value(line, "sha512"), !files.isEmpty { files[files.count - 1].sha = sha }
      else if let size = value(line, "size"), !files.isEmpty { files[files.count - 1].size = Int(size) }
    }
    guard let version, version.wholeMatch(of: /[0-9]+(\.[0-9]+){0,3}([-+][0-9A-Za-z.-]+)?/) != nil else { return nil }
    // the zip is what an update is made from; the disk image is for a first install
    guard let zip = files.first(where: { $0.url == path && $0.url.hasSuffix(".zip") }) ?? files.first(where: { $0.url.hasSuffix(".zip") }),
          let sha = zip.sha, Data(base64Encoded: sha)?.count == 64,
          let encoded = zip.url.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
          let url = URL(string: encoded, relativeTo: base ?? downloadBase(version: version))?.absoluteURL else { return nil }
    return UpdateInfo(version: version, zipURL: url, sha512: sha, size: zip.size)
  }

  /// Whether version `a` is later than `b`: number by number; with the numbers equal, one with no "-suffix" is later.
  public static func isNewer(_ a: String, than b: String) -> Bool {
    func parts(_ v: String) -> (numbers: [Int], pre: String?) {
      let core = v.split(separator: "+", maxSplits: 1).first.map(String.init) ?? v
      let pieces = core.split(separator: "-", maxSplits: 1).map(String.init)
      return ((pieces.first ?? "").split(separator: ".").map { Int($0) ?? 0 }, pieces.count > 1 ? pieces[1] : nil)
    }
    let x = parts(a), y = parts(b)
    for i in 0..<max(x.numbers.count, y.numbers.count) {
      let p = i < x.numbers.count ? x.numbers[i] : 0, q = i < y.numbers.count ? y.numbers[i] : 0
      if p != q { return p > q }
    }
    switch (x.pre, y.pre) {
    case (nil, .some): return true
    case (.some(let p), .some(let q)): return p.compare(q, options: .numeric) == .orderedDescending
    default: return false
    }
  }
}

public struct UpdateError: Error, LocalizedError, Equatable {
  public var message: String
  public init(_ message: String) { self.message = message }
  public var errorDescription: String? { message }
}

/// What the updater needs of the world, so that a test can stand in for the network, the questions and the app itself.
public struct UpdaterEnvironment {
  public var currentVersion: String
  /// False for a build that is not the released app: it only says that updates are not available.
  public var isPackaged: Bool
  public var feedURL: URL
  /// The base the feed's file names are relative to; nil is the release on GitHub.
  public var downloadBase: URL?
  public var fetch: (URL) async throws -> Data
  /// Downloads to a file and returns where it is.
  public var download: (URL) async throws -> URL
  /// Checks the downloaded zip and makes it ready to take the app's place; returns the new app.
  public var prepare: (_ zip: URL, _ info: UpdateInfo) async throws -> URL
  /// Puts the prepared app in the running app's place; `relaunch` opens it once this app has quit.
  public var install: (_ app: URL, _ relaunch: Bool) throws -> Void
  /// Asks a question with these buttons and answers with the index of the one pressed.
  public var ask: (_ message: String, _ detail: String, _ buttons: [String], _ isError: Bool) async -> Int
  public var quit: () -> Void
}

public final class Updater {
  public enum Source { case automatic, manual }

  static let initialDelay: TimeInterval = 15, interval: TimeInterval = 4 * 60 * 60

  public var environment: UpdaterEnvironment
  private var checkInFlight = false
  private var currentSource = Source.automatic
  private var dismissedVersion: String?
  private var downloadInProgress = false
  public private(set) var downloaded: (info: UpdateInfo, app: URL)?
  private var downloadPromptOpen = false, restartPromptOpen = false
  private var timers: [Timer] = []

  public init(environment: UpdaterEnvironment) {
    self.environment = environment
  }

  /// The checks by themselves: 15 seconds after the app opens, then every four hours.
  public func start() {
    guard environment.isPackaged, timers.isEmpty else { return }
    timers.append(Timer.scheduledTimer(withTimeInterval: Self.initialDelay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.check(.automatic) }
    })
    timers.append(Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.check(.automatic) }
    })
  }

  public func check(_ source: Source) {
    Task { await performCheck(source) }
  }

  private func tell(_ message: String, _ detail: String = "", error: Bool = false) async {
    _ = await environment.ask(message, detail, ["OK"], error)
  }

  public func performCheck(_ source: Source) async {
    guard environment.isPackaged else {
      if source == .manual { await tell("Update checks are available in packaged builds of Write.md.") }
      return
    }
    if let downloaded {
      if source == .manual { await promptToRestart(downloaded.info) }
      return
    }
    if downloadInProgress {
      if source == .manual { await tell("Write.md is already downloading an update.") }
      return
    }
    if checkInFlight {
      if source == .manual {
        currentSource = .manual
        await tell("Write.md is already checking for updates.")
      }
      return
    }
    currentSource = source
    checkInFlight = true
    defer { checkInFlight = false }
    do {
      let data = try await environment.fetch(environment.feedURL)
      guard let info = UpdateFeed.parse(String(decoding: data, as: UTF8.self), base: environment.downloadBase) else {
        throw UpdateError("The update information could not be read.")
      }
      let completedSource = currentSource
      if UpdateFeed.isNewer(info.version, than: environment.currentVersion) {
        await promptToDownload(info, completedSource)
      } else if completedSource == .manual {
        await tell("Write.md \(info.version) is the latest version.")
      }
    } catch {
      if currentSource == .manual {
        await tell("Write.md could not check for updates.", error.localizedDescription, error: true)
      }
    }
  }

  private func promptToDownload(_ info: UpdateInfo, _ source: Source) async {
    if downloadInProgress || downloaded?.info.version == info.version || downloadPromptOpen { return }
    if source == .automatic, dismissedVersion == info.version { return }
    downloadPromptOpen = true
    defer { downloadPromptOpen = false }
    let answer = await environment.ask(
      "Write.md \(info.version) is available.", "Download it now? You can keep writing while the update downloads.",
      ["Download", "Later"], false)
    guard answer == 0 else {
      dismissedVersion = info.version
      return
    }
    downloadInProgress = true
    do {
      let zip = try await environment.download(info.zipURL)
      let app = try await environment.prepare(zip, info)
      downloadInProgress = false
      downloaded = (info, app)
      await promptToRestart(info)
    } catch {
      downloadInProgress = false
      await tell("Write.md could not download the update.", error.localizedDescription, error: true)
    }
  }

  private func promptToRestart(_ info: UpdateInfo) async {
    guard !restartPromptOpen else { return }
    restartPromptOpen = true
    defer { restartPromptOpen = false }
    let answer = await environment.ask(
      "Write.md \(info.version) is ready to install.",
      "Restart now to install it, or choose Later to install it the next time you open Write.md.", ["Restart Now", "Later"], false)
    guard answer == 0, let downloaded else { return }
    do {
      try environment.install(downloaded.app, true)
      self.downloaded = nil
      environment.quit()
    } catch {
      await tell("Write.md could not download the update.", error.localizedDescription, error: true)
    }
  }

  /// As the app quits: an update that was downloaded and left for later takes the app's place now.
  public func installOnQuit() {
    guard let downloaded else { return }
    try? environment.install(downloaded.app, false)
    self.downloaded = nil
  }
}

// MARK: the real thing

public enum UpdateInstaller {
  public static func sha512Base64(of file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA512()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
    return Data(hasher.finalize()).base64EncodedString()
  }

  /// The running app's designated requirement: what makes a piece of code "this app, from this developer".
  static func ownRequirement() throws -> SecRequirement {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { throw UpdateError("This copy of Write.md has no signature to check an update against.") }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { throw UpdateError("This copy of Write.md has no signature to check an update against.") }
    var requirement: SecRequirement?
    guard SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement else {
      throw UpdateError("This copy of Write.md has no signature to check an update against.")
    }
    return requirement
  }

  /// Throws unless the app at `url` is whole, properly signed, and meets `requirement`.
  public static func verify(app url: URL, requirement: SecRequirement) throws {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { throw UpdateError("The update is not an app that can be checked.") }
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    var failure: Unmanaged<CFError>?
    let status = SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &failure)
    guard status == errSecSuccess else {
      let reason = failure.map { CFErrorCopyDescription($0.takeRetainedValue()) as String } ?? "code \(status)"
      throw UpdateError("The update's signature is not this app's: \(reason)")
    }
  }

  /// Checks a downloaded zip against what the release said of it, unpacks it beside the app, and checks the app in it.
  public static func prepare(zip: URL, info: UpdateInfo, replacing bundle: URL, requirement: SecRequirement) throws -> URL {
    if let size = info.size, let actual = try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize, actual != size {
      throw UpdateError("The download is not the size the release gives (\(actual) bytes, not \(size)).")
    }
    guard try sha512Base64(of: zip) == info.sha512 else { throw UpdateError("The download does not match the release's checksum.") }
    // on the app's own disk, so that it can take the app's place in one step
    let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unzip.arguments = ["-x", "-k", zip.path, folder.path]
    try unzip.run()
    unzip.waitUntilExit()
    guard unzip.terminationStatus == 0 else { throw UpdateError("The update could not be unpacked.") }
    let apps = (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)).filter { $0.pathExtension == "app" }
    guard apps.count == 1, let app = apps.first else { throw UpdateError("The update does not hold one app.") }
    guard let new = Bundle(url: app), new.bundleIdentifier == Bundle(url: bundle)?.bundleIdentifier else {
      throw UpdateError("The update is not Write.md.")
    }
    guard new.infoDictionary?["CFBundleShortVersionString"] as? String == info.version else {
      throw UpdateError("The update is not the version the release names.")
    }
    try verify(app: app, requirement: requirement)
    return app
  }

  /// Puts `app` where `bundle` is. With `relaunch`, the new app is opened as soon as this process has gone.
  public static func install(app: URL, over bundle: URL, relaunch: Bool) throws {
    _ = try FileManager.default.replaceItemAt(bundle, withItemAt: app)
    guard relaunch else { return }
    let wait = Process()
    wait.executableURL = URL(fileURLWithPath: "/bin/sh")
    wait.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$1\"",
                      "\(ProcessInfo.processInfo.processIdentifier)", bundle.path]
    try wait.run()
  }
}

extension UpdaterEnvironment {
  /// The released app's updater: GitHub, the system's dialogs, the app's own bundle.
  public static func live(window: @escaping () -> NSWindow?) -> UpdaterEnvironment {
    let bundle = Bundle.main
    let packaged = bundle.bundleIdentifier == "app.writemd.desktop" && bundle.bundleURL.pathExtension == "app"
    // a feed elsewhere, for rehearsing a release: `defaults write app.writemd.desktop UpdateFeedURL <url of latest-mac.yml>`.
    // What it offers must still be signed as this app is.
    var feed = UpdateFeed.latest, base: URL?
    if let override = UserDefaults.standard.string(forKey: "UpdateFeedURL"), let url = URL(string: override),
       url.scheme == "https" || url.host == "localhost" || url.host == "127.0.0.1" {
      feed = url
      base = url.deletingLastPathComponent()
    }
    return UpdaterEnvironment(
      currentVersion: bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
      isPackaged: packaged, feedURL: feed, downloadBase: base,
      fetch: { url in
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Write.md", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { throw UpdateError("The release could not be read (status \((response as? HTTPURLResponse)?.statusCode ?? 0)).") }
        return data
      },
      download: { url in
        let (file, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { throw UpdateError("The update could not be downloaded (status \((response as? HTTPURLResponse)?.statusCode ?? 0)).") }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-update-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: file, to: kept)
        return kept
      },
      prepare: { zip, info in
        defer { try? FileManager.default.removeItem(at: zip) }
        return try UpdateInstaller.prepare(zip: zip, info: info, replacing: Bundle.main.bundleURL, requirement: UpdateInstaller.ownRequirement())
      },
      install: { app, relaunch in try UpdateInstaller.install(app: app, over: Bundle.main.bundleURL, relaunch: relaunch) },
      ask: { message, detail, buttons, isError in
        let alert = NSAlert()
        alert.alertStyle = isError ? .critical : .informational
        alert.messageText = message
        alert.informativeText = detail
        buttons.forEach { alert.addButton(withTitle: $0) }
        if let target = window() {
          return await alert.beginSheetModal(for: target).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
      },
      quit: { NSApp.terminate(nil) })
  }
}
