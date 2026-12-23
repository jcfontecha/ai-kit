import XCTest

import AIKit
@testable import AIKitElements

@MainActor
final class ConversationWorkLinesTests: XCTestCase {
  private let asked = ChatMessage(id: "u", role: .user, parts: [.text(.init(id: "t", text: "Make it", state: .done))])
  private let thinking = ChatMessagePart.reasoning(.init(id: "r", text: "Hm", state: .done))
  private let row = ChatMessagePart.data(.init(type: "data-row", data: .null))

  private func reply(_ parts: [ChatMessagePart], id: String = "a") -> ChatMessage {
    ChatMessage(id: id, role: .assistant, parts: parts)
  }

  private func tool(_ name: String, _ state: ChatToolPart.State = .outputAvailable(preliminary: false)) -> ChatMessagePart {
    .tool(.init(toolCallID: name, toolName: name, state: state))
  }

  private func text(_ words: String, _ state: ChatTextPart.State = .done) -> ChatMessagePart {
    .text(.init(id: words, text: words, state: state))
  }

  /// A line for each call, in its name, and "Thinking" until there is one.
  private func shown(
    _ messages: [ChatMessage], _ status: ChatStatus, isStopped: Bool = false, started: Date? = nil, ended: Date? = nil
  ) -> (messages: [ChatMessage], turns: [String: TurnWork]) {
    TurnWork.display(messages, status: status, splitting: ["data-sent"]) { reply in
      let lines = (reply?.parts ?? []).compactMap { part -> ConversationWork.Line? in
        guard case .tool(let tool) = part else { return nil }
        return .init(tool.toolName, note: tool.state == .outputError(errorText: "No") ? "Didn't work" : nil)
      }
      return .init(lines: lines.isEmpty ? [.init("Thinking", isPassing: true)] : lines, isStopped: isStopped, started: started, ended: ended)
    }
  }

  private func lines(_ turn: TurnWork?) -> [String] {
    (turn?.entries ?? []).map { entry in
      switch entry {
      case .line(let line): line.text
      case .words(let words): "“\(words)”"
      }
    }
  }

  func testTheLinesAreThereFromTheSendAndGrow() throws {
    let sent = shown([asked], .submitted)
    XCTAssertEqual(sent.messages.map(\.id), ["u", TurnWork.rowID])
    XCTAssertEqual(sent.turns[TurnWork.rowID]?.stretches[0]?.map(\.text), ["Thinking"])

    let working = shown([asked, reply([.stepStart, thinking, tool("search"), .stepStart, tool("draw", .inputAvailable)])], .streaming)
    XCTAssertEqual(working.messages.map(\.id), ["u", "a"])
    let turn = try XCTUnwrap(working.turns["a"])
    XCTAssertEqual(turn.stretches[0]?.map(\.text), ["search", "draw"])
    XCTAssertEqual(turn.going, 0)
    XCTAssertFalse(turn.showsHeader)
    // The seconds go on from the send, which had no reply yet.
    XCTAssertEqual(turn.key, sent.turns[TurnWork.rowID]?.key)
  }

  func testTheFirstWordsFoldTheLinesAndWhatWasMadeStaysBetween() throws {
    let work = [thinking, tool("search"), tool("draw", .outputError(errorText: "No"))]
    let making = shown([asked, reply(work + [row])], .streaming)
    let answering = shown([asked, reply(work + [row, text("Here", .streaming)])], .streaming)
    // Each part keeps its place, so it moves rather than being drawn again.
    XCTAssertEqual(making.messages.last?.parts, [TurnWork.part(0), row])
    XCTAssertEqual(answering.messages.last?.parts, [TurnWork.part(0), row, text("Here", .streaming)])
    let turn = try XCTUnwrap(answering.turns["a"])
    XCTAssertTrue(turn.showsHeader && turn.isRunning && turn.going == nil)
    XCTAssertEqual(turn.entries, [.line(.init("search")), .line(.init("draw", note: "Didn't work"))])

    let done = shown([asked, reply(work + [row, text("Here")])], .ready)
    XCTAssertEqual(done.messages.last?.parts, [TurnWork.part(0), row, text("Here")])
    XCTAssertEqual(done.turns["a"]?.entries, turn.entries)
  }

  func testAReplyThatOnlyThoughtHasNoHeader() {
    XCTAssertEqual(shown([asked, reply([thinking, text("Hello")])], .streaming).turns["a"]?.showsHeader, false)
    let done = shown([asked, reply([thinking, text("Hello")])], .ready)
    XCTAssertEqual(done.messages.last?.parts, [.stepStart, text("Hello")])
    // Two thoughts with words between them hide none of the words.
    XCTAssertEqual(shown([asked, reply([thinking, text("One"), thinking, text("Two")])], .ready).turns["a"]?.folded, [])
  }

