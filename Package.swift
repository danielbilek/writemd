// swift-tools-version:6.2
import PackageDescription

// The native Write.md. VimMode is source copied in (Vendor-Licenses/README.md), not a package.
let package = Package(
  name: "WriteMD",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "VimMode", exclude: ["DEVIATIONS.md"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    .target(name: "WriteMDEditor", dependencies: ["VimMode"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    .target(
      name: "WriteMDKit", dependencies: ["VimMode", "WriteMDEditor"],
      exclude: ["Resources/spell-entry.js"],
      resources: [
        .copy("Resources/highlight.min.js"), .copy("Resources/highlight.js-LICENSE.txt"), .copy("Resources/spell.js"),
        .copy("Resources/en.aff"), .copy("Resources/en.dic"), .copy("Resources/dictionary-en-LICENSE.txt"),
        .copy("Resources/nspell-LICENSE.txt"),
      ],
      swiftSettings: [.defaultIsolation(MainActor.self)]),
    .executableTarget(name: "WriteMD", dependencies: ["WriteMDKit"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    .testTarget(name: "WriteMDKitTests", dependencies: ["WriteMDKit", "WriteMDEditor", "VimMode"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    .testTarget(
      name: "VimModeTests", dependencies: ["VimMode"],
      resources: [.copy("vim_test.js"), .copy("suite.js"), .copy("swift-suite.js")],
      swiftSettings: [.defaultIsolation(MainActor.self)]),
    .testTarget(name: "WriteMDEditorTests", dependencies: ["WriteMDEditor", "VimMode"], swiftSettings: [.defaultIsolation(MainActor.self)]),
  ]
)
