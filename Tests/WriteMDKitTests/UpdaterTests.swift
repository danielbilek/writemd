import AppKit
import Foundation
import Testing
@testable import WriteMDKit

@MainActor struct UpdaterTests {
  /// The file of the 1.0.1 release, as electron-builder wrote it.
  static let yml101 = """
    version: 1.0.1
    files:
      - url: Write.md-1.0.1-arm64-mac.zip
        sha512: B9s3j9Uidj6A+2lMGOJsxgPeuVG60eJq/jZCJn6GZ44Z4o0PbVF50DBA23LAdc/P536qsHaWKvRJPFBNzzvfRQ==
        size: 125307175
      - url: Write.md-1.0.1-arm64.dmg
        sha512: w7h+azEPvHnL10Fik/X2Iqd7/eeKyFCxTl2P0GWsqTuAPv7sVEOTasOI4zXxTlg3kdDvimDT8Lpaw42yxAOJ8A==
        size: 125834918
    path: Write.md-1.0.1-arm64-mac.zip
    sha512: B9s3j9Uidj6A+2lMGOJsxgPeuVG60eJq/jZCJn6GZ44Z4o0PbVF50DBA23LAdc/P536qsHaWKvRJPFBNzzvfRQ==
    releaseDate: '2026-08-12T15:49:53.136Z'
    """

  static func yml(_ version: String) -> String { yml101.replacingOccurrences(of: "1.0.1", with: version) }

  @Test func theReleaseFileIsRead() throws {
    let info = try #require(UpdateFeed.parse(Self.yml101))
    #expect(info.version == "1.0.1")
    #expect(info.zipURL.absoluteString == "https://github.com/danielbilek/writemd/releases/download/v1.0.1/Write.md-1.0.1-arm64-mac.zip")
    #expect(info.sha512.hasPrefix("B9s3j9Uidj6A"))
    #expect(info.size == 125307175)
    #expect(UpdateFeed.parse("nothing: here") == nil)
    #expect(UpdateFeed.parse(Self.yml101.replacingOccurrences(of: "B9s3j9", with: "!!")) == nil)   // no checksum, no update
    let local = try #require(UpdateFeed.parse(Self.yml101, base: URL(string: "http://localhost:8000/r/")))
    #expect(local.zipURL.absoluteString == "http://localhost:8000/r/Write.md-1.0.1-arm64-mac.zip")
  }

  @Test func versionsAreComparedNumberByNumber() {
    #expect(UpdateFeed.isNewer("2.0.0", than: "1.0.1"))
    #expect(UpdateFeed.isNewer("1.0.10", than: "1.0.9"))
    #expect(UpdateFeed.isNewer("1.1", than: "1.0.9"))
    #expect(!UpdateFeed.isNewer("1.0.1", than: "1.0.1"))
    #expect(!UpdateFeed.isNewer("1.0.0", than: "1.0.1"))
    #expect(UpdateFeed.isNewer("2.0.0", than: "2.0.0-beta.1"))
    #expect(!UpdateFeed.isNewer("2.0.0-beta.1", than: "2.0.0"))
    #expect(UpdateFeed.isNewer("2.0.0-beta.2", than: "2.0.0-beta.1"))
  }

  /// An updater with nothing real behind it: what it is asked is written down, and answered from `answers`.
  final class World {
    var asked: [(message: String, detail: String, buttons: [String], error: Bool)] = []
    var answers: [Int] = []
    var feed = UpdaterTests.yml("2.0.0")
    var fetchFails = false, downloadFails = false
    var downloads = 0, installs: [Bool] = [], quits = 0

    func environment(version: String = "1.0.1", packaged: Bool = true) -> UpdaterEnvironment {
      UpdaterEnvironment(
        currentVersion: version, isPackaged: packaged, feedURL: UpdateFeed.latest, downloadBase: nil,
        fetch: { [unowned self] _ in
          if self.fetchFails { throw UpdateError("offline") }
          return Data(self.feed.utf8)
        },
        download: { [unowned self] _ in
          self.downloads += 1
          if self.downloadFails { throw UpdateError("lost the connection") }
          return URL(fileURLWithPath: "/tmp/update.zip")
        },
        prepare: { _, _ in URL(fileURLWithPath: "/tmp/Write.md.app") },
        install: { [unowned self] _, relaunch in self.installs.append(relaunch) },
        ask: { [unowned self] message, detail, buttons, error in
          self.asked.append((message, detail, buttons, error))
          return self.answers.isEmpty ? 0 : self.answers.removeFirst()
        },
        quit: { [unowned self] in self.quits += 1 })
    }
  }

  @Test func aBuildThatIsNotTheReleasedAppSaysSoOnlyWhenAsked() async {
    let world = World()
    let updater = Updater(environment: world.environment(packaged: false))
    await updater.performCheck(.automatic)
    #expect(world.asked.isEmpty)
    await updater.performCheck(.manual)
    #expect(world.asked.map(\.message) == ["Update checks are available in packaged builds of Write.md."])
  }

