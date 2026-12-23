import SwiftUI
import AIKit

/// What `conversationWorkLine(_:)` shows for a turn's work: the reply so far (nil until it has started) in, the
/// words out.
struct ConversationWorkLineWords: @unchecked Sendable {
  var words: (_ reply: ChatMessage?) -> String
}

private struct ConversationWorkLineKey: EnvironmentKey {
  static let defaultValue: ConversationWorkLineWords? = nil
}

extension EnvironmentValues {
  var conversationWorkLine: ConversationWorkLineWords? {
    get { self[ConversationWorkLineKey.self] }
    set { self[ConversationWorkLineKey.self] = newValue }
  }
}

public extension View {
  /// Shows a turn's work as one plain line with a circular loader, for a chat whose people don't want to follow
  /// the tools. Its text is as large as the reply's.
  ///
  /// The line is there from the moment a message is sent, its words change in place as the work goes on, and
  /// nothing of it stays once the reply is written. Tool calls and reasoning aren't drawn at all, during the turn
  /// or after it; a call waiting for the person's approval still is. Without this modifier a conversation draws
  /// them as `ChatTheme.Tool.defaultGrouping` says.
  ///
  /// ```swift
  /// Conversation(messages: chat.messages, status: chat.status)
  ///   .conversationWorkLine { reply in
  ///     reply?.parts.contains { … } == true ? "Looking at your photos" : "Thinking"
  ///   }
  /// ```
  ///
  /// - Parameter words: What the work is now, from the reply so far, or from nil while there is none.
  func conversationWorkLine(_ words: @escaping (_ reply: ChatMessage?) -> String) -> some View {
    environment(\.conversationWorkLine, ConversationWorkLineWords(words: words))
  }
}

/// The messages of a conversation that shows its work as one line.
enum ConversationWorkLine {
  static let rowID = "aikit.conversation.work-line"
  static let partType = "data-aikit-work-line"

  /// The messages without the work in them, and the line after them while a turn works.
  static func displayMessages(
    _ messages: [ChatMessage],
    status: ChatStatus,
    words: (_ reply: ChatMessage?) -> String
  ) -> [ChatMessage] {
    var shown = messages.compactMap { message -> ChatMessage? in
      guard message.role == .assistant else { return message }
      var plain = message
      plain.parts = message.parts.filter { isWork($0) == false }
      return plain.parts.contains(where: showsSomething) ? plain : nil
    }
    let reply = messages.last.flatMap { $0.role == .assistant ? $0 : nil }
    if isWorking(status, reply: reply) {
      shown.append(ChatMessage(
        id: rowID, role: .assistant,
        parts: [.data(.init(type: partType, id: nil, data: .string(words(reply))))]))
    }
    return shown
  }

  static func words(of message: ChatMessage) -> String? {
    guard message.id == rowID, case .data(let data)? = message.parts.first, case .string(let words) = data.data else { return nil }
    return words
  }

  /// While the reply's words are arriving they are what shows, so the line gives way to them.
  private static func isWorking(_ status: ChatStatus, reply: ChatMessage?) -> Bool {
    guard status == .submitted || status == .streaming else { return false }
    guard case .text(let text)? = reply?.parts.last(where: { if case .stepStart = $0 { false } else { true } }) else { return true }
    return text.text.allSatisfy(\.isWhitespace)
  }

  private static func isWork(_ part: ChatMessagePart) -> Bool {
    switch part {
    case .tool(let tool): ToolWorkPresentation.isAwaitingApproval(tool.state) == false
    case .reasoning: true
    default: false
    }
  }

  private static func showsSomething(_ part: ChatMessagePart) -> Bool {
    switch part {
    case .stepStart: false
    case .text(let text): text.text.allSatisfy(\.isWhitespace) == false
    default: true
    }
  }
}

struct ConversationWorkLineView: View {
  let words: String

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 9) {
      CircularLoader()
      Text(words)
        .font(.body)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .id(words)
        .transition(.opacity)
    }
    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: words)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
  }
}

/// A turning arc, for something that takes a moment.
struct CircularLoader: View {
  var body: some View {
    TimelineView(.animation) { timeline in
      let turn = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8
      ZStack {
        Circle().strokeBorder(.primary.opacity(0.13), lineWidth: 1.8)
        Circle()
          .inset(by: 0.9)
          .trim(from: 0, to: 0.25)
          .stroke(.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
          .rotationEffect(.degrees(turn * 360))
      }
    }
    .frame(width: 16, height: 16)
    .accessibilityHidden(true)
  }
}
