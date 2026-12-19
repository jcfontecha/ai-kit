#if os(macOS)
import XCTest
import AIKit
import AIKitProviders
@testable import AIKitClaudeCode

final class ClaudeCodeTransportTests: XCTestCase {
  private func transport(_ fixtures: String...) throws -> (ClaudeCodeTransport, FakeConnection) {
    let connection = try FakeConnection(fixtures: fixtures)
    let transport = ClaudeCodeTransport(sessionID: "11111111-2222-3333-4444-555555555555") { connection }
    return (transport, connection)
  }

  private func options(_ text: String = "hi", messages: [ChatMessage]? = nil) -> ChatTransportSendMessagesOptions {
    .init(
      chatID: "chat",
      messages: messages ?? [ChatMessage(id: "u1", role: .user, parts: [.text(.init(id: "t", text: text, state: .done))])],
      trigger: .submitMessage,
      messageID: nil,
      options: nil,
      cancellationToken: nil
    )
  }

  /// Reads the stream, answering as it goes, until it ends.
  private func read(
    _ stream: AsyncThrowingStream<AIUIMessageStreamPart, Error>,
    onPart: (AIUIMessageStreamPart) async throws -> Void = { _ in }
  ) async throws -> [AIUIMessageStreamPart] {
    var parts: [AIUIMessageStreamPart] = []
    for try await part in stream {
      parts.append(part)
      try await onPart(part)
    }
    return parts
  }

  private func text(_ parts: [AIUIMessageStreamPart]) -> String {
    parts.compactMap { part -> String? in
      guard case .textDelta(_, let delta, _) = part else { return nil }
      return delta
    }.joined()
  }

