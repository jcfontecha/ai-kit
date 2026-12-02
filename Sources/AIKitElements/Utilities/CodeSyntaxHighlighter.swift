import Foundation
import SwiftUI
import MarkdownUI
import os

/// Classification for a line inside a unified diff block.
public enum DiffLineKind: Equatable, Sendable {
  case header
  case hunk
  case added
  case removed
  case context
}

/// Fast, zero-dependency syntax highlighter used by `AssistantMarkdown` and `CodeBlock`.
///
/// Covers Swift, TypeScript/JavaScript, Python, JSON, Shell/Bash, Rust, Go, SQL, YAML,
/// HTML/XML, CSS, Markdown, and unified diffs, with a thread-safe LRU cache.
public struct DefaultCodeSyntaxHighlighter: CodeSyntaxHighlighter, Sendable {
  public init() {}

  public func highlightCode(_ content: String, language: String?) -> Text {
    Text(highlightedAttributedString(content, language: language))
  }

  public func highlightedAttributedString(_ content: String, language: String?) -> AttributedString {
    let normalized = Self.normalizeLanguage(language)
    let key = CacheKey(content: content, language: normalized)
    if let cached = Self.cache.value(forKey: key) {
      return cached
    }

    let result = Self.tokenize(content, language: normalized, palette: .standard)
    Self.cache.insert(result, forKey: key)
    return result
  }

  /// Splits unified diff text across LF, CRLF, or CR line endings and classifies each line
  /// using hunk line counts so added `++counter` (`+++counter`) and removed `--counter`
  /// (`---counter`) lines inside hunks are never mistaken for file headers, while concatenated
  /// `diff -u` file headers after a hunk finishes still classify as `.header`.
  public static func classifyDiffLines(_ content: String) -> [(line: String, kind: DiffLineKind)] {
    classifyDiffLineRanges(content).map { (String(content[$0.range]), $0.kind) }
  }

  private static func classifyDiffLineRanges(_ content: String) -> [(range: Range<String.Index>, kind: DiffLineKind)] {
    let ranges = lineRanges(in: content)
    var oldRemaining = 0
    var newRemaining = 0
    var inHunk = false
    var result: [(range: Range<String.Index>, kind: DiffLineKind)] = []
    result.reserveCapacity(ranges.count)

    for range in ranges {
      let line = content[range]

      if line.hasPrefix("diff --git ") || line.hasPrefix("diff ") {
        inHunk = false
        oldRemaining = 0
        newRemaining = 0
        result.append((range, .header))
        continue
      }

      if let counts = parseHunkCounts(line) {
        inHunk = true
        oldRemaining = counts.old
        newRemaining = counts.new
        result.append((range, .hunk))
        continue
      }

      if inHunk {
        let kind: DiffLineKind
        if line.hasPrefix("+") {
          kind = .added
          newRemaining = max(0, newRemaining - 1)
        } else if line.hasPrefix("-") {
          kind = .removed
          oldRemaining = max(0, oldRemaining - 1)
        } else if line.hasPrefix("\\") {
          kind = .context
        } else {
          kind = .context
          oldRemaining = max(0, oldRemaining - 1)
          newRemaining = max(0, newRemaining - 1)
        }
        result.append((range, kind))
        if oldRemaining == 0 && newRemaining == 0 {
          inHunk = false
        }
      } else {
        if line.hasPrefix("+++ ")
          || line.hasPrefix("--- ")
          || line == "+++"
          || line == "---"
          || line.hasPrefix("index ")
          || line.hasPrefix("new file mode ")
          || line.hasPrefix("deleted file mode ")
          || line.hasPrefix("rename from ")
          || line.hasPrefix("rename to ") {
          result.append((range, .header))
        } else if line.hasPrefix("+") {
          result.append((range, .added))
        } else if line.hasPrefix("-") {
          result.append((range, .removed))
        } else {
          result.append((range, .context))
        }
      }
    }

    return result
  }

