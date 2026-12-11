import XCTest
import SwiftUI
import AIKit
@testable import AIKitElements

final class PromptInputAttachmentPeekLayoutTests: XCTestCase {
  private typealias Layout = PromptInputAttachmentPeekLayout

  private let photo = PromptInputAttachment.file(ChatFilePart(data: .data(Data()), mediaType: "image/jpeg"))
  private let pdf = PromptInputAttachment.file(ChatFilePart(data: .data(Data()), filename: "Notes.pdf", mediaType: "application/pdf"))
  private let quote = PromptInputAttachment.quote("The gap is now wider than either method's error bars.")

  func testCardsAreTheChipsScaledDown() {
    let cards = Layout.cards(for: [photo, quote], composerWidth: 400)

    XCTAssertEqual(cards[0].size, CGSize(width: 52 * Layout.scale, height: 52 * Layout.scale))
    XCTAssertEqual(cards[1].size, CGSize(width: 150 * Layout.scale, height: 52 * Layout.scale))
  }

  func testCardsRunFromTheLeadingEdgeEachShowingItsLeadingPart() {
    let cards = Layout.cards(for: [photo, quote, pdf], composerWidth: 600)

    XCTAssertEqual(cards[0].x, Layout.leadingInset)
    // A photo shows most of itself; a wide card at most `maxReveal`.
    XCTAssertEqual(cards[1].x - cards[0].x, cards[0].size.width * 0.8, accuracy: 0.001)
    XCTAssertEqual(cards[2].x - cards[1].x, Layout.maxReveal, accuracy: 0.001)
  }

  func testCrowdedCardsSqueezeToFitInsideTheComposer() throws {
    let attachments = Array(repeating: [quote, pdf, photo], count: 3).flatMap { $0 }.map { PromptInputAttachment($0.content) }
    let width: CGFloat = 340
    let cards = Layout.cards(for: attachments, composerWidth: width)

    let last = try XCTUnwrap(cards.last)
    XCTAssertEqual(last.x + last.size.width, width * Layout.maxWidthFraction, accuracy: 0.001)
    XCTAssertEqual(cards.first?.x, Layout.leadingInset)
    XCTAssertEqual(cards.map(\.x), cards.map(\.x).sorted())
  }

  func testAddingAnAttachmentLeavesTheOthersWhereTheyWere() {
    let before = Layout.cards(for: [photo, quote], composerWidth: 400)
    let after = Layout.cards(for: [photo, quote, pdf], composerWidth: 400)

    XCTAssertEqual(Array(after.prefix(2)), before)
  }

  func testEveryCardPeeksWithinTheReservedHeight() {
    let attachments = (0..<12).map { _ in PromptInputAttachment.quote("Quote") }
    let cards = Layout.cards(for: attachments, composerWidth: 400)

    for card in cards {
      let tiltRise = card.size.width / 2 * CGFloat(sin(abs(card.tilt.radians)))
      XCTAssertLessThanOrEqual(card.peek + tiltRise, Layout.reservedHeight + 1)
      XCTAssertLessThan(card.peek, card.size.height)
    }
  }

  func testNoAttachmentsNoCards() {
    XCTAssertTrue(Layout.cards(for: [], composerWidth: 400).isEmpty)
  }

  func testFileDetailNamesItsKindAndSize() {
    let file = ChatFilePart(data: .data(Data(count: 2_048)), filename: "Riess et al. 2022.pdf", mediaType: "application/pdf")
    let detail = PromptInputAttachmentChip.detail(of: file)

    XCTAssertTrue(detail.hasPrefix("PDF · "), detail)
    XCTAssertEqual(PromptInputAttachmentChip.detail(of: ChatFilePart(data: .url(URL(string: "https://example.com/a")!), mediaType: "text/csv")), "CSV")
  }
}
