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
/// - `ChatStore.stop()` interrupts the turn and declines the prompts it leaves. A turn Claude
///   Code doesn't end within 10 seconds ends with its process.
/// - A process that ended is started again, with `--resume`, for the next message.
/// - `close()`, or releasing the transport, ends the process.
///
/// The process runs the user's `claude` as installed and inherits its sign-in; nothing here
/// reads or handles Claude Code's credentials.
public actor ClaudeCodeTransport: ChatTransport {
  /// Claude Code's id for this chat's session, to pass as `resuming:` later.
  public private(set) var sessionID: String

  /// Starts a `claude` process for the session, continuing it (`--resume`) when `resuming`.
  typealias Connect = @Sendable (_ sessionID: String, _ resuming: Bool) async throws -> any Connection

  private let connect: Connect
  /// How long a stopped turn has to end before its process is ended and started again.
  private let stopTimeout: Duration
  /// The session exists for Claude Code, so a new process continues it.
  private var resuming: Bool
  private var connection: (any Connection)?
  /// The process being started, shared by every send that needs it meanwhile.
  private var connecting: Task<any Connection, any Error>?
  /// Counts processes, so lines and ends from an earlier one are ignored.
  private var generation = 0
  private var translator = Translator()
  private var turn: Turn?
  private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
  private var cancelledWaiters: Set<UUID> = []
  private var prompts: [String: Prompt] = [:]
  private var earlyAnswers: [String: ChatToolOutput] = [:]
  private var closed = false

  private struct Turn {
    let id = UUID()
    /// The `uuid` of the turn's user line, as Claude Code names it in `still_queued`.
    let messageUUID: String
    let continuation: AsyncThrowingStream<AIUIMessageStreamPart, Error>.Continuation
    /// The user line went to Claude Code, so the turn ends with its `result`.
    var written = false
    var stopped = false
    /// The newest interrupt sent for the stopped turn, and whether Claude Code answered it.
    var interruptID: String?
    var interruptAnswered = false
    /// The `cancel_async_message` sent for the turn's own message while it was still queued.
    var cancelID: String?
  }

  /// The message Claude Code gets for a prompt the chat stopped listening to.
  static let stoppedPromptMessage = "The user stopped this turn."

  /// - Parameters:
  ///   - claudeCode: The user's Claude Code, from `ClaudeCode.locate()`.
  ///   - directory: Where Claude Code works: the chat's project folder.
  ///   - sessionID: A session to continue (`--resume`); `nil` starts a new one (`--session-id`).
  ///   - model: Claude Code's `--model`, such as `sonnet` or a full model name.
  ///   - permissionMode: Claude Code's `--permission-mode`, which decides what asks first. In `auto` Claude Code
  ///     reviews each action itself and asks only after blocking several in a row; where auto mode isn't available
  ///     to the user it starts in its manual mode instead.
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
    permissionMode: String? = nil,
    allowedTools: [String] = [],
    disallowedTools: [String] = [],
    appendSystemPrompt: String? = nil,
    additionalDirectories: [URL] = [],
    environment: [String: String] = [:]
  ) {
    let claudeCode = ClaudeCode(
      executableURL: claudeCode.executableURL,
      environment: claudeCode.environment.merging(environment) { $1 }
    )
    self.init(sessionID: sessionID ?? UUID().uuidString.lowercased(), resuming: sessionID != nil) { id, resuming in
      guard try await claudeCode.status().isSignedIn else { throw ClaudeCodeError.signedOut }
      return try ProcessConnection(
        executableURL: claudeCode.executableURL,
        arguments: Self.arguments(
          sessionID: id,
          resuming: resuming,
          model: model,
          permissionMode: permissionMode,
          allowedTools: allowedTools,
          disallowedTools: disallowedTools,
          appendSystemPrompt: appendSystemPrompt,
          additionalDirectories: additionalDirectories
        ),
        directory: directory,
        environment: claudeCode.environment
      )
    }
  }

  init(
    sessionID: String,
    resuming: Bool = false,
    stopTimeout: Duration = .seconds(10),
    connect: @escaping Connect
  ) {
    self.sessionID = sessionID
    self.resuming = resuming
    self.stopTimeout = stopTimeout
    self.connect = connect
  }

  deinit {
    connection?.terminate()
  }

  static func arguments(
    sessionID: String,
    resuming: Bool,
    model: String?,
    permissionMode: String?,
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
    if let permissionMode { arguments.append("--permission-mode=\(permissionMode)") }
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
    let messageUUID = UUID().uuidString.lowercased()
    let line = try Self.userLine(options, uuid: messageUUID)
    try await waitForTheTurnToEnd()
    if closed { throw ClaudeCodeError.closed }

    let (stream, continuation) = AsyncThrowingStream.makeStream(of: AIUIMessageStreamPart.self)
    let turn = Turn(messageUUID: messageUUID, continuation: continuation)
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
      // Stopped or closed while the process started: nothing went to Claude Code.
      guard self.turn?.id == id else { return stream }
      for part in translator.beginTurn() { continuation.yield(part) }
      connection.write(line)
      self.turn?.written = true
      resuming = true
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
      answer(prompt, allow: prompt.input)
    } else {
      translator.denied.insert(prompt.toolCallID)
      deny(prompt, response.reason ?? "The user declined this tool call.")
    }
  }

  public func addToolOutput(_ output: ChatToolOutput) async throws {
    guard let prompt = prompts.removeValue(forKey: output.toolCallID) else {
      // A question can show, and be answered, before Claude Code's prompt for it arrives.
      if let turn, turn.stopped == false { earlyAnswers[output.toolCallID] = output }
      return
    }
    answer(prompt, with: output)
  }

  /// Ends the chat's `claude` process. A turn in progress ends without an error.
  public func close() {
    closed = true
    endProcess()
    finishTurn(throwing: nil)
  }

  // MARK: - Process

  private func connected() async throws -> any Connection {
    if let connection { return connection }
    // A process that ended (a crash, a failed sign-in mid-turn, a stop it didn't honour) is
    // started again for the next message, continuing the session.
    let task: Task<any Connection, any Error>
    if let connecting {
      task = connecting
    } else {
      let (connect, sessionID, resuming) = (self.connect, self.sessionID, self.resuming)
      task = Task { try await connect(sessionID, resuming) }
      connecting = task
    }
    let started: any Connection
    do {
      started = try await task.value
    } catch {
      if connecting == task { connecting = nil }
      throw error
    }
    if connecting == task {
      connecting = nil
      if closed {
        started.terminate()
      } else {
        listen(to: started)
      }
    }
    if closed { throw ClaudeCodeError.closed }
    // A process that already ended has ended the turn too; writing to it does nothing.
    return connection ?? started
  }

  private func listen(to connection: any Connection) {
    generation += 1
    let generation = self.generation
    self.connection = connection
    let lines = connection.lines
    Task { [weak self] in
      do {
        for try await line in lines {
          guard let self else { return }
          await self.receive(line, from: generation)
        }
        await self?.ended(nil, from: generation)
      } catch {
        await self?.ended(error, from: generation)
      }
    }
  }

  private func endProcess() {
    connection?.terminate()
    connection = nil
    generation += 1
  }

  private func receive(_ line: String, from generation: Int) {
    guard generation == self.generation else { return }
    // Claude Code writes only JSON lines on stdout; anything else isn't for the chat.
    guard let json = try? JSONValue.decode(Data(line.utf8)) else { return }
    let output = translator.translate(json)
    if let id = output.sessionID { sessionID = id }
    if let withdrawn = output.withdrawnRequestID {
      prompts = prompts.filter { $0.value.requestID != withdrawn }
    }
    if let response = output.response {
      received(response)
      return
    }
    let listening = turn.map { $0.stopped == false } ?? false
    if listening, let turn {
      for part in output.parts { turn.continuation.yield(part) }
    }
    if let reply = output.reply { send(reply) }
    if let prompt = output.prompt {
      if listening == false {
        // Nobody is there to answer: a stopped turn, or none at all.
        deny(prompt, Self.stoppedPromptMessage, interrupt: true)
      } else if let answer = earlyAnswers.removeValue(forKey: prompt.toolCallID) {
        self.answer(prompt, with: answer)
      } else {
        prompts[prompt.toolCallID] = prompt
      }
    }
    if output.endsTurn {
      finishTurn(throwing: output.failure)
    } else if let turn, turn.stopped, turn.interruptAnswered,
              output.prompt != nil || output.parts.contains(.startStep) {
      // Claude Code took the interrupt and still went on to another step: ask again.
      interrupt()
    }
  }

  /// Claude Code's answer to an interrupt or a `cancel_async_message` of the stopped turn.
  private func received(_ response: Translator.ControlResponse) {
    guard var turn, turn.stopped else { return }
    if response.requestID == turn.interruptID {
      turn.interruptAnswered = true
      self.turn = turn
      // The turn's message hadn't started: the interrupt stopped nothing and it would still
      // run. Withdraw it.
      let queued = (response.body?["still_queued"]?.array ?? []).compactMap { $0.string ?? $0["uuid"]?.string }
      for uuid in queued {
        let requestID = UUID().uuidString.lowercased()
        if uuid == turn.messageUUID {
          turn.cancelID = requestID
          self.turn = turn
        }
        send(.object([
          "type": .string("control_request"),
          "request_id": .string(requestID),
          "request": .object(["subtype": .string("cancel_async_message"), "message_uuid": .string(uuid)]),
        ]))
      }
    } else if response.requestID == turn.cancelID {
      if response.succeeded, response.body?["cancelled"]?.bool == true {
        // Withdrawn before it ran: no `result` is owed.
        finishTurn(throwing: nil)
      } else {
        // It was taken for a turn after all: stop that turn.
        interrupt()
      }
    }
  }

  private func ended(_ error: (any Error)?, from generation: Int) {
    guard generation == self.generation else { return }
    connection = nil
    self.generation += 1
    finishTurn(throwing: closed ? nil : error)
  }

  /// Stops the turn the chat stopped listening to.
  private func stop(_ id: UUID) {
    guard var turn, turn.id == id, turn.stopped == false else { return }
    turn.stopped = true
    self.turn = turn
    turn.continuation.finish()
    earlyAnswers = [:]
    guard turn.written, connection != nil else {
      finishTurn(throwing: nil)
      return
    }
    // A prompt left unanswered would keep the turn from ever ending.
    let waiting = prompts.values
    prompts = [:]
    for prompt in waiting { deny(prompt, Self.stoppedPromptMessage, interrupt: true) }
    interrupt()
    let timeout = stopTimeout
    Task { [weak self] in
      try? await Task.sleep(for: timeout)
      await self?.stopTimedOut(id)
    }
  }

  private func interrupt() {
    guard var turn else { return }
    let requestID = UUID().uuidString.lowercased()
    turn.interruptID = requestID
    turn.interruptAnswered = false
    self.turn = turn
    send(.object([
      "type": .string("control_request"),
      "request_id": .string(requestID),
      "request": .object(["subtype": .string("interrupt")]),
    ]))
  }

  /// The stopped turn never ended: end the process. The next message starts it again.
  private func stopTimedOut(_ id: UUID) {
    guard let turn, turn.id == id else { return }
    endProcess()
    finishTurn(throwing: nil)
  }

  /// Waits for the turn before to end, stopping it if the chat hasn't. A stopped turn ends
  /// within `stopTimeout`, so this doesn't wait longer than that.
  private func waitForTheTurnToEnd() async throws {
    while let open = turn {
      try Task.checkCancellation()
      if open.stopped == false { stop(open.id) }
      guard turn != nil else { break }
      let id = UUID()
      await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
          if cancelledWaiters.remove(id) != nil {
            continuation.resume()
          } else {
            waiters[id] = continuation
          }
        }
      } onCancel: {
        Task { await self.cancelWait(id) }
      }
    }
    try Task.checkCancellation()
  }

  private func cancelWait(_ id: UUID) {
    if let waiter = waiters.removeValue(forKey: id) {
      waiter.resume()
    } else {
      cancelledWaiters.insert(id)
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
    let waiting = waiters.values
    waiters = [:]
    for waiter in waiting { waiter.resume() }
  }

  /// Writes a line for Claude Code. With no process, there's nobody to tell.
  private func send(_ json: JSONValue) {
    guard let connection, let line = try? json.line() else { return }
    connection.write(line)
  }

  // MARK: - Answers

  private func answer(_ prompt: Prompt, with output: ChatToolOutput) {
    switch output.output {
    case .value(let value):
      guard case .object(let answer) = value else {
        // Claude Code is waiting: a bad answer declines the call instead of leaving it there.
        deny(prompt, "The app answered \(prompt.toolName) with something other than an object, so it has no answer.")
        return
      }
      var input = prompt.input.object ?? [:]
      input.merge(answer) { $1 }
      self.answer(prompt, allow: .object(input))
    case .error(let message):
      deny(prompt, message)
    }
  }

  private func answer(_ prompt: Prompt, allow input: JSONValue) {
    reply(to: prompt, [
      "behavior": .string("allow"),
      "updatedInput": input,
      "toolUseID": .string(prompt.toolCallID),
    ])
  }

  private func deny(_ prompt: Prompt, _ message: String, interrupt: Bool = false) {
    var result: [String: JSONValue] = [
      "behavior": .string("deny"),
      "message": .string(message),
      "toolUseID": .string(prompt.toolCallID),
    ]
    if interrupt { result["interrupt"] = .bool(true) }
    reply(to: prompt, result)
  }

  private func reply(to prompt: Prompt, _ result: [String: JSONValue]) {
    send(.object([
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
  static func userLine(_ options: ChatTransportSendMessagesOptions, uuid: String = UUID().uuidString.lowercased()) throws -> Data {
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
      // Claude Code names the message by it, as in an interrupt's `still_queued`.
      "uuid": .string(uuid),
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
