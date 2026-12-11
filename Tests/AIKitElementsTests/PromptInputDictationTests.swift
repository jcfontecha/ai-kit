import XCTest
@testable import AIKitElements

final class PromptInputDictationTests: XCTestCase {
  func testTranscriptFillsAnEmptyDraft() {
    XCTAssertEqual(PromptInputDictation.appending(" Ship it. \n", to: ""), "Ship it.")
  }

  func testTranscriptFollowsTheDraftAfterASpace() {
    XCTAssertEqual(PromptInputDictation.appending("Ship it.", to: "Looks good."), "Looks good. Ship it.")
  }

  func testTranscriptAddsNoSpaceAfterWhitespace() {
    XCTAssertEqual(PromptInputDictation.appending("Ship it.", to: "Looks good. "), "Looks good. Ship it.")
    XCTAssertEqual(PromptInputDictation.appending("Ship it.", to: "Note:\n"), "Note:\nShip it.")
  }

  func testSilenceLeavesTheDraftAlone() {
    XCTAssertEqual(PromptInputDictation.appending("  \n", to: "Looks good."), "Looks good.")
    XCTAssertEqual(PromptInputDictation.appending("", to: ""), "")
  }

  func testLevelSpansQuietToLoudSpeech() {
    XCTAssertEqual(PromptInputDictation.level(decibels: -160), 0)
    XCTAssertEqual(PromptInputDictation.level(decibels: -50), 0)
    XCTAssertEqual(PromptInputDictation.level(decibels: -30), 0.5, accuracy: 0.0001)
    XCTAssertEqual(PromptInputDictation.level(decibels: -10), 1)
    XCTAssertEqual(PromptInputDictation.level(decibels: 0), 1)
  }
}
