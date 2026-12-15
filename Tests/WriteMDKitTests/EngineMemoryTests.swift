import Foundation
import Testing
import WriteMDEditor
@testable import WriteMDKit

/// The code colours keep their answers when they let their engine go to save memory.
@MainActor struct EngineMemoryTests {
  /// The file carries every language the preview colours, and no other.
  @Test func everyColouredLanguageIsInTheFile() {
    let highlighter = CodeHighlighter()
    for language in CodeHighlighter.languages {
      #expect(highlighter.tokens(code: "a = 1", language: language) != nil, "\(language)")
    }
    #expect(highlighter.tokens(code: "FROM swift", language: "dockerfile") == nil)
    #expect(highlighter.tokens(code: "{\"a\": 1}", language: "json5") != nil)
  }

  @Test func theCodeColoursGoWhenIdleAndComeBackTheSame() async throws {
    let highlighter = CodeHighlighter()
    highlighter.idleSeconds = 0.2
    let first = highlighter.tokens(code: "let a = 1", language: "swift")
    #expect(highlighter.isLoaded)
    try await Task.sleep(nanoseconds: 600_000_000)
    #expect(!highlighter.isLoaded)
    #expect(highlighter.tokens(code: "let a = 1", language: "swift") == first)
    #expect(!highlighter.isLoaded)
    #expect(highlighter.tokens(code: "let b = 2", language: "swift")?.first == CodeToken(text: "let", scopes: ["hljs-keyword"]))
    #expect(highlighter.isLoaded)
  }
}
