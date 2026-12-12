import XCTest
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
@testable import AIKitElements

@MainActor
final class MessageTextLayoutTests: XCTestCase {
  private func style(bodySize: CGFloat = 17) -> MessageTextStyle {
    MessageTextStyle(
      bodySize: bodySize,
      textColor: .black,
      secondaryTextColor: .gray,
      inlineCodeBackground: .lightGray,
      markdown: .init()
    )
  }

  private func segments(_ markdown: String, bodySize: CGFloat = 17) -> [MessageTextSegment] {
    MessageTextLayout.segments(markdown: markdown, style: style(bodySize: bodySize))
  }

  private func text(_ markdown: String) throws -> NSAttributedString {
    let all = segments(markdown)
    XCTAssertEqual(all.count, 1, "expected one text segment")
    guard case .text(let text, _) = try XCTUnwrap(all.first).content else {
      throw XCTSkip("not a text segment")
    }
    return text
  }

  private func readable(_ markdown: String) throws -> String {
    let text = try text(markdown)
    return MessageTextLayout.readableText(text, range: NSRange(location: 0, length: text.length))
  }

  private func kinds(_ segments: [MessageTextSegment]) -> [String] {
    segments.map { segment in
      switch segment.content {
      case .text: "text"
      case .markdown: "markdown"
      }
    }
  }

  // MARK: Segments

  func testParagraphsHeadingsListsAndQuotesShareOneSelectableText() {
    let markdown = """
    Intro with **bold**.

    ## Heading

    - one
    - two
      1. nested

    > quoted
    """
    XCTAssertEqual(kinds(segments(markdown)), ["text"])
  }

  func testMarkdownUISegmentsCarryTheMessagesReferenceDefinitions() throws {
    let markdown = """
    Intro.

    ![photo][image]

    [image]: https://example.com/photo.png
    [^1]: A footnote.
    """
    let image = try XCTUnwrap(segments(markdown).first { $0.source.contains("![photo][image]") })
    guard case .markdown(let drawn) = image.content else { return XCTFail("the image stays with MarkdownUI") }
    XCTAssertTrue(drawn.contains("[image]: https://example.com/photo.png"), "the reference resolves when MarkdownUI parses the slice")
    XCTAssertFalse(drawn.contains("[^1]:"), "footnotes are not link definitions")
    XCTAssertFalse(image.source.contains("[image]:"), "copy and cite read only the block itself")
  }

  func testCodeTablesRulesTaskListsAndImagesStayWithMarkdownUI() {
    let markdown = """
    Before.

    ```swift
    let x = 1
    ```

    Middle.

    | a | b |
    |---|---|
    | 1 | 2 |

    ---

    - [ ] task

    ![alt](https://example.com/a.png)

    - item

      ```
      code in a list
      ```

    After.
    """
    let result = segments(markdown)
    XCTAssertEqual(kinds(result), ["text", "markdown", "text", "markdown", "text"])
    XCTAssertEqual(result[1].source, "```swift\nlet x = 1\n```")
    XCTAssertTrue(result[3].source.hasPrefix("| a | b |"), result[3].source)
    XCTAssertTrue(result[3].source.hasSuffix("  ```"), "the list holding code goes with it: \(result[3].source)")
    XCTAssertEqual(result[4].source, "After.")
  }

  func testSegmentsAreSpacedLikeMarkdownUIBlocks() {
    // Paragraph bottom: 0.65em of 17 = 11. Code top: 0.2em = 3. Rule: 0.85em = 14.
    let result = segments("Before.\n\n```\ncode\n```\n\nAfter.\n\n---\n\nEnd.")
    XCTAssertEqual(result.map(\.spacingBefore), [0, 11, 11, 14, 14])
  }

  func testQuotePaddingAtTheEndsBecomesInsets() throws {
    let result = segments("> quoted")
    guard case .text(_, let insets) = try XCTUnwrap(result.first).content else {
      return XCTFail("expected text")
    }
    XCTAssertEqual(insets, MessageTextInsets(top: 1, bottom: 1))
  }

  // MARK: Copy

  func testCopiedWordsReadAsWritten() throws {
    let markdown = """
    Intro with `code` and a [link](https://example.com).

    - one
    - two
      - nested

    1. first
    2. second

    > quoted
    """ + "\n\nLine one  \nLine two<br>  Line three"
    XCTAssertEqual(try readable(markdown), """
    Intro with code and a link.

    • one
    • two
      • nested

    1. first
    2. second

    quoted

    Line one
    Line two
    Line three
    """)
  }

  func testAPartlySelectedMarkerCopiesWhole() throws {
    let text = try text("- one\n- two")
    let string = text.string as NSString
    let two = string.range(of: "two")
    // From the tab before the second marker to the end of its word.
    let start = string.range(of: "\t", options: [], range: NSRange(location: 4, length: string.length - 4)).location
    let range = NSRange(location: start, length: NSMaxRange(two) - start)
    XCTAssertEqual(MessageTextLayout.readableText(text, range: range), "• two")
    XCTAssertEqual(MessageTextLayout.readableText(text, range: two), "two")
  }

  // MARK: Attributes

