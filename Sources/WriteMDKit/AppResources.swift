/* The files the app carries with it: highlight.js, for the colours of code, GitHub's table of emoji shortcodes, and
   KaTeX (its script, its style sheet and its fonts, in the folder `katex`), for math, and Mermaid, which draws
   diagrams.

   They are looked for here, not through Swift's own `Bundle.module`. That looks in places that depend on the version
   of the tools the app was built with, and stops the app when it finds nothing: 2.0.0 as GitHub's machine built it
   looked beside the app's folders, not in its Resources, and closed itself the first time a text was checked. Built
   on the Mac it was tried on, the same code found them in the build's own folder, so nothing showed.

   A file that is not found is nil, and what needed it does without: no colours in code, shortcodes left as written,
   diagrams shown as their code. */
import Foundation

nonisolated enum AppResources {
  private static let bundleName = "WriteMD_WriteMDKit.bundle"
  private final class Marker {}

  /// The folder the files are in, or nil.
  ///
  /// In the app they are straight in Contents/Resources, put there by the build scripts from Sources: Swift's own
  /// resource bundle is laid out differently by different versions of the build tools (flat by one, with a Contents
  /// folder by another), which is not something for a released app to depend on.
  static let folder: URL? = {
    func holds(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.appendingPathComponent("highlight.min.js").path) }
    let code = Bundle(for: Marker.self)
    let places: [URL?] = [
      Bundle.main.resourceURL,                                     // the app: Contents/Resources
      Bundle.main.executableURL?.deletingLastPathComponent(),      // a bare executable: beside it
      code.resourceURL,
      code.bundleURL.deletingLastPathComponent(),                  // the tests: beside the test bundle
    ]
    for place in places.compactMap({ $0 }) {
      // straight in the place, or in Swift's bundle there, in either of its layouts
      for candidate in [place, place.appendingPathComponent(bundleName), place.appendingPathComponent(bundleName).appendingPathComponent("Contents/Resources")]
      where holds(candidate) { return candidate }
    }
    #if DEBUG
    // a build being worked on: wherever the build put them
    if let url = Bundle.module.resourceURL, holds(url) { return url }
    #endif
    return nil
  }()

  static func url(_ name: String) -> URL? {
    guard let url = folder?.appendingPathComponent(name), FileManager.default.fileExists(atPath: url.path) else { return nil }
    return url
  }

  static func text(_ name: String) -> String? {
    url(name).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
  }

  /// The files the app cannot do its work without. Empty when all are there.
  static var missing: [String] {
    (["highlight.min.js", "mermaid.min.js", "katex/katex.min.js", "katex/katex.min.css"] + MathTeX.fontFiles.map { "katex/fonts/\($0)" })
      .filter { url($0) == nil }
  }
}
