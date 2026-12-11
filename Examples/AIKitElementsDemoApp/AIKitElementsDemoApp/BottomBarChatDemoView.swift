import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

import AIKit
import AIKitApple
import AIKitElements

struct BottomBarChatDemoView: View {
  @AppStorage(AppSettings.openRouterAPIKeyKey) private var apiKey: String = ""
  @AppStorage(AppSettings.openRouterModelIDKey) private var modelID: String = AppSettings.defaultOpenRouterModelID

  @State private var store = OpenRouterChatStore()
  @State private var text: String = ""
  @State private var attachments: [PromptInputAttachment] = []
  @State private var editingUserMessageID: String? = nil
  @State private var modelSelection = DemoModels.initialSelection

  var body: some View {
    content
      .task {
        store.configureIfPossible(apiKey: apiKey, modelID: modelID)
      }
      .onChange(of: apiKey) { _, _ in
        store.configureIfPossible(apiKey: apiKey, modelID: modelID)
      }
      .onChange(of: modelID) { _, _ in
        store.configureIfPossible(apiKey: apiKey, modelID: modelID)
      }
  }

  @ViewBuilder
  private var content: some View {
    let base = ZStack {
      Conversation(messages: store.messages, status: store.status)
        .conversationAnchorsNewUserMessagesToTop(true)
        .conversationDebugOverlayEnabled(true)
        .conversationOnEditUserMessage { message in
          guard message.role == .user else { return }
          editingUserMessageID = message.id
          text = userText(from: message)
          attachments = userAttachments(from: message).map(PromptInputAttachment.file)
        }
        .assistantMessageToolRenderer("sleep_ms") { context in
          ToolPartReasoningView(
            tool: context.tool,
            icon: Image(systemName: "timer"),
            sendApproval: context.sendApproval,
            statusStrings: .init(loading: "Sleeping…", success: "Slept", error: "Sleep failed")
          )
        }
        .assistantMessageOnToolApprovalResponse { approvalID, approved, reason in
          store.respondToToolApproval(approvalID: approvalID, approved: approved, reason: reason)
        }
        .assistantMessageOnRegenerate { messageID in
          store.regenerate(messageID: messageID)
        }
        .assistantMessageOnCite { quote, _ in
          attachments.append(.quote(quote))
        }
        .chatComposer(
          text: $text,
          status: store.status,
          attachments: $attachments,
          editing: promptEditingContext,
          onPasteImages: { images in
            attachments.append(contentsOf: images.compactMap { image in
              guard let data = imageData(from: image) else { return nil }
              return .file(ChatFilePart(data: .data(data), filename: nil, mediaType: "image/png"))
            })
          },
          showsScrollToLatestButton: true,
          onSend: { message in
            store.send(text: message, attachments: attachments)
            attachments.removeAll()
          },
          onStop: { store.stop() },
          expandedBottomBar: {
            // The spacer pushes the mic to the end of the row, next to send.
            HStack(spacing: 0) {
              Spacer(minLength: 0)
              Button {} label: {
                Image(systemName: "mic")
                  .font(.system(size: 18, weight: .regular))
                  .foregroundStyle(.primary)
                  .frame(width: 36, height: 36)
                  .contentShape(.rect)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Dictate")
            }
          }
        )
        .promptInputAddMenu { DemoAddMenu(attachments: $attachments) }
        .promptInputDictation(apple.transcription())
        .promptInputModelPicker(DemoModels.all, selection: $modelSelection)

      if store.messages.isEmpty {
        Text("Start a conversation")
          .font(.headline)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 24)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .overlay(alignment: .top) {
      if let error = store.errorDescription {
        Text(error)
          .font(.caption)
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(Color.red.opacity(0.85))
      }
    }
    base
  }

  private var promptEditingContext: PromptInputEditingContext? {
    guard let messageID = editingUserMessageID else { return nil }
    return .init(
      title: "Editing",
      onCancel: {
        editingUserMessageID = nil
        text = ""
        attachments.removeAll()
      },
      onCommit: { updatedText in
        store.replaceUserMessage(messageID: messageID, text: updatedText, attachments: attachments)
        editingUserMessageID = nil
        attachments.removeAll()
      }
    )
  }

  private func userText(from message: ChatMessage) -> String {
    message.parts.compactMap { part in
      guard case let .text(text) = part else { return nil }
      return text.text
    }.joined()
  }

  private func userAttachments(from message: ChatMessage) -> [ChatFilePart] {
    message.parts.compactMap { part in
      guard case let .file(file) = part else { return nil }
      return file
    }
  }
}

#if os(iOS)
private func imageData(from image: UIImage) -> Data? {
  image.pngData()
}
#elseif os(macOS)
private func imageData(from image: NSImage) -> Data? {
  guard let tiff = image.tiffRepresentation,
        let rep = NSBitmapImageRep(data: tiff) else { return nil }
  return rep.representation(using: .png, properties: [:])
}
#endif

#Preview {
  BottomBarChatDemoView()
}
