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

  func testPicturesAreForQuestionsWhoseEveryAnswerHasOne() {
    func question(_ pictures: [String?]) -> AskUserQuestion {
      AskUserQuestion(id: "cover", header: "", question: "Which is the cover?", options: pictures.enumerated().map { index, picture in
        .init("Unsplash", id: "\(index)", picture: picture.flatMap(URL.init(string:)))
      })
    }
    XCTAssertTrue(question(["file:///a.jpg", "file:///b.jpg"]).isAnsweredWithPictures)
    XCTAssertFalse(question(["file:///a.jpg", nil]).isAnsweredWithPictures)
    XCTAssertFalse(question([nil, nil]).isAnsweredWithPictures)
    XCTAssertFalse(question(["file:///a.jpg"]).isAnsweredWithPictures)
    XCTAssertFalse(question([]).isAnsweredWithPictures)
    // A code sample or a sketch needs the room of the list.
    var drawn = question(["file:///a.jpg", "file:///b.jpg"])
    drawn.options[0].preview = "[ title ]"
    XCTAssertFalse(drawn.isAnsweredWithPictures)
  }

  func testAnOptionIsNamedByItsLabelUnlessItHasAnID() {
    var plain = AskUserQuestion.Option("Red"), named = AskUserQuestion.Option("Red", id: "1")
    plain.label = "Blue"
    named.label = "Blue"
    XCTAssertEqual([plain.id, named.id], ["Blue", "1"])
  }

  /// As two pictures found at the same place do.
  func testOptionsWithTheSameWordsAreToldApartByID() {
    let found = AskUserQuestion(
      id: "found", header: "", question: "Which ones go in?",
      options: [.init("Unsplash", id: "a"), .init("Unsplash", id: "b"), .init("City blog", id: "c")], multiSelect: true
    )
    var session = PromptInputQuestionSession()
    _ = session.toggle("c", in: found)
    _ = session.toggle("a", in: found)
    XCTAssertTrue(session.isSelected("a", in: found))
    XCTAssertFalse(session.isSelected("b", in: found))
    XCTAssertEqual(session.answers(for: [found]), ["found": .options(["c", "a"])])
  }

  /// The card is 330 points between its margins on most iPhones.
  func testTwoOrThreePicturesShareTheRoomWhole() {
    let slides = PromptInputQuestionPictureRow(ratios: [4 / 5, 4 / 5], room: 330)
    XCTAssertEqual(slides.height, 200)
    XCTAssertEqual(slides.widths, [160, 160])

    let mixed = PromptInputQuestionPictureRow(ratios: [4 / 5, 3 / 4, 9 / 16], room: 330)
    XCTAssertEqual(mixed.height, 149, accuracy: 1)
    XCTAssertEqual(mixed.widths.reduce(0, +) + 16, 330, accuracy: 0.01)
  }

  func testQuestionDraftsSurviveRecreationButNeverCrossRequestsOrDrafts() {
    var drafts = PromptInputQuestionDrafts()
    let key = PromptInputQuestionDrafts.Key(draftID: "one", requestID: "ask")
    var session = drafts[key]
    _ = session.toggle("macOS", in: multi)
    _ = session.toggle("iOS", in: multi)
    session.index = 1
    session.setCustomAnswer("  unfinished ", for: single)
    drafts[key] = session
    XCTAssertEqual(drafts[key].index, 1)
    XCTAssertEqual(drafts[key].draft(for: single).customAnswer, "  unfinished ")
    XCTAssertEqual(drafts[key].answers(for: [multi, single]), ["targets": .options(["macOS", "iOS"]), "store": .text("unfinished")])
    XCTAssertTrue(drafts[.init(draftID: "two", requestID: "ask")].drafts.isEmpty)
    XCTAssertTrue(drafts[.init(draftID: "one", requestID: "other")].drafts.isEmpty)
    drafts.remove(key)
    XCTAssertTrue(drafts[key].drafts.isEmpty)
  }

  func testVoiceOverGoesToTheQuestionAndBackToTheFieldOfTheSameDraft() {
    let first = PromptInputVoiceOverTarget.question(.init(draftID: "one", requestID: "ask"), "targets")
    let next = PromptInputVoiceOverTarget.question(.init(draftID: "one", requestID: "ask"), "store")
    XCTAssertEqual(PromptInputVoiceOverTarget.after(nil, shown: first, draftID: "one"), first)
    XCTAssertEqual(PromptInputVoiceOverTarget.after(first, shown: next, draftID: "one"), next)
    XCTAssertEqual(PromptInputVoiceOverTarget.after(next, shown: nil, draftID: "one"), .field)
    // Another conversation came in its place.
    XCTAssertNil(PromptInputVoiceOverTarget.after(first, shown: nil, draftID: "two"))
    XCTAssertNil(PromptInputVoiceOverTarget.after(nil, shown: nil, draftID: "one"))
  }

  func testNarrowPictureRowsOptInWithoutChangingScrollingDefaults() {
    let ratios: [CGFloat?] = [0.75, 0.75, 0.75]
    XCTAssertEqual(ChatTheme.ComposerTheme().questionPictureHeights, 130...200)
    for room: CGFloat in [256, 304, 320] {
      let row = PromptInputQuestionPictureRow(ratios: ratios, room: room, heights: 96...200)
      XCTAssertEqual(row.widths.reduce(0, +) + 16, room, accuracy: 0.01)
    }
    XCTAssertEqual(PromptInputQuestionPictureRow(ratios: ratios, room: 256).height, 150)
    XCTAssertEqual(PromptInputQuestionPictureRow(ratios: ratios, room: 200, heights: 96...120).height, 120)
  }

  func testMoreOrWiderPicturesScroll() {
    XCTAssertEqual(PromptInputQuestionPictureRow(ratios: Array(repeating: 3 / 4, count: 4), room: 330).height, 150)
    let wide = PromptInputQuestionPictureRow(ratios: [16 / 9, 4 / 3, 1], room: 330)
    XCTAssertEqual(wide.height, 150)
    XCTAssertGreaterThan(wide.widths.reduce(0, +), 330)
    // Wider than 4:3 and narrower than 9:16 are cropped to that, and one that isn't there keeps a place.
    XCTAssertEqual(wide.widths[0], 200, accuracy: 0.01)
    let tall = PromptInputQuestionPictureRow(ratios: [1 / 3, nil, 3 / 4, 1], room: 330)
    XCTAssertEqual(tall.widths[0], 150 * 9 / 16, accuracy: 0.01)
    XCTAssertEqual(tall.widths[1], 112.5, accuracy: 0.01)
  }
}
