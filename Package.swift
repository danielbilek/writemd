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
      resources: [
        .copy("Resources/highlight.min.js"), .copy("Resources/highlight.js-LICENSE.txt"),
        .copy("Resources/emoji.txt"), .copy("Resources/gemoji-LICENSE.txt"),
        .copy("Resources/katex"), .copy("Resources/katex-LICENSE.txt"),
        .copy("Resources/mermaid.min.js"), .copy("Resources/mermaid-LICENSE.txt"), .copy("Resources/mermaid-THIRD-PARTY-NOTICES.txt"),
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
