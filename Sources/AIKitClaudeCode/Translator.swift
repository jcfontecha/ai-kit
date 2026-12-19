#if os(macOS)
import Foundation
import AIKit

/// A permission prompt or question Claude Code is waiting on (`control_request`, subtype
/// `can_use_tool`).
struct Prompt: Sendable, Equatable {
  var requestID: String
  var toolCallID: String
  var toolName: String
  var input: JSONValue

  /// `AskUserQuestion` is answered with the user's answers, not approved.
  var isQuestion: Bool { toolName == "AskUserQuestion" }
}

/// Turns Claude Code's stream-json output into AIKit stream parts, one turn at a time.
///
/// Every tool is marked provider-executed and dynamic: Claude Code runs it, never AIKit.
struct Translator {
  struct Output: Equatable {
    var parts: [AIUIMessageStreamPart] = []
    /// A prompt to remember until the user answers it.
    var prompt: Prompt?
    /// A prompt Claude Code withdrew (`control_cancel_request`).
    var withdrawnRequestID: String?
    /// A line to write back at once.
    var reply: JSONValue?
    /// Claude Code's answer to a control request of ours.
    var response: ControlResponse?
    var sessionID: String?
    /// The turn's `result` arrived.
    var endsTurn = false
    /// The turn ends with this error rather than its parts' `.error`.
    var failure: ClaudeCodeError?
  }

  struct ControlResponse: Equatable {
    var requestID: String
    var succeeded: Bool
    var body: JSONValue?
  }

  private enum Block {
    case text(String)
    case reasoning(String)
    case tool(String)
  }

  private var blocks: [Int: Block] = [:]
  private var messageID = ""
  private var streamedMessages: Set<String> = []
  private var stepOpen = false
  private var signedOut = false
  private var tools: Set<String> = []
  private var toolsWithInput: Set<String> = []
  /// Tool calls the user denied; their error results become `toolOutputDenied`.
  var denied: Set<String> = []

  /// Starts a turn: the parts it streams begin here.
  mutating func beginTurn() -> [AIUIMessageStreamPart] {
    blocks = [:]
    messageID = ""
    stepOpen = false
    signedOut = false
    return [.start()]
  }

  mutating func translate(_ line: JSONValue) -> Output {
    var output = Output()
    switch line["type"]?.string {
    case "system":
      if line["subtype"]?.string == "init" { output.sessionID = line["session_id"]?.string }
    case "stream_event":
      guard isMainThread(line), let event = line["event"] else { break }
      output.parts = streamEvent(event)
    case "assistant":
      guard isMainThread(line) else { break }
      if line["error"]?.string == "authentication_failed" { signedOut = true }
      output.parts = assistant(line["message"])
    case "user":
      // A subagent's results come under its parent tool call. Only those of tool calls the
      // chat shows (one it asked permission for) are taken.
      output.parts = toolResults(line["message"])
    case "control_request":
      controlRequest(line, into: &output)
    case "control_response":
      guard let response = line["response"], let requestID = response["request_id"]?.string else { break }
      output.response = ControlResponse(
        requestID: requestID,
        succeeded: response["subtype"]?.string == "success",
        body: response["response"]
      )
    case "control_cancel_request":
      output.withdrawnRequestID = line["request_id"]?.string
    case "result":
      output.parts = result(line)
      output.endsTurn = true
      if signedOut, output.parts.last.map(isError) == true {
        output.parts.removeLast()
        output.failure = .signedOut
      }
    default:
      break
    }
    return output
  }

  /// Subagents' own messages carry the id of the tool call that started them.
  private func isMainThread(_ line: JSONValue) -> Bool {
    switch line["parent_tool_use_id"] {
    case nil, .null?: true
    default: false
    }
  }