  /// Parses `@@ -oldStart[,oldCount] +newStart[,newCount] @@` hunk headers.
  /// Per unified diff syntax, an omitted count defaults to 1.
  private static func parseHunkCounts(_ line: Substring) -> (old: Int, new: Int)? {
    guard line.hasPrefix("@@") else { return nil }
    let afterPrefix = line.dropFirst(2)
    guard let closeRange = afterPrefix.range(of: "@@") else { return nil }
    let headerBody = afterPrefix[..<closeRange.lowerBound]
    let tokens = headerBody.split(whereSeparator: { $0 == " " || $0 == "\t" })
    guard tokens.count >= 2,
          tokens[0].hasPrefix("-"),
          tokens[1].hasPrefix("+") else {
      return nil
    }
    func parseCount(_ token: Substring) -> Int? {
      let spec = token.dropFirst()
      if let comma = spec.firstIndex(of: ",") {
        guard let start = Int(spec[..<comma]), start >= 0,
              let count = Int(spec[spec.index(after: comma)...]), count >= 0 else {
          return nil
        }
        return count
      }
      guard let start = Int(spec), start >= 0 else { return nil }
      return 1
    }
    guard let oldCount = parseCount(tokens[0]),
          let newCount = parseCount(tokens[1]) else {
      return nil
    }
    return (oldCount, newCount)
  }

  /// Normalizes a fenced code block language token (e.g. `"swift title=App.swift"` → `"swift"`).
  public static func normalizeLanguage(_ raw: String?) -> String {
    guard let raw else { return "" }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.isEmpty == false else { return "" }
    let firstToken = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? trimmed
    switch firstToken.lowercased() {
    case "ts", "tsx", "mts", "cts": return "typescript"
    case "js", "jsx", "mjs", "cjs": return "javascript"
    case "py", "python3": return "python"
    case "sh", "zsh", "shell", "console", "terminal": return "bash"
    case "rs": return "rust"
    case "golang": return "go"
    case "yml": return "yaml"
    case "jsonc", "json5": return "json"
    case "md", "mdx": return "markdown"
    case "patch": return "diff"
    case "xml", "svg": return "html"
    case "scss", "sass": return "css"
    case "txt", "text", "plain", "plaintext": return "text"
    default: return firstToken.lowercased()
    }
  }

