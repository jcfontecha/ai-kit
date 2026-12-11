import SwiftUI
import MarkdownUI

import AIKit
import AIKitOpenRouter
import AIKitElements

/// `ChatStore` is `@Observable`, so this reads straight through it: one transcript, no mirror and
/// no Combine sink. `unconfigured` is the only state of its own — what to show before an API key
/// and a model have been set.
@MainActor
@Observable
final class OpenRouterChatStore {
  private let initialMessages: [ChatMessage]

  private var chat: ChatStore?
  private var unconfiguredError: String?
  private var configuredKey: String = ""
  private var configuredModelID: String = ""

  init(initialMessages: [ChatMessage] = DemoContent.initialMessages) {
    self.initialMessages = initialMessages
  }

  var messages: [ChatMessage] { chat?.messages ?? initialMessages }
  var status: ChatStatus { chat?.status ?? .ready }
  var errorDescription: String? { chat?.errorDescription ?? unconfiguredError }

  func configureIfPossible(apiKey: String, modelID: String) {
    let apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)

    if apiKey.isEmpty || modelID.isEmpty {
      chat = nil
      configuredKey = ""
      configuredModelID = ""
      unconfiguredError = apiKey.isEmpty
        ? "Set an OpenRouter API key in Settings to use this demo."
        : "Set a model ID in Settings."
      return
    }

    guard apiKey != configuredKey || modelID != configuredModelID || chat == nil else {
      return
    }

    configuredKey = apiKey
    configuredModelID = modelID
    unconfiguredError = nil

    let provider = createOpenRouter(.init(apiKey: apiKey))
    let model = provider.chat(modelID)
    let chat = ChatStore(
      model: model,
      tools: demoTools(),
      initialMessages: initialMessages
    )
    self.chat = chat
  }

  func send(text: String, attachments: [PromptInputAttachment]) {
    guard let chat else { return }
    let body = Self.messageText(text, quoting: attachments)
    let files = attachments.compactMap(\.file)
    guard body.isEmpty == false || files.isEmpty == false else { return }

    chat.sendMessage(body.isEmpty ? nil : body, files: files)
  }

  func replaceUserMessage(messageID: String, text: String, attachments: [PromptInputAttachment]) {
    guard let chat else { return }
    let body = Self.messageText(text, quoting: attachments)
    let files = attachments.compactMap(\.file)
    guard body.isEmpty == false || files.isEmpty == false else { return }

    chat.replaceUserMessage(messageID: messageID, text: body.isEmpty ? nil : body, files: files)
  }

  /// The message with each cited quote ahead of it as a Markdown block quote, its comment under it.
  private static func messageText(_ text: String, quoting attachments: [PromptInputAttachment]) -> String {
    let quotes = attachments.compactMap(\.quote).map { quote in
      let quoted = quote.text.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
      return quote.comment.isEmpty ? quoted : "\(quoted)\n\n\(quote.comment)"
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return (quotes + [trimmed]).filter { $0.isEmpty == false }.joined(separator: "\n\n")
  }

  func stop() {
    chat?.stop()
  }

  func regenerate(messageID: String?) {
    chat?.regenerate(messageID: messageID)
  }

  func respondToToolApproval(approvalID: String, approved: Bool, reason: String?) {
    chat?.addToolApprovalResponse(approvalID: approvalID, approved: approved, reason: reason)
  }

  func clear() {
    chat = nil
    configureIfPossible(apiKey: configuredKey, modelID: configuredModelID)
  }
}

struct DemoMessageRow: View {
  let message: ChatMessage

  var body: some View {
    switch message.role {
    case .user:
      HStack(alignment: .top) {
        Spacer(minLength: 24)
        UserMessage(parts: message.parts)
      }

    case .assistant:
      HStack(alignment: .top) {
        AssistantMessage(messageID: message.id, parts: message.parts)
          .assistantMessageToolStatusStrings(demoToolStatusStrings)
          .assistantMessageDefaultToolStatusStrings(.init(
            loading: "Working…",
            success: "Done",
            error: "Error"
          ))
      }

    case .system:
      Text(messageText(parts: message.parts))
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)

    case .tool:
      Text("Tool role message")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)

    @unknown default:
      Text("Unsupported role: \(message.role.rawValue)")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var demoToolStatusStrings: [String: ToolStatusStrings] {
    [
      "sleep_ms": .init(loading: "Sleeping…", success: "Slept", error: "Sleep failed"),
      "echo_with_delay": .init(loading: "Echoing…", success: "Echoed", error: "Echo failed"),
    ]
  }

  private func messageText(parts: [ChatMessagePart]) -> String {
    parts.compactMap { part in
      guard case let .text(text) = part else { return nil }
      return text.text
    }.joined()
  }
}

private struct UserMessage: View {
  let parts: [ChatMessagePart]

  var body: some View {
    VStack(alignment: .trailing, spacing: 8) {
      if attachments.isEmpty == false {
        FileAttachmentPreviewRow(attachments: attachments, alignment: .trailing)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      if text.isEmpty == false {
        UserBubble(text: text)
      }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }

  private var text: String {
    parts.compactMap { part in
      guard case let .text(text) = part else { return nil }
      return text.text
    }.joined()
  }

  private var attachments: [ChatFilePart] {
    parts.compactMap { part in
      guard case let .file(file) = part else { return nil }
      return file
    }
  }
}