  @Test func upToDateIsSaidOnlyWhenAsked() async {
    let world = World()
    world.feed = Self.yml("1.0.1")
    let updater = Updater(environment: world.environment())
    await updater.performCheck(.automatic)
    #expect(world.asked.isEmpty)
    await updater.performCheck(.manual)
    #expect(world.asked.map(\.message) == ["Write.md 1.0.1 is the latest version."])
  }

  @Test func anUpdateIsOfferedDownloadedAndInstalledWithARestart() async {
    let world = World()
    world.answers = [0, 0]   // Download, Restart Now
    let updater = Updater(environment: world.environment())
    await updater.performCheck(.automatic)
    #expect(world.asked.count == 2)
    #expect(world.asked[0].message == "Write.md 2.0.0 is available.")
    #expect(world.asked[0].detail == "Download it now? You can keep writing while the update downloads.")
    #expect(world.asked[0].buttons == ["Download", "Later"])
    #expect(world.asked[1].message == "Write.md 2.0.0 is ready to install.")
    #expect(world.asked[1].detail == "Restart now to install it, or choose Later to install it the next time you open Write.md.")
    #expect(world.asked[1].buttons == ["Restart Now", "Later"])
    #expect(world.downloads == 1)
    #expect(world.installs == [true])
    #expect(world.quits == 1)
  }

  @Test func laterHidesThatVersionFromTheChecksNobodyAskedFor() async {
    let world = World()
    world.answers = [1]   // Later
    let updater = Updater(environment: world.environment())
    await updater.performCheck(.automatic)
    await updater.performCheck(.automatic)
    #expect(world.asked.count == 1)
    #expect(world.downloads == 0)
    world.answers = [1]
    await updater.performCheck(.manual)   // asked for: offered again
    #expect(world.asked.count == 2)
  }

  @Test func downloadedAndLeftForLaterItIsInstalledAsTheAppQuits() async {
    let world = World()
    world.answers = [0, 1]   // Download, Later
    let updater = Updater(environment: world.environment())
    await updater.performCheck(.automatic)
    #expect(world.installs.isEmpty)
    #expect(updater.downloaded?.info.version == "2.0.0")
    world.answers = [1]
    await updater.performCheck(.manual)   // asked again: the restart question, not a new download
    #expect(world.asked.last?.message == "Write.md 2.0.0 is ready to install.")
    #expect(world.downloads == 1)
    updater.installOnQuit()
    #expect(world.installs == [false])
    #expect(world.quits == 0)
  }

  @Test func failuresAreToldInTheElectronAppsWords() async {
    let world = World()
    world.fetchFails = true
    let updater = Updater(environment: world.environment())
    await updater.performCheck(.automatic)
    #expect(world.asked.isEmpty)   // a check nobody asked for fails quietly
    await updater.performCheck(.manual)
    #expect(world.asked.last?.message == "Write.md could not check for updates.")
    #expect(world.asked.last?.detail == "offline")
    #expect(world.asked.last?.error == true)
    world.fetchFails = false
    world.downloadFails = true
    world.answers = [0]
    await updater.performCheck(.manual)
    #expect(world.asked.last?.message == "Write.md could not download the update.")
    #expect(world.asked.last?.detail == "lost the connection")
    #expect(world.installs.isEmpty)
  }

  // MARK: what is downloaded is checked

  func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-update-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  /// A folder that looks like an app, zipped as a release's zip is.
  func fakeApp(in folder: URL, identifier: String, version: String) throws -> (app: URL, zip: URL) {
    let app = folder.appendingPathComponent("Write.md.app")
    try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundleExecutable": "Write.md", "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
    try Data("#!/bin/sh\n".utf8).write(to: app.appendingPathComponent("Contents/MacOS/Write.md"))
    let zip = folder.appendingPathComponent("update.zip")
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--keepParent", app.path, zip.path]
    try ditto.run()
    ditto.waitUntilExit()
    return (app, zip)
  }

  @Test func theChecksumIsWorkedOutAsTheReleaseWritesIt() throws {
    let file = try folder().appendingPathComponent("abc")
    try Data("abc".utf8).write(to: file)
    // SHA-512 of "abc", base64
    #expect(try UpdateInstaller.sha512Base64(of: file) == "3a81oZNherrMQXNJriBBMRLm+k6JqX6iCp7u5ktV05ohkpkqJ0/BqDa6PCOj/uu9RU1EI2Q86A4qmslPpUyknw==")
  }