  /// Extracts an optional display label and filename/title from a fence info string.
  public static func parseFenceInfo(_ raw: String?) -> (language: String?, title: String?) {
    guard let raw else { return (nil, nil) }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.isEmpty == false else { return (nil, nil) }

    let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
    let langToken = String(parts[0])
    var title: String?

    if parts.count > 1 {
      let rest = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
      if let range = rest.range(of: "title=") {
        let value = rest[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        title = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
      } else if rest.isEmpty == false, rest.contains("=") == false {
        title = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
      }
    }

    return (langToken.isEmpty ? nil : langToken, title?.isEmpty == false ? title : nil)
  }

  public static func displayLanguageName(_ raw: String?) -> String {
    guard let raw else { return "code" }
    let normalized = normalizeLanguage(raw)
    switch normalized {
    case "", "text": return "text"
    case "swift": return "swift"
    case "typescript": return "typescript"
    case "javascript": return "javascript"
    case "python": return "python"
    case "bash": return "bash"
    case "json": return "json"
    case "diff": return "diff"
    case "rust": return "rust"
    case "go": return "go"
    case "sql": return "sql"
    case "yaml": return "yaml"
    case "html": return "html"
    case "css": return "css"
    case "markdown": return "markdown"
    default: return normalized
    }
  }

  public static func iconName(forLanguage raw: String?) -> String {
    switch normalizeLanguage(raw) {
    case "bash": return "terminal"
    case "json", "yaml": return "curlybraces"
    case "diff": return "plus.forwardslash.minus"
    case "sql": return "cylinder"
    case "markdown": return "doc.richtext"
    case "text", "": return "doc.plaintext"
    default: return "chevron.left.forwardslash.chevron.right"
    }
  }

  // MARK: - Palette

  struct Palette: Sendable {
    let plain: Color
    let keyword: Color
    let string: Color
    let comment: Color
    let number: Color
    let type: Color
    let property: Color
    let preprocessor: Color
    let diffAdded: Color
    let diffRemoved: Color
    let diffHunk: Color

    static let standard = Palette(
      plain: .dynamic(
        light: Color(red: 0.13, green: 0.15, blue: 0.18),
        dark: Color(red: 0.89, green: 0.91, blue: 0.94)
      ),
      keyword: .dynamic(
        light: Color(red: 0.67, green: 0.09, blue: 0.56),
        dark: Color(red: 0.99, green: 0.48, blue: 0.70)
      ),
      string: .dynamic(
        light: Color(red: 0.75, green: 0.16, blue: 0.11),
        dark: Color(red: 0.99, green: 0.56, blue: 0.45)
      ),
      comment: .dynamic(
        light: Color(red: 0.42, green: 0.47, blue: 0.53),
        dark: Color(red: 0.53, green: 0.58, blue: 0.65)
      ),
      number: .dynamic(
        light: Color(red: 0.11, green: 0.35, blue: 0.78),
        dark: Color(red: 0.78, green: 0.72, blue: 0.98)
      ),
      type: .dynamic(
        light: Color(red: 0.09, green: 0.44, blue: 0.58),
        dark: Color(red: 0.47, green: 0.83, blue: 0.94)
      ),
      property: .dynamic(
        light: Color(red: 0.22, green: 0.46, blue: 0.25),
        dark: Color(red: 0.56, green: 0.85, blue: 0.66)
      ),
      preprocessor: .dynamic(
        light: Color(red: 0.54, green: 0.32, blue: 0.08),
        dark: Color(red: 0.96, green: 0.69, blue: 0.42)
      ),
      diffAdded: .aikitDiffAddedForeground,
      diffRemoved: .aikitDiffRemovedForeground,
      diffHunk: .aikitDiffHunkForeground
    )
  }

  // MARK: - Tokenization

  private enum LanguageFamily {
    case diff
    case json
    case yaml
    case sql
    case bash
    case html
    case css
    case markdown
    case code(keywords: Set<String>, hashComments: Bool, slashComments: Bool, dashComments: Bool, attributes: Bool)
    case plain
  }

  private static func family(for language: String) -> LanguageFamily {
    switch language {
    case "diff":
      return .diff
    case "json":
      return .json
    case "yaml":
      return .yaml
    case "sql":
      return .sql
    case "bash":
      return .bash
    case "html":
      return .html
    case "css":
      return .css
    case "markdown":
      return .markdown
    case "swift":
      return .code(keywords: swiftKeywords, hashComments: false, slashComments: true, dashComments: false, attributes: true)
    case "typescript", "javascript":
      return .code(keywords: tsKeywords, hashComments: false, slashComments: true, dashComments: false, attributes: true)
    case "python":
      return .code(keywords: pythonKeywords, hashComments: true, slashComments: false, dashComments: false, attributes: true)
    case "rust":
      return .code(keywords: rustKeywords, hashComments: false, slashComments: true, dashComments: false, attributes: false)
    case "go":
      return .code(keywords: goKeywords, hashComments: false, slashComments: true, dashComments: false, attributes: false)
    case "text", "":
      return .plain
    default:
      return .code(keywords: genericKeywords, hashComments: true, slashComments: true, dashComments: false, attributes: true)
    }
  }

  private static func tokenize(_ content: String, language: String, palette: Palette) -> AttributedString {
    var output = AttributedString(content)
    output.foregroundColor = palette.plain

    let fam = family(for: language)
    if case .plain = fam {
      return output
    }
    guard content.utf8.count <= 64_000 else {
      return output
    }

    switch fam {
    case .diff:
      highlightDiff(&output, source: content, palette: palette)
    case .json:
      highlightJSON(&output, source: content, palette: palette)
    case .yaml:
      highlightYAML(&output, source: content, palette: palette)
    case .sql:
      highlightGeneralCode(
        &output,
        source: content,
        keywords: sqlKeywords,
        caseInsensitiveKeywords: true,
        hashComments: false,
        slashComments: true,
        dashComments: true,
        attributes: false,
        palette: palette
      )
    case .bash:
      highlightGeneralCode(
        &output,
        source: content,
        keywords: bashKeywords,
        caseInsensitiveKeywords: false,
        hashComments: true,
        slashComments: false,
        dashComments: false,
        attributes: false,
        palette: palette
      )
    case .html:
      highlightHTML(&output, source: content, palette: palette)
    case .css:
      highlightGeneralCode(
        &output,
        source: content,
        keywords: cssKeywords,
        caseInsensitiveKeywords: false,
        hashComments: false,
        slashComments: true,
        dashComments: false,
        attributes: true,
        palette: palette
      )
    case .markdown:
      highlightMarkdown(&output, source: content, palette: palette)
    case let .code(keywords, hashComments, slashComments, dashComments, attributes):
      highlightGeneralCode(
        &output,
        source: content,
        keywords: keywords,
        caseInsensitiveKeywords: false,
        hashComments: hashComments,
        slashComments: slashComments,
        dashComments: dashComments,
        attributes: attributes,
        palette: palette
      )
    case .plain:
      break
    }

    return output
  }

  private static func lineRanges(in content: String) -> [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    var start = content.startIndex
    var i = start
    let end = content.endIndex

    while i < end {
      let ch = content[i]
      if ch == "\r\n" || ch == "\n" || ch == "\r" {
        ranges.append(start..<i)
        i = content.index(after: i)
        start = i
      } else {
        i = content.index(after: i)
      }
    }
    ranges.append(start..<end)
    return ranges
  }

  private static func applyColor(_ color: Color, to range: Range<String.Index>, in output: inout AttributedString) {
    guard let lower = AttributedString.Index(range.lowerBound, within: output),
          let upper = AttributedString.Index(range.upperBound, within: output),
          lower < upper else {
      return
    }
    output[lower..<upper].foregroundColor = color
  }

  private static func highlightDiff(_ output: inout AttributedString, source: String, palette: Palette) {
    for entry in classifyDiffLineRanges(source) {
      let color: Color
      switch entry.kind {
      case .header: color = palette.comment
      case .hunk: color = palette.diffHunk
      case .added: color = palette.diffAdded
      case .removed: color = palette.diffRemoved
      case .context: continue
      }
      applyColor(color, to: entry.range, in: &output)
    }
  }

  private static func highlightJSON(_ output: inout AttributedString, source: String, palette: Palette) {
    var i = source.startIndex
    let end = source.endIndex

    while i < end {
      let ch = source[i]
      if ch == "\"" {
        let start = i
        i = scanQuotedString(source, from: i, quote: "\"")
        var look = i
        while look < end, source[look] == " " || source[look] == "\t" {
          look = source.index(after: look)
        }
        let isKey = look < end && source[look] == ":"
        applyColor(isKey ? palette.property : palette.string, to: start..<i, in: &output)
        continue
      }
      if ch == "-" || ch.isNumber {
        let start = i
        i = scanNumber(source, from: i)
        if i > start {
          applyColor(palette.number, to: start..<i, in: &output)
          continue
        }
      }
      if ch.isLetter {
        let start = i
        i = scanIdentifier(source, from: i)
        let word = String(source[start..<i])
        if word == "true" || word == "false" || word == "null" {
          applyColor(palette.keyword, to: start..<i, in: &output)
        }
        continue
      }
      i = source.index(after: i)
    }
  }

  private static func highlightYAML(_ output: inout AttributedString, source: String, palette: Palette) {
    var lineStart = source.startIndex
    while lineStart < source.endIndex {
      let lineEnd = source[lineStart...].firstIndex(where: \.isNewline) ?? source.endIndex
      let line = source[lineStart..<lineEnd]
      let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })

      if trimmed.hasPrefix("#") {
        applyColor(palette.comment, to: trimmed.startIndex..<lineEnd, in: &output)
      } else if let colonIdx = line.firstIndex(of: ":") {
        let keyStart = trimmed.hasPrefix("- ") ? source.index(trimmed.startIndex, offsetBy: 2) : trimmed.startIndex
        if keyStart < colonIdx {
          applyColor(palette.property, to: keyStart..<colonIdx, in: &output)
        }
        let afterColon = source.index(after: colonIdx)
        if afterColon < lineEnd {
          highlightYAMLValue(&output, source: source, range: afterColon..<lineEnd, palette: palette)
        }
      }

      if lineEnd < source.endIndex {
        lineStart = source.index(after: lineEnd)
      } else {
        break
      }
    }
  }

  private static func highlightYAMLValue(
    _ output: inout AttributedString,
    source: String,
    range: Range<String.Index>,
    palette: Palette
  ) {
    let slice = source[range]
    let trimmed = slice.drop(while: { $0 == " " || $0 == "\t" })
    guard let first = trimmed.first else { return }
    if first == "#" {
      applyColor(palette.comment, to: trimmed.startIndex..<range.upperBound, in: &output)
    } else if first == "\"" || first == "'" {
      applyColor(palette.string, to: trimmed.startIndex..<range.upperBound, in: &output)
    } else {
      let val = trimmed.trimmingCharacters(in: .whitespaces)
      if val == "true" || val == "false" || val == "null" || val == "~" {
        applyColor(palette.keyword, to: trimmed.startIndex..<range.upperBound, in: &output)
      } else if Double(val) != nil {
        applyColor(palette.number, to: trimmed.startIndex..<range.upperBound, in: &output)
      }
    }
  }

  private static func highlightHTML(_ output: inout AttributedString, source: String, palette: Palette) {
    var i = source.startIndex
    let end = source.endIndex

    while i < end {
      if source[i...].hasPrefix("<!--") {
        let start = i
        if let close = source[i...].range(of: "-->") {
          i = close.upperBound
        } else {
          i = end
        }
        applyColor(palette.comment, to: start..<i, in: &output)
        continue
      }
      if source[i] == "<" {
        var cursor = source.index(after: i)
        if cursor < end, source[cursor] == "/" || source[cursor] == "!" {
          cursor = source.index(after: cursor)
        }
        let tagStart = cursor
        while cursor < end, source[cursor].isLetter || source[cursor].isNumber || source[cursor] == "-" || source[cursor] == ":" {
          cursor = source.index(after: cursor)
        }
        if tagStart < cursor {
          applyColor(palette.keyword, to: tagStart..<cursor, in: &output)
        }
        while cursor < end, source[cursor] != ">" {
          if source[cursor] == "\"" || source[cursor] == "'" {
            let quote = source[cursor]
            let s = cursor
            cursor = scanQuotedString(source, from: cursor, quote: quote)
            applyColor(palette.string, to: s..<cursor, in: &output)
          } else if source[cursor].isLetter {
            let attrStart = cursor
            while cursor < end, source[cursor].isLetter || source[cursor].isNumber || source[cursor] == "-" || source[cursor] == "_" {
              cursor = source.index(after: cursor)
            }
            applyColor(palette.property, to: attrStart..<cursor, in: &output)
          } else {
            cursor = source.index(after: cursor)
          }
        }
        i = cursor < end ? source.index(after: cursor) : end
        continue
      }
      i = source.index(after: i)
    }
  }

  private static func highlightMarkdown(_ output: inout AttributedString, source: String, palette: Palette) {
    var lineStart = source.startIndex
    while lineStart < source.endIndex {
      let lineEnd = source[lineStart...].firstIndex(where: \.isNewline) ?? source.endIndex
      let line = source[lineStart..<lineEnd]
      if line.hasPrefix("#") {
        applyColor(palette.keyword, to: lineStart..<lineEnd, in: &output)
      } else if line.hasPrefix(">") {
        applyColor(palette.comment, to: lineStart..<lineEnd, in: &output)
      } else if line.hasPrefix("```") {
        applyColor(palette.preprocessor, to: lineStart..<lineEnd, in: &output)
      }
      if lineEnd < source.endIndex {
        lineStart = source.index(after: lineEnd)
      } else {
        break
      }
    }
  }

  private static func highlightGeneralCode(
    _ output: inout AttributedString,
    source: String,
    keywords: Set<String>,
    caseInsensitiveKeywords: Bool,
    hashComments: Bool,
    slashComments: Bool,
    dashComments: Bool,
    attributes: Bool,
    palette: Palette
  ) {
    var i = source.startIndex
    let end = source.endIndex

    while i < end {
      let ch = source[i]

      if slashComments, ch == "/", let next = nextIndex(source, after: i), source[next] == "/" {
        let start = i
        i = source[i...].firstIndex(where: \.isNewline) ?? end
        applyColor(palette.comment, to: start..<i, in: &output)
        continue
      }
      if slashComments, ch == "/", let next = nextIndex(source, after: i), source[next] == "*" {
        let start = i
        let searchStart = source.index(after: next)
        if searchStart < end, let close = source[searchStart...].range(of: "*/") {
          i = close.upperBound
        } else {
          i = end
        }
        applyColor(palette.comment, to: start..<i, in: &output)
        continue
      }
      if hashComments, ch == "#" {
        let start = i
        i = source[i...].firstIndex(where: \.isNewline) ?? end
        applyColor(palette.comment, to: start..<i, in: &output)
        continue
      }
      if dashComments, ch == "-", let next = nextIndex(source, after: i), source[next] == "-" {
        let start = i
        i = source[i...].firstIndex(where: \.isNewline) ?? end
        applyColor(palette.comment, to: start..<i, in: &output)
        continue
      }

      if ch == "\"" || ch == "'" || ch == "`" {
        let start = i
        i = scanQuotedString(source, from: i, quote: ch)
        applyColor(palette.string, to: start..<i, in: &output)
        continue
      }

      if attributes, ch == "@" || ch == "#" {
        let start = i
        let next = source.index(after: i)
        if next < end, source[next].isLetter || source[next] == "_" {
          i = scanIdentifier(source, from: next)
          applyColor(palette.preprocessor, to: start..<i, in: &output)
          continue
        }
      }

      if ch.isNumber {
        let start = i
        i = scanNumber(source, from: i)
        applyColor(palette.number, to: start..<i, in: &output)
        continue
      }

      if ch.isLetter || ch == "_" || ch == "$" {
        let start = i
        i = scanIdentifier(source, from: i)
        let token = String(source[start..<i])
        let lookup = caseInsensitiveKeywords ? token.uppercased() : token

        if keywords.contains(lookup) {
          applyColor(palette.keyword, to: start..<i, in: &output)
        } else if ch == "$" {
          applyColor(palette.property, to: start..<i, in: &output)
        } else if let first = token.first, first.isUppercase, token.count > 1, token.contains(where: { $0.isLowercase }) {
          applyColor(palette.type, to: start..<i, in: &output)
        }
        continue
      }

      i = source.index(after: i)
    }
  }

  private static func nextIndex(_ s: String, after idx: String.Index) -> String.Index? {
    let next = s.index(after: idx)
    return next < s.endIndex ? next : nil
  }

  private static func scanQuotedString(_ s: String, from start: String.Index, quote: Character) -> String.Index {
    let end = s.endIndex
    if quote == "\"", s[start...].hasPrefix("\"\"\"") {
      let bodyStart = s.index(start, offsetBy: 3, limitedBy: end) ?? end
      if bodyStart < end, let close = s[bodyStart...].range(of: "\"\"\"") {
        return close.upperBound
      }
      return end
    }

    var i = s.index(after: start)
    while i < end {
      let c = s[i]
      if c == "\\" {
        i = s.index(after: i)
        if i < end { i = s.index(after: i) }
        continue
      }
      if c == quote {
        return s.index(after: i)
      }
      if c.isNewline, quote != "`" {
        return i
      }
      i = s.index(after: i)
    }
    return end
  }

  private static func scanNumber(_ s: String, from start: String.Index) -> String.Index {
    var i = start
    let end = s.endIndex
    if i < end, s[i] == "-" {
      let afterMinus = s.index(after: i)
      guard afterMinus < end, s[afterMinus].isNumber else { return start }
      i = afterMinus
    }
    while i < end {
      let c = s[i]
      if c.isNumber || c == "." || c == "_" || c == "x" || c == "X" || c == "e" || c == "E"
        || ("a"..."f").contains(c) || ("A"..."F").contains(c) {
        i = s.index(after: i)
      } else {
        break
      }
    }
    return i
  }

  private static func scanIdentifier(_ s: String, from start: String.Index) -> String.Index {
    var i = start
    let end = s.endIndex
    while i < end {
      let c = s[i]
      if c.isLetter || c.isNumber || c == "_" || c == "$" {
        i = s.index(after: i)
      } else {
        break
      }
    }
    return i
  }

  // MARK: - Keyword Tables

  private static let swiftKeywords: Set<String> = [
    "actor", "any", "as", "async", "await", "break", "case", "catch", "class", "continue",
    "default", "defer", "do", "else", "enum", "extension", "fallthrough", "false", "fileprivate",
    "for", "func", "guard", "if", "import", "in", "init", "inout", "internal", "is", "isolated",
    "let", "nil", "nonisolated", "open", "operator", "override", "private", "protocol", "public",
    "repeat", "rethrows", "return", "self", "Self", "sending", "some", "static", "struct",
    "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "var", "where", "while",
  ]

  private static let tsKeywords: Set<String> = [
    "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
    "default", "delete", "do", "else", "enum", "export", "extends", "false", "finally", "for",
    "from", "function", "if", "implements", "import", "in", "instanceof", "interface", "keyof",
    "let", "namespace", "new", "null", "of", "private", "protected", "public", "readonly",
    "return", "satisfies", "static", "super", "switch", "this", "throw", "true", "try", "type",
    "typeof", "undefined", "var", "void", "while", "yield",
  ]

  private static let pythonKeywords: Set<String> = [
    "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif",
    "else", "except", "False", "finally", "for", "from", "global", "if", "import", "in", "is",
    "lambda", "None", "nonlocal", "not", "or", "pass", "raise", "return", "True", "try", "while",
    "with", "yield", "match", "case",
  ]

  private static let rustKeywords: Set<String> = [
    "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
    "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
    "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type", "unsafe",
    "use", "where", "while",
  ]

  private static let goKeywords: Set<String> = [
    "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "false",
    "for", "func", "go", "goto", "if", "import", "interface", "map", "nil", "package", "range",
    "return", "select", "struct", "switch", "true", "type", "var",
  ]

  private static let sqlKeywords: Set<String> = [
    "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE",
    "TABLE", "ALTER", "DROP", "INDEX", "JOIN", "INNER", "LEFT", "RIGHT", "OUTER", "ON", "AS",
    "AND", "OR", "NOT", "NULL", "IS", "IN", "LIKE", "ORDER", "BY", "GROUP", "HAVING", "LIMIT",
    "OFFSET", "DISTINCT", "COUNT", "SUM", "AVG", "MIN", "MAX", "CASE", "WHEN", "THEN", "ELSE",
    "END", "UNION", "ALL", "PRIMARY", "KEY", "FOREIGN", "REFERENCES", "DEFAULT", "TRUE", "FALSE",
    "WITH", "RETURNING", "DESC", "ASC",
  ]

  private static let bashKeywords: Set<String> = [
    "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until", "case", "esac",
    "function", "return", "local", "export", "readonly", "set", "unset", "shift", "exit", "true",
    "false", "cd", "echo", "printf", "grep", "rg", "git", "swift", "xcodebuild", "npm", "pnpm",
    "bun", "yarn", "curl", "gh", "cat", "ls", "rm", "mkdir", "cp", "mv", "find", "sed", "awk",
  ]

  private static let cssKeywords: Set<String> = [
    "important", "inherit", "initial", "unset", "none", "auto", "solid", "flex", "grid", "block",
    "inline", "relative", "absolute", "fixed", "sticky", "hidden", "transparent", "currentColor",
  ]

  private static let genericKeywords: Set<String> = [
    "if", "else", "for", "while", "return", "class", "struct", "enum", "func", "function", "def",
    "const", "let", "var", "import", "export", "from", "public", "private", "static", "async",
    "await", "try", "catch", "throw", "true", "false", "null", "nil", "switch", "case", "default",
    "break", "continue", "new", "this", "self",
  ]

  // MARK: - Cache

  private struct CacheKey: Hashable, Sendable {
    let content: String
    let language: String
  }

  private final class HighlightCache: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let capacity = 256

    private struct State {
      var map: [CacheKey: AttributedString] = [:]
      var order: [CacheKey] = []
    }

    func value(forKey key: CacheKey) -> AttributedString? {
      lock.withLock { state in
        state.map[key]
      }
    }

    func insert(_ value: AttributedString, forKey key: CacheKey) {
      lock.withLock { state in
        if state.map[key] == nil {
          state.order.append(key)
          if state.order.count > capacity, let oldest = state.order.first {
            state.order.removeFirst()
            state.map.removeValue(forKey: oldest)
          }
        }
        state.map[key] = value
      }
    }
  }

  private static let cache = HighlightCache()
}
