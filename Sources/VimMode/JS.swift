/* what the port of CodeMirror's vim mode (vim.js), line by line, needs of JavaScript, with JavaScript's meanings:
   strings counted in UTF-16 code units, as NSString and the editor's columns count them; RegExp run by
   NSRegularExpression, its source translated where ICU reads it otherwise; setTimeout on the main run loop */
import Foundation

// MARK: strings, as JavaScript counts them

extension String {
  var length: Int { utf16.count }

  private var ns: NSString { self as NSString }

  func charAt(_ i: Int) -> String {
    guard i >= 0, i < length else { return "" }
    return ns.substring(with: NSRange(location: i, length: 1))
  }
  /// s[i]: nil is JavaScript's undefined.
  func at(_ i: Int) -> String? {
    guard i >= 0, i < length else { return nil }
    return ns.substring(with: NSRange(location: i, length: 1))
  }
  /// nil is JavaScript's NaN.
  func charCodeAt(_ i: Int) -> Int? {
    guard i >= 0, i < length else { return nil }
    return Int(ns.character(at: i))
  }
  func slice(_ a: Int, _ b: Int? = nil) -> String {
    let n = length
    var from = a < 0 ? max(0, n + a) : min(a, n)
    var to = b.map { $0 < 0 ? max(0, n + $0) : min($0, n) } ?? n
    if to < from { to = from }
    from = max(0, from)
    return ns.substring(with: NSRange(location: from, length: to - from))
  }
  func substring(_ a: Int, _ b: Int? = nil) -> String {
    let n = length
    var from = min(max(0, a), n), to = min(max(0, b ?? n), n)
    if to < from { swap(&from, &to) }
    return ns.substring(with: NSRange(location: from, length: to - from))
  }
  func substr(_ start: Int, _ count: Int? = nil) -> String {
    let n = length
    let from = start < 0 ? max(0, n + start) : min(start, n)
    let len = max(0, min(count ?? n, n - from))
    return ns.substring(with: NSRange(location: from, length: len))
  }
  func indexOf(_ s: String, _ from: Int = 0) -> Int {
    let n = length, start = min(max(0, from), n)
    if s.isEmpty { return start }
    let r = ns.range(of: s, options: [.literal], range: NSRange(location: start, length: n - start))
    return r.location == NSNotFound ? -1 : r.location
  }
  func lastIndexOf(_ s: String, _ from: Int? = nil) -> Int {
    let n = length, start = min(max(0, from ?? n), n)
    let end = min(n, start + s.length)
    if s.isEmpty { return start }
    let r = ns.range(of: s, options: [.literal, .backwards], range: NSRange(location: 0, length: end))
    return r.location == NSNotFound ? -1 : r.location
  }
  func includes(_ s: String) -> Bool { indexOf(s) != -1 }
  func toLowerCase() -> String { lowercased() }
  func toUpperCase() -> String { uppercased() }
  func split(_ sep: String) -> [String] {
    if sep.isEmpty { return (0..<length).map { charAt($0) } }
    return ns.components(separatedBy: sep)
  }
  /// An unmatched group gives "" where JavaScript gives undefined, which a filter(Boolean) drops alike.
  func split(_ re: RegExp) -> [String] {   /* as the specification's SplitMatcher */
    let n = length
    if n == 0 { return re.matchAt(self, 0) == nil ? [""] : [] }
    var out: [String] = [], p = 0, q = 0
    while q < n {
      guard let m = re.matchAt(self, q), m.end != p else { q += 1; continue }
      out.append(slice(p, q))
      for g in m.groups.dropFirst() { out.append(g ?? "") }
      p = m.end
      q = p
    }
    out.append(slice(p))
    return out
  }
  private static let jsSpace = CharacterSet(charactersIn: " \t\n\r\u{0B}\u{0C}\u{A0}\u{FEFF}\u{1680}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}")
    .union(CharacterSet(charactersIn: "\u{2000}"..."\u{200A}"))
  func trim() -> String { trimmingCharacters(in: String.jsSpace) }
  func trimStart() -> String {
    var i = 0
    while i < length, let u = UnicodeScalar(ns.character(at: i)), String.jsSpace.contains(u) { i += 1 }
    return slice(i)
  }
  func trimEnd() -> String {
    var i = length
    while i > 0, let u = UnicodeScalar(ns.character(at: i - 1)), String.jsSpace.contains(u) { i -= 1 }
    return slice(0, i)
  }
  func startsWith(_ s: String) -> Bool { hasPrefix(s) }
  func endsWith(_ s: String) -> Bool { hasSuffix(s) }

