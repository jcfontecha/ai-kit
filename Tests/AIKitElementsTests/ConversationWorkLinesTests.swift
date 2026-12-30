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

  /// `conversationShowsRepliesFromTheirStart()` reads the reply from there.
  func testTheReplyBeginsAtTheSamePlaceOnceTheTurnIsDone() {
    let all = [thinking, text("One"), thinking, text("Two"), row, text("Three")]
    XCTAssertEqual(shown([asked, reply(Array(all.prefix(2)))], .streaming).turns["a"]?.replyPlace, 1)
    XCTAssertNil(shown([asked, reply(Array(all.prefix(3)))], .streaming).turns["a"]?.replyPlace)
    XCTAssertEqual(shown([asked, reply(all)], .streaming).turns["a"]?.replyPlace, 3)
    let done = shown([asked, reply(all)], .ready)
    XCTAssertEqual(done.turns["a"]?.replyPlace, 3)
    XCTAssertEqual(done.messages.last?.parts[3], text("Two"))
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
    // Nor does it need a reply for that. Without a stop there is nothing to say.
    let silent = shown([asked], .ready, isStopped: true)
    XCTAssertEqual(silent.messages.map(\.id), ["u", TurnWork.rowID])
    XCTAssertEqual(silent.turns[TurnWork.rowID]?.showsHeader, true)
    XCTAssertEqual(silent.turns[TurnWork.rowID]?.isStopped, true)
    XCTAssertEqual(shown([asked], .ready).messages.map(\.id), ["u"])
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

  func testTheSameMessageAskedAgainIsTimedFromItsNewStart() throws {
    let start = Date(timeIntervalSince1970: 100)
    var turn = TurnWork(key: "again", isRunning: true)
    TurnWorkTimes.begin("again", at: start)
    // The reply takes the place of its waiting row and goes on with the time.
    TurnWorkTimes.begin("again", at: start + 3)
    XCTAssertEqual(turn.duration(at: start + 5), 5)
    TurnWorkTimes.end("again", at: start + 8)
    turn.isRunning = false
    XCTAssertEqual(turn.duration(at: start + 500), 8)

    TurnWorkTimes.begin("again", at: start + 600)
    turn.isRunning = true
    XCTAssertEqual(turn.duration(at: start + 605), 5)
    // Nobody saw this one end.
    TurnWorkTimes.end("again", at: start + 900, wasSeen: false)
    turn.isRunning = false
    XCTAssertNil(turn.duration(at: start + 900))
    // What the app says goes before what was measured.
    (turn.started, turn.ended) = (start, start + 7)
    XCTAssertEqual(turn.duration(at: start + 900, measured: 9), 7)
  }

  func testWhatIsCopiedKeepsTheFoldedWords() throws {
    let all = [text("One more thing"), tool("draw"), text("Done")]
    let turn = try XCTUnwrap(shown([asked, reply(all)], .ready).turns["a"])
    XCTAssertEqual(turn.folded.count, 1)
    XCTAssertEqual(assistantCopyText(turn.parts), "One more thing\n\nDone")
  }

  func testAPassingLineGivesItsPlaceToTheNext() {
    let passing = ConversationWork.Line("Thinking", isPassing: true)
    func live(_ lines: [ConversationWork.Line]) -> [String]? {
      TurnWork.display([asked], status: .submitted) { _ in .init(lines: lines) }.turns[TurnWork.rowID]?.stretches[0]?.map(\.text)
    }
    XCTAssertEqual(live([passing, .init("Searching")]), ["Searching"])
    XCTAssertEqual(live([.init("Searching"), passing]), ["Searching", "Thinking"])
  }

  func testACallWaitingForApprovalStillShows() {
    let waiting = tool("send", .approvalRequested(approvalID: "1"))
    XCTAssertEqual(shown([asked, reply([waiting])], .ready).messages.last?.parts, [.stepStart, waiting])
  }

  func testOneLineKeepsSourcesAndFailuresAcrossStreamingAndReplay() throws {
    let merged = ConversationWork.Line("Making", finished: "Made two", note: "One failed", calls: ["a1", "a2"], itemIDs: ["x", "y"])
    let current = ConversationWork.Line("Checking", calls: ["a3"], itemIDs: ["y"])
    let answer = ChatMessagePart.data(.init(type: "data-answer", data: .null))
    let parts = [tool("a1"), tool("a2", .outputError(errorText: "No")), answer, tool("a3")]
    func display(_ parts: [ChatMessagePart], _ status: ChatStatus) -> (messages: [ChatMessage], turns: [String: TurnWork]) {
      TurnWork.display([asked, reply(parts)], status: status, splitting: ["data-answer"]) { message in
        let calls: [String] = message?.parts.compactMap { if case .tool(let call) = $0 { call.toolCallID } else { nil } } ?? []
        return .init(lines: [merged, current].filter { calls.contains($0.calls[0]) }, title: "Steps", style: .oneLine)
      }
    }
    let live = display(parts, .streaming)
    let turn = try XCTUnwrap(live.turns["a"])
    XCTAssertEqual(turn.messageID, "a")
    XCTAssertEqual(turn.currentLine, current)
    XCTAssertEqual(turn.headerPreview?.lines, [current])
    XCTAssertEqual(turn.headerPreview?.isCurrent, true)
    XCTAssertEqual(turn.entries, [.line(merged), .line(current)])
    XCTAssertEqual(live.messages.last?.parts, [TurnWork.part(0), answer, .stepStart])
    let replay = display(parts + [text("Done")], .ready)
    XCTAssertEqual(replay.turns["a"]?.entries, turn.entries)
    XCTAssertNil(replay.turns["a"]?.currentLine)
    XCTAssertEqual(replay.turns["a"]?.title, "Steps")
    XCTAssertEqual(replay.turns["a"]?.headerPreview?.line, current)
    XCTAssertEqual(replay.turns["a"]?.headerPreview?.lines, [current])
    XCTAssertEqual(replay.turns["a"]?.headerPreview?.isCurrent, false)
    XCTAssertEqual(replay.turns["a"]?.headerPreview?.isExpanded, false)
    XCTAssertEqual(replay.messages.last?.parts, [TurnWork.part(0), answer, .stepStart, text("Done")])
  }

  func testOneLineKeepsCustomToolsAndAnswerToolsOutsideTheWork() {
    let custom = tool("card"), answer = tool("show")
    let parts = [tool("search"), custom, answer, row, text("Here")]
    let shown = TurnWork.display([asked, reply(parts)], status: .ready, visibleTools: ["card", "show"]) { message in
      let lines = (message?.parts ?? []).compactMap { part -> ConversationWork.Line? in
        guard case .tool(let tool) = part else { return nil }
        return .init(tool.toolName)
      }
      return .init(lines: lines, style: .oneLine)
    }
    XCTAssertEqual(shown.messages.last?.parts, [TurnWork.part(0), custom, answer, row, text("Here")])
    XCTAssertEqual(lines(shown.turns["a"]), ["search"])
  }

  func testWaitingLineDoesNotInventHistoryOrAnAssistantID() throws {
    let waiting = ConversationWork.Line("Waiting", isPassing: true)
    let shown = TurnWork.display([asked], status: .submitted) { _ in .init(lines: [waiting], style: .oneLine, isWaiting: true) }
    let turn = try XCTUnwrap(shown.turns[TurnWork.rowID])
    XCTAssertNil(turn.messageID)
    XCTAssertTrue(turn.isWaiting)
    XCTAssertEqual(turn.currentLine, waiting)
    XCTAssertTrue(turn.entries.isEmpty)
    XCTAssertEqual(ConversationWork(lines: []).style, .lines)
    XCTAssertTrue(waiting.calls.isEmpty && waiting.itemIDs.isEmpty)
  }

  func testTheTimeStandsThereFromTheFirstMinute() {
    XCTAssertNil(WorkMinutes.label(59.9))
    XCTAssertEqual(WorkMinutes.label(60), "1 min")
    XCTAssertEqual(WorkMinutes.label(179), "2 min")
    XCTAssertEqual(WorkMinutes.label(3_900), "1 hr, 5 min")
  }
}
