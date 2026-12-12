import XCTest
import SwiftUI

import AIKit
import AIKitProviders
import AIKitElements
import AIKitTestKit

@MainActor
final class AIKitElementsSnapshotTests: XCTestCase {
  // 1x1 black JPEG (base64)
  private static let blackJpegBase64 =
    "/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAAAAX/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCdABmX/9k="

  private static func base64Data(_ base64: String) -> Data {
    Data(base64Encoded: base64) ?? Data()
  }

  func testSnapshot_promptInput_ready() {
    let size = CGSize(width: 420, height: 140)

    let view = snapshotRoot(
      PromptInput(
        text: .constant("Hello from snapshots"),
        status: .ready,
        onSend: { _ in },
        onStop: {}
      ),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_promptInput_ready_longTextWraps() {
    let size = CGSize(width: 360, height: 220)

    let view = snapshotRoot(
      PromptInput(
        text: .constant("This is a long message that should wrap onto multiple lines as you keep typing, without needing to insert explicit newline characters."),
        status: .ready,
        onSend: { _ in },
        onStop: {}
      ),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_promptInput_ready_hidesUnavailableAddButtonViaTheme() {
    let size = CGSize(width: 420, height: 140)

    let view = snapshotRoot(
      PromptInput(
        text: .constant("Hello from snapshots"),
        status: .ready,
        onSend: { _ in },
        onStop: {}
      )
      .chatTheme(
        .init(
          composer: .init(
            addButton: .init(unavailableVisibility: .hidden)
          )
        )
      ),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_promptInput_ready_withThemeOverrides() {
    let size = CGSize(width: 420, height: 140)

    let view = snapshotRoot(
      PromptInput(
        text: .constant("Hello from snapshots"),
        status: .ready,
        onSend: { _ in },
        onStop: {}
      )
      .chatTheme(
        .init(
          composer: .init(
            sendButton: .init(
              foreground: .black,
              background: .orange
            )
          )
        )
      ),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_assistantMessage_interleavedParts() {
    let size = CGSize(width: 480, height: 680)

    let parts: [ChatMessagePart] = [
      .text(.init(
        id: "t-1",
        text: "Here’s a message with **Markdown**, reasoning, tools, and sources.",
        state: .done
      )),
      .reasoning(.init(
        id: "r-1",
        text: "I should call the tool, then explain the result.",
        state: .done
      )),
      .tool(.init(
        toolCallID: "call-1",
        toolName: "fetch_weather",
        title: "Weather",
        input: .object(["city": .string("San Francisco"), "unit": .string("c")]),
        output: .object(["temp": .number(18), "condition": .string("Cloudy")]),
        approval: .init(id: "approval-1", approved: true),
        state: .outputAvailable(preliminary: false)
      )),
      .sourceURL(.init(sourceID: "s-1", url: "https://example.com", title: "Example Source")),
      .sourceDocument(.init(
        sourceID: "doc-1",
        mediaType: "application/pdf",
        title: "Spec PDF",
        filename: "spec.pdf"
      )),
    ]

    let view = snapshotRoot(
      VStack(alignment: .leading, spacing: 16) {
        AssistantMessage(messageID: "m-1", parts: parts)
          .assistantMessageToolRenderer("fetch_weather") { ctx in
            ToolPartReasoningView(
              tool: ctx.tool,
              icon: Image(systemName: "cloud.sun"),
              sendApproval: ctx.sendApproval,
              statusStrings: .init(loading: "Fetching…", success: "Done", error: "Failed")
            )
          }
      },
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_conversation_withComposer() {
    let size = CGSize(width: 520, height: 900)

    let messages: [ChatMessage] = [
      .init(
        id: "u-1",
        role: .user,
        parts: [
          .text(.init(id: "ut-1", text: "Show me something cool.", state: .done))
        ]
      ),
      .init(
        id: "a-1",
        role: .assistant,
        parts: [
          .text(.init(
            id: "at-1",
            text: "Sure — here’s a small demo conversation.",
            state: .done
          )),
          .tool(.init(
            toolCallID: "call-2",
            toolName: "sleep_ms",
            title: "Sleep",
            input: .object(["ms": .number(250)]),
            approval: .init(id: "approval-2"),
            state: .approvalRequested(approvalID: "approval-2")
          )),
        ]
      ),
    ]

    let view = snapshotRoot(
      Conversation(messages: messages, status: .ready)
        .assistantMessageToolRenderer("sleep_ms") { ctx in
          ToolPartReasoningView(
            tool: ctx.tool,
            icon: Image(systemName: "timer"),
            sendApproval: ctx.sendApproval,
            statusStrings: .init(loading: "Sleeping…", success: "Slept", error: "Sleep failed")
          )
        }
        .chatComposer(
          text: .constant("Type here…"),
          status: .ready,
          onSend: { _ in },
          onStop: {}
        ),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_generatedImageView_loading() {
    let size = CGSize(width: 420, height: 420)

    let view = snapshotRoot(
      GeneratedImageView(phase: .loading, loadingShimmer: false),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_generatedImageView_empty() {
    let size = CGSize(width: 420, height: 420)

    let view = snapshotRoot(
      GeneratedImageView(phase: .empty),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_generatedImageView_success() {
    let size = CGSize(width: 420, height: 420)

    let file = GeneratedFile(data: Self.base64Data(Self.blackJpegBase64), mediaType: "image/jpeg")

    let view = snapshotRoot(
      GeneratedImageView(phase: .success(file)),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_generatedImageView_failure() {
    let size = CGSize(width: 420, height: 420)

    let view = snapshotRoot(
      GeneratedImageView(phase: .failure("The model request timed out.")),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_generatedImageGridItem_loading() {
    let size = CGSize(width: 220, height: 220)

    let view = snapshotRoot(
      GeneratedImageGridItem(phase: .loading, loadingShimmer: false),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_generatedImageGridItem_success() {
    let size = CGSize(width: 220, height: 220)

    let file = GeneratedFile(data: Self.base64Data(Self.blackJpegBase64), mediaType: "image/jpeg")

    let view = snapshotRoot(
      GeneratedImageGridItem(phase: .success(file)),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_userBubble_withThemeOverride() {
    let size = CGSize(width: 300, height: 120)

    let view = snapshotRoot(
      UserBubble(text: "Themed user bubble")
        .chatTheme(
          .init(
            message: .init(
              userBubble: .init(background: .mint)
            )
          )
        ),
      size: size
    )

    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_codingAssistant_markdownAndWorkLog_light() {
    let size = CGSize(width: 440, height: 820)
    let view = snapshotRoot(codingAssistantSampleView(), size: size, colorScheme: .light)
    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_codingAssistant_markdownAndWorkLog_dark() {
    let size = CGSize(width: 440, height: 820)
    let view = snapshotRoot(codingAssistantSampleView(), size: size, colorScheme: .dark)
    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  func testSnapshot_toolFailure_neutral() {
    let size = CGSize(width: 440, height: 300)
    let failed = ChatToolPart(
      toolCallID: "f-1",
      toolName: "edit_file",
      input: .object(["file_path": .string("Sources/App/Timeline.swift")]),
      state: .outputError(errorText: "No match for the text to replace.")
    )
    let items: [WorkLogItem] = [
      .tool(.init(
        toolCallID: "f-2",
        toolName: "read_file",
        input: .object(["file_path": .string("Sources/App/Timeline.swift")]),
        output: .string("struct Timeline {}"),
        state: .outputAvailable(preliminary: false)
      )),
      .tool(failed),
    ]
    let view = snapshotRoot(
      VStack(alignment: .leading, spacing: 12) {
        ToolPartView(tool: failed, defaultOpen: true)
        AssistantMessage(messageID: "f", parts: items.compactMap { item in
          if case .tool(let tool) = item { return .tool(tool) }
          return nil
        })
      }
      .chatTheme(.init(tool: .init(failureStyle: .neutral))),
      size: size
    )
    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  /// An app's own tool rows and data parts under `.turnFold`: the steered message stays above "Worked for", the
  /// rest folds away, the final response shows.
  func testSnapshot_turnFold_hostRenderersKeepSteerVisible() {
    let size = CGSize(width: 440, height: 260)
    let parts: [ChatMessagePart] = [
      .tool(.init(toolCallID: "h-1", toolName: "search_clips", state: .outputAvailable(preliminary: false))),
      .data(.init(type: "data-steer", id: "s", data: .object(["text": .string("Use the second take")]))),
      .tool(.init(toolCallID: "h-2", toolName: "cut_clip", state: .outputAvailable(preliminary: false))),
      .data(.init(type: "data-note", id: "n", data: .object(["text": .string("Folded note")]))),
      .text(.init(id: "final", text: "Cut the second take into the intro.", state: .done)),
    ]
    let view = snapshotRoot(
      AssistantMessage(messageID: "host-fold", parts: parts, workDuration: 42)
        .assistantMessageDefaultToolRenderer { context in
          AnyView(Text("Host row \(context.tool.toolName)").foregroundStyle(.blue))
        }
        .assistantMessageDataRenderer("data-steer") { context in
          UserBubble(text: Self.text(in: context.value))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .assistantMessageDataRenderer("data-note") { context in
          Text(Self.text(in: context.value))
        }
        .chatTheme(.init(tool: .init(defaultGrouping: .turnFold.keepingVisible(dataTypes: ["data-steer"])))),
      size: size
    )
    SnapshotTesting.assertSnapshotImage(view, size: size)
  }

  private static func text(in value: JSONValue) -> String {
    guard case .object(let object) = value, case .string(let text)? = object["text"] else { return "" }
    return text
  }

  private func codingAssistantSampleView() -> some View {
    let parts: [ChatMessagePart] = [
      .reasoning(.init(id: "r-1", text: "Inspecting CacheStore.swift", state: .done)),
      .tool(.init(
        toolCallID: "t-1",
        toolName: "read_file",
        input: .object(["file_path": .string("Sources/AIKit/Storage/CacheStore.swift")]),
        output: .string("actor CacheStore {}"),
        state: .outputAvailable(preliminary: false)
      )),
      .stepStart,
      .tool(.init(
        toolCallID: "t-2",
        toolName: "edit_file",
        input: .object(["file_path": .string("Sources/AIKit/Storage/CacheStore.swift")]),
        output: .string("Updated"),
        state: .outputAvailable(preliminary: false)
      )),
      .stepStart,
      .tool(.init(
        toolCallID: "t-3",
        toolName: "bash",
        input: .object(["command": .string("swift test --filter CacheStoreTests")]),
        output: .string("Passed"),
        state: .outputAvailable(preliminary: false)
      )),
      .text(.init(
        id: "txt-1",
        text: """
        ## Root Cause

        `CacheStore.value(for:loader:)` suspended across `await loader()` before recording the key.

        ### Strategy Comparison

        | Strategy | Cost | Memory |
        | --- | --- | --- |
        | **In-flight + LRU** | `O(1)` | Bounded |
        | **TTL-only** | `O(1)` | Burst-bound |

        ```swift title=CacheStore.swift
        public actor CacheStore<Key: Hashable, Value> {
          private var inFlight: [Key: Task<Value, Error>] = [:]
        }
        ```

        ```diff title=CacheStore.swift
        @@ -12,2 +12,3 @@
        -  let value = try await loader()
        +  if let task = inFlight[key] { return try await task.value }
        +  let value = try await loader()
        ```
        """,
        state: .done
      )),
    ]

    var theme = ChatTheme.codingAssistant
    theme.markdown.style.codeBlockDefaultWrapped = true
    return AssistantMessage(messageID: "coding-1", parts: parts)
      .chatTheme(theme)
  }
}

@MainActor
private func snapshotRoot<V: View>(
  _ view: V,
  size: CGSize,
  colorScheme: ColorScheme = .light
) -> some View {
  ZStack {
    (colorScheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.09) : Color.white)
    view
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(16)
  }
  .frame(width: size.width, height: size.height)
  .environment(\.colorScheme, colorScheme)
  .environment(\.layoutDirection, .leftToRight)
  .environment(\.locale, Locale(identifier: "en_US_POSIX"))
  .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
}
