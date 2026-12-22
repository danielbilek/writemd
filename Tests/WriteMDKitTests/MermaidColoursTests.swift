import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// A diagram's shapes are filled in the profile's own colours, not Mermaid's lavender: the boxes a soft mix of the page
/// and the accent, their borders the accent, the words on them in the profile's text colour and easy to read, in a
/// light, a paper and a dark profile, and in the print look that Print, Export as PDF and Export as HTML use.
@MainActor struct MermaidColoursTests {
  let window = PreviewFixesTests()
  var engine: MermaidEngine { .shared }

  static let flowchart = """
    flowchart LR
      subgraph Desk [Loan desk]
        A[Apply] --> B{Approved?}
      end
      B -- yes --> C[Sign]
      B -- no --> D[Try again]
    """

  static let sequence = """
    sequenceDiagram
      Alice->>Bob: Hello Bob
      Note right of Bob: Bob thinks it over
      Bob-->>Alice: Hi Alice
    """

  static func paper() -> CustomTheme {
    var t = CustomTheme.light
    t.textColor = "#2b2620"; t.backgroundColor = "#f6f1e7"; t.backgroundOpacity = 1; t.accentColor = "#b4432c"
    return t
  }

  static func night() -> CustomTheme {
    var t = CustomTheme.dark
    t.textColor = "#f2f2f2"; t.backgroundColor = "#0a0a0a"; t.backgroundOpacity = 1; t.accentColor = "#ff4f00"
    return t
  }

  /// The looks a diagram is drawn in: the two plain profiles, a paper and a dark one of the person's own, and the print
  /// look the paper and the exports are set in.
  static var palettes: [(name: String, palette: Palette)] {
    [
      ("light", Palette(theme: .light, resolvedTheme: .light)),
      ("dark", Palette(theme: .dark, resolvedTheme: .dark)),
      ("paper", Palette(theme: paper(), resolvedTheme: .light)),
      ("night", Palette(theme: night(), resolvedTheme: .dark)),
      ("print", PrintLook.palette(for: night())),
    ]
  }

  /// Mermaid's own fills, which no profile has: its light lavender, its dark indigo, its older lavender, and the pink
  /// it gives the first group of a light diagram.
  static let mermaidsOwn: Set<String> = ["#f0f1fe", "#23254a", "#ececff", "#1f2020", "#fdf4ff", "#1e1a2e"]

  func drawnSVG(_ code: String, _ palette: Palette) async -> String? {
    let key = MermaidKey(code: code, look: Mermaid.look(for: palette))
    var made: MermaidResult?
    engine.draw([key], timeout: 20) { made = $0[key] }
    _ = await window.wait(25) { made != nil }
    if case .drawn(let diagram)? = made { return diagram.svg }
    return nil
  }

