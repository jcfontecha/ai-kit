#if os(macOS)
import Foundation
import AIKit

/// A `ChatTransport` that runs a chat on the user's own Claude Code: one long-lived `claude`
/// process per chat, in the chat's directory.
///
/// ```swift
/// let claude = try await ClaudeCode.locate()
/// let transport = ClaudeCodeTransport(claude, directory: projectFolder)
/// let store = ChatStore(transport: transport, sendAutomaticallyWhen: nil)
/// ```
///
/// - Claude Code keeps the conversation: each request sends only the newest user message.
///   Save `sessionID` and pass it as `resuming:` to continue the chat later; load its messages
///   with `ClaudeCode.messages(sessionID:)`.
/// - Every tool is Claude Code's own: tool parts are provider-executed and dynamic.
/// - When Claude Code asks permission for a tool, the tool part requests approval: answer with
///   `ChatStore.addToolApprovalResponse`. When it asks the user questions (`AskUserQuestion`),
///   the questions are the tool part's input: answer with `ChatStore.addToolOutput` and an
///   object such as `{"answers": {"<question>": "<chosen label>"}}`, whose keys are added to the
///   tool's input, or with `addToolOutputError` to decline.
/// - Answers reach Claude Code while the turn is still streaming, so create the `ChatStore`
///   with `sendAutomaticallyWhen: nil`.
/// - `ChatStore.stop()` interrupts the turn. `close()`, or releasing the transport, ends the
///   process.
///
/// The process runs the user's `claude` as installed and inherits its sign-in; nothing here
/// reads or handles Claude Code's credentials.
public actor ClaudeCodeTransport: ChatTransport {
  /// Claude Code's id for this chat's session, to pass as `resuming:` later.
  public private(set) var sessionID: String

  private let connect: @Sendable () async throws -> any Connection
  private var connection: (any Connection)?
  private var translator = Translator()
  private var turn: Turn?
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var prompts: [String: Prompt] = [:]
  private var earlyAnswers: [String: ChatToolOutput] = [:]
  private var failure: (any Error)?

  private struct Turn {
    let id = UUID()
    let continuation: AsyncThrowingStream<AIUIMessageStreamPart, Error>.Continuation
    var stopped = false
  }

  /// - Parameters:
  ///   - claudeCode: The user's Claude Code, from `ClaudeCode.locate()`.
  ///   - directory: Where Claude Code works: the chat's project folder.
  ///   - sessionID: A session to continue (`--resume`); `nil` starts a new one (`--session-id`).
  ///   - model: Claude Code's `--model`, such as `sonnet` or a full model name.
  ///   - allowedTools: Tools that run without asking (`--allowedTools`), such as `Bash(git *)`.
  ///   - disallowedTools: Tools Claude Code may not use (`--disallowedTools`).
  ///   - appendSystemPrompt: Text added to Claude Code's system prompt (`--append-system-prompt`).
  ///   - additionalDirectories: More directories Claude Code may use (`--add-dir`).
  ///   - environment: Variables set for the process on top of `claudeCode.environment`.
  public init(
    _ claudeCode: ClaudeCode,
    directory: URL,
    resuming sessionID: String? = nil,
    model: String? = nil,
    allowedTools: [String] = [],
    disallowedTools: [String] = [],
    appendSystemPrompt: String? = nil,
    additionalDirectories: [URL] = [],
    environment: [String: String] = [:]
  ) {
    let id = sessionID ?? UUID().uuidString.lowercased()
    let arguments = Self.arguments(
      sessionID: id,
      resuming: sessionID != nil,
      model: model,
      allowedTools: allowedTools,
      disallowedTools: disallowedTools,
      appendSystemPrompt: appendSystemPrompt,
      additionalDirectories: additionalDirectories
    )
    let claudeCode = ClaudeCode(
      executableURL: claudeCode.executableURL,
      environment: claudeCode.environment.merging(environment) { $1 }
    )
    self.init(sessionID: id) {
      guard try await claudeCode.status().isSignedIn else { throw ClaudeCodeError.signedOut }
      return try ProcessConnection(
        executableURL: claudeCode.executableURL,
        arguments: arguments,
        directory: directory,
        environment: claudeCode.environment
      )
    }
  }

  init(sessionID: String, connect: @escaping @Sendable () async throws -> any Connection) {
    self.sessionID = sessionID
    self.connect = connect
  }

  deinit {
    connection?.terminate()
  }

  static func arguments(
    sessionID: String,
    resuming: Bool,
    model: String?,
    allowedTools: [String],
    disallowedTools: [String],
    appendSystemPrompt: String?,
    additionalDirectories: [URL]
  ) -> [String] {
    var arguments = [
      "-p",
      "--input-format=stream-json",
      "--output-format=stream-json",
      "--include-partial-messages",
      "--verbose",
      "--permission-prompts=host",
      // Prompts arrive as `can_use_tool` control requests on stdout, answered on stdin.
      "--permission-prompt-tool=stdio",
      resuming ? "--resume=\(sessionID)" : "--session-id=\(sessionID)",
    ]
    if let model { arguments.append("--model=\(model)") }
    if allowedTools.isEmpty == false { arguments.append("--allowedTools=\(allowedTools.joined(separator: ","))") }
    if disallowedTools.isEmpty == false { arguments.append("--disallowedTools=\(disallowedTools.joined(separator: ","))") }
    if let appendSystemPrompt { arguments.append("--append-system-prompt=\(appendSystemPrompt)") }
    for directory in additionalDirectories { arguments.append("--add-dir=\(directory.path)") }
    return arguments
  }

  // MARK: - ChatTransport

  public func sendMessages(
    _ options: ChatTransportSendMessagesOptions
  ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error> {
    let line = try Self.userLine(options)
    // A stopped turn is over for the chat, but Claude Code still ends it with its `result`.
    while turn != nil {
      await withCheckedContinuation { waiters.append($0) }
    }
    if let failure { throw failure }

    let (stream, continuation) = AsyncThrowingStream.makeStream(of: AIUIMessageStreamPart.self)
    let turn = Turn(continuation: continuation)
    self.turn = turn
    let id = turn.id
    continuation.onTermination = { [weak self] reason in
      guard case .cancelled = reason else { return }
      Task { await self?.stop(id) }
    }
    await options.cancellationToken?.onCancel { [weak self] in
      Task { await self?.stop(id) }
    }

    do {
      let connection = try await connected()
      for part in translator.beginTurn() { continuation.yield(part) }
      try connection.write(line)
    } catch {
      if self.turn?.id == id { finishTurn(throwing: error) }
      throw error
    }
    return stream
  }

  public func reconnectToStream(
    _ options: ChatTransportReconnectToStreamOptions
  ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error>? {
    nil
  }

  public func addToolApprovalResponse(_ response: ChatToolApprovalResponse) async throws {
    guard let prompt = prompts[response.toolCallID], prompt.requestID == response.approvalID else { return }
    prompts[response.toolCallID] = nil
    if response.approved {
      try answer(prompt, allow: prompt.input)
    } else {
      translator.denied.insert(prompt.toolCallID)
      try answer(prompt, deny: response.reason ?? "The user declined this tool call.")
    }
  }

  public func addToolOutput(_ output: ChatToolOutput) async throws {
    guard let prompt = prompts.removeValue(forKey: output.toolCallID) else {
      // A question can show, and be answered, before Claude Code's prompt for it arrives.
      if turn != nil { earlyAnswers[output.toolCallID] = output }
      return
    }
    try answer(prompt, with: output)
  }

  /// Ends the chat's `claude` process. A turn in progress ends without an error.
  public func close() {
    if failure == nil { failure = ClaudeCodeError.closed }
    connection?.terminate()
    connection = nil
    finishTurn(throwing: nil)
  }

  // MARK: - Process

  private func connected() async throws -> any Connection {
    if let connection { return connection }
    let connection = try await connect()
    if let failure {
      connection.terminate()
      throw failure
    }
    self.connection = connection
    let lines = connection.lines
    Task { [weak self] in
      do {
        for try await line in lines {
          guard let self else { return }
          await self.receive(line)
        }
        await self?.ended(nil)
      } catch {
        await self?.ended(error)
      }
    }
    return connection
  }

  private func receive(_ line: String) {
    // Claude Code writes only JSON lines on stdout; anything else isn't for the chat.
    guard let json = try? JSONValue.decode(Data(line.utf8)) else { return }
    let output = translator.translate(json)
    if let id = output.sessionID { sessionID = id }
    if let withdrawn = output.withdrawnRequestID {
      prompts = prompts.filter { $0.value.requestID != withdrawn }
    }
    if let turn, turn.stopped == false {
      for part in output.parts { turn.continuation.yield(part) }
    }
    do {
      if let reply = output.reply { try send(reply) }
      if let prompt = output.prompt {
        if let answer = earlyAnswers.removeValue(forKey: prompt.toolCallID) {
          try self.answer(prompt, with: answer)
        } else {
          prompts[prompt.toolCallID] = prompt
        }
      }
    } catch {
      ended(error)
      return
    }
    if output.endsTurn { finishTurn(throwing: output.failure) }
  }

  private func ended(_ error: (any Error)?) {
    if failure == nil { failure = error ?? ClaudeCodeError.closed }
    connection = nil
    finishTurn(throwing: error)
  }

  /// Interrupts the turn the chat stopped listening to.
  private func stop(_ id: UUID) {
    guard var turn, turn.id == id, turn.stopped == false else { return }
    turn.stopped = true
    self.turn = turn
    turn.continuation.finish()
    prompts = [:]
    earlyAnswers = [:]
    do {
      try send(.object([
        "type": .string("control_request"),
        "request_id": .string(UUID().uuidString.lowercased()),
        "request": .object(["subtype": .string("interrupt")]),
      ]))
    } catch {
      ended(error)
    }
  }

  private func finishTurn(throwing error: (any Error)?) {
    if let turn, turn.stopped == false {
      if let error {
        turn.continuation.finish(throwing: error)
      } else {
        turn.continuation.finish()
      }
    }
    turn = nil
    prompts = [:]
    earlyAnswers = [:]
    let waiting = waiters
    waiters = []
    for waiter in waiting { waiter.resume() }
  }

  private func send(_ json: JSONValue) throws {
    guard let connection else { throw failure ?? ClaudeCodeError.closed }
    try connection.write(json.line())
  }

  // MARK: - Answers

  private func answer(_ prompt: Prompt, with output: ChatToolOutput) throws {
    switch output.output {
    case .value(let value):
      guard case .object(let answer) = value, case .object(var input) = prompt.input else {
        throw ClaudeCodeError.unsupported(
          "Answer \(prompt.toolName) with an object, such as {\"answers\": {\"<question>\": \"<label>\"}}."
        )
      }
      input.merge(answer) { $1 }
      try self.answer(prompt, allow: .object(input))
    case .error(let message):
      try answer(prompt, deny: message)
    }
  }

  private func answer(_ prompt: Prompt, allow input: JSONValue) throws {
    try reply(to: prompt, [
      "behavior": .string("allow"),
      "updatedInput": input,
      "toolUseID": .string(prompt.toolCallID),
    ])
  }

  private func answer(_ prompt: Prompt, deny message: String) throws {
    try reply(to: prompt, [
      "behavior": .string("deny"),
      "message": .string(message),
      "toolUseID": .string(prompt.toolCallID),
    ])
  }

  private func reply(to prompt: Prompt, _ result: [String: JSONValue]) throws {
    try send(.object([
      "type": .string("control_response"),
      "response": .object([
        "subtype": .string("success"),
        "request_id": .string(prompt.requestID),
        "response": .object(result),
      ]),
    ]))
  }

  // MARK: - Messages

  /// The newest user message as one stream-json line: its text, images and PDFs.
  static func userLine(_ options: ChatTransportSendMessagesOptions) throws -> Data {
    guard options.trigger == .submitMessage, options.messageID == nil else {
      throw ClaudeCodeError.unsupported("Claude Code keeps its own history, so it can't regenerate or edit an earlier message.")
    }
    guard let message = options.messages.last, message.role == .user else {
      throw ClaudeCodeError.unsupported(
        "A Claude Code chat sends only new user messages; create its ChatStore with sendAutomaticallyWhen: nil."
      )
    }
    var content: [JSONValue] = []
    for part in message.parts {
      switch part {
      case .text(let text):
        content.append(.object(["type": .string("text"), "text": .string(text.text)]))
      case .file(let file):
        content.append(try fileBlock(file))
      default:
        continue
      }
    }
    guard content.isEmpty == false else {
      throw ClaudeCodeError.unsupported("The message has nothing Claude Code can read.")
    }
    return try JSONValue.object([
      "type": .string("user"),
      "message": .object(["role": .string("user"), "content": .array(content)]),
      "parent_tool_use_id": .null,
      "session_id": .string(""),
    ]).line()
  }

  private static func fileBlock(_ file: ChatFilePart) throws -> JSONValue {
    let mediaType = file.mediaType ?? ""
    let type: String
    if mediaType.hasPrefix("image/") {
      type = "image"
    } else if mediaType == "application/pdf" {
      type = "document"
    } else {
      throw ClaudeCodeError.unsupported("Claude Code reads attached images and PDFs, not \(file.filename ?? (mediaType.isEmpty ? "this file" : mediaType)).")
    }
    let base64: String
    switch file.data {
    case .data(let data):
      base64 = data.base64EncodedString()
    case .base64(let string):
      base64 = string
    case .url(let url):
      guard url.isFileURL else {
        throw ClaudeCodeError.unsupported("Claude Code reads attached files from disk, not from \(url.absoluteString).")
      }
      base64 = try Data(contentsOf: url).base64EncodedString()
    }
    return .object([
      "type": .string(type),
      "source": .object([
        "type": .string("base64"),
        "media_type": .string(mediaType),
        "data": .string(base64),
      ]),
    ])
  }
}
#endif