  @Test func aDownloadThatIsNotWhatTheReleaseSaidIsRefused() throws {
    let dir = try folder()
    let installed = try fakeApp(in: dir.appendingPathComponent("installed"), identifier: "app.writemd.desktop", version: "1.0.1").app
    let update = try fakeApp(in: dir.appendingPathComponent("new"), identifier: "app.writemd.desktop", version: "2.0.0")
    let sum = try UpdateInstaller.sha512Base64(of: update.zip)
    var requirement: SecRequirement?
    SecRequirementCreateWithString("identifier \"app.writemd.desktop\" and anchor apple generic and certificate leaf[subject.OU] = DWBCQA26TH" as CFString, [], &requirement)
    let own = try #require(requirement)
    func info(version: String = "2.0.0", sha: String, size: Int? = nil) -> UpdateInfo {
      UpdateInfo(version: version, zipURL: URL(fileURLWithPath: update.zip.path), sha512: sha, size: size)
    }
    // a wrong checksum, a wrong size
    #expect(throws: UpdateError("The download does not match the release's checksum.")) {
      try UpdateInstaller.prepare(zip: update.zip, info: info(sha: "AAAA"), replacing: installed, requirement: own)
    }
    #expect(throws: UpdateError.self) { try UpdateInstaller.prepare(zip: update.zip, info: info(sha: sum, size: 1), replacing: installed, requirement: own) }
    // the right file, but not the version the release names
    #expect(throws: UpdateError("The update is not the version the release names.")) {
      try UpdateInstaller.prepare(zip: update.zip, info: info(version: "2.0.1", sha: sum), replacing: installed, requirement: own)
    }
    // the right file and version, but not signed by the developer of the installed app: it is not let in
    #expect(throws: UpdateError.self) { try UpdateInstaller.prepare(zip: update.zip, info: info(sha: sum), replacing: installed, requirement: own) }
    // another app altogether
    let other = try fakeApp(in: dir.appendingPathComponent("other"), identifier: "com.example.other", version: "2.0.0")
    #expect(throws: UpdateError("The update is not Write.md.")) {
      try UpdateInstaller.prepare(zip: other.zip, info: UpdateInfo(version: "2.0.0", zipURL: other.zip, sha512: try UpdateInstaller.sha512Base64(of: other.zip), size: nil),
                                  replacing: installed, requirement: own)
    }
    try? FileManager.default.removeItem(at: dir)
  }

  /// With a release built here (scripts/build-release.sh): its zip, checked as an installed Write.md of the same
  /// developer would check it, is let in. Skipped when there is no such build.
  @Test func aReleaseBuiltHereIsLetInAsAnUpdate() throws {
    let release = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("release")
    guard let yml = try? String(contentsOf: release.appendingPathComponent("latest-mac.yml"), encoding: .utf8),
          let info = UpdateFeed.parse(yml, base: release) else { return }
    let dir = try folder()
    // "the installed app": a copy of the same build, as an older version would be signed
    let installed = dir.appendingPathComponent("Write.md.app")
    try FileManager.default.copyItem(at: release.appendingPathComponent("Write.md.app"), to: installed)
    var requirement: SecRequirement?
    // the requirement of the Electron app 1.0.1 as installed, read from its signature
    SecRequirementCreateWithString("identifier \"app.writemd.desktop\" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = DWBCQA26TH" as CFString, [], &requirement)
    let zipCopy = dir.appendingPathComponent("update.zip")
    try FileManager.default.copyItem(at: info.zipURL, to: zipCopy)
    let app = try UpdateInstaller.prepare(zip: zipCopy, info: info, replacing: installed, requirement: try #require(requirement))
    #expect(Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String == info.version)
    try UpdateInstaller.install(app: app, over: installed, relaunch: false)
    #expect(Bundle(url: installed)?.bundleIdentifier == "app.writemd.desktop")
    // and the same zip with one byte changed is not
    var data = try Data(contentsOf: info.zipURL)
    data[data.count / 2] ^= 0xFF
    let tampered = dir.appendingPathComponent("tampered.zip")
    try data.write(to: tampered)
    #expect(throws: UpdateError("The download does not match the release's checksum.")) {
      try UpdateInstaller.prepare(zip: tampered, info: info, replacing: installed, requirement: try #require(requirement))
    }
    try? FileManager.default.removeItem(at: dir)
  }

  @Test func theInstalledAppIsReplacedByTheNewOne() throws {
    let dir = try folder()
    let installed = try fakeApp(in: dir.appendingPathComponent("installed"), identifier: "app.writemd.desktop", version: "1.0.1").app
    let new = try fakeApp(in: dir.appendingPathComponent("new"), identifier: "app.writemd.desktop", version: "2.0.0").app
    try UpdateInstaller.install(app: new, over: installed, relaunch: false)
    #expect(Bundle(url: installed)?.infoDictionary?["CFBundleShortVersionString"] as? String == "2.0.0")
    #expect(!FileManager.default.fileExists(atPath: new.path))
    try? FileManager.default.removeItem(at: dir)
  }
}