  @Test func theShapesAreFilledInTheProfilesColoursAndTheirWordsAreEasyToRead() async throws {
    for (name, palette) in Self.palettes {
      let svg = try #require(await drawnSVG(Self.flowchart, palette), "the \(name) diagram was not drawn")
      let page = SVGLook(svg)
      let bg = Self.rgb(palette.seenBackground.color()), accent = Self.rgb(palette.accent)

      let node = try #require(page.element("rect", in: "node"), "no node box in the \(name) diagram")
      let fill = try #require(page.colour(node["fill"]), "the \(name) node fill is \(node["fill"] ?? "nothing")")
      #expect(!Self.mermaidsOwn.contains(fill.hex), "the \(name) node is filled with Mermaid's own \(fill.hex)")
      #expect(Self.between(fill, bg, accent), "the \(name) node fill \(fill.hex) is not a mix of the page \(bg.hex) and the accent \(accent.hex)")
      #expect(fill != bg, "the \(name) node is not filled at all")
      #expect(page.colour(node["stroke"]) == accent, "the \(name) node border is \(node["stroke"] ?? "nothing"), not the accent \(accent.hex)")
      let words = try #require(page.colour(page.textFill(in: "node")), "the \(name) node words have no colour of their own")
      #expect(words.contrast(with: fill) >= 4.5, "the \(name) node words \(words.hex) on \(fill.hex): \(words.contrast(with: fill))")

      let group = try #require(page.element("rect", in: "cluster"), "no group box in the \(name) diagram")
      let groupFill = try #require(page.colour(group["fill"]), "the \(name) group fill is \(group["fill"] ?? "nothing")")
      #expect(!Self.mermaidsOwn.contains(groupFill.hex), "the \(name) group is filled with Mermaid's own \(groupFill.hex)")
      #expect(Self.between(groupFill, bg, accent), "the \(name) group fill \(groupFill.hex) is not a mix of \(bg.hex) and \(accent.hex)")
      #expect(page.colour(group["stroke"]) == accent, "the \(name) group border is \(group["stroke"] ?? "nothing")")
      let title = try #require(page.colour(page.textFill(in: "cluster")), "the \(name) group title has no colour of its own")
      #expect(title.contrast(with: groupFill) >= 4.5, "the \(name) group title \(title.hex) on \(groupFill.hex)")

      let label = try #require(page.element("rect", in: "edgeLabel"), "no label box on a line in the \(name) diagram")
      let labelFill = try #require(page.colour(label["fill"]), "the \(name) line label fill is \(label["fill"] ?? "nothing")")
      #expect(Self.between(labelFill, bg, accent), "the \(name) line label fill \(labelFill.hex) is not a mix of \(bg.hex) and \(accent.hex)")
      let labelWords = try #require(page.colour(page.textFill(in: "edgeLabel")), "the \(name) line label words have no colour of their own")
      #expect(labelWords.contrast(with: labelFill) >= 4.5, "the \(name) line label words \(labelWords.hex) on \(labelFill.hex)")
    }
    #expect(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was put on screen")
  }

  @Test func aNoteIsFilledInTheProfilesColoursToo() async throws {
    for (name, palette) in Self.palettes {
      let svg = try #require(await drawnSVG(Self.sequence, palette), "the \(name) sequence was not drawn")
      let page = SVGLook(svg)
      let bg = Self.rgb(palette.seenBackground.color()), accent = Self.rgb(palette.accent)
      let note = try #require(page.element("rect", in: "notes"), "no note in the \(name) sequence")
      let fill = try #require(page.colour(note["fill"]), "the \(name) note fill is \(note["fill"] ?? "nothing")")
      #expect(Self.between(fill, bg, accent), "the \(name) note fill \(fill.hex) is not a mix of \(bg.hex) and \(accent.hex)")
      let words = try #require(page.colour(page.textFill(in: "notes")), "the \(name) note words have no colour of their own")
      #expect(words.contrast(with: fill) >= 4.5, "the \(name) note words \(words.hex) on \(fill.hex)")
      let actor = try #require(page.element("rect", in: "actor-top"), "no actor box in the \(name) sequence")
      let actorFill = try #require(page.colour(actor["fill"]), "the \(name) actor fill is \(actor["fill"] ?? "nothing")")
      #expect(Self.between(actorFill, bg, accent), "the \(name) actor fill \(actorFill.hex) is not a mix of \(bg.hex) and \(accent.hex)")
    }
  }

  // MARK: helpers

  static func rgb(_ color: NSColor) -> RGB {
    let c = color.usingColorSpace(.sRGB)!
    return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
  }

  /// Whether `colour` lies on the way from `from` to `to`, each channel between theirs, give or take rounding.
  static func between(_ colour: RGB, _ from: RGB, _ to: RGB) -> Bool {
    func within(_ c: Int, _ a: Int, _ b: Int) -> Bool { c >= min(a, b) - 2 && c <= max(a, b) + 2 }
    return within(colour.red, from.red, to.red) && within(colour.green, from.green, to.green) && within(colour.blue, from.blue, to.blue)
  }
}

