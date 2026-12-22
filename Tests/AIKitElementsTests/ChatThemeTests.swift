import XCTest
import AIKit
@testable import AIKitElements

final class ChatThemeTests: XCTestCase {
  func testTheStandardComposerIsTheRegularGlassOne() {
    let composer = ChatTheme.standard.composer
    XCTAssertNil(composer.fill)
    XCTAssertEqual(composer.metrics, .regular)
    XCTAssertEqual(composer.questionStyle, .detailed)
    XCTAssertEqual(PromptInputMetrics.regular.surfaceCornerRadius, PromptInputMetrics.regular.collapsedHeight / 2)
  }

  func testALargeComposerKeepsItsControlsConcentric() {
    let large = PromptInputMetrics.large
    XCTAssertEqual(ChatTheme.ComposerTheme(size: .large).metrics, large)
    XCTAssertEqual(large.surfaceCornerRadius, large.collapsedHeight / 2)
    // A control in the open composer's corner sits as far from the bottom as from the side.
    XCTAssertEqual(large.bottomInset + (large.rowHeight - large.controlSize) / 2, large.controlInset)
  }

  func testTheStandardMessageKeepsItsBubbleAndSquarePictures() {
    let message = ChatTheme.standard.message
    XCTAssertNil(message.userBubble)
    let bubble = ChatTheme.BubbleTheme()
    XCTAssertEqual(bubble.cornerRadius, 14)
    XCTAssertEqual(bubble.padding.leading, 12)
    XCTAssertEqual(message.pictures.height, 52)
    XCTAssertFalse(message.pictures.keepsShape)
    XCTAssertFalse(message.pictures.loadsLinks)
  }
}
