import SwiftUI

public struct UserBubble: View {
  public var text: String
  /// The message the words belong to, handed to Cite. `Conversation`'s own bubbles pass it.
  public var messageID: String?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.conversationTextSelection) private var textSelection
  @Environment(\.assistantMessageCiteHandlers) private var cite
  @Environment(\.userBubbleOnEdit) private var onEdit

  public init(text: String, messageID: String? = nil) {
    self.text = text
    self.messageID = messageID
  }

  private var bubbleBackground: Color {
    if let themed = chatTheme.message.userBubble?.background { return themed }
    return Color.secondary.opacity(colorScheme == .dark ? 0.24 : 0.12)
  }

  public var body: some View {
    let bubble = chatTheme.message.userBubble ?? .init()
    return words
      .padding(bubble.padding)
      .background {
        RoundedRectangle(cornerRadius: bubble.cornerRadius, style: .continuous)
          .fill(bubbleBackground)
      }
  }

  @ViewBuilder
  private var words: some View {
    #if os(iOS)
    if textSelection {
      let messageID = messageID
      SelectableMessagePlainText(text: text, actions: MessageTextActions(
        cite: cite.selection.map { cite in { cite($0, messageID) } },
        edit: onEdit
      ))
    } else {
      plainWords
    }
    #else
    plainWords
    #endif
  }

  private var plainWords: some View {
    Text(text)
      .font(.body)
      .foregroundStyle(.primary)
  }
}