  func replace(_ re: RegExp, _ replacement: String) -> String {
    replace(re) { m in RegExp.expand(replacement, m) }
  }
  func replace(_ re: RegExp, _ fn: (RegExpMatch) -> String) -> String {
    var out = "", p = 0, from = 0
    let n = length
    repeat {
      guard let m = re.firstMatch(self, from: from) else { break }
      out += slice(p, m.index) + fn(m)
      p = m.end
      from = m.end == m.index ? m.end + 1 : m.end
      if !re.global { break }
    } while from <= n
    re.lastIndex = 0
    return out + slice(p)
  }
  func replace(_ s: String, _ replacement: String) -> String {
    let i = indexOf(s)
    return i < 0 ? self : slice(0, i) + replacement + slice(i + s.length)
  }
  func match(_ re: RegExp) -> RegExpMatch? {
    re.lastIndex = 0
    return re.global ? re.firstMatch(self, from: 0) : re.exec(self)
  }
  func matchAll(_ re: RegExp) -> [String] {
    var out: [String] = [], from = 0
    while from <= length, let m = re.firstMatch(self, from: from) {
      out.append(m[0] ?? "")
      from = m.end == m.index ? m.end + 1 : m.end
    }
    return out
  }
  func search(_ re: RegExp) -> Int { re.firstMatch(self, from: 0)?.index ?? -1 }
}

/// 2^53, the largest integer a JavaScript number holds exactly: a number read from the user stops there, so that
/// arithmetic on it cannot overflow Int.
let jsMaxInteger = 1 << 53

/// parseInt(s, base): nil is NaN; digits past jsMaxInteger give jsMaxInteger, where JavaScript gives a float as large.
func parseInt(_ s: String, _ base: Int = 10) -> Int? {
  var t = Substring(s.trim())
  var sign = 1
  if t.first == "-" { sign = -1; t = t.dropFirst() } else if t.first == "+" { t = t.dropFirst() }
  var value = 0, any = false
  for c in t {
    guard let d = c.hexDigitValue, d < base else { break }
    value = min(value * base + d, jsMaxInteger)
    any = true
  }
  return any ? sign * value : nil
}

/// A JavaScript number as an Int: NaN is 0, Infinity the port's stand-in (Int.max / 2, DEVIATIONS.md), and a finite
/// number past ±jsMaxInteger is held there, so that arithmetic on the result cannot overflow.
func jsInt(_ d: Double) -> Int {
  if d.isNaN { return 0 }
  if d.isInfinite { return d > 0 ? Int.max / 2 : -(Int.max / 2) }
  return Int(max(-Double(jsMaxInteger), min(d, Double(jsMaxInteger))))
}