  func testMoreWorkGoesOnBelowTheWordsAndTheNextWordsFoldItAll() throws {
    let first = [tool("search"), row, text("One more thing")]
    let working = shown([asked, reply(first + [thinking, tool("draw", .inputStreaming)])], .streaming)
    XCTAssertEqual(working.messages.last?.parts, [TurnWork.part(0), row, text("One more thing"), TurnWork.part(3)])
    let again = try XCTUnwrap(working.turns["a"])
    XCTAssertEqual(again.going, 3)
    XCTAssertEqual(again.stretches[3]?.map(\.text), ["draw"])
    XCTAssertEqual(lines(again), ["search"])
    XCTAssertEqual(again.folded, [])

    let all = first + [thinking, tool("draw"), text("Done")]
    let answering = shown([asked, reply(all)], .streaming)
    XCTAssertEqual(answering.messages.last?.parts, [TurnWork.part(0), row, text("One more thing"), TurnWork.part(3), text("Done")])
    XCTAssertEqual(answering.turns["a"]?.folded, [2])
    XCTAssertEqual(lines(answering.turns["a"]), ["search", "“One more thing”", "draw"])

    let done = shown([asked, reply(all)], .ready)
    XCTAssertEqual(done.messages.last?.parts, [TurnWork.part(0), row, .stepStart, .stepStart, text("Done")])
    XCTAssertEqual(lines(done.turns["a"]), lines(answering.turns["a"]))
  }

  func testWordsBeforeTheWorkHaveNoHeaderOverThemUntilTheyFold() {
    let said = text("Let me look")
    let working = shown([asked, reply([said, tool("search", .inputAvailable)])], .streaming)
    XCTAssertEqual(working.messages.last?.parts, [TurnWork.part(0), said, TurnWork.part(2)])
    XCTAssertEqual(working.turns["a"]?.showsHeader, false)
    let answering = shown([asked, reply([said, tool("search"), text("Here")])], .streaming)
    XCTAssertEqual(lines(answering.turns["a"]), ["“Let me look”", "search"])
    // Nothing was said after the work: the words before it are the reply, and stay.
    let silent = shown([asked, reply([said, tool("search")])], .ready)
    XCTAssertEqual(silent.messages.last?.parts, [TurnWork.part(0), said, .stepStart])
    XCTAssertEqual(lines(silent.turns["a"]), ["search"])
  }

  func testAMessageSentMeanwhileStaysAndTheWorkGoesOnBelowIt() {
    let sent = ChatMessagePart.data(.init(type: "data-sent", data: .null))
    let reading = shown([asked, reply([tool("search"), sent])], .streaming)
    XCTAssertEqual(reading.messages.last?.parts, [TurnWork.part(0), sent, TurnWork.part(2)])
    XCTAssertEqual(reading.turns["a"]?.stretches[2]?.map(\.text), ["Thinking"])
    let done = shown([asked, reply([tool("search"), sent, tool("draw"), text("Done")])], .ready)
    XCTAssertEqual(done.messages.last?.parts, [TurnWork.part(0), sent, .stepStart, text("Done")])
    XCTAssertEqual(lines(done.turns["a"]), ["search", "draw"])
  }

  func testAStoppedTurnFoldsAndSaysWhen() throws {
    let start = Date(timeIntervalSince1970: 100), end = Date(timeIntervalSince1970: 119)
    let stopped = shown([asked, reply([tool("draw", .outputError(errorText: "No"))])], .ready, isStopped: true, started: start, ended: end)
    let turn = try XCTUnwrap(stopped.turns["a"])
    XCTAssertTrue(turn.showsHeader && turn.isStopped)
    XCTAssertEqual(ToolWorkPresentation.turnWorkLabel(duration: turn.duration(at: Date()), isStopped: true), "Stopped after 19s")
    // Stopped before it did anything, it still says so, and there is nothing to open.
    let early = shown([asked, reply([thinking])], .ready, isStopped: true)
    XCTAssertEqual(early.turns["a"]?.showsHeader, true)
    XCTAssertEqual(early.turns["a"]?.entries, [])
    // A turn that failed before it did anything has nothing to show.
    XCTAssertEqual(shown([asked, reply([thinking])], .error).messages.map(\.id), ["u"])
  }

  func testEachReplyOfAnOlderConversationHasItsOwnHeader() {
    let more = ChatMessage(id: "u2", role: .user, parts: asked.parts)
    let older = shown([
      asked, reply([tool("draw"), text("Done")]), more, reply([tool("crop"), text("Cropped")], id: "b"),
    ], .ready, started: Date(timeIntervalSince1970: 0), ended: Date(timeIntervalSince1970: 135.4))
    XCTAssertEqual(lines(older.turns["a"]), ["draw"])
    XCTAssertEqual(lines(older.turns["b"]), ["crop"])
    XCTAssertEqual(ToolWorkPresentation.turnWorkLabel(duration: older.turns["b"]?.duration(at: Date()), isStopped: false), "Worked for 2m 15s")
    XCTAssertEqual(ToolWorkPresentation.turnWorkLabel(duration: nil, isStopped: false), "Worked")
    XCTAssertEqual(ToolWorkPresentation.turnWorkLabel(duration: 0.2, isStopped: false), "Worked for 1s")
  }

  func testACallWaitingForApprovalStillShows() {
    let waiting = tool("send", .approvalRequested(approvalID: "1"))
    XCTAssertEqual(shown([asked, reply([waiting])], .ready).messages.last?.parts, [.stepStart, waiting])
  }
}