  func testTextTurn() async throws {
    let (transport, connection) = try transport("text")
    let parts = try await read(transport.sendMessages(options("Reply with exactly: Hello from the fixture.")))

    XCTAssertEqual(text(parts), "Hello from the fixture.")
    XCTAssertEqual(parts.first, .start())
    XCTAssertEqual(parts.filter { $0 == .startStep }.count, 1)
    XCTAssertEqual(parts.filter { $0 == .finishStep }.count, 1)
    guard case .finish(let reason, let metadata) = parts.last else { return XCTFail("no finish: \(parts)") }
    XCTAssertEqual(reason, .stop)
    XCTAssertEqual(metadata?["usage"]?["outputTokens"], .number(11))
    XCTAssertEqual(metadata?["sessionID"], .string("3a06e109-f44e-4ffe-8f57-ee534cdef71f"))
    let sessionID = await transport.sessionID
    XCTAssertEqual(sessionID, "3a06e109-f44e-4ffe-8f57-ee534cdef71f")

    let sent = connection.written
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent[0]["type"], .string("user"))
    XCTAssertEqual(sent[0]["message"]?["content"], .array([
      .object(["type": .string("text"), "text": .string("Reply with exactly: Hello from the fixture.")]),
    ]))
  }

  func testToolCallAndResultAreClaudeCodes() async throws {
    let (transport, _) = try transport("tool")
    let parts = try await read(transport.sendMessages(options()))

    guard let start = parts.lazy.compactMap({ part -> ToolInputStart? in
      guard case .toolInputStart(let start) = part else { return nil }
      return start
    }).first else { return XCTFail("no tool call") }
    XCTAssertEqual(start.toolName, "Read")
    XCTAssertEqual(start.providerExecuted, true)
    XCTAssertEqual(start.dynamic, true)

    let input = parts.compactMap { part -> ToolInputAvailable? in
      guard case .toolInputAvailable(let input) = part else { return nil }
      return input
    }
    XCTAssertEqual(input.count, 1)
    XCTAssertEqual(input.first?.toolCallID, start.toolCallID)
    XCTAssertEqual(input.first?.input["file_path"]?.string?.hasSuffix("hello.txt"), true)
    XCTAssertEqual(input.first?.providerExecuted, true)

    let output = parts.compactMap { part -> ToolOutputAvailable? in
      guard case .toolOutputAvailable(let output) = part else { return nil }
      return output
    }
    XCTAssertEqual(output.count, 1)
    XCTAssertEqual(output.first?.toolCallID, start.toolCallID)
    XCTAssertEqual(output.first?.output.string?.contains("Banana split is tasty."), true)
    XCTAssertEqual(output.first?.providerExecuted, true)

    XCTAssertTrue(parts.contains { if case .toolInputDelta = $0 { true } else { false } })
    XCTAssertEqual(parts.filter { $0 == .startStep }.count, 2)
    XCTAssertTrue(text(parts).contains("Banana"))
    guard case .finish(.stop, _) = parts.last else { return XCTFail("no finish") }
  }

  func testApprovedPermissionPrompt() async throws {
    let (transport, connection) = try transport("permission-allow")
    let parts = try await read(transport.sendMessages(options())) { part in
      guard case .toolApprovalRequest(let approvalID, let toolCallID) = part else { return }
      try await transport.addToolApprovalResponse(.init(
        chatID: "chat",
        approvalID: approvalID,
        toolCallID: toolCallID,
        approved: true
      ))
    }

    guard let approval = parts.lazy.compactMap({ part -> (String, String)? in
      guard case .toolApprovalRequest(let approvalID, let toolCallID) = part else { return nil }
      return (approvalID, toolCallID)
    }).first else { return XCTFail("no approval request") }
    XCTAssertEqual(approval.0, "38cb5d80-186b-46ef-844d-b08f9ed3c23f")

    let reply = try XCTUnwrap(connection.written.last)
    XCTAssertEqual(reply["type"], .string("control_response"))
    XCTAssertEqual(reply["response"]?["subtype"], .string("success"))
    XCTAssertEqual(reply["response"]?["request_id"], .string(approval.0))
    let result = reply["response"]?["response"]
    XCTAssertEqual(result?["behavior"], .string("allow"))
    XCTAssertEqual(result?["toolUseID"], .string(approval.1))
    XCTAssertEqual(result?["updatedInput"]?["command"], .string("echo fixture-ok > made.txt"))

    XCTAssertTrue(parts.contains {
      if case .toolOutputAvailable(let output) = $0 { output.toolCallID == approval.1 } else { false }
    })
    guard case .finish(.stop, _) = parts.last else { return XCTFail("no finish") }
  }

  func testDeniedPermissionPrompt() async throws {
    let (transport, connection) = try transport("permission-deny")
    var toolCallID = ""
    let parts = try await read(transport.sendMessages(options())) { part in
      guard case .toolApprovalRequest(let approvalID, let id) = part else { return }
      toolCallID = id
      try await transport.addToolApprovalResponse(.init(
        chatID: "chat",
        approvalID: approvalID,
        toolCallID: id,
        approved: false,
        reason: "The user denied this."
      ))
    }

    let result = connection.written.last?["response"]?["response"]
    XCTAssertEqual(result?["behavior"], .string("deny"))
    XCTAssertEqual(result?["message"], .string("The user denied this."))
    XCTAssertEqual(result?["toolUseID"], .string(toolCallID))
    XCTAssertTrue(parts.contains(.toolOutputDenied(toolCallID: toolCallID)))
    XCTAssertFalse(parts.contains { if case .toolOutputError = $0 { true } else { false } })
  }

  func testAskUserQuestionIsAnsweredWithTheUsersAnswers() async throws {
    let (transport, connection) = try transport("ask")
    let parts = try await read(transport.sendMessages(options())) { part in
      guard case .toolInputAvailable(let input) = part, input.toolName == "AskUserQuestion" else { return }
      let question = try XCTUnwrap(input.input["questions"]?.array?.first?["question"]?.string)
      try await transport.addToolOutput(.init(
        chatID: "chat",
        toolCallID: input.toolCallID,
        toolName: input.toolName,
        output: .value(.object(["answers": .object([question: .string("Blue")])]))
      ))
    }

    XCTAssertFalse(parts.contains { if case .toolApprovalRequest = $0 { true } else { false } })
    let reply = try XCTUnwrap(connection.written.last)
    let result = reply["response"]?["response"]
    XCTAssertEqual(result?["behavior"], .string("allow"))
    XCTAssertEqual(result?["updatedInput"]?["answers"], .object(["Which colour do you prefer?": .string("Blue")]))
    XCTAssertEqual(result?["updatedInput"]?["questions"]?.array?.count, 1)
    XCTAssertTrue(text(parts).contains("Blue"))
  }

  func testStopInterruptsAndTheNextTurnWaitsForTheResult() async throws {
    let (transport, connection) = try transport("interrupt", "text")
    let stream = try await transport.sendMessages(options("Count slowly"))
    let (deltas, delta) = AsyncStream.makeStream(of: Void.self)
    // ChatStore.stop() cancels the task that reads the stream.
    let reading = Task {
      for try await part in stream {
        if case .textDelta = part { delta.yield() }
      }
    }
    for await _ in deltas { break }
    reading.cancel()
    _ = await reading.result

    let next = try await self.read(transport.sendMessages(options("Reply with exactly: Hello from the fixture.")))
    XCTAssertEqual(text(next), "Hello from the fixture.")

    let types = connection.written.map { [$0["type"]?.string ?? "", $0["request"]?["subtype"]?.string ?? ""] }
    XCTAssertEqual(types, [["user", ""], ["control_request", "interrupt"], ["user", ""]])
  }

  func testCancellationTokenInterrupts() async throws {
    let (transport, connection) = try transport("interrupt")
    let token = CancellationToken()
    var options = options("Count slowly")
    options.cancellationToken = token
    let stream = try await transport.sendMessages(options)
    var parts: [AIUIMessageStreamPart] = []
    for try await part in stream {
      parts.append(part)
      if case .textDelta = part { await token.cancel() }
    }
    XCTAssertFalse(parts.contains { if case .finish = $0 { true } else { false } })
    try await waitUntil { connection.written.count == 2 }
    XCTAssertEqual(connection.written.last?["request"]?["subtype"], .string("interrupt"))
  }

  func testProcessExitEndsTheTurnWithItsError() async throws {
    let (transport, connection) = try transport("interrupt")
    let stream = try await transport.sendMessages(options("Count slowly"))
    connection.exit(status: 1, message: "boom")
    do {
      for try await _ in stream {}
      XCTFail("no error")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .processExited(status: 1, message: "boom"))
    }
    do {
      _ = try await transport.sendMessages(options())
      XCTFail("a dead process took a message")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .processExited(status: 1, message: "boom"))
    }
  }

  func testCloseEndsTheProcess() async throws {
    let (transport, connection) = try transport("interrupt")
    let stream = try await transport.sendMessages(options("Count slowly"))
    await transport.close()
    for try await _ in stream {}
    XCTAssertTrue(connection.isTerminated)
    do {
      _ = try await transport.sendMessages(options())
      XCTFail("a closed chat took a message")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .closed)
    }
  }

  func testUnsupportedControlRequestsAreRefused() async throws {
    let (transport, connection) = try transport("interrupt")
    // Dropping the stream would interrupt the turn.
    let stream = try await transport.sendMessages(options("Count slowly"))
    connection.print(#"{"type":"control_request","request_id":"r-9","request":{"subtype":"elicitation","message":"?"}}"#)
    try await waitUntil { connection.written.contains { $0["type"] == .string("control_response") } }
    let reply = connection.written.first { $0["type"] == .string("control_response") }?["response"]
    withExtendedLifetime(stream) {}
    XCTAssertEqual(reply?["subtype"], .string("error"))
    XCTAssertEqual(reply?["request_id"], .string("r-9"))
  }

  func testASignedOutTurnEndsWithSignedOut() async throws {
    let (transport, _) = try transport("signed-out")
    var parts: [AIUIMessageStreamPart] = []
    do {
      for try await part in try await transport.sendMessages(options()) { parts.append(part) }
      XCTFail("no error")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .signedOut)
    }
    // Claude Code's own notice never streams, so it arrives whole.
    XCTAssertEqual(text(parts), "Not logged in · Please run /login")
    XCTAssertFalse(parts.contains { if case .error = $0 { true } else { false } })
  }

  func testAFailedResultIsAnError() async throws {
    var translator = Translator()
    _ = translator.beginTurn()
    let output = translator.translate(.object([
      "type": .string("result"),
      "subtype": .string("error_max_turns"),
      "is_error": .bool(true),
      "errors": .array([.string("Reached the maximum number of turns.")]),
    ]))
    XCTAssertEqual(output.parts, [.error("Reached the maximum number of turns.")])
    XCTAssertTrue(output.endsTurn)
    XCTAssertNil(output.failure)
  }

  func testOnlyANewUserMessageIsSent() async throws {
    let (transport, _) = try transport("text")
    let assistantLast = [
      ChatMessage(id: "u", role: .user, parts: [.text(.init(id: "t", text: "hi", state: .done))]),
      ChatMessage(id: "a", role: .assistant, parts: [.text(.init(id: "t", text: "yo", state: .done))]),
    ]
    await XCTAssertThrowsUnsupported { _ = try await transport.sendMessages(self.options(messages: assistantLast)) }
    var regenerate = options()
    regenerate.trigger = .regenerateMessage
    await XCTAssertThrowsUnsupported { _ = try await transport.sendMessages(regenerate) }
  }

  func testUserLineCarriesImages() throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    let line = try ClaudeCodeTransport.userLine(.init(
      chatID: "chat",
      messages: [
        ChatMessage(id: "old", role: .user, parts: [.text(.init(id: "o", text: "old", state: .done))]),
        ChatMessage(id: "u", role: .user, parts: [
          .text(.init(id: "t", text: "What's this?", state: .done)),
          .file(.init(data: .data(png), filename: "a.png", mediaType: "image/png")),
        ]),
      ],
      trigger: .submitMessage,
      messageID: nil,
      options: nil,
      cancellationToken: nil
    ))
    XCTAssertEqual(line.last, 0x0A)
    let json = try JSONValue.decode(line)
    XCTAssertEqual(json["message"]?["content"], .array([
      .object(["type": .string("text"), "text": .string("What's this?")]),
      .object(["type": .string("image"), "source": .object([
        "type": .string("base64"),
        "media_type": .string("image/png"),
        "data": .string(png.base64EncodedString()),
      ])]),
    ]))
    XCTAssertThrowsError(try ClaudeCodeTransport.userLine(.init(
      chatID: "chat",
      messages: [ChatMessage(id: "u", role: .user, parts: [.file(.init(data: .data(png), mediaType: "application/zip"))])],
      trigger: .submitMessage,
      messageID: nil,
      options: nil,
      cancellationToken: nil
    )))
  }

  func testArguments() {
    XCTAssertEqual(
      ClaudeCodeTransport.arguments(
        sessionID: "s",
        resuming: false,
        model: "sonnet",
        allowedTools: ["Bash(slate *)", "Read"],
        disallowedTools: ["WebFetch"],
        appendSystemPrompt: "Be brief.",
        additionalDirectories: [URL(fileURLWithPath: "/tmp/skills")]
      ),
      [
        "-p", "--input-format=stream-json", "--output-format=stream-json", "--include-partial-messages", "--verbose",
        "--permission-prompts=host", "--permission-prompt-tool=stdio", "--session-id=s",
        "--model=sonnet", "--allowedTools=Bash(slate *),Read", "--disallowedTools=WebFetch",
        "--append-system-prompt=Be brief.", "--add-dir=/tmp/skills",
      ]
    )
    XCTAssertEqual(
      ClaudeCodeTransport.arguments(
        sessionID: "s",
        resuming: true,
        model: nil,
        allowedTools: [],
        disallowedTools: [],
        appendSystemPrompt: nil,
        additionalDirectories: []
      ).last,
      "--resume=s"
    )
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while condition() == false {
      guard clock.now < deadline else { return XCTFail("timed out") }
      try await Task.sleep(for: .milliseconds(5))
    }
  }
}

