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

  func testMarkdownTableSerializerExportsRFC4180CSV() {
    let markdown = """
    | Strategy | Cost | Notes |
    | --- | --- | --- |
    | LRU | O(1) | Fast, bounded |
    | "TTL" | O(1) | Time-based |
    """

    let rows = MarkdownTableSerializer.parseRows(fromMarkdown: markdown)
    XCTAssertEqual(rows.count, 3)
    XCTAssertEqual(rows[0], ["Strategy", "Cost", "Notes"])
    XCTAssertEqual(rows[1], ["LRU", "O(1)", "Fast, bounded"])

    let csv = MarkdownTableSerializer.csv(fromMarkdown: markdown)
    XCTAssertEqual(
      csv,
      """
      Strategy,Cost,Notes
      LRU,O(1),"Fast, bounded"
      "\"\"TTL\"\"",O(1),Time-based
      """
    )
  }
}