/// What an SVG Mermaid drew paints with: its elements' fills and strokes, followed through the style's own CSS
/// variables to the colour they end in.
struct SVGLook {
  let svg: String
  let variables: [String: String]

  init(_ svg: String) {
    self.svg = svg
    var found: [String: String] = [:]
    // the root's `--_x:value;` pairs, where a value may hold parentheses
    if let open = svg.range(of: "style=\"") {
      let rest = svg[open.upperBound...]
      let style = String(rest[..<(rest.firstIndex(of: "\"") ?? rest.endIndex)])
      var depth = 0, current = ""
      var pairs: [String] = []
      for ch in style {
        if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1 }
        if ch == ";", depth == 0 { pairs.append(current); current = "" } else { current.append(ch) }
      }
      pairs.append(current)
      for pair in pairs {
        guard let colon = pair.firstIndex(of: ":") else { continue }
        found[String(pair[..<colon]).trimmingCharacters(in: .whitespaces)] = String(pair[pair.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
      }
    }
    variables = found
  }

  /// The attributes of the first `tag` inside the first group whose class has `group` as a word.
  func element(_ tag: String, in group: String) -> [String: String]? {
    guard let start = groupStart(group) else { return nil }
    guard let open = svg[start...].range(of: "<\(tag) ") else { return nil }
    let end = svg[open.upperBound...].firstIndex(of: ">") ?? svg.endIndex
    return Self.attributes(String(svg[open.upperBound..<end]))
  }

  /// The fill of the first words inside the first group whose class has `group` as a word, or of the group around them.
  func textFill(in group: String) -> String? {
    guard let start = groupStart(group) else { return nil }
    if let text = svg[start...].range(of: "<text") {
      let end = svg[text.upperBound...].firstIndex(of: ">") ?? svg.endIndex
      if let fill = Self.attributes(String(svg[text.upperBound..<end]))["fill"] { return fill }
    }
    // the words take the fill of a group they stand in: the last fill given before them
    let before = svg[..<(svg[start...].range(of: "<text")?.lowerBound ?? svg.endIndex)]
    let fills = before.matches(of: /<g [^>]*fill="([^"]+)"/)
    return fills.last.map { String($0.output.1) }
  }

  private func groupStart(_ group: String) -> String.Index? {
    for match in svg.matches(of: /<g [^>]*class="([^"]*)"/) where match.output.1.split(separator: " ").contains(Substring(group)) {
      return match.range.upperBound
    }
    return nil
  }

  static func attributes(_ text: String) -> [String: String] {
    var out: [String: String] = [:]
    for match in text.matches(of: /([a-zA-Z:-]+)="([^"]*)"/) { out[String(match.output.1)] = String(match.output.2) }
    return out
  }

  /// A paint as the colour it ends in: `#rgb`, `#rrggbb`, or `var(--_x)` followed through the variables, Mermaid's
  /// `var(--mermaid-name, fallback)` taken at its fallback, which is what the theme set.
  func colour(_ paint: String?, depth: Int = 0) -> RGB? {
    guard var paint = paint?.trimmingCharacters(in: .whitespaces), depth < 12 else { return nil }
    if paint.hasPrefix("#") {
      if paint.count == 4 { paint = "#" + paint.dropFirst().map { "\($0)\($0)" }.joined() }
      return RGB(hex: String(paint.prefix(7)).lowercased())
    }
    guard paint.hasPrefix("var("), paint.hasSuffix(")") else { return nil }
    let inner = String(paint.dropFirst(4).dropLast())
    let name: String, fallback: String?
    if let comma = inner.firstIndex(of: ",") {
      name = String(inner[..<comma]).trimmingCharacters(in: .whitespaces)
      fallback = String(inner[inner.index(after: comma)...])
    } else {
      name = inner.trimmingCharacters(in: .whitespaces); fallback = nil
    }
    if let value = variables[name] { return colour(value, depth: depth + 1) }
    return colour(fallback, depth: depth + 1)
  }
}
