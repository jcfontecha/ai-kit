import XCTest
@testable import AIKitElements

final class PromptInputQuestionSessionTests: XCTestCase {
  private let single = AskUserQuestion(
    id: "store",
    header: "Cache",
    question: "Which store should the cache use?",
    options: [.init("SQLite"), .init("Postgres")]
  )
  private let multi = AskUserQuestion(
    id: "targets",
    header: "Targets",
    question: "Which platforms?",
    options: [.init("iOS"), .init("macOS"), .init("visionOS")],
    multiSelect: true
  )
  private let choiceOnly = AskUserQuestion(
    id: "confirm",
    header: "Confirm",
    question: "Proceed?",
    options: [.init("Yes"), .init("No")],
    allowsCustomAnswer: false
  )

  func testSingleChoiceNeedsAPick() {
    var session = PromptInputQuestionSession()
    XCTAssertNil(session.answers(for: [single]))
    _ = session.toggle("Postgres", in: single)
    _ = session.toggle("SQLite", in: single)
    XCTAssertEqual(session.answers(for: [single]), ["store": .options(["SQLite"])])
  }

  func testMultiChoiceKeepsPickOrderAndAcceptsNone() {
    var session = PromptInputQuestionSession()
    XCTAssertEqual(session.answers(for: [multi]), ["targets": .options([])])
    _ = session.toggle("macOS", in: multi)
    _ = session.toggle("iOS", in: multi)
    _ = session.toggle("visionOS", in: multi)
    _ = session.toggle("macOS", in: multi)
    XCTAssertEqual(session.answers(for: [multi]), ["targets": .options(["iOS", "visionOS"])])
  }

  func testTypedAnswerReplacesPicksAndPickingReturnsIt() {
    var session = PromptInputQuestionSession()
    _ = session.toggle("SQLite", in: single)
    session.setCustomAnswer("  Redis  ", for: single)
    XCTAssertFalse(session.isSelected("SQLite", in: single))
    XCTAssertEqual(session.answers(for: [single]), ["store": .text("Redis")])

    XCTAssertEqual(session.toggle("Postgres", in: single), "Redis")
    XCTAssertEqual(session.draft(for: single).customAnswer, "")
    XCTAssertEqual(session.answers(for: [single]), ["store": .options(["Postgres"])])
  }

  func testBlankTypingKeepsThePick() {
    var session = PromptInputQuestionSession()
    _ = session.toggle("SQLite", in: single)
    session.setCustomAnswer("   ", for: single)
    XCTAssertTrue(session.isSelected("SQLite", in: single))
    XCTAssertEqual(session.answers(for: [single]), ["store": .options(["SQLite"])])
  }

  func testChoiceOnlyIgnoresTyping() {
    var session = PromptInputQuestionSession()
    session.setCustomAnswer("Maybe", for: choiceOnly)
    XCTAssertNil(session.answers(for: [choiceOnly]))
    XCTAssertNil(session.toggle("Yes", in: choiceOnly))
    XCTAssertEqual(session.answers(for: [choiceOnly]), ["confirm": .options(["Yes"])])
  }

  func testEveryQuestionMustBeAnswered() {
    var session = PromptInputQuestionSession()
    _ = session.toggle("SQLite", in: single)
    XCTAssertNil(session.answers(for: [single, choiceOnly]))
    _ = session.toggle("No", in: choiceOnly)
    XCTAssertEqual(
      session.answers(for: [single, multi, choiceOnly]),
      ["store": .options(["SQLite"]), "targets": .options([]), "confirm": .options(["No"])]
    )
  }
}
