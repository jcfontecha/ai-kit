import SwiftUI
import AIKit

/// Says where the words that end a reply begin in its row, for `conversationShowsRepliesFromTheirStart(_:)`.
struct ReplyStart: ViewModifier {
  let part: String
  @Environment(\.replyStartReading) private var reading

  func body(content: Content) -> some View {
    content.background {
      if let reading, reading.part == part {
        Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Reading.row)).minY } action: { reading.found($0) }
      }
    }
  }

  /// The part a reply's last words begin with, where its work isn't shown as lines (`TurnWork.replyPlace`). Nil while the
  /// turn works below them, or before it has any.
  nonisolated static func part(in parts: [ChatMessagePart]) -> String? {
    let work = parts.lastIndex {
      switch $0 {
      case .tool, .reasoning: true
      default: false
      }
    }
    let start = parts[((work ?? -1) + 1)...].firstIndex {
      if case .text(let text) = $0 { text.text.contains { !$0.isWhitespace } } else { false }
    }
    return start.map { "part-\($0)" }
  }

  struct Reading {
    static let row = "aikit.conversation.row"
    let part: String
    let found: @MainActor @Sendable (CGFloat) -> Void
  }
}

/// Goes on the row.
struct ReplyStartReader: ViewModifier {
  let part: String?
  let scroller: ConversationScroller
  let messageID: String

  func body(content: Content) -> some View {
    content
      .environment(\.replyStartReading, part.map { part in
        ReplyStart.Reading(part: part) { [scroller, messageID] in scroller.replyStarts(at: $0, with: part, in: messageID) }
      })
      .coordinateSpace(.named(ReplyStart.Reading.row))
  }
}

extension EnvironmentValues {
  @Entry var replyStartReading: ReplyStart.Reading?
}