  private mutating func streamEvent(_ event: JSONValue) -> [AIUIMessageStreamPart] {
    let index = event["index"]?.number.map(Int.init)
    switch event["type"]?.string {
    case "message_start":
      var parts: [AIUIMessageStreamPart] = []
      if stepOpen { parts.append(.finishStep) }
      parts.append(.startStep)
      stepOpen = true
      blocks = [:]
      messageID = event["message"]?["id"]?.string ?? UUID().uuidString
      streamedMessages.insert(messageID)
      return parts

    case "content_block_start":
      guard let index, let block = event["content_block"] else { return [] }
      let id = "\(messageID)-\(index)"
      switch block["type"]?.string {
      case "text":
        blocks[index] = .text(id)
        return [.textStart(id: id)]
      case "thinking":
        blocks[index] = .reasoning(id)
        return [.reasoningStart(id: id)]
      case "tool_use":
        guard let toolCallID = block["id"]?.string, let name = block["name"]?.string else { return [] }
        blocks[index] = .tool(toolCallID)
        return startTool(toolCallID, name: name)
      default:
        return []
      }

    case "content_block_delta":
      guard let index, let block = blocks[index], let delta = event["delta"] else { return [] }
      switch (block, delta["type"]?.string) {
      case (.text(let id), "text_delta"):
        return delta["text"]?.string.map { [.textDelta(id: id, delta: $0)] } ?? []
      case (.reasoning(let id), "thinking_delta"):
        return delta["thinking"]?.string.map { [.reasoningDelta(id: id, delta: $0)] } ?? []
      case (.tool(let id), "input_json_delta"):
        guard toolsWithInput.contains(id) == false, let json = delta["partial_json"]?.string, json.isEmpty == false else { return [] }
        return [.toolInputDelta(.init(toolCallID: id, inputTextDelta: json))]
      default:
        return []
      }

    case "content_block_stop":
      guard let index, let block = blocks.removeValue(forKey: index) else { return [] }
      switch block {
      case .text(let id): return [.textEnd(id: id)]
      case .reasoning(let id): return [.reasoningEnd(id: id)]
      case .tool: return []
      }

    default:
      return []
    }
  }

  private mutating func startTool(_ toolCallID: String, name: String, title: String? = nil) -> [AIUIMessageStreamPart] {
    guard tools.insert(toolCallID).inserted else { return [] }
    return [.toolInputStart(.init(toolCallID: toolCallID, toolName: name, providerExecuted: true, dynamic: true, title: title))]
  }

  private mutating func inputAvailable(_ toolCallID: String, name: String, input: JSONValue, title: String? = nil) -> [AIUIMessageStreamPart] {
    guard toolsWithInput.insert(toolCallID).inserted else { return [] }
    return startTool(toolCallID, name: name, title: title) + [.toolInputAvailable(.init(
      toolCallID: toolCallID,
      toolName: name,
      input: input,
      providerExecuted: true,
      dynamic: true,
      title: title
    ))]
  }

  /// A whole assistant content block. Text and thinking already streamed as deltas; a tool
  /// call's input is taken whole from here. A message Claude Code writes itself (a notice such
  /// as a usage limit) never streams, so its text is taken whole too.
  private mutating func assistant(_ message: JSONValue?) -> [AIUIMessageStreamPart] {
    var parts: [AIUIMessageStreamPart] = []
    let id = message?["id"]?.string ?? UUID().uuidString
    let streamed = streamedMessages.contains(id)
    for (index, block) in (message?["content"]?.array ?? []).enumerated() {
      switch block["type"]?.string {
      case "tool_use":
        guard let toolCallID = block["id"]?.string, let name = block["name"]?.string else { continue }
        parts += inputAvailable(toolCallID, name: name, input: block["input"] ?? .object([:]))
      case "text" where streamed == false:
        guard let text = block["text"]?.string, text.isEmpty == false else { continue }
        let partID = "\(id)-\(index)"
        parts += [.textStart(id: partID), .textDelta(id: partID, delta: text), .textEnd(id: partID)]
      default:
        continue
      }
    }
    return parts
  }

  private func isError(_ part: AIUIMessageStreamPart) -> Bool {
    if case .error = part { true } else { false }
  }

