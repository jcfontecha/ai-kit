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

  func testWordsGoWhereTheDictationWasStarted() {
    let store = AskUserQuestion(id: "store", header: "Cache", question: "Which store?", options: [.init("SQLite")])
    let asked = AskUserQuestionRequest(id: "first", questions: [store])
    // A question that arrives while the draft is dictated doesn't take its words.
    XCTAssertNil(PromptInputDictationDestination(question: nil, in: nil).question(in: asked))

    let answer = PromptInputDictationDestination(question: store, in: asked)
    XCTAssertEqual(answer.question(in: asked)?.id, "store")
    XCTAssertNil(answer.question(in: nil))
    XCTAssertNil(answer.question(in: AskUserQuestionRequest(id: "second", questions: [store])))
  }
}