/// Number(s): Swift's Double() reads "inf", "nan" and hex floats, and refuses "", which JavaScript reads as 0.
func jsNumber(_ s: String) -> Double {
  let t = s.trim()
  if t.isEmpty { return 0 }
  switch t {
  case "Infinity", "+Infinity": return .infinity
  case "-Infinity": return -.infinity
  default: break
  }
  if RegExp(lit: #"^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$"#).test(t) { return Double(t) ?? .nan }
  guard let prefix = RegExp(lit: "^0([xXoObB])").exec(t) else { return .nan }
  let radix = ["x": 16, "o": 8, "b": 2][prefix[1]!.lowercased()]!
  let digits = t.dropFirst(2)
  if digits.isEmpty { return .nan }
  var value = 0.0
  for c in digits {
    guard let d = c.hexDigitValue, d < radix else { return .nan }
    value = value * Double(radix) + Double(d)
  }
  return value
}

/// String(n): an integral value without Swift's ".0".
func jsString(_ n: Double) -> String {
  if let i = Int(exactly: n) { return String(i) }
  if n.rounded() == n, abs(n) < 1e21 { return String(format: "%.0f", n) }
  return String(n)
}

// MARK: regular expressions

/// groups: 0 the whole match, nil an unmatched group.
struct RegExpMatch {
  let index: Int
  let input: String
  var groups: [String?]
  var names: [String: Int] = [:]
  subscript(_ i: Int) -> String? { i < groups.count ? groups[i] : nil }
  var count: Int { groups.count }
  var end: Int { index + (groups[0]?.length ?? 0) }
  func named(_ name: String) -> String? { names[name].flatMap { self[$0] } }
}

struct RegExpSyntaxError: Error, CustomStringConvertible {
  let message: String
  var description: String { message }
}

/// A class: the engine compares a search's overlay to its query by identity, as JavaScript does.
final class RegExp {
  let source: String
  let flags: String
  var lastIndex = 0
  var global: Bool { flags.contains("g") }
  var ignoreCase: Bool { flags.contains("i") }
  var multiline: Bool { flags.contains("m") }
  var unicode: Bool { flags.contains("u") }
  var sticky: Bool { flags.contains("y") }
  var dotAll: Bool { flags.contains("s") }
  let regex: NSRegularExpression
  let groupNames: [String: Int]

  init(_ source: String, _ flags: String = "") throws {
    /* ICU refuses an empty pattern; JavaScript's source for one is (?:) */
    let source = source.isEmpty ? "(?:)" : source
    self.source = source
    self.flags = String(flags.sorted())
    let key = source + "\u{0}" + self.flags
    if let cached = RegExp.cache[key] {
      regex = cached.0; groupNames = cached.1
      return
    }
    let (pattern, names, refused) = RegExp.icu(source, dotAll: flags.contains("s"), multiline: flags.contains("m"), unicode: flags.contains("u"))
    if let refused { throw RegExpSyntaxError(message: "Invalid regular expression: /\(source)/: \(refused)") }
    var options: NSRegularExpression.Options = []
    if flags.contains("i") { options.insert(.caseInsensitive) }
    if flags.contains("m") { options.insert(.anchorsMatchLines) }
    do { regex = try NSRegularExpression(pattern: pattern, options: options) }
    catch { throw RegExpSyntaxError(message: "Invalid regular expression: /\(source)/: \(error.localizedDescription)") }
    groupNames = names
    if RegExp.cache.count > 2000 { RegExp.cache.removeAll() }
    RegExp.cache[key] = (regex, names)
  }
  /// A regex literal of the engine's own, which always parses.
  convenience init(lit source: String, _ flags: String = "") {
    try! self.init(source, flags)
  }
  private static var cache: [String: (NSRegularExpression, [String: Int])] = [:]

  func with(flags: String) -> RegExp { try! RegExp(source, flags) }

  func exec(_ s: String) -> RegExpMatch? {
    let usesLast = global || sticky
    let from = usesLast ? lastIndex : 0
    if from > s.length { if usesLast { lastIndex = 0 }; return nil }
    let m = sticky ? matchAt(s, from) : firstMatch(s, from: from)
    if usesLast { lastIndex = m?.end ?? 0 }
    return m
  }
  func test(_ s: String) -> Bool { exec(s) != nil }

  /// lastIndex left alone.
  func firstMatch(_ s: String, from: Int) -> RegExpMatch? {
    let n = s.length
    guard from <= n else { return nil }
    guard let r = regex.firstMatch(in: s, options: [.withoutAnchoringBounds], range: NSRange(location: from, length: n - from)) else { return nil }
    return make(r, s)
  }
  /* Swift bridges an NSMutableString to a String by copying it whole; Objective-C's own method takes it as it is */
  private typealias NSFirstMatch = @convention(c) (AnyObject, Selector, NSString, UInt, NSRange) -> Unmanaged<NSTextCheckingResult>?
  private static let firstMatchSelector = #selector(NSRegularExpression.firstMatch(in:options:range:))
  /// firstMatch on a string that changes between searches (the editor's own), never copied; the match's input is "".
  func firstMatch(in ns: NSString, from: Int) -> RegExpMatch? {
    let n = ns.length
    guard from <= n else { return nil }
    let call = unsafeBitCast(regex.method(for: RegExp.firstMatchSelector), to: NSFirstMatch.self)
    guard let r = call(regex, RegExp.firstMatchSelector, ns, NSRegularExpression.MatchingOptions.withoutAnchoringBounds.rawValue,
                       NSRange(location: from, length: n - from))?.takeUnretainedValue() else { return nil }
    var groups: [String?] = []
    for i in 0..<r.numberOfRanges {
      let g = r.range(at: i)
      groups.append(g.location == NSNotFound ? nil : ns.substring(with: g))
    }
    return RegExpMatch(index: r.range.location, input: "", groups: groups, names: groupNames)
  }
  func matchAt(_ s: String, _ at: Int) -> RegExpMatch? {
    let n = s.length
    guard at <= n else { return nil }
    guard let r = regex.firstMatch(in: s, options: [.anchored, .withoutAnchoringBounds], range: NSRange(location: at, length: n - at)) else { return nil }
    return make(r, s)
  }
  private func make(_ r: NSTextCheckingResult, _ s: String) -> RegExpMatch {
    let ns = s as NSString
    var groups: [String?] = []
    for i in 0..<r.numberOfRanges {
      let g = r.range(at: i)
      groups.append(g.location == NSNotFound ? nil : ns.substring(with: g))
    }
    return RegExpMatch(index: r.range.location, input: s, groups: groups, names: groupNames)
  }

  static func expand(_ replacement: String, _ m: RegExpMatch) -> String {
    let r = replacement as NSString, n = r.length
    if r.range(of: "$").location == NSNotFound { return replacement }
    var out = "", i = 0
    while i < n {
      let c = r.character(at: i)
      if c == 0x24, i + 1 < n {   // $
        let d = r.character(at: i + 1)
        switch d {
        case 0x24: out += "$"; i += 2; continue
        case 0x26: out += m[0] ?? ""; i += 2; continue                   // $&
        case 0x60: out += m.input.slice(0, m.index); i += 2; continue      // $`
        case 0x27: out += m.input.slice(m.end); i += 2; continue           // $'
        case 0x3C:                                                          // $<name>
          let close = r.range(of: ">", options: [], range: NSRange(location: i + 2, length: n - i - 2))
          if !m.names.isEmpty, close.location != NSNotFound {
            out += m.named(r.substring(with: NSRange(location: i + 2, length: close.location - i - 2))) ?? ""
            i = close.location + 1; continue
          }
        case 0x30...0x39:
          let one = Int(d - 0x30)
          if i + 2 < n, case let e = r.character(at: i + 2), e >= 0x30, e <= 0x39 {
            let two = one * 10 + Int(e - 0x30)
            if two >= 1, two < m.count { out += m[two] ?? ""; i += 3; continue }
          }
          if one >= 1, one < m.count { out += m[one] ?? ""; i += 2; continue }
        default: break
        }
      }
      out += r.substring(with: NSRange(location: i, length: 1))
      i += 1
    }
    return out
  }

  /* a JavaScript source as ICU reads it, where the two read apart, as JavaScript without the u flag (vim.js sets it
     once, for \p{Lu}): \d \w \b are ASCII in JavaScript; a letter JavaScript gives no meaning (\a \e \Q …, which ICU
     reads) is the letter itself; \0 and a number past the groups are octal. A quantifier after \b, \B, ^ or $ is
     refused, as JavaScript refuses it: ICU takes one over the look-arounds they become here, and a lazy one (\b*?)
     never ends. */
  static func icu(_ src: String, dotAll: Bool, multiline: Bool, unicode: Bool = false) -> (String, [String: Int], String?) {
    let s = Array(src.utf16)
    var out = "", i = 0, inClass = false, group = 0
    var names: [String: Int] = [:]
    let word = "A-Za-z0-9_", space = "\\t\\n\\x{0B}\\f\\r\\p{Zs}\\x{2028}\\x{2029}\\x{FEFF}"
    func unit(_ k: Int) -> UInt16? { k < s.count ? s[k] : nil }
    func str(_ a: Int, _ b: Int) -> String { String(utf16CodeUnits: Array(s[a..<b]), count: b - a) }
    func isHex(_ k: Int) -> Bool { guard let d = unit(k) else { return false }; return (0x30...0x39).contains(d) || (0x41...0x46).contains(d) || (0x61...0x66).contains(d) }
    func quantifier(_ k: Int) -> Bool {
      guard let c = unit(k) else { return false }
      if c == 0x2A || c == 0x2B || c == 0x3F { return true }
      guard c == 0x7B else { return false }
      var j = k + 1, digits = 0
      while let d = unit(j), d >= 0x30, d <= 0x39 { j += 1; digits += 1 }
      if digits > 0, unit(j) == 0x2C { j += 1; while let d = unit(j), d >= 0x30, d <= 0x39 { j += 1 } }
      return digits > 0 && unit(j) == 0x7D
    }
    var refused: String?, afterQuantifier = 0
    func isOctal(_ k: Int) -> Bool { guard let d = unit(k) else { return false }; return (0x30...0x37).contains(d) }
    var groups = 0, named = false
    do {
      var k = 0, cls = false
      while k < s.count {
        if s[k] == 0x5C { k += 2; continue }
        if cls { if s[k] == 0x5D { cls = false } }
        else if s[k] == 0x5B { cls = true }
        else if s[k] == 0x28, unit(k + 1) != 0x3F { groups += 1 }
        else if s[k] == 0x28, unit(k + 2) == 0x3C, unit(k + 3) != 0x3D, unit(k + 3) != 0x21 { groups += 1; named = true }
        k += 1
      }
    }
    /* JavaScript's legacy octal escape: up to three digits, at most 0o377 */
    func octal(_ from: Int) -> (String, Int) {
      var v = 0, k = from
      let most = (unit(from) ?? 0x38) <= 0x33 ? 3 : 2
      while k - from < most, isOctal(k) { v = v * 8 + Int(s[k] - 0x30); k += 1 }
      return (String(format: "\\x{%02X}", v), k - from)
    }
    while i < s.count {
      let c = s[i]
      /* JavaScript refuses a quantifier after another but the ? that makes it lazy; ICU reads a*+ as possessive */
      if !inClass, c != 0x5C {
        if quantifier(i) {
          if afterQuantifier == 1, c == 0x3F { afterQuantifier = 2; out += "?"; i += 1; continue }
          if afterQuantifier != 0 { refused = "Nothing to repeat" }
          afterQuantifier = 1
        } else { afterQuantifier = 0 }
      }
      if c == 0x5C { afterQuantifier = 0 }
      if c == 0x5C, let d = unit(i + 1) {
        switch d {
        case 0x64: out += inClass ? "0-9" : "[0-9]"                      // \d
        case 0x44: out += inClass ? "\\D" : "[^0-9]"                     // \D
        case 0x77: out += inClass ? word : "[\(word)]"                   // \w
        case 0x57: out += inClass ? "\\W" : "[^\(word)]"                 // \W
        case 0x62 where !inClass:                                        // \b
          if quantifier(i + 2) { refused = "Nothing to repeat" }
          out += "(?:(?<=[\(word)])(?![\(word)])|(?<![\(word)])(?=[\(word)]))"
        case 0x42 where !inClass:                                        // \B
          if quantifier(i + 2) { refused = "Nothing to repeat" }
          out += "(?:(?<=[\(word)])(?=[\(word)])|(?<![\(word)])(?![\(word)]))"
        case 0x62 where inClass: out += "\\x{08}"                        // [\b] is a backspace
        case 0x73: out += inClass ? space : "[\(space)]"                 // \s
        case 0x53 where !inClass: out += "[^\(space)]"                   // \S
        case 0x2F: out += "/"                                            // \/
        case 0x75 where unicode && unit(i + 2) == 0x7B:                  // \u{…}
          var j = i + 3
          while j < s.count, s[j] != 0x7D { j += 1 }
          out += "\\x{" + str(i + 3, j) + "}"
          i = j + 1; continue
        case 0x70 where unicode, 0x50 where unicode: out += "\\" + str(i + 1, i + 2)   // \p{…} \P{…}
        case 0x76: out += "\\x{0B}"                                       // \v: the vertical tab, not ICU's class
        case 0x31...0x39 where !inClass:                                 // \1–\9
          var j = i + 1, n = 0
          while let e = unit(j), e >= 0x30, e <= 0x39 { if n <= groups { n = n * 10 + Int(e - 0x30) }; j += 1 }
          if n <= groups { out += "\\" + str(i + 1, j); i = j; continue }
          if d <= 0x37 { let (c, used) = octal(i + 1); out += c; i += 1 + used; continue }
          out += str(i + 1, i + 2)                                       // \8 \9
        case 0x30...0x39:                                                // \0, or a number in a class: octal
          if d <= 0x37 { let (c, used) = octal(i + 1); out += c; i += 1 + used; continue }
          out += str(i + 1, i + 2)
        case 0x78 where !(isHex(i + 2) && isHex(i + 3)): out += "x"      // \x
        case 0x75 where !(isHex(i + 2) && isHex(i + 3) && isHex(i + 4) && isHex(i + 5)): out += "u"
        case 0x6B where !named: out += "k"                              // \k
        case 0x6B where unit(i + 2) != 0x3C: refused = "Invalid named reference"
        case 0x63 where !inClass && !(unit(i + 2).map { (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) } ?? false):
          out += "\\\\c"                                                // \c not before a letter: a backslash and c
        case 0x42 where inClass: out += "B"                              // [\B] is B
        case 0x41...0x5A, 0x61...0x7A:
          out += "bBcdDfnrsStwWxuk".utf16.contains(d) ? "\\" + str(i + 1, i + 2) : str(i + 1, i + 2)
        default: out += "\\" + str(i + 1, i + 2)
        }
        i += 2; continue
      }
      if inClass {
        if c == 0x5D { inClass = false }
        else if c == 0x5B { out += "\\["; i += 1; continue }             // [ inside a class is literal in JavaScript
        out += str(i, i + 1); i += 1; continue
      }
      switch c {
      case 0x5B:   // [
        if unit(i + 1) == 0x5E, unit(i + 2) == 0x5D { out += "[\\s\\S]"; i += 3; continue }   // [^]
        if unit(i + 1) == 0x5D { out += "[^\\x{0}-\\x{10FFFF}]"; i += 2; continue }             // []: no character
        inClass = true
        out += "["
        if unit(i + 1) == 0x5E { out += "^"; i += 2 } else { i += 1 }
        if unit(i) == 0x5D { out += "\\]"; i += 1 }
        continue
      case 0x7B:   // {: a literal brace unless a quantifier, as JavaScript reads it
        var j = i + 1, digits = 0
        while let d = unit(j), d >= 0x30, d <= 0x39 { j += 1; digits += 1 }
        if digits > 0, unit(j) == 0x2C { j += 1; while let d = unit(j), d >= 0x30, d <= 0x39 { j += 1 } }
        if digits > 0, unit(j) == 0x7D { out += str(i, j + 1); i = j + 1; continue }
        out += "\\{"
      case 0x7D: out += "\\}"   // }
      case 0x2E: out += dotAll ? "[\\s\\S]" : "[^\\n\\r\\u2028\\u2029]"
      case 0x24 where quantifier(i + 1), 0x5E where quantifier(i + 1): refused = "Nothing to repeat"; out += "^"
      case 0x24: out += multiline ? "(?=[\\n\\r\\u2028\\u2029]|(?![\\s\\S]))" : "(?![\\s\\S])"
      case 0x5E: out += multiline ? "(?:(?<=[\\n\\r\\u2028\\u2029])|(?<![\\s\\S]))" : "^"
      case 0x28:   // (
        if unit(i + 1) == 0x3F {
          if unit(i + 2) == 0x3C, let e = unit(i + 3), e != 0x3D, e != 0x21 {   // (?<name>
            var j = i + 3
            while j < s.count, s[j] != 0x3E { j += 1 }
            group += 1
            names[str(i + 3, j)] = group
          }
        } else { group += 1 }
        out += "("
      default: out += str(i, i + 1)
      }
      i += 1
    }
    return (out, names, refused)
  }
}

// MARK: timers

private var timers: [Int: Timer] = [:]
private var nextTimer = 1

/// The id is never 0, which clearTimeout ignores.
@discardableResult
func setTimeout(_ ms: Double, _ fn: @escaping () -> Void) -> Int {
  let id = nextTimer
  nextTimer += 1
  nonisolated(unsafe) let fn = fn
  /* added to the main run loop below */
  let timer = Timer(timeInterval: max(0, ms) / 1000, repeats: false) { _ in
    MainActor.assumeIsolated {
      timers[id] = nil
      fn()
    }
  }
  RunLoop.main.add(timer, forMode: .common)
  timers[id] = timer
  return id
}

func clearTimeout(_ id: Int?) {
  guard let id, id != 0 else { return }
  timers.removeValue(forKey: id)?.invalidate()
}
