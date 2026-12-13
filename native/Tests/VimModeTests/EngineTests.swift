import AppKit
import Testing
@testable import VimMode

/// vim_test.js, vim.js's own suite, against this engine in real views (SuiteRun.swift), and the view's own cases
/// (SelfTest.swift).
@MainActor struct EngineTests {
  /// vim.js fails each of these as well, but vim_ex_map_key2key_to_colon (DEVIATIONS.md).
  static let knownFailures: Set<String> = [
    "vim_j_with_folding", "vim_k_with_folding", "vim_%_seek_skip", "vim_%_skip_string", "vim_%_skip_comment",
    "vim_s_visual_block", "vim_gcc", "vim_=", "vim_><visualblock", "vim_dat_open_tag", "vim_dat_inside_tag",
    "vim_dat_close_tag", "vim_dit_open_tag", "vim_dit_inside_tag", "vim_dit_close_tag", "vim_ci\" for two strings",
    "vim_._insert_o_indent", "vim_HML", "vim_zt==z<CR>", "vim_ex_map_key2key_to_colon", "vim_<C-c>copy",
  ]

  /// Of knownFailures, these pass on macOS 15 and fail on macOS 26 and 27.
  static let passOnSomeSystems: Set<String> = ["vim_HML", "vim_zt==z<CR>"]

  init() { VimTextView.pasteboard = NSPasteboard(name: NSPasteboard.Name("VimModeTests")) }

  static func resource(_ name: String) -> (text: String, url: URL) {
    let url = Bundle.module.url(forResource: name, withExtension: "js")!
    return (try! String(contentsOf: url, encoding: .utf8), url)
  }

  @Test func vimTestsJS() {
    let swift = SwiftSuite(facade: Self.resource("swift-suite").text)
    let tests = Self.resource("vim_test")
    let (results, last) = SuiteRun.run(
      context: swift.context, harness: Self.resource("suite").text, tests: tests.text, testsURL: tests.url,
      make: { text, options in (swift.make(text, options), swift.current!) },
      lastError: { swift.lastError }, clearError: { swift.lastError = nil })
    guard let results else {
      Issue.record("the suite did not finish (last test: \(last))")
      return
    }
    #expect(results.count == 715)
    for r in results {
      let known = Self.knownFailures.contains(r.name)
      if let error = r.error, !known, !r.expectedFail { Issue.record("\(r.name): \(error)") }
      if r.error == nil && known && !Self.passOnSomeSystems.contains(r.name) { Issue.record("\(r.name) passes now: take it off knownFailures") }
    }
  }

  @Test func viewCases() {
    #expect(SelfTest.run() == 0)
  }
}