  func testInlineStylesKeepTheirLook() throws {
    let text = try text("Plain **bold** `code` ~~gone~~ [link](https://example.com/a)")
    let string = text.string as NSString

    let bold = text.attribute(.font, at: string.range(of: "bold").location, effectiveRange: nil) as? MessageTextFont
    XCTAssertEqual(bold, MessageTextFont.systemFont(ofSize: 17, weight: .semibold))

    let codeLocation = string.range(of: "code").location
    let code = text.attribute(.font, at: codeLocation, effectiveRange: nil) as? MessageTextFont
    XCTAssertEqual(code, MessageTextFont.monospacedSystemFont(ofSize: 15, weight: .regular))
    XCTAssertNotNil(text.attribute(.backgroundColor, at: codeLocation, effectiveRange: nil))

    let gone = string.range(of: "gone").location
    XCTAssertEqual(text.attribute(.strikethroughStyle, at: gone, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)

    let link = text.attribute(.link, at: string.range(of: "link").location, effectiveRange: nil) as? URL
    XCTAssertEqual(link, URL(string: "https://example.com/a"))
  }

  func testHeadingsUseTheThemeScale() throws {
    let text = try text("## Heading")
    let font = text.attribute(.font, at: 0, effectiveRange: nil) as? MessageTextFont
    // 1.12em of 17, rounded as MarkdownUI rounds it.
    XCTAssertEqual(font, MessageTextFont.systemFont(ofSize: 19, weight: .semibold))
  }

  func testBlockQuotesCarryTheirBarAndSecondaryColor() throws {
    let text = try text("> quoted")
    let bars = text.attribute(.aikitQuoteBars, at: 0, effectiveRange: nil) as? [CGFloat]
    XCTAssertEqual(bars, [0])
    XCTAssertEqual(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? MessageTextColor, .gray)
    let paragraph = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    XCTAssertEqual(paragraph?.headIndent, 12.5)
  }

  func testListItemsUseMarkdownUIsMarkerColumn() throws {
    let text = try text("1. one\n2. two")
    let paragraph = try XCTUnwrap(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    // A 1.5em marker column (26 at 17), then the label's 8 pt.
    XCTAssertEqual(paragraph.tabStops.map(\.location), [26, 34])
    XCTAssertEqual(paragraph.headIndent, 34)
    XCTAssertEqual(paragraph.firstLineHeadIndent, 0)
  }

  // MARK: Matching MarkdownUI

  #if os(macOS)
  /// The selectable layout, measured with TextKit 2 (as `UITextView` lays it out), against what
  /// `AssistantMarkdown` draws, at macOS's 13 pt body.
  func testLayoutHeightsMatchAssistantMarkdown() {
    let width: CGFloat = 320
    let exact: [String] = [
      "Hello world.",
      "A longer paragraph that wraps across a few lines when it is laid out at three hundred and twenty points, which it should.",
      "First paragraph.\n\nSecond paragraph.",
      "- one\n- two\n- three",
      "- one item long enough to wrap onto a second line at this width for sure, yes\n- two",
      "1. one\n2. two\n10. ten",
      "- outer\n  - inner\n  - inner two\n- outer two",
      "- one\n\n- two",
      "Before.\n\n> A quoted line long enough to wrap onto another line here, it should.\n\nAfter.",
      "Some `inline code`, **bold**, *italic* and a [link](https://example.com).",
      "Line one  \nLine two",
      "Here is a list:\n\n- one\n- two\n\nAnd after.",
      "1. One\n2. Two\n\n> A quote",
      "Before.\n\n```swift\nlet x = 1\n```\n\nAfter.",
      "Before.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nAfter.",
      "Before.\n\n---\n\nAfter.",
    ]
    for markdown in exact {
      XCTAssertEqual(selectableHeight(markdown, width: width), markdownHeight(markdown, width: width), markdown)
    }
    // Headings: the two text engines round a heading's line height apart by up to a point.
    for markdown in ["Intro.\n\n## A heading\n\nBody.", "# Title\n\nBody."] {
      XCTAssertEqual(selectableHeight(markdown, width: width), markdownHeight(markdown, width: width), accuracy: 1, markdown)
    }
  }

  private func markdownHeight(_ markdown: String, width: CGFloat) -> CGFloat {
    let host = NSHostingView(rootView: AssistantMarkdown(text: markdown)
      .frame(width: width, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true))
    host.frame = CGRect(x: 0, y: 0, width: width, height: 2000)
    host.layoutSubtreeIfNeeded()
    return host.fittingSize.height
  }

  private func selectableHeight(_ markdown: String, width: CGFloat) -> CGFloat {
    segments(markdown, bodySize: 13).reduce(0) { height, segment in
      switch segment.content {
      case .text(let text, let insets):
        height + segment.spacingBefore + insets.top + textKitHeight(text, width: width) + insets.bottom
      case .markdown(let source):
        height + segment.spacingBefore + markdownHeight(source, width: width)
      }
    }
  }

  private func textKitHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
    let view = NSTextView(usingTextLayoutManager: true)
    view.textContainerInset = .zero
    view.textContainer?.lineFragmentPadding = 0
    view.textContainer?.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
    view.textStorage?.setAttributedString(text)
    guard let layoutManager = view.textLayoutManager else { return -1 }
    layoutManager.ensureLayout(for: layoutManager.documentRange)
    return layoutManager.usageBoundsForTextContainer.height
  }
  #endif
}
