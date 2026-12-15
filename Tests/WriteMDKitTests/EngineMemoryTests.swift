import Foundation
import JavaScriptCore
import Testing
import WriteMDEditor
@testable import WriteMDKit

/// The spelling check and the code colours keep their answers when they let their engines go to save memory.
@MainActor struct EngineMemoryTests {
  let text = """
    # Titel

    This is realy a very good sentance that was written by me.
    I recieve alot of `codez` there.

    So it is clear that there are many things.
    And realy, the same line twice: This is realy a very good sentance that was written by me.
    """

  /// Line by line, with lines already seen kept, the marks are the ones the whole text checked at once gives.
  @Test func aTextCheckedByLinesHasTheMarksOfTheWholeText() {
    let engine = SpellingEngine()
    let first = engine.checkNow(text)
    #expect(first.map { (text as NSString).substring(with: $0.range) }
      == ["Titel", "realy", "sentance", "recieve", "alot", "codez", "realy", "realy", "sentance"])
    // a change in one line moves the marks after it, and the lines kept are placed where they are now
    let changed = text.replacingOccurrences(of: "I recieve", with: "Now I recieve")
    let second = engine.checkNow(changed)
    #expect(second == SpellingEngine().checkNow(changed))
    #expect(second.map { (changed as NSString).substring(with: $0.range) } == first.map { (text as NSString).substring(with: $0.range) })
    #expect(second[3].range.location == first[3].range.location + 4)
  }

  /// The README, checked line by line, against the engine given the whole text at once, as the app did before.
  @Test func aLongTextHasTheMarksTheWholeTextCheckedAtOnceHas() throws {
    let readme = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../README.md")
    let long = try String(contentsOf: readme, encoding: .utf8) + "\n\nSome mispeled wrods.\r\nAnd a line with\u{2028}a separator.\n"
    let context = try #require(JSContext())
    context.evaluateScript(try #require(AppResources.text("spell.js")))
    context.objectForKeyedSubscript("__writemdSpell")?.invokeMethod(
      "init", withArguments: [try #require(AppResources.text("en.aff")), try #require(AppResources.text("en.dic"))])
    let json = try #require(context.objectForKeyedSubscript("__writemdSpell")?.invokeMethod("check", withArguments: [long])?.toString())
    let whole = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
    let found = SpellingEngine().checkNow(long)
    #expect(found.count == whole.count)
    #expect(found.count > 20)
    for (mark, item) in zip(found, whole) {
      #expect(mark.range.location == item["from"] as? Int)
      #expect(NSMaxRange(mark.range) == item["to"] as? Int)
      #expect(mark.suggestions == item["suggestions"] as? [String])
    }
  }

  @Test func theSpellingEngineGoesWhenIdleAndComesBackWithTheSameAnswers() async throws {
    let engine = SpellingEngine()
    engine.idleSeconds = 0.2
    let before = engine.checkNow(text)
    #expect(engine.isLoaded)
    try await Task.sleep(nanoseconds: 600_000_000)
    #expect(!engine.isLoaded)
    // lines seen before need no engine
    #expect(engine.checkNow(text) == before)
    #expect(!engine.isLoaded)
    // a new line loads it again
    let more = engine.checkNow(text + "\nAnother sentance.")
    #expect(engine.isLoaded)
    #expect(more.last?.range.length == 8)
    #expect(more.last?.suggestions.first == "sentence")
  }

  @Test func aTextWithNoLettersNeedsNoEngine() {
    let engine = SpellingEngine()
    #expect(engine.checkNow("123 456\n---\n").isEmpty)
    #expect(!engine.isLoaded)
  }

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
