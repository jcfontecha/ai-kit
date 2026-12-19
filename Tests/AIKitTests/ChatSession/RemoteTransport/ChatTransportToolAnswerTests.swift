import XCTest
@testable import AIKit
import AIKitProviders

final class ChatTransportToolAnswerTests: XCTestCase {
  /// Stands in for an agent process: it asks mid-turn and keeps its stream open until answered.
  private actor LiveTransport: ChatTransport {
    private(set) var approvals: [ChatToolApprovalResponse] = []
    private(set) var outputs: [ChatToolOutput] = []
    private var continuation: AsyncThrowingStream<AIUIMessageStreamPart, Error>.Continuation?
    private(set) var requests = 0

    func sendMessages(
      _ options: ChatTransportSendMessagesOptions
    ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error> {
      requests += 1
      let (stream, continuation) = AsyncThrowingStream.makeStream(of: AIUIMessageStreamPart.self)
      self.continuation = continuation
      continuation.yield(.start())
      continuation.yield(.startStep)
      for (id, name) in [("call-bash", "Bash"), ("call-ask", "AskUserQuestion")] {
        continuation.yield(.toolInputStart(.init(toolCallID: id, toolName: name, providerExecuted: true, dynamic: true)))
        continuation.yield(.toolInputAvailable(.init(
          toolCallID: id,
          toolName: name,
          input: .object([:]),
          providerExecuted: true,
          dynamic: true
        )))
      }
      continuation.yield(.toolApprovalRequest(approvalID: "approval-1", toolCallID: "call-bash"))
      return stream
    }

    func reconnectToStream(
      _ options: ChatTransportReconnectToStreamOptions
    ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error>? {
      nil
    }

    func addToolApprovalResponse(_ response: ChatToolApprovalResponse) async throws {
      approvals.append(response)
    }

    func addToolOutput(_ output: ChatToolOutput) async throws {
      outputs.append(output)
      continuation?.yield(.toolOutputAvailable(.init(
        toolCallID: output.toolCallID,
        output: .string("answered"),
        providerExecuted: true,
        dynamic: true
      )))
      continuation?.yield(.finishStep)
      continuation?.yield(.finish(finishReason: .stop))
      continuation?.finish()
    }
  }

  /// A request/response transport that never implements the answer hooks.
  private actor RequestTransport: ChatTransport {
    private(set) var requests: [[ChatMessage]] = []

    func sendMessages(
      _ options: ChatTransportSendMessagesOptions
    ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error> {
      requests.append(options.messages)
      let first = requests.count == 1
      return AsyncThrowingStream { continuation in
        if first {
          continuation.yield(.start())
          continuation.yield(.toolInputAvailable(.init(toolCallID: "call-1", toolName: "weather", input: .object([:]))))
          continuation.yield(.toolApprovalRequest(approvalID: "approval-1", toolCallID: "call-1"))
          continuation.yield(.finish(finishReason: .toolCalls))
        } else {
          continuation.yield(.start())
          continuation.yield(.textStart(id: "t"))
          continuation.yield(.textDelta(id: "t", delta: "Sunny"))
          continuation.yield(.textEnd(id: "t"))
          continuation.yield(.finish(finishReason: .stop))
        }
        continuation.finish()
      }
    }

    func reconnectToStream(
      _ options: ChatTransportReconnectToStreamOptions
    ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error>? {
      nil
    }
  }

  private func waitUntil(
    timeout: Duration = .seconds(5),
    _ condition: () async -> Bool
  ) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while await condition() == false {
      if clock.now > deadline {
        XCTFail("timed out")
        return
      }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  private func toolPart(_ id: String, in session: ChatSession) async -> ChatToolPart? {
    for message in await session.messages.reversed() {
      for case let .tool(tool) in message.parts where tool.toolCallID == id { return tool }
    }
    return nil
  }

  func testLiveTransportReceivesAnswersWhileItsStreamIsOpen() async throws {
    let transport = LiveTransport()
    let session = ChatSession(.init(
      id: "chat-1",
      transport: transport,
      sendAutomaticallyWhen: nil,
      smoothing: .disabled
    ))

    let turn = Task {
      await session.send(.init(role: .user, parts: [.text(.init(id: "u", text: "go", state: .done))]))
    }

    try await waitUntil {
      if case .approvalRequested = await toolPart("call-bash", in: session)?.state { return true }
      return false
    }
    let streaming = await session.status
    XCTAssertEqual(streaming, .streaming)

    await session.addToolApprovalResponse(approvalID: "approval-1", approved: true, reason: nil)
    let approvals = await transport.approvals
    XCTAssertEqual(approvals, [.init(chatID: "chat-1", approvalID: "approval-1", toolCallID: "call-bash", approved: true)])
    let stillStreaming = await session.status
    XCTAssertEqual(stillStreaming, .streaming)

    await session.addToolOutput(
      tool: ToolID<JSONValue, JSONValue>("AskUserQuestion"),
      toolCallID: "call-ask",
      output: JSONValue.object(["answers": .object(["Colour?": .string("Blue")])])
    )
    await turn.value

    let outputs = await transport.outputs
    XCTAssertEqual(outputs, [.init(
      chatID: "chat-1",
      toolCallID: "call-ask",
      toolName: "AskUserQuestion",
      output: .value(.object(["answers": .object(["Colour?": .string("Blue")])]))
    )])
    let status = await session.status
    XCTAssertEqual(status, .ready)
    let requests = await transport.requests
    XCTAssertEqual(requests, 1)
    let answered = await toolPart("call-ask", in: session)
    XCTAssertEqual(answered?.output, .string("answered"))
  }

  func testToolOutputErrorReachesTheTransport() async throws {
    let transport = LiveTransport()
    let session = ChatSession(.init(id: "chat-2", transport: transport, sendAutomaticallyWhen: nil, smoothing: .disabled))
    let turn = Task {
      await session.send(.init(role: .user, parts: [.text(.init(id: "u", text: "go", state: .done))]))
    }
    try await waitUntil { await toolPart("call-ask", in: session) != nil }

    await session.addToolOutputError(
      tool: ToolID<JSONValue, JSONValue>("AskUserQuestion"),
      toolCallID: "call-ask",
      errorText: "Dismissed"
    )
    await turn.value

    let outputs = await transport.outputs
    XCTAssertEqual(outputs.map(\.output), [.error("Dismissed")])
  }

  func testRequestTransportStillAnswersThroughTheNextRequest() async throws {
    let transport = RequestTransport()
    let session = ChatSession(.init(
      id: "chat-3",
      transport: transport,
      sendAutomaticallyWhen: { messages in
        ChatAutoSubmitPredicates.lastAssistantMessageIsCompleteWithApprovalResponses(messages: messages)
      },
      smoothing: .disabled
    ))

    await session.send(.init(role: .user, parts: [.text(.init(id: "u", text: "weather?", state: .done))]))
    await session.addToolApprovalResponse(approvalID: "approval-1", approved: true, reason: nil)

    try await waitUntil { await transport.requests.count == 2 }
    try await waitUntil {
      let status = await session.status
      let text = await session.messages.last?.parts.contains { part in
        guard case let .text(text) = part else { return false }
        return text.text == "Sunny"
      }
      return status == .ready && text == true
    }

    let second = await transport.requests[1]
    let approval = second.last.flatMap { message in
      message.parts.compactMap { part -> ChatToolPart? in
        guard case let .tool(tool) = part else { return nil }
        return tool
      }.first
    }
    XCTAssertEqual(approval?.state, .approvalResponded(approvalID: "approval-1", approved: true, reason: nil))
  }
}
