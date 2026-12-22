import XCTest

import AIKit
@testable import AIKitElements

final class ConversationWorkLineTests: XCTestCase {
  private let asked = ChatMessage(id: "u", role: .user, parts: [.text(.init(id: "t", text: "Make it", state: .done))])

  private func reply(_ parts: [ChatMessagePart]) -> ChatMessage {
    ChatMessage(id: "a", role: .assistant, parts: parts)
  }

  private func tool(_ name: String, _ state: ChatToolPart.State) -> ChatMessagePart {
    .tool(.init(toolCallID: name, toolName: name, state: state))
  }

  private let thinking = ChatMessagePart.reasoning(.init(id: "r", text: "Hm", state: .done))

  private func text(_ words: String, _ state: ChatTextPart.State = .done) -> ChatMessagePart {
    .text(.init(id: words, text: words, state: state))
  }

  private func shown(_ messages: [ChatMessage], _ status: ChatStatus) -> [ChatMessage] {
    ConversationWorkLine.displayMessages(messages, status: status) { reply in
      guard case .tool(let tool)? = reply?.parts.last else { return "Thinking" }
      return tool.toolName
    }
  }

  func testTheLineIsThereFromTheSendAndIsTheWorkSoFar() {
    XCTAssertEqual(shown([asked], .submitted).compactMap(ConversationWorkLine.words), ["Thinking"])

    let working = shown([asked, reply([thinking, tool("search", .outputAvailable(preliminary: false)), tool("draw", .inputAvailable)])], .streaming)
    XCTAssertEqual(working.map(\.id), ["u", ConversationWorkLine.rowID])
    XCTAssertEqual(working.last.flatMap(ConversationWorkLine.words), "draw")
  }

  func testNothingOfTheWorkStaysOnceTheTurnIsDone() {
    let done = shown([asked, reply([.stepStart, thinking, tool("draw", .outputAvailable(preliminary: false)), text("Done")])], .ready)
    XCTAssertEqual(done.map(\.id), ["u", "a"])
    XCTAssertEqual(done.last?.parts, [.stepStart, text("Done")])
    // A turn stopped before it said anything leaves no empty row.
    XCTAssertEqual(shown([asked, reply([thinking, tool("draw", .outputAvailable(preliminary: false))])], .ready).map(\.id), ["u"])
  }

  func testTheLineGivesWayToTheReplyAndComesBackForMoreWork() {
    let answering = reply([tool("draw", .outputAvailable(preliminary: false)), text("Here", .streaming)])
    XCTAssertEqual(shown([asked, answering], .streaming).map(\.id), ["u", "a"])

    let goingOn = reply([text("One more thing"), tool("draw", .inputStreaming)])
    XCTAssertEqual(shown([asked, goingOn], .streaming).map(\.id), ["u", "a", ConversationWorkLine.rowID])
  }

  func testACallWaitingForApprovalStillShows() {
    let waiting = reply([tool("send", .approvalRequested(approvalID: "1"))])
    XCTAssertEqual(shown([asked, waiting], .ready).last?.parts, waiting.parts)
  }
}
