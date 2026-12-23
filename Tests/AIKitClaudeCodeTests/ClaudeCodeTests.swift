#if os(macOS)
import XCTest
import AIKit
import AIKitProviders
@testable import AIKitClaudeCode

final class ClaudeCodeTests: XCTestCase {
  private func scratchClaude(in folder: String = "") throws -> (scratch: URL, claude: URL) {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let directory = scratch.appendingPathComponent(folder, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let claude = directory.appendingPathComponent("claude")
    try "#!/bin/sh\nexit 0\n".write(to: claude, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    return (scratch, claude)
  }

  func testLocateSearchesTheLoginShellsPath() throws {
    let (scratch, claude) = try scratchClaude(in: "bin")
    defer { try? FileManager.default.removeItem(at: scratch) }
    let output = """
    Last login: Fri Dec 18 on ttys001
    welcome to zsh
    claude: aliased to /somewhere/else

    @@path=/nowhere:\(claude.deletingLastPathComponent().path):/usr/bin
    """
    let located = try ClaudeCode.located(
      fromShellOutput: output,
      environment: ["HOME": "/Users/me", "PATH": "/usr/bin"],
      installLocations: []
    )
    XCTAssertEqual(located.executableURL, claude)
    XCTAssertEqual(located.environment, ["HOME": "/Users/me", "PATH": "/nowhere:\(claude.deletingLastPathComponent().path):/usr/bin"])

    XCTAssertThrowsError(try ClaudeCode.located(fromShellOutput: "@@path=/usr/bin\n", environment: [:], installLocations: [])) {
      XCTAssertEqual($0 as? ClaudeCodeError, .notInstalled)
    }
    // A directory named claude isn't the command.
    XCTAssertThrowsError(try ClaudeCode.located(fromShellOutput: "@@path=\(scratch.path)\n", environment: [:], installLocations: [])) {
      XCTAssertEqual($0 as? ClaudeCodeError, .notInstalled)
    }
  }

  func testLocateFindsAClaudeOnlyAnAliasPointsAt() throws {
    // Claude Code's old local installer put claude in ~/.claude/local and added an alias for it.
    let (home, claude) = try scratchClaude(in: ".claude/local")
    defer { try? FileManager.default.removeItem(at: home) }
    let located = try ClaudeCode.located(
      fromShellOutput: "@@path=/usr/bin:/bin\n",
      environment: ["HOME": home.path],
      installLocations: ClaudeCode.installLocations(home: home.path).filter { $0.hasPrefix(home.path) }
    )
    XCTAssertEqual(located.executableURL, claude)
    XCTAssertEqual(ClaudeCode.installLocations(home: "/Users/me").prefix(2), ["/Users/me/.local/bin", "/Users/me/.claude/local"])
  }

  func testLocateRunsTheGivenShell() async throws {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let claude = scratch.appendingPathComponent("claude")
    try "#!/bin/sh\nexit 0\n".write(to: claude, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)

    let located = try await ClaudeCode.locate(environment: [
      "SHELL": "/bin/sh",
      "PATH": "\(scratch.path):/usr/bin:/bin",
      "ENV": "/dev/null",
    ])
    XCTAssertEqual(located.executableURL.resolvingSymlinksInPath(), claude.resolvingSymlinksInPath())
    // A login shell may rewrite PATH (macOS runs path_helper); the child gets whatever it says.
    XCTAssertEqual(located.environment["PATH"]?.split(separator: ":").contains { $0 == scratch.path }, true)

    let explicit = try await ClaudeCode.locate(executableURL: claude, environment: ["PATH": "/usr/bin"])
    XCTAssertEqual(explicit.environment, ["PATH": "/usr/bin"])
    do {
      _ = try await ClaudeCode.locate(executableURL: scratch.appendingPathComponent("missing"))
      XCTFail("found a missing claude")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .notInstalled)
    }
  }

  func testStatusFromClaudeAuthStatus() throws {
    let subscription = try ClaudeCode.Status(json: JSONValue.decode(Data("""
    {"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty",
     "projectsDirectory": "/Users/me/.claude/projects", "email": "me@example.com",
     "orgName": "My Org", "subscriptionType": "max"}
    """.utf8)))
    XCTAssertEqual(subscription, .init(isSignedIn: true, method: "claude.ai", plan: "max", email: "me@example.com", organization: "My Org"))

    let apiKey = try ClaudeCode.Status(json: JSONValue.decode(Data("""
    {"loggedIn": true, "authMethod": "api_key", "apiKeySource": "ANTHROPIC_API_KEY"}
    """.utf8)))
    XCTAssertEqual(apiKey.method, "api_key")
    XCTAssertEqual(apiKey.apiKeySource, "ANTHROPIC_API_KEY")
    XCTAssertNil(apiKey.plan)

    let signedOut = try ClaudeCode.Status(json: JSONValue.decode(Data(#"{"loggedIn": false, "authMethod": "none"}"#.utf8)))
    XCTAssertFalse(signedOut.isSignedIn)

    XCTAssertThrowsError(try ClaudeCode.Status(json: .object([:])))
  }

  func testStatusRunsClaudeAuthStatus() async throws {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let claude = scratch.appendingPathComponent("claude")
    // Signed out, the real command prints its JSON and ends with status 1.
    try """
    #!/bin/sh
    [ "$1 $2 $3" = "auth status --json" ] || exit 9
    echo '{"loggedIn": false, "authMethod": "none", "projectsDirectory": "/tmp/p"}'
    exit 1
    """.write(to: claude, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)

    let status = try await ClaudeCode(executableURL: claude, environment: [:]).status()
    XCTAssertFalse(status.isSignedIn)
    XCTAssertEqual(status.method, "none")

    do {
      try await ClaudeCode(executableURL: claude, environment: [:]).signOut()
      XCTFail("a failed command passed")
    } catch {
      guard case .commandFailed(let command, let code, _)? = error as? ClaudeCodeError else { return XCTFail("\(error)") }
      XCTAssertEqual(command, "claude auth logout")
      XCTAssertEqual(code, 9)
    }
  }

  func testTransportRefusesASignedOutClaudeCode() async throws {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let claude = scratch.appendingPathComponent("claude")
    try "#!/bin/sh\necho '{\"loggedIn\": false, \"authMethod\": \"none\"}'\nexit 1\n"
      .write(to: claude, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)

    let transport = ClaudeCodeTransport(ClaudeCode(executableURL: claude, environment: [:]), directory: scratch)
    do {
      _ = try await transport.sendMessages(.init(
        chatID: "c",
        messages: [ChatMessage(id: "u", role: .user, parts: [.text(.init(id: "t", text: "hi", state: .done))])],
        trigger: .submitMessage,
        messageID: nil,
        options: nil,
        cancellationToken: nil
      ))
      XCTFail("a signed-out Claude Code took a message")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .signedOut)
    }
  }

  private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: XCTUnwrapURL(Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Fixtures")))
  }

  func testHistoryOfAToolTurn() throws {
    let messages = try SessionFile.messages(from: fixture("session-ask"))
    XCTAssertEqual(messages.map(\.role), [.user, .assistant])
    guard case .text(let question)? = messages[0].parts.first else { return XCTFail("no user text") }
    XCTAssertTrue(question.text.hasPrefix("Use the AskUserQuestion tool"))

    let tools = messages[1].parts.compactMap { part -> ChatToolPart? in
      guard case .tool(let tool) = part else { return nil }
      return tool
    }
    XCTAssertEqual(tools.count, 1)
    XCTAssertEqual(tools.first?.toolName, "AskUserQuestion")
    XCTAssertEqual(tools.first?.providerExecuted, true)
    XCTAssertEqual(tools.first?.dynamic, true)
    XCTAssertEqual(tools.first?.state, .outputAvailable(preliminary: false))
    XCTAssertEqual(tools.first?.input?["questions"]?.array?.count, 1)
    XCTAssertEqual(tools.first?.output?.string?.contains("Blue"), true)

    XCTAssertEqual(messages[1].parts.filter { $0 == .stepStart }.count, 2)
    guard case .text(let answer)? = messages[1].parts.last else { return XCTFail("no answer") }
    XCTAssertEqual(answer.text, "Blue. You told me you prefer blue.")
  }

  func testHistoryOfAResumedSession() throws {
    let messages = try SessionFile.messages(from: fixture("session-resumed"))
    XCTAssertEqual(messages.map(\.role), [.user, .assistant, .user, .assistant])
    let texts = messages.map { message in
      message.parts.compactMap { part -> String? in
        guard case .text(let text) = part else { return nil }
        return text.text
      }.joined()
    }
    XCTAssertEqual(texts[0], "Reply with exactly: Hello from the fixture.")
    XCTAssertEqual(texts[1], "Hello from the fixture.")
    XCTAssertTrue(texts[3].contains("Hello from the fixture."))
  }

  func testHistorySkipsSidechainsAndInterruptions() throws {
    let lines = [
      #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"Count"}}"#,
      #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"1, 2"}]}}"#,
      #"{"type":"user","uuid":"u2","parentUuid":"a1","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
      #"{"type":"assistant","uuid":"s1","parentUuid":"u2","isSidechain":true,"message":{"id":"m9","role":"assistant","content":[{"type":"text","text":"subagent"}]}}"#,
      #"{"type":"user","uuid":"u3","parentUuid":"u2","message":{"role":"user","content":"Again"}}"#,
      #"{"type":"user","uuid":"meta","parentUuid":"u3","isMeta":true,"message":{"role":"user","content":"caveat"}}"#,
      #"{"type":"assistant","uuid":"a2","parentUuid":"meta","message":{"id":"m2","role":"assistant","content":[{"type":"text","text":"1, 2, 3"}]}}"#,
      #"not json"#,
    ]
    let messages = try SessionFile.messages(from: Data(lines.joined(separator: "\n").utf8))
    XCTAssertEqual(messages.map(\.id), ["u1", "a1", "u3", "a2"])
  }

  func testHistoryShowsAToolCallWithNoResultAsInterrupted() throws {
    let lines = [
      #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"List files"}}"#,
      #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}"#,
      #"{"type":"user","uuid":"u2","parentUuid":"a1","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#,
    ]
    let messages = try SessionFile.messages(from: Data(lines.joined(separator: "\n").utf8))
    guard case .tool(let tool)? = messages.last?.parts.last else { return XCTFail("no tool: \(messages)") }
    XCTAssertEqual(tool.state, .outputError(errorText: SessionFile.interruptedToolText))
  }

  /// Tool calls made together, as Claude Code writes them: each result hangs off its own call, so
  /// only the last one is on the chain to the newest message.
  func testHistoryKeepsEveryResultOfToolCallsMadeTogether() throws {
    let lines = [
      #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"Look"}}"#,
      #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}"#,
      #"{"type":"assistant","uuid":"a2","parentUuid":"a1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Read","input":{}}]}}"#,
      #"{"type":"assistant","uuid":"a3","parentUuid":"a2","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t3","name":"Read","input":{}}]}}"#,
      #"{"type":"user","uuid":"r1","parentUuid":"a1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"one"}]}}"#,
      #"{"type":"user","uuid":"r2","parentUuid":"a2","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"no file"}]}}"#,
      #"{"type":"user","uuid":"r3","parentUuid":"a3","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t3","content":"three"}]}}"#,
      #"{"type":"assistant","uuid":"a4","parentUuid":"r3","message":{"id":"m2","role":"assistant","content":[{"type":"text","text":"Done"}]}}"#,
    ]
    let messages = try SessionFile.messages(from: Data(lines.joined(separator: "\n").utf8))
    XCTAssertEqual(messages.map(\.id), ["u1", "a1"])
    XCTAssertEqual(tools(in: messages).map(\.state), [
      .outputAvailable(preliminary: false), .outputError(errorText: "no file"), .outputAvailable(preliminary: false),
    ])
    XCTAssertEqual(tools(in: messages).map(\.output), [.string("one"), nil, .string("three")])
  }

  /// The first call's result can be written last: the newest entry, and the next step, hang off that call.
  func testHistoryKeepsEveryCallWhenTheFirstOneFinishesLast() throws {
    var lines = [
      #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"Look"}}"#,
      #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}"#,
      #"{"type":"assistant","uuid":"a2","parentUuid":"a1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Read","input":{}}]}}"#,
      #"{"type":"user","uuid":"r1","parentUuid":"a1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"one"}]}}"#,
    ]
    func read(_ lines: [String]) throws -> [ChatToolPart] {
      tools(in: try SessionFile.messages(from: Data(lines.joined(separator: "\n").utf8), stillRunning: true))
    }
    XCTAssertEqual(try read(lines).map(\.toolCallID), ["t1", "t2"])
    XCTAssertEqual(try read(lines).map(\.state), [.outputAvailable(preliminary: false), .inputAvailable])

    lines.insert(#"{"type":"user","uuid":"r2","parentUuid":"a2","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"two"}]}}"#, at: 3)
    lines.append(#"{"type":"assistant","uuid":"a3","parentUuid":"r1","message":{"id":"m2","role":"assistant","content":[{"type":"tool_use","id":"t3","name":"Read","input":{}}]}}"#)
    XCTAssertEqual(try read(lines).map(\.toolCallID), ["t1", "t2", "t3"])
    XCTAssertEqual(try read(lines).map(\.output), [.string("one"), .string("two"), nil])
  }

  func testACallWithNoResultIsRunningWhileClaudeCodeStillIs() throws {
    let lines = [
      #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"First"}}"#,
      #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}"#,
      #"{"type":"user","uuid":"u2","parentUuid":"a1","message":{"role":"user","content":"Second"}}"#,
      #"{"type":"assistant","uuid":"a2","parentUuid":"u2","message":{"id":"m2","role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Bash","input":{}}]}}"#,
    ]
    let data = Data(lines.joined(separator: "\n").utf8)
    let cutOff = ChatToolPart.State.outputError(errorText: SessionFile.interruptedToolText)
    // The turn before the last ended without its result whatever runs now.
    XCTAssertEqual(tools(in: try SessionFile.messages(from: data, stillRunning: true)).map(\.state), [cutOff, .inputAvailable])
    XCTAssertEqual(tools(in: try SessionFile.messages(from: data)).map(\.state), [cutOff, cutOff])
  }

  private func tools(in messages: [ChatMessage]) -> [ChatToolPart] {
    messages.flatMap(\.parts).compactMap { part in
      guard case .tool(let tool) = part else { return nil }
      return tool
    }
  }

  func testHistoryKeepsTheConversationBeforeACompaction() throws {
    let lines = [
      #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"Before"}}"#,
      #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"Reply before"}]}}"#,
      #"{"type":"system","subtype":"compact_boundary","uuid":"cb","parentUuid":null,"logicalParentUuid":"a1","content":"Conversation compacted"}"#,
      #"{"type":"user","uuid":"sum","parentUuid":"cb","isCompactSummary":true,"message":{"role":"user","content":"Summary of the earlier conversation"}}"#,
      #"{"type":"user","uuid":"u2","parentUuid":"sum","message":{"role":"user","content":"After"}}"#,
      #"{"type":"assistant","uuid":"a2","parentUuid":"u2","message":{"id":"m2","role":"assistant","content":[{"type":"text","text":"Reply after"}]}}"#,
    ]
    let messages = try SessionFile.messages(from: Data(lines.joined(separator: "\n").utf8))
    XCTAssertEqual(messages.map(\.id), ["u1", "a1", "u2", "a2"])
  }

  func testASubagentsPermissionPromptResolvesWithItsResult() {
    var translator = Translator()
    _ = translator.beginTurn()
    let prompt = translator.translate(.object([
      "type": .string("control_request"),
      "request_id": .string("r-1"),
      "request": .object([
        "subtype": .string("can_use_tool"),
        "tool_name": .string("Bash"),
        "tool_use_id": .string("toolu_sub"),
        "input": .object(["command": .string("ls")]),
      ]),
    ]))
    XCTAssertTrue(prompt.parts.contains(.toolApprovalRequest(approvalID: "r-1", toolCallID: "toolu_sub")))

    func result(of id: String, parent: String) -> JSONValue {
      .object([
        "type": .string("user"),
        "parent_tool_use_id": .string(parent),
        "message": .object(["role": .string("user"), "content": .array([.object([
          "type": .string("tool_result"),
          "tool_use_id": .string(id),
          "content": .string("a.txt"),
        ])])]),
      ])
    }
    XCTAssertEqual(translator.translate(result(of: "toolu_sub", parent: "toolu_task")).parts, [
      .toolOutputAvailable(.init(toolCallID: "toolu_sub", output: .string("a.txt"), providerExecuted: true, dynamic: true)),
    ])
    // The subagent's other tool calls aren't in the chat.
    XCTAssertEqual(translator.translate(result(of: "toolu_other", parent: "toolu_task")).parts, [])
  }

  func testSessionFileIsFoundAmongProjects() throws {
    let projects = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: projects) }
    let id = "3a06e109-f44e-4ffe-8f57-ee534cdef71f"
    try FileManager.default.createDirectory(at: projects.appendingPathComponent("-a"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: projects.appendingPathComponent("-b"), withIntermediateDirectories: true)
    try Data().write(to: projects.appendingPathComponent("-b/\(id).jsonl"))
    XCTAssertEqual(SessionFile.find(sessionID: id, in: projects)?.lastPathComponent, "\(id).jsonl")
    XCTAssertNil(SessionFile.find(sessionID: "../\(id)", in: projects))
    XCTAssertNil(SessionFile.find(sessionID: UUID().uuidString, in: projects))
  }
}
#endif