  private func toolResults(_ message: JSONValue?) -> [AIUIMessageStreamPart] {
    var parts: [AIUIMessageStreamPart] = []
    for block in message?["content"]?.array ?? [] where block["type"]?.string == "tool_result" {
      guard let id = block["tool_use_id"]?.string, tools.contains(id) else { continue }
      let text = ToolResult.text(block["content"])
      if denied.contains(id) {
        parts.append(.toolOutputDenied(toolCallID: id))
      } else if block["is_error"]?.bool == true {
        parts.append(.toolOutputError(.init(toolCallID: id, errorText: text, providerExecuted: true, dynamic: true)))
      } else {
        parts.append(.toolOutputAvailable(.init(toolCallID: id, output: .string(text), providerExecuted: true, dynamic: true)))
      }
    }
    return parts
  }

  private mutating func controlRequest(_ line: JSONValue, into output: inout Output) {
    guard let requestID = line["request_id"]?.string, let request = line["request"] else { return }
    guard request["subtype"]?.string == "can_use_tool",
          let toolCallID = request["tool_use_id"]?.string,
          let name = request["tool_name"]?.string else {
      // Nothing else is declared to Claude Code, so nothing else is answered but this way.
      output.reply = .object([
        "type": .string("control_response"),
        "response": .object([
          "subtype": .string("error"),
          "request_id": .string(requestID),
          "error": .string("Unsupported control request: \(request["subtype"]?.string ?? "unknown")"),
        ]),
      ])
      return
    }
    let input = request["input"] ?? .object([:])
    let prompt = Prompt(requestID: requestID, toolCallID: toolCallID, toolName: name, input: input)
    output.prompt = prompt
    // A subagent's tool call never streamed: show it before asking about it.
    output.parts = inputAvailable(toolCallID, name: name, input: input, title: request["title"]?.string)
    if prompt.isQuestion == false {
      output.parts.append(.toolApprovalRequest(approvalID: requestID, toolCallID: toolCallID))
    }
  }

  private mutating func result(_ line: JSONValue) -> [AIUIMessageStreamPart] {
    var parts: [AIUIMessageStreamPart] = []
    for block in blocks.keys.sorted().compactMap({ blocks[$0] }) {
      switch block {
      case .text(let id): parts.append(.textEnd(id: id))
      case .reasoning(let id): parts.append(.reasoningEnd(id: id))
      case .tool: break
      }
    }
    blocks = [:]
    if stepOpen {
      parts.append(.finishStep)
      stepOpen = false
    }

    if line["is_error"]?.bool == true || line["subtype"]?.string != "success" {
      let errors = (line["errors"]?.array ?? []).compactMap(\.string)
      let message = line["result"]?.string ?? (errors.isEmpty ? nil : errors.joined(separator: "\n"))
      parts.append(.error(message ?? "Claude Code ended the turn with \(line["subtype"]?.string ?? "an error")."))
      return parts
    }

    var metadata: [String: JSONValue] = [:]
    if let sessionID = line["session_id"] { metadata["sessionID"] = sessionID }
    if let usage = line["usage"] {
      var tokens: [String: JSONValue] = [:]
      for (key, name) in [
        ("input_tokens", "inputTokens"),
        ("output_tokens", "outputTokens"),
        ("cache_read_input_tokens", "cacheReadInputTokens"),
        ("cache_creation_input_tokens", "cacheCreationInputTokens"),
      ] {
        if let value = usage[key], case .number = value { tokens[name] = value }
      }
      metadata["usage"] = .object(tokens)
    }
    parts.append(.finish(finishReason: finishReason(line["stop_reason"]?.string), messageMetadata: .object(metadata)))
    return parts
  }

  private func finishReason(_ stopReason: String?) -> FinishReason {
    switch stopReason {
    case "end_turn", "stop_sequence": .stop
    case "max_tokens", "model_context_window_exceeded": .length
    case "tool_use": .toolCalls
    case "refusal": .contentFilter
    default: .other
    }
  }
}
#endif
