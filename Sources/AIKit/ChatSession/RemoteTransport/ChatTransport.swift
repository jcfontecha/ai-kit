import Foundation
import AIKitProviders

/// Swift analogue to the UI `ChatTransport` interface used by `useChat`.
///
/// This protocol is intentionally narrow: it represents a client that can
/// talk to a server that runs inference and streams the **UI message stream protocol** (SSE v1).
public protocol ChatTransport: Sendable {
  func sendMessages(
    _ options: ChatTransportSendMessagesOptions
  ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error>

  func reconnectToStream(
    _ options: ChatTransportReconnectToStreamOptions
  ) async throws -> AsyncThrowingStream<AIUIMessageStreamPart, Error>?

  /// The user answered a tool approval request.
  ///
  /// Called once the tool part is `.approvalResponded`, possibly while the stream
  /// `sendMessages` returned is still open: a transport that drives an agent waiting mid-turn
  /// for the answer passes it on here. A request/response transport ignores it (the default)
  /// and sees the answer in the transcript of its next request.
  func addToolApprovalResponse(_ response: ChatToolApprovalResponse) async throws

  /// The app answered a tool call with its output or a failure.
  ///
  /// Called once the tool part holds the answer, possibly while the stream `sendMessages`
  /// returned is still open. The default ignores it, as for `addToolApprovalResponse(_:)`.
  func addToolOutput(_ output: ChatToolOutput) async throws
}

extension ChatTransport {
  public func addToolApprovalResponse(_ response: ChatToolApprovalResponse) async throws {}
  public func addToolOutput(_ output: ChatToolOutput) async throws {}
}

/// The user's answer to a tool approval request, as handed to a `ChatTransport`.
public struct ChatToolApprovalResponse: Sendable, Equatable {
  public var chatID: String
  public var approvalID: String
  public var toolCallID: String
  public var approved: Bool
  public var reason: String?

  public init(chatID: String, approvalID: String, toolCallID: String, approved: Bool, reason: String? = nil) {
    self.chatID = chatID
    self.approvalID = approvalID
    self.toolCallID = toolCallID
    self.approved = approved
    self.reason = reason
  }
}

/// The app's answer to a tool call, as handed to a `ChatTransport`.
public struct ChatToolOutput: Sendable, Equatable {
  public enum Output: Sendable, Equatable {
    case value(JSONValue)
    case error(String)
  }

  public var chatID: String
  public var toolCallID: String
  public var toolName: String
  public var output: Output

  public init(chatID: String, toolCallID: String, toolName: String, output: Output) {
    self.chatID = chatID
    self.toolCallID = toolCallID
    self.toolName = toolName
    self.output = output
  }
}

public struct ChatTransportSendMessagesOptions: Sendable {
  /// `chatId`.
  public var chatID: String

  /// AIKit UI transcript.
  public var messages: [ChatMessage]

  /// `trigger` (`submit-message` / `regenerate-message`).
  public var trigger: ChatRequestTrigger

  /// `messageId` (used for regenerate flows).
  public var messageID: String?

  /// Mirrors `ChatRequestOptions` (headers/body/metadata).
  public var options: ChatRequestOptions?

  /// Mirrors `abortSignal` use cases (optional).
  public var cancellationToken: CancellationToken?

  public init(
    chatID: String,
    messages: [ChatMessage],
    trigger: ChatRequestTrigger,
    messageID: String?,
    options: ChatRequestOptions?,
    cancellationToken: CancellationToken?
  ) {
    self.chatID = chatID
    self.messages = messages
    self.trigger = trigger
    self.messageID = messageID
    self.options = options
    self.cancellationToken = cancellationToken
  }
}

public struct ChatTransportReconnectToStreamOptions: Sendable {
  public var chatID: String
  public var options: ChatRequestOptions?

  public init(chatID: String, options: ChatRequestOptions?) {
    self.chatID = chatID
    self.options = options
  }
}

extension ChatTransport {
  func makeRequestStream() -> ChatSessionInit.RequestStream {
    { chatID, messages, trigger, messageID, options, cancellationToken in
      try await sendMessages(.init(
        chatID: chatID,
        messages: messages,
        trigger: trigger,
        messageID: messageID,
        options: options,
        cancellationToken: cancellationToken
      ))
    }
  }

  func makeReconnectToStream() -> ChatSessionInit.ReconnectToStream {
    { chatID, options in
      try await reconnectToStream(.init(chatID: chatID, options: options))
    }
  }

  func makeAnswerTool() -> ChatSessionInit.AnswerTool {
    { answer in
      switch answer {
      case .approval(let response): try await addToolApprovalResponse(response)
      case .output(let output): try await addToolOutput(output)
      }
    }
  }
}
