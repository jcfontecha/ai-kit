import XCTest
@testable import AIKitElements

final class CodeSyntaxHighlighterTests: XCTestCase {
  func testNormalizeLanguageAndParseFenceInfo() {
    XCTAssertEqual(DefaultCodeSyntaxHighlighter.normalizeLanguage("ts"), "typescript")
    XCTAssertEqual(DefaultCodeSyntaxHighlighter.normalizeLanguage("zsh"), "bash")
    XCTAssertEqual(DefaultCodeSyntaxHighlighter.normalizeLanguage("patch"), "diff")

    let parsed = DefaultCodeSyntaxHighlighter.parseFenceInfo("swift title=CacheStore.swift")
    XCTAssertEqual(parsed.language, "swift")
    XCTAssertEqual(parsed.title, "CacheStore.swift")

    let bare = DefaultCodeSyntaxHighlighter.parseFenceInfo("json")
    XCTAssertEqual(bare.language, "json")
    XCTAssertNil(bare.title)
  }

  func testHighlightProducesStyledRunsForSwiftJSONAndDiff() {
    let highlighter = DefaultCodeSyntaxHighlighter()

    let swiftCode = """
    // Comment
    public actor Store {
      let count = 42
      let name = "hello"
    }
    """
    let swiftAttr = highlighter.highlightedAttributedString(swiftCode, language: "swift")
    XCTAssertEqual(String(swiftAttr.characters), swiftCode)
    XCTAssertGreaterThan(swiftAttr.runs.count, 3)

    let jsonCode = "{\"key\": \"value\", \"ok\": true, \"n\": 7}"
    let jsonAttr = highlighter.highlightedAttributedString(jsonCode, language: "json")
    XCTAssertEqual(String(jsonAttr.characters), jsonCode)
    XCTAssertGreaterThan(jsonAttr.runs.count, 3)

    let diffCode = "@@ -1,2 +1,2 @@\n-old\n+new"
    let diffAttr = highlighter.highlightedAttributedString(diffCode, language: "diff")
    XCTAssertEqual(String(diffAttr.characters), diffCode)
    XCTAssertGreaterThanOrEqual(diffAttr.runs.count, 3)
  }

  func testDiffClassifierHandlesConcatenatedUnifiedDiffsAndMixedLineEndings() {
    let lines = [
      "--- a/Counter.swift",
      "+++ b/Counter.swift",
      "@@ -1,2 +1,2 @@",
      "---counter",
      "+++counter",
      " return counter",
      "--- a/Other.swift",
      "+++ b/Other.swift",
      "@@ -1 +1 @@",
      "-old",
      "+new",
    ]

    for separator in ["\n", "\r\n", "\r"] {
      let diff = lines.joined(separator: separator)
      let classified = DefaultCodeSyntaxHighlighter.classifyDiffLines(diff)
      XCTAssertEqual(classified.count, 11)
      XCTAssertEqual(classified[0].kind, .header)
      XCTAssertEqual(classified[1].kind, .header)
      XCTAssertEqual(classified[2].kind, .hunk)
      XCTAssertEqual(classified[3].line, "---counter")
      XCTAssertEqual(classified[3].kind, .removed)
      XCTAssertEqual(classified[4].line, "+++counter")
      XCTAssertEqual(classified[4].kind, .added)
      XCTAssertEqual(classified[5].kind, .context)
      XCTAssertEqual(classified[6].kind, .header)
      XCTAssertEqual(classified[7].kind, .header)
      XCTAssertEqual(classified[8].kind, .hunk)
      XCTAssertEqual(classified[9].kind, .removed)
      XCTAssertEqual(classified[10].kind, .added)
    }

    let mixed = "--- a/A.swift\r\n+++ b/A.swift\r@@ -1 +1 @@\n-old\r\n+new"
    let highlighted = DefaultCodeSyntaxHighlighter().highlightedAttributedString(mixed, language: "diff")
    XCTAssertEqual(String(highlighted.characters), mixed)
  }

  func testDiffClassifierRejectsNegativeHunkCountsWithoutCrashing() {
    let malformed = """
    @@ -1,\(Int.min) +1,1 @@
    -old
    +new
    """
    let classified = DefaultCodeSyntaxHighlighter.classifyDiffLines(malformed)
    XCTAssertEqual(classified.count, 3)
    XCTAssertEqual(classified[0].kind, .context)
    XCTAssertEqual(classified[1].kind, .removed)
    XCTAssertEqual(classified[2].kind, .added)
  }
}