func XCTAssertThrowsUnsupported(_ body: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
  do {
    try await body()
    XCTFail("no error", file: file, line: line)
  } catch {
    guard case .unsupported? = error as? ClaudeCodeError else {
      return XCTFail("unexpected \(error)", file: file, line: line)
    }
  }
}
#endif

#if os(macOS)
@MainActor
final class ClaudeCodeChatStoreTests: XCTestCase {
  private func tool(_ store: ChatStore, named name: String) -> ChatToolPart? {
    for message in store.messages.reversed() {
      for case .tool(let tool) in message.parts where tool.toolName == name { return tool }
    }
    return nil
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while condition() == false {
      guard clock.now < deadline else { return XCTFail("timed out") }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  func testApprovalAndQuestionThroughChatStore() async throws {
    let connection = try FakeConnection(fixtures: ["permission-allow", "ask"])
    let transport = ClaudeCodeTransport(sessionID: "s") { connection }
    let store = ChatStore(transport: transport, smoothing: .disabled, sendAutomaticallyWhen: nil)

    store.sendMessage("Run it")
    try await waitUntil {
      if case .approvalRequested? = tool(store, named: "Bash")?.state { true } else { false }
    }
    guard case .approvalRequested(let approvalID)? = tool(store, named: "Bash")?.state else { return }
    store.addToolApprovalResponse(approvalID: approvalID, approved: true)
    try await waitUntil { store.status == .ready && tool(store, named: "Bash")?.output != nil }
    XCTAssertEqual(tool(store, named: "Bash")?.state, .outputAvailable(preliminary: false))

    store.sendMessage("Ask me")
    try await waitUntil { tool(store, named: "AskUserQuestion")?.state == .inputAvailable }
    let ask = try XCTUnwrap(tool(store, named: "AskUserQuestion"))
    let question = try XCTUnwrap(ask.input?["questions"]?.array?.first?["question"]?.string)
    store.addToolOutput(to: ask, output: .object(["answers": .object([question: .string("Blue")])]))
    try await waitUntil {
      store.status == .ready && store.messages.last?.parts.contains { part in
        if case .text(let text) = part { text.text.contains("Blue") } else { false }
      } == true
    }

    let replies = connection.written.filter { $0["type"] == .string("control_response") }
    XCTAssertEqual(replies.map { $0["response"]?["response"]?["behavior"] }, [.string("allow"), .string("allow")])
    XCTAssertEqual(replies.last?["response"]?["response"]?["updatedInput"]?["answers"], .object([question: .string("Blue")]))
    XCTAssertEqual(connection.written.filter { $0["type"] == .string("user") }.count, 2)
    XCTAssertNil(store.errorDescription)
  }
}
#endif
