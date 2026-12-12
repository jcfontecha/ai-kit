import SwiftUI
import AIKit

private struct ConversationEditUserMessageActionStore: @unchecked Sendable {
  var value: ((_ message: ChatMessage) -> Void)?
}

private struct ConversationOnEditUserMessageKey: EnvironmentKey {
  static let defaultValue = ConversationEditUserMessageActionStore(value: nil)
}

extension EnvironmentValues {
  var conversationOnEditUserMessage: ((_ message: ChatMessage) -> Void)? {
    get { self[ConversationOnEditUserMessageKey.self].value }
    set { self[ConversationOnEditUserMessageKey.self] = .init(value: newValue) }
  }
}

public extension View {
  func conversationOnEditUserMessage(_ handler: @escaping (_ message: ChatMessage) -> Void) -> some View {
    environment(\.conversationOnEditUserMessage, handler)
  }
}


private struct ConversationTextSelectionKey: EnvironmentKey {
  static let defaultValue = false
}

private struct UserBubbleEditActionStore: @unchecked Sendable {
  var value: (() -> Void)?
}

private struct UserBubbleOnEditKey: EnvironmentKey {
  static let defaultValue = UserBubbleEditActionStore(value: nil)
}

extension EnvironmentValues {
  var conversationTextSelection: Bool {
    get { self[ConversationTextSelectionKey.self] }
    set { self[ConversationTextSelectionKey.self] = newValue }
  }

  /// Edit for the user message a `UserBubble` shows, from `conversationOnEditUserMessage`.
  var userBubbleOnEdit: (() -> Void)? {
    get { self[UserBubbleOnEditKey.self].value }
    set { self[UserBubbleOnEditKey.self] = .init(value: newValue) }
  }
}

public extension View {
  /// Makes the words of messages selectable on iOS, in place of the long-press message menu.
  ///
  /// A long press on a message's words starts the system's text selection. Its edit menu has Copy,
  /// then the conversation's own actions, then the system's items:
  /// - Cite, when the conversation can cite (`chatComposer(attachments:)` or
  ///   `assistantMessageOnCite`), quotes only the selected words, with the message's id.
  /// - Regenerate, on assistant messages, with `assistantMessageOnRegenerate`.
  /// - Edit, on the user's own messages, with `conversationOnEditUserMessage`.
  ///
  /// Copy gives the words as they read (list markers as `• `), through `assistantMessageOnCopy` when
  /// one is set. Links still open on a tap, a plain tap does nothing, and scrolling is unchanged.
  /// Code blocks and tables keep their own views and copy buttons. VoiceOver gets the same actions,
  /// on the whole text. A host text renderer (`assistantMessageTextRenderer`) keeps the message menu.
  ///
  /// Off by default. macOS keeps the message menu.
  func conversationTextSelection(_ enabled: Bool = true) -> some View {
    environment(\.conversationTextSelection, enabled)
  }
}

extension View {
  /// A long-press menu that can be switched off: with text selection on, the text's edit menu
  /// takes its place.
  @ViewBuilder
  func messageContextMenu<MenuItems: View>(
    isEnabled: Bool,
    @ViewBuilder menuItems: () -> MenuItems
  ) -> some View {
    if isEnabled {
      contextMenu(menuItems: menuItems)
    } else {
      self
    }
  }
}
