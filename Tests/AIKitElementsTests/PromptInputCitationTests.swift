import XCTest
import SwiftUI
import AIKit
@testable import AIKitElements

final class PromptInputCitationTests: XCTestCase {
  func testAQuoteCarriesItsCommentAndMessage() throws {
    let attachment = PromptInputAttachment.quote("Open on the result.", comment: "Too abrupt", messageID: "m1")

    let quote = try XCTUnwrap(attachment.quote)
    XCTAssertEqual(quote.text, "Open on the result.")
    XCTAssertEqual(quote.comment, "Too abrupt")
    XCTAssertEqual(quote.messageID, "m1")
    XCTAssertNil(attachment.file)
  }

  func testAQuoteWithoutACommentHasAnEmptyOne() {
    XCTAssertEqual(PromptInputAttachment.quote("Open on the result.").quote?.comment, "")
  }

  func testANewCitationStartsWithNoCommentAndAttaches() {
    let citing = PromptInputCiting(quote: PromptInputQuote(text: "Open on the result.", messageID: "m1"))

    XCTAssertEqual(citing.comment, "")
    XCTAssertNil(citing.attachmentID)
    XCTAssertEqual(citing.title, "Cite")
    XCTAssertEqual(citing.actionLabel, "Attach")
  }

  func testEditingAnAttachedQuoteStartsFromItsComment() {
    let id = UUID()
    let citing = PromptInputCiting(
      quote: PromptInputQuote(text: "Open on the result.", comment: "Too abrupt"),
      attachmentID: id
    )

    XCTAssertEqual(citing.comment, "Too abrupt")
    XCTAssertEqual(citing.attachmentID, id)
    XCTAssertEqual(citing.title, "Edit comment")
    XCTAssertEqual(citing.actionLabel, "Save")
  }

  func testTheAttachedQuoteKeepsTheTrimmedComment() {
    var citing = PromptInputCiting(quote: PromptInputQuote(text: "Open on the result.", messageID: "m1"))
    citing.comment = "  Make it land slower \n"

    XCTAssertEqual(
      citing.attachedQuote,
      PromptInputQuote(text: "Open on the result.", comment: "Make it land slower", messageID: "m1")
    )
  }

  func testABlankCommentAttachesAsNone() {
    var citing = PromptInputCiting(quote: PromptInputQuote(text: "Open on the result.", comment: "Too abrupt"))
    citing.comment = "   "

    XCTAssertEqual(citing.attachedQuote.comment, "")
  }

  func testEachCiteIsItsOwnRequest() {
    let quote = PromptInputQuote(text: "Open on the result.")
    XCTAssertNotEqual(PromptInputCiteRequest(quote: quote), PromptInputCiteRequest(quote: quote))
  }

  func testCiteQuotesTheWordsWithoutTheirMarks() {
    XCTAssertEqual(
      PromptInputQuote.plainText(fromMarkdown: "**Day Zero** opens on [a count](https://example.com), _which works_."),
      "Day Zero opens on a count, which works.")
    XCTAssertEqual(PromptInputQuote.plainText(fromMarkdown: "First line\nSecond line"), "First line\nSecond line")
  }

  func testCiteQuotesBlocksWithoutTheirMarks() {
    let markdown = """
      ## Summary

      Open on the result.

      - One **hook**
      - Two
        - Nested

      1. First
      2. Second

      > A line they said

      ---

      ```swift
      let take = 3
      ```
      """
    XCTAssertEqual(PromptInputQuote.plainText(fromMarkdown: markdown), """
      Summary

      Open on the result.

      • One hook
      • Two
        • Nested

      1. First
      2. Second

      A line they said

      let take = 3
      """)
  }

  func testCiteQuotesATableRowByRow() {
    XCTAssertEqual(
      PromptInputQuote.plainText(fromMarkdown: "| Title | Views |\n|---|---|\n| Day Zero | 12k |"),
      "Title | Views\nDay Zero | 12k")
  }

  func testAMessagesTextPartsJoinAsParagraphs() {
    let parts: [ChatMessagePart] = [
      .text(.init(id: "t1", text: "Here's the plan. ", state: .done)),
      .tool(.init(toolCallID: "c1", toolName: "updateTasks", input: .object([:]), state: .inputAvailable)),
      .text(.init(id: "t2", text: "Day Zero works.", state: .done)),
    ]
    XCTAssertEqual(assistantCopyText(parts), "Here's the plan.\n\nDay Zero works.")
  }
}
